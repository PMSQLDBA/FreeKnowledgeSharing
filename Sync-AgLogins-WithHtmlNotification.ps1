<#
.SYNOPSIS
  SQL Server Always On AG login drift detection and synchronization using dbatools.

.DESCRIPTION
  - Discovers current AG primary and replicas.
  - Inventories server logins on the primary and all secondary replicas.
  - Detects missing/extra logins and common property/SID drift.
  - Optionally synchronizes selected logins from current primary to secondaries with Copy-DbaLogin.
  - Supports Audit (default), WhatIf and Sync modes.
  - Re-checks the AG primary before every write to reduce failover race risk.
  - Writes CSV reports for drift and synchronization results.

.NOTES
  Requirements:
    Install-Module dbatools
    PowerShell 5.1+ or PowerShell 7+
    Permissions sufficient to inspect logins; sysadmin is required by Copy-DbaLogin.

  IMPORTANT:
    - Audit mode makes no changes.
    - Sync mode uses Copy-DbaLogin.
    - Existing logins are NOT force-recreated unless -ForceExisting is specified.
    - -ForceExisting can drop/recreate an existing login. Test carefully because dbatools
      may transfer DB/job ownership before recreation.
#>

[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(Mandatory)]
    [string]$SqlInstance,

    [Parameter(Mandatory)]
    [string]$AvailabilityGroup,

    [ValidateSet('Audit','Sync')]
    [string]$Mode = 'Audit',

    [PSCredential]$SqlCredential,

    [string[]]$IncludeLogin,

    [string[]]$ExcludeLogin = @(
        '##MS_%##',
        'NT AUTHORITY\%',
        'NT SERVICE\%'
    ),

    [switch]$ExcludeSystemLogins,

    [switch]$ForceExisting,

    [switch]$ObjectLevel,

    [switch]$ExcludeDatabaseMapping,

    [string]$ReportPath = '.\AgLoginSyncReports',

    # HTML notification settings. Email is sent only when Sync mode returns
    # one or more Copy-DbaLogin results.
    [switch]$NotifyOnSync,

    [string]$MailSqlInstance,

    [string]$DatabaseMailProfile,

    [string]$DbaEmailTo,

    [string]$DbaEmailCc
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module dbatools -ErrorAction Stop

$null = New-Item -ItemType Directory -Path $ReportPath -Force

$runId = Get-Date -Format 'yyyyMMdd_HHmmss'
$driftFile = Join-Path $ReportPath "AgLoginDrift_$runId.csv"
$syncFile  = Join-Path $ReportPath "AgLoginSync_$runId.csv"
$allSyncResults = New-Object System.Collections.Generic.List[object]

function ConvertTo-HtmlSafe {
    param([AllowNull()][object]$Value)
    if ($null -eq $Value) { return '' }
    return [System.Net.WebUtility]::HtmlEncode([string]$Value)
}

function Send-AgLoginSyncHtmlMail {
    param(
        [Parameter(Mandatory)][array]$SyncResults,
        [Parameter(Mandatory)][string]$PrimaryInstance
    )

    if (-not $NotifyOnSync) { return }

    foreach ($required in @('MailSqlInstance','DatabaseMailProfile','DbaEmailTo')) {
        $value = Get-Variable -Name $required -ValueOnly
        if ([string]::IsNullOrWhiteSpace([string]$value)) {
            throw "-NotifyOnSync requires -$required."
        }
    }

    if (-not $SyncResults -or $SyncResults.Count -eq 0) { return }

    $successCount = @($SyncResults | Where-Object { [string]$_.Status -match 'Success|Successful|Succeeded' }).Count
    $failureCount = $SyncResults.Count - $successCount

    $rows = foreach ($r in $SyncResults) {
        $status = ConvertTo-HtmlSafe $r.Status
        $notes  = ConvertTo-HtmlSafe $r.Notes

        "<tr>" +
        "<td>$(ConvertTo-HtmlSafe $r.DateTime)</td>" +
        "<td>$(ConvertTo-HtmlSafe $r.SourceServer)</td>" +
        "<td>$(ConvertTo-HtmlSafe $r.DestinationServer)</td>" +
        "<td>$(ConvertTo-HtmlSafe $r.SourceLogin)</td>" +
        "<td>$(ConvertTo-HtmlSafe $r.DestinationLogin)</td>" +
        "<td>$status</td>" +
        "<td>$notes</td>" +
        "</tr>"
    }

    $subject = "[SQL AG Login Sync] $AvailabilityGroup - $($SyncResults.Count) login action(s)"
    $body = @"
<html>
<head>
<style>
body { font-family: Segoe UI, Arial, sans-serif; font-size: 13px; color: #222; }
h2 { margin-bottom: 6px; }
.summary { border-collapse: collapse; margin: 10px 0 18px 0; }
.summary td { padding: 4px 12px 4px 0; }
table.details { border-collapse: collapse; width: 100%; }
table.details th, table.details td { border: 1px solid #cfcfcf; padding: 6px; text-align: left; vertical-align: top; }
table.details th { background: #f2f2f2; }
.small { color: #666; font-size: 12px; }
</style>
</head>
<body>
<h2>SQL Server AG Login Synchronization</h2>
<p>Login synchronization activity was detected for the Always On Availability Group.</p>

<table class="summary">
<tr><td><b>Availability Group</b></td><td>$(ConvertTo-HtmlSafe $AvailabilityGroup)</td></tr>
<tr><td><b>Current Primary</b></td><td>$(ConvertTo-HtmlSafe $PrimaryInstance)</td></tr>
<tr><td><b>Run ID</b></td><td>$(ConvertTo-HtmlSafe $runId)</td></tr>
<tr><td><b>Total Actions</b></td><td>$($SyncResults.Count)</td></tr>
<tr><td><b>Successful</b></td><td>$successCount</td></tr>
<tr><td><b>Other/Failed</b></td><td>$failureCount</td></tr>
<tr><td><b>Server</b></td><td>$(ConvertTo-HtmlSafe $env:COMPUTERNAME)</td></tr>
</table>

<table class="details">
<tr>
<th>Date/Time</th>
<th>Source</th>
<th>Destination</th>
<th>Source Login</th>
<th>Destination Login</th>
<th>Status</th>
<th>Notes</th>
</tr>
$($rows -join [Environment]::NewLine)
</table>

<p class="small">
Generated by Sync-AgLogins.ps1. Review the synchronization CSV and SQL Agent/Task Scheduler history for full execution details.
</p>
</body>
</html>
"@

    # Escape T-SQL string literals for sp_send_dbmail.
    $profileSql = $DatabaseMailProfile.Replace("'","''")
    $toSql      = $DbaEmailTo.Replace("'","''")
    $ccSql      = if ($DbaEmailCc) { $DbaEmailCc.Replace("'","''") } else { $null }
    $subjectSql = $subject.Replace("'","''")
    $bodySql    = $body.Replace("'","''")

    $ccClause = if ($ccSql) { ", @copy_recipients = N'$ccSql'" } else { "" }

    $mailQuery = @"
EXEC msdb.dbo.sp_send_dbmail
     @profile_name = N'$profileSql',
     @recipients = N'$toSql'
     $ccClause,
     @subject = N'$subjectSql',
     @body = N'$bodySql',
     @body_format = 'HTML';
"@

    $mailParams = @{
        SqlInstance = $MailSqlInstance
        Database = 'msdb'
        Query = $mailQuery
        EnableException = $true
    }
    if ($SqlCredential) { $mailParams.SqlCredential = $SqlCredential }

    Invoke-DbaQuery @mailParams | Out-Null
    Write-Host "HTML synchronization notification sent to $DbaEmailTo." -ForegroundColor Green
}

function Invoke-DbatoolsQuery {
    param(
        [Parameter(Mandatory)][string]$Instance,
        [Parameter(Mandatory)][string]$Query
    )

    $p = @{
        SqlInstance = $Instance
        Database    = 'master'
        Query       = $Query
        EnableException = $true
    }
    if ($SqlCredential) { $p.SqlCredential = $SqlCredential }

    Invoke-DbaQuery @p
}

function Get-AgTopology {
    param([string]$EntryPoint, [string]$AgName)

    $p = @{
        SqlInstance = $EntryPoint
        AvailabilityGroup = $AgName
        EnableException = $true
    }
    if ($SqlCredential) { $p.SqlCredential = $SqlCredential }

    $ag = Get-DbaAvailabilityGroup @p
    if (-not $ag) {
        throw "Availability Group '$AgName' was not found from '$EntryPoint'."
    }

    # Query DMVs because property names can vary by dbatools/SMO version.
    $q = @"
SELECT
    ag.name AS AvailabilityGroup,
    ar.replica_server_name AS ReplicaServer,
    ars.role_desc AS RoleDesc,
    ars.connected_state_desc AS ConnectedState,
    ar.availability_mode_desc AS AvailabilityMode,
    ar.failover_mode_desc AS FailoverMode
FROM sys.availability_groups ag
JOIN sys.availability_replicas ar
    ON ag.group_id = ar.group_id
LEFT JOIN sys.dm_hadr_availability_replica_states ars
    ON ar.replica_id = ars.replica_id
   AND ars.is_local = 1
WHERE ag.name = N'$($AgName.Replace("'","''"))';
"@

    # Each replica only exposes its own local role reliably, so first get replica names from SMO.
    $replicas = @($ag.AvailabilityReplicas | ForEach-Object { $_.Name })
    if (-not $replicas -or $replicas.Count -eq 0) {
        # fallback from primary metadata
        $replicas = @(
            Invoke-DbatoolsQuery -Instance $EntryPoint -Query @"
SELECT replica_server_name
FROM sys.availability_replicas ar
JOIN sys.availability_groups ag ON ag.group_id = ar.group_id
WHERE ag.name = N'$($AgName.Replace("'","''"))';
"@ | Select-Object -ExpandProperty replica_server_name
        )
    }

    $topology = foreach ($r in $replicas) {
        try {
            $local = Invoke-DbatoolsQuery -Instance $r -Query @"
SELECT TOP (1)
    @@SERVERNAME AS ReplicaServer,
    ag.name AS AvailabilityGroup,
    ars.role_desc AS RoleDesc,
    ars.connected_state_desc AS ConnectedState
FROM sys.availability_groups ag
JOIN sys.dm_hadr_availability_replica_states ars
  ON ag.group_id = ars.group_id
WHERE ag.name = N'$($AgName.Replace("'","''"))'
  AND ars.is_local = 1;
"@
            if ($local) { $local }
        }
        catch {
            [pscustomobject]@{
                ReplicaServer   = $r
                AvailabilityGroup = $AgName
                RoleDesc        = 'UNREACHABLE'
                ConnectedState  = 'UNKNOWN'
            }
        }
    }

    $primary = @($topology | Where-Object RoleDesc -eq 'PRIMARY')
    if ($primary.Count -ne 1) {
        throw "Could not identify exactly one current PRIMARY for AG '$AgName'. Found $($primary.Count)."
    }

    [pscustomobject]@{
        Primary   = $primary[0].ReplicaServer
        Replicas  = @($topology)
        Secondary = @($topology | Where-Object { $_.ReplicaServer -ne $primary[0].ReplicaServer })
    }
}

function Test-ExcludedLogin {
    param([string]$Name)

    if ($IncludeLogin -and $IncludeLogin.Count -gt 0) {
        $matched = $false
        foreach ($pattern in $IncludeLogin) {
            if ($Name -like $pattern) { $matched = $true; break }
        }
        if (-not $matched) { return $true }
    }

    foreach ($pattern in $ExcludeLogin) {
        # Allow SQL-like '%' patterns in defaults as well as PowerShell wildcards.
        $psPattern = $pattern.Replace('%','*')
        if ($Name -like $psPattern) { return $true }
    }

    return $false
}

function Get-LoginInventory {
    param([Parameter(Mandatory)][string]$Instance)

    $query = @"
SELECT
    sp.name AS LoginName,
    sp.type_desc AS LoginType,
    CONVERT(varchar(170), sp.sid, 1) AS SidHex,
    sp.is_disabled AS IsDisabled,
    sp.default_database_name AS DefaultDatabase,
    sp.default_language_name AS DefaultLanguage,
    sl.is_policy_checked AS IsPolicyChecked,
    sl.is_expiration_checked AS IsExpirationChecked,
    CASE WHEN sl.password_hash IS NULL
         THEN NULL
         ELSE CONVERT(varchar(514), sl.password_hash, 1)
    END AS PasswordHash
FROM sys.server_principals sp
LEFT JOIN sys.sql_logins sl
    ON sp.principal_id = sl.principal_id
WHERE sp.type IN ('S','U','G')
  AND sp.name NOT LIKE '##MS_%##'
ORDER BY sp.name;
"@

    foreach ($row in Invoke-DbatoolsQuery -Instance $Instance -Query $query) {
        if (-not (Test-ExcludedLogin -Name $row.LoginName)) {
            [pscustomobject]@{
                Instance            = $Instance
                LoginName           = [string]$row.LoginName
                LoginType           = [string]$row.LoginType
                SidHex              = [string]$row.SidHex
                IsDisabled          = [bool]$row.IsDisabled
                DefaultDatabase     = [string]$row.DefaultDatabase
                DefaultLanguage     = [string]$row.DefaultLanguage
                IsPolicyChecked     = $row.IsPolicyChecked
                IsExpirationChecked = $row.IsExpirationChecked
                PasswordHash        = [string]$row.PasswordHash
            }
        }
    }
}

function Compare-LoginInventory {
    param(
        [Parameter(Mandatory)][array]$Source,
        [Parameter(Mandatory)][array]$Target,
        [Parameter(Mandatory)][string]$SourceInstance,
        [Parameter(Mandatory)][string]$TargetInstance
    )

    $s = @{}
    $t = @{}
    foreach ($x in $Source) { $s[$x.LoginName] = $x }
    foreach ($x in $Target) { $t[$x.LoginName] = $x }

    $allNames = @($s.Keys + $t.Keys | Sort-Object -Unique)

    foreach ($name in $allNames) {
        $src = $s[$name]
        $dst = $t[$name]

        if (-not $src) {
            [pscustomobject]@{
                Source = $SourceInstance; Target = $TargetInstance; Login = $name
                DriftType = 'ExtraOnSecondary'; SourceValue = $null; TargetValue = 'Exists'
                Severity = 'Warning'
            }
            continue
        }

        if (-not $dst) {
            [pscustomobject]@{
                Source = $SourceInstance; Target = $TargetInstance; Login = $name
                DriftType = 'MissingOnSecondary'; SourceValue = 'Exists'; TargetValue = $null
                Severity = 'Critical'
            }
            continue
        }

        $checks = @(
            @{ Name='LoginTypeMismatch';         A=$src.LoginType;           B=$dst.LoginType;           Sev='Critical' },
            @{ Name='SidMismatch';               A=$src.SidHex;              B=$dst.SidHex;              Sev='Critical' },
            @{ Name='EnabledStatusMismatch';     A=$src.IsDisabled;          B=$dst.IsDisabled;          Sev='High' },
            @{ Name='DefaultDatabaseMismatch';   A=$src.DefaultDatabase;     B=$dst.DefaultDatabase;     Sev='Medium' },
            @{ Name='DefaultLanguageMismatch';   A=$src.DefaultLanguage;     B=$dst.DefaultLanguage;     Sev='Low' },
            @{ Name='PasswordPolicyMismatch';    A=$src.IsPolicyChecked;     B=$dst.IsPolicyChecked;     Sev='Medium' },
            @{ Name='PasswordExpiryMismatch';    A=$src.IsExpirationChecked; B=$dst.IsExpirationChecked; Sev='Medium' }
        )

        # Password hashes are meaningful only for SQL logins.
        if ($src.LoginType -eq 'SQL_LOGIN') {
            $checks += @{ Name='PasswordHashMismatch'; A=$src.PasswordHash; B=$dst.PasswordHash; Sev='Critical' }
        }

        foreach ($c in $checks) {
            if ([string]$c.A -ne [string]$c.B) {
                [pscustomobject]@{
                    Source      = $SourceInstance
                    Target      = $TargetInstance
                    Login       = $name
                    DriftType   = $c.Name
                    SourceValue = $c.A
                    TargetValue = $c.B
                    Severity    = $c.Sev
                }
            }
        }
    }
}

function Get-CurrentPrimary {
    param([string]$AnyReplica, [string]$AgName)
    (Get-AgTopology -EntryPoint $AnyReplica -AgName $AgName).Primary
}

Write-Host "Discovering AG topology..." -ForegroundColor Cyan
$topology = Get-AgTopology -EntryPoint $SqlInstance -AgName $AvailabilityGroup
$primary = $topology.Primary
$secondaries = @($topology.Secondary | Select-Object -ExpandProperty ReplicaServer)

Write-Host "AG:        $AvailabilityGroup"
Write-Host "Primary:   $primary"
Write-Host "Secondary: $($secondaries -join ', ')"

if (-not $secondaries -or $secondaries.Count -eq 0) {
    throw "No secondary replicas were discovered."
}

Write-Host "Collecting primary login inventory..." -ForegroundColor Cyan
$primaryInventory = @(Get-LoginInventory -Instance $primary)

$allDrift = New-Object System.Collections.Generic.List[object]

foreach ($secondary in $secondaries) {
    Write-Host "Auditing $secondary..." -ForegroundColor Cyan

    try {
        $secondaryInventory = @(Get-LoginInventory -Instance $secondary)
        $drift = @(Compare-LoginInventory `
            -Source $primaryInventory `
            -Target $secondaryInventory `
            -SourceInstance $primary `
            -TargetInstance $secondary)

        foreach ($d in $drift) { $allDrift.Add($d) }

        if ($Mode -eq 'Sync') {
            # Re-check role immediately before changing anything.
            $latestPrimary = Get-CurrentPrimary -AnyReplica $primary -AgName $AvailabilityGroup
            if ($latestPrimary -ne $primary) {
                throw "AG primary changed from '$primary' to '$latestPrimary'. Aborting writes to avoid syncing from the old primary."
            }

            # Sync only logins that are missing or have material drift.
            $loginsToSync = @(
                $drift |
                Where-Object {
                    $_.DriftType -in @(
                        'MissingOnSecondary',
                        'SidMismatch',
                        'LoginTypeMismatch',
                        'EnabledStatusMismatch',
                        'DefaultDatabaseMismatch',
                        'DefaultLanguageMismatch',
                        'PasswordPolicyMismatch',
                        'PasswordExpiryMismatch',
                        'PasswordHashMismatch'
                    )
                } |
                Select-Object -ExpandProperty Login -Unique
            )

            if ($loginsToSync.Count -eq 0) {
                Write-Host "No synchronizable login drift found on $secondary." -ForegroundColor Green
                continue
            }

            $copyParams = @{
                Source       = $primary
                Destination  = $secondary
                Login        = $loginsToSync
                EnableException = $true
                Confirm      = $false
            }

            if ($SqlCredential) {
                $copyParams.SourceSqlCredential = $SqlCredential
                $copyParams.DestinationSqlCredential = $SqlCredential
            }
            if ($ExcludeSystemLogins)   { $copyParams.ExcludeSystemLogins = $true }
            if ($ObjectLevel)           { $copyParams.ObjectLevel = $true }
            if ($ExcludeDatabaseMapping){ $copyParams.ExcludeDatabaseMapping = $true }
            if ($ForceExisting)         { $copyParams.Force = $true }

            if ($PSCmdlet.ShouldProcess(
                "$secondary",
                "Synchronize logins from current AG primary '$primary': $($loginsToSync -join ', ')"
            )) {
                Write-Host "Synchronizing $($loginsToSync.Count) login(s) to $secondary..." -ForegroundColor Yellow
                $result = Copy-DbaLogin @copyParams
                $selectedResult = @(
                    $result |
                    Select-Object DateTime, SourceServer, DestinationServer, SourceLogin, DestinationLogin, Status, Notes
                )

                foreach ($syncRow in $selectedResult) {
                    $allSyncResults.Add($syncRow)
                }

                $selectedResult |
                    Export-Csv -Path $syncFile -NoTypeInformation -Append
            }
        }
    }
    catch {
        $allDrift.Add([pscustomobject]@{
            Source      = $primary
            Target      = $secondary
            Login       = $null
            DriftType   = 'ReplicaAuditOrSyncFailure'
            SourceValue = $null
            TargetValue = $_.Exception.Message
            Severity    = 'Critical'
        })
        Write-Warning "Replica '$secondary' failed: $($_.Exception.Message)"
    }
}

$allDrift |
    Sort-Object Target, Login, DriftType |
    Export-Csv -Path $driftFile -NoTypeInformation

Write-Host ""
Write-Host "===== AG Login Sync Summary =====" -ForegroundColor Cyan
Write-Host "AG              : $AvailabilityGroup"
Write-Host "Source Primary  : $primary"
Write-Host "Secondary Count : $($secondaries.Count)"
Write-Host "Drift Count     : $($allDrift.Count)"
Write-Host "Mode            : $Mode"
Write-Host "Drift Report    : $driftFile"
if (Test-Path $syncFile) {
    Write-Host "Sync Report     : $syncFile"
}

if ($Mode -eq 'Sync' -and $NotifyOnSync -and $allSyncResults.Count -gt 0) {
    try {
        Send-AgLoginSyncHtmlMail -SyncResults @($allSyncResults) -PrimaryInstance $primary
    }
    catch {
        Write-Warning "Login synchronization completed, but HTML email notification failed: $($_.Exception.Message)"
    }
}

$critical = @($allDrift | Where-Object Severity -in @('Critical','High'))
if ($critical.Count -gt 0) {
    Write-Warning "$($critical.Count) Critical/High login drift item(s) detected."
    exit 2
}

Write-Host "Login readiness check completed." -ForegroundColor Green
exit 0
