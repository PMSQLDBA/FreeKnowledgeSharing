# Technical Standard Operating Procedure (SOP)

## SQL Server Always On Availability Group Login Synchronization Using dbatools

---

## 1. Document Information

| Item                   | Details                                             |
| ---------------------- | --------------------------------------------------- |
| Document               | SQL Server AG Login Synchronization SOP             |
| Technology             | Microsoft SQL Server Always On Availability Groups  |
| Automation             | PowerShell + dbatools                               |
| Script                 | `Sync-AgLogins.ps1`                                 |
| Execution Methods      | Manual / SQL Server Agent / Windows Task Scheduler  |
| Recommended Scheduler  | SQL Server Agent                                    |
| Default Execution Mode | Audit                                               |
| Production Sync Mode   | Controlled Sync                                     |
| Target Audience        | SQL Server DBAs / Database Engineering / Operations |
| Environment            | Development / Test / UAT / Production               |
| Document Status        | Technical SOP                                       |

---

# 2. Purpose

This SOP defines the standard procedure for identifying, validating, reporting, and synchronizing SQL Server logins between the **current Primary replica and multiple Secondary replicas** participating in a SQL Server Always On Availability Group.

Availability Groups synchronize user databases, but server-level objects such as SQL Server logins are not automatically synchronized by the AG database synchronization mechanism.

This can result in authentication or authorization failures after an AG failover.

Example:

```text
Before Failover

Application
     |
     v
SQLNODE01 - PRIMARY
     |
     +---- Login: APP_Login
     |
     +---- AG Database


After Failover

Application
     |
     v
SQLNODE02 - NEW PRIMARY
     |
     +---- APP_Login missing / wrong SID
     |
     X
Authentication or database access failure
```

The purpose of this solution is to ensure required logins remain consistent across all designated AG replicas and that login readiness can be validated before a failover.

---

# 3. Scope

This SOP covers:

* AG Primary replica discovery
* Secondary replica discovery
* Multiple Secondary replicas
* SQL Login inventory
* Windows Login inventory
* Login existence comparison
* Login SID comparison
* SQL Login password hash comparison
* Enabled/disabled state comparison
* Default database comparison
* Default language comparison
* Password policy comparison
* Password expiration comparison
* Login drift reporting
* Controlled login synchronization
* Include/exclude filtering
* Dry-run testing
* Failover protection
* SQL Server Agent scheduling
* Windows Task Scheduler scheduling
* Execution logging
* Failure handling
* Production rollout
* Operational validation

This SOP does not recommend blindly synchronizing every server principal.

Replica-specific accounts, DBA accounts, break-glass accounts, service accounts, and other intentionally different security principals must be handled according to the organization's security policy.

---

# 4. Technical Architecture

The synchronization model is:

```text
                         SQL Server AG
                              |
                 +------------+------------+
                 |            |            |
                 v            v            v
             SQLNODE01    SQLNODE02    SQLNODE03
              PRIMARY     SECONDARY    SECONDARY
                 |
                 |
          Source of Truth
                 |
                 +----------+
                 |          |
                 v          v
             Compare     Compare
                 |          |
                 v          v
             SQLNODE02   SQLNODE03
                 |          |
                 +-----+----+
                       |
                       v
                Drift Detection
                       |
              +--------+--------+
              |                 |
            Audit              Sync
              |                 |
              v                 v
         CSV Report      Copy-DbaLogin
```

The **current AG Primary** is treated as the operational source of truth for login synchronization.

The script dynamically discovers the current Primary rather than assuming that a particular server is always Primary.

---

# 5. Script

Production script:

```text
Sync-AgLogins.ps1
```

Recommended location:

```text
C:\DBA\Scripts\Sync-AgLogins.ps1
```

Recommended report location:

```text
C:\DBA\Logs\AGLoginSync\
```

Recommended directory structure:

```text
C:\DBA
|
+-- Scripts
|     |
|     +-- Sync-AgLogins.ps1
|
+-- Logs
      |
      +-- AGLoginSync
```

---

# 6. dbatools Components

The solution primarily uses the following dbatools commands:

| Command                    | Purpose                            |
| -------------------------- | ---------------------------------- |
| `Get-DbaAvailabilityGroup` | Discover AG configuration          |
| `Invoke-DbaQuery`          | Query SQL Server metadata and DMVs |
| `Copy-DbaLogin`            | Copy/synchronize logins            |
| `Test-DbaConnection`       | Validate SQL Server connectivity   |

The script also queries SQL Server catalog views and AG DMVs to determine replica roles and login properties.

---

# 7. Prerequisites

Before deployment, confirm all prerequisites.

## 7.1 PowerShell

Supported environment:

```text
Windows PowerShell 5.1+
```

or:

```text
PowerShell 7+
```

Verify:

```powershell
$PSVersionTable
```

---

## 7.2 Install dbatools

Run PowerShell with appropriate administrative rights:

```powershell
Install-Module dbatools -Scope AllUsers
```

Verify installation:

```powershell
Get-Module dbatools -ListAvailable
```

Verify required commands:

```powershell
Get-Command Get-DbaAvailabilityGroup
Get-Command Invoke-DbaQuery
Get-Command Copy-DbaLogin
Get-Command Test-DbaConnection
```

All commands must resolve successfully before proceeding.

---

# 8. Service Account Requirements

A dedicated automation account is recommended.

Example:

```text
DOMAIN\DBA_Automation
```

or for SQL Server Agent:

```text
DOMAIN\SQLAgentSvc
```

The account must have access to:

```text
SQLNODE01
SQLNODE02
SQLNODE03
...
```

It must also have access to the script and report directories.

---

# 9. Windows Folder Permissions

Grant the execution account:

### Script directory

```text
C:\DBA\Scripts
```

Required:

```text
Read
Read & Execute
```

### Log directory

```text
C:\DBA\Logs\AGLoginSync
```

Required:

```text
Read
Write
Modify
```

The account should not require unnecessary Full Control over the entire server.

---

# 10. SQL Server Permissions

Permissions depend on the execution mode.

## 10.1 Audit Mode

The account requires sufficient permissions to:

* Query AG metadata
* Query server principals
* View login properties
* View replica state

Typical permissions may include appropriate server metadata visibility and:

```text
VIEW SERVER STATE
VIEW ANY DEFINITION
```

The exact minimum permissions should be validated against the organization's SQL Server version and security standards.

---

## 10.2 Sync Mode

Sync mode requires substantially higher permissions because the process can:

* Create logins
* Modify logins
* Transfer SID information
* Transfer SQL Login password hashes
* Apply login properties
* Potentially synchronize permissions/roles

A controlled DBA automation account with the required administrative rights on all participating replicas is required.

Where `sysadmin` is used for operational simplicity, it must be approved according to the organization's privileged-access policy.

---

# 11. Initial Connectivity Validation

Log on using the same account that will execute the scheduled process.

Test each replica.

```powershell
Test-DbaConnection -SqlInstance SQLNODE01
Test-DbaConnection -SqlInstance SQLNODE02
Test-DbaConnection -SqlInstance SQLNODE03
```

All required replicas should report successful connectivity.

A failed connection must be investigated before enabling synchronization.

---

# 12. Validate AG Discovery

Run:

```powershell
Get-DbaAvailabilityGroup `
    -SqlInstance SQLNODE01 `
    -AvailabilityGroup AG_PROD
```

Expected topology:

```text
AG_PROD

SQLNODE01    PRIMARY
SQLNODE02    SECONDARY
SQLNODE03    SECONDARY
```

The server supplied to `-SqlInstance` is an entry point.

The synchronization script determines the actual current Primary dynamically.

---

# 13. Operating Modes

The script supports two primary operating modes.

| Mode  | Purpose                                      | Changes SQL Server? |
| ----- | -------------------------------------------- | ------------------: |
| Audit | Discover and report differences              |                  No |
| Sync  | Discover and remediate supported differences |                 Yes |

The default is:

```text
Audit
```

This is intentional for operational safety.

---

# 14. Phase 1 – Run Audit Mode

Always run Audit mode before enabling synchronization.

Example:

```powershell
C:\DBA\Scripts\Sync-AgLogins.ps1 `
    -SqlInstance SQLNODE01 `
    -AvailabilityGroup AG_PROD `
    -Mode Audit `
    -ReportPath C:\DBA\Logs\AGLoginSync
```

The execution flow is:

```text
Start
  |
  v
Connect to AG
  |
  v
Discover replicas
  |
  v
Identify current Primary
  |
  v
Inventory Primary logins
  |
  +-----------------------+
  |                       |
  v                       v
Inventory Secondary 1   Inventory Secondary 2
  |                       |
  v                       v
Compare                  Compare
  |                       |
  +-----------+-----------+
              |
              v
         Drift Report
              |
              v
             End
```

No login changes are performed in Audit mode.

---

# 15. Login Properties Validated

The script compares important login properties including:

| Property            | Example Drift                             |
| ------------------- | ----------------------------------------- |
| Login existence     | Login missing                             |
| Login type          | SQL vs Windows mismatch                   |
| SID                 | SID mismatch                              |
| Password hash       | SQL Login password mismatch               |
| Enabled state       | Enabled on Primary, disabled on Secondary |
| Default database    | Different database                        |
| Default language    | Different language                        |
| Password policy     | Policy setting mismatch                   |
| Password expiration | Expiration setting mismatch               |

---

# 16. Drift Classification

Typical drift results include:

```text
MissingOnSecondary
ExtraOnSecondary
SidMismatch
LoginTypeMismatch
PasswordHashMismatch
EnabledStatusMismatch
DefaultDatabaseMismatch
DefaultLanguageMismatch
PasswordPolicyMismatch
PasswordExpiryMismatch
ReplicaAuditOrSyncFailure
```

Example:

```text
Primary: SQLNODE01
Secondary: SQLNODE02

APP_Login
    |
    +-- Exists on Primary
    |
    +-- Missing on Secondary
            |
            v
     MissingOnSecondary
```

---

# 17. Review Audit Report

The script generates a CSV report.

Example:

```text
C:\DBA\Logs\AGLoginSync\
AgLoginDrift_20260821_220000.csv
```

Example report:

| Source    | Target    | Login        | DriftType               | Severity |
| --------- | --------- | ------------ | ----------------------- | -------- |
| SQLNODE01 | SQLNODE02 | APP_Login    | MissingOnSecondary      | Critical |
| SQLNODE01 | SQLNODE03 | ETL_Login    | SidMismatch             | Critical |
| SQLNODE01 | SQLNODE02 | Report_Login | PasswordHashMismatch    | Critical |
| SQLNODE01 | SQLNODE03 | Batch_Login  | DefaultDatabaseMismatch | Medium   |

The DBA must review unexpected differences before enabling automatic remediation.

---

# 18. Login Inclusion and Exclusion

Not every login should necessarily be synchronized.

The preferred production approach is to explicitly identify the login population that should participate.

Example:

```powershell
-IncludeLogin "APP_*","ETL_*","DOMAIN\AppSvc*"
```

Full example:

```powershell
C:\DBA\Scripts\Sync-AgLogins.ps1 `
    -SqlInstance SQLNODE01 `
    -AvailabilityGroup AG_PROD `
    -Mode Audit `
    -IncludeLogin "APP_*","ETL_*","DOMAIN\AppSvc*" `
    -ReportPath C:\DBA\Logs\AGLoginSync
```

---

# 19. Excluded Logins

Examples of accounts that may require exclusion:

```text
sa
DBA administrative accounts
Break-glass accounts
Local server accounts
Replica-specific service accounts
Monitoring accounts intentionally configured differently
```

Example:

```powershell
-ExcludeLogin "sa","DOMAIN\DBA_Admin","LocalReplicaLogin"
```

The script already has default exclusions for principals such as:

```text
##MS_*
NT AUTHORITY\*
NT SERVICE\*
```

Exceptions must be documented.

---

# 20. Single-Login Testing

Before broad synchronization, select a non-critical test login.

Example:

```text
Test_App_Login
```

Run Audit:

```powershell
C:\DBA\Scripts\Sync-AgLogins.ps1 `
    -SqlInstance SQLNODE01 `
    -AvailabilityGroup AG_PROD `
    -Mode Audit `
    -IncludeLogin "Test_App_Login" `
    -ReportPath C:\DBA\Logs\AGLoginSync
```

Review the generated drift report.

---

# 21. Dry-Run / WhatIf Validation

Before actual synchronization:

```powershell
C:\DBA\Scripts\Sync-AgLogins.ps1 `
    -SqlInstance SQLNODE01 `
    -AvailabilityGroup AG_PROD `
    -Mode Sync `
    -IncludeLogin "Test_App_Login" `
    -ReportPath C:\DBA\Logs\AGLoginSync `
    -WhatIf
```

This validates the intended synchronization path without performing the actual login copy operation.

The expected progression is:

```text
AUDIT
  |
  v
WHATIF
  |
  v
ONE LOGIN
  |
  v
CONTROLLED SYNC
  |
  v
VALIDATE
  |
  v
EXPAND SCOPE
```

---

# 22. Controlled Synchronization

After Audit and WhatIf validation:

```powershell
C:\DBA\Scripts\Sync-AgLogins.ps1 `
    -SqlInstance SQLNODE01 `
    -AvailabilityGroup AG_PROD `
    -Mode Sync `
    -IncludeLogin "Test_App_Login" `
    -ReportPath C:\DBA\Logs\AGLoginSync
```

The current Primary becomes the source.

Example:

```text
             SQLNODE01
              PRIMARY
                 |
          Test_App_Login
                 |
        +--------+--------+
        |                 |
        v                 v
    SQLNODE02         SQLNODE03
    SECONDARY         SECONDARY
```

---

# 23. Multi-Secondary Handling

Each Secondary is handled independently.

Example:

```text
Primary
SQLNODE01
   |
   +---- SQLNODE02 ---> Success
   |
   +---- SQLNODE03 ---> Failed
   |
   +---- SQLNODE04 ---> Success
```

A failure against one replica should be clearly reported rather than hiding the overall partial failure.

This is important because:

```text
2 successful replicas + 1 failed replica
```

does **not** mean the AG is fully login-ready.

---

# 24. Failover Protection

Before performing a write, the script checks the current AG Primary again.

Example:

```text
Initial discovery

SQLNODE01 = PRIMARY

        |
        | Failover occurs
        v

SQLNODE02 = PRIMARY
SQLNODE01 = SECONDARY
```

If the source changed, the script detects:

```text
Expected Primary: SQLNODE01
Current Primary:  SQLNODE02
```

The write is stopped.

This protects against copying login information from an old Primary after an AG role transition.

The next scheduled execution can rediscover the topology and use the new Primary.

---

# 25. ForceExisting Option

The following option requires special care:

```powershell
-ForceExisting
```

It is intended for cases where an existing destination login must be brought back in line with the Primary.

Example:

```powershell
C:\DBA\Scripts\Sync-AgLogins.ps1 `
    -SqlInstance SQLNODE01 `
    -AvailabilityGroup AG_PROD `
    -Mode Sync `
    -IncludeLogin "APP_Login01" `
    -ForceExisting `
    -ReportPath C:\DBA\Logs\AGLoginSync
```

### Production Control

`-ForceExisting` must **not** initially be enabled for all logins.

Existing-login replacement can affect:

* Login SID
* Ownership
* Database mappings
* Job ownership
* Security dependencies

Use it only after impact validation and change approval.

---

# 26. Recommended Production Scheduling Architecture

The preferred design is to separate detection from remediation.

```text
             +----------------------+
             | AG LOGIN AUDIT JOB   |
             | Every 15-30 minutes  |
             +----------+-----------+
                        |
                        v
                  Detect Drift
                        |
                        v
                    Report
                        |
              Critical Drift?
                 /            \
               No              Yes
               |                |
               v                v
             Healthy        Alert DBA
                                |
                                v
                      Controlled Remediation
```

A separate synchronization process can then remediate approved login populations.

---

# 27. SQL Server Agent Implementation

SQL Server Agent is the recommended scheduling mechanism where available.

Recommended job:

```text
DBA - AG Login Synchronization
```

Recommended implementation:

```text
SQL Server Agent
       |
       v
CmdExec Job Step
       |
       v
PowerShell / pwsh
       |
       v
Sync-AgLogins.ps1
       |
       v
SQL AG Replicas
```

---

# 28. Create SQL Server Agent Job

In SQL Server Management Studio:

```text
SQL Server Agent
   |
   +-- Jobs
         |
         +-- New Job
```

Job Name:

```text
DBA - AG Login Synchronization
```

Use an approved job owner according to DBA security standards.

---

# 29. SQL Agent Audit Step

Create:

```text
Step Name:
01 - Audit AG Login Drift

Type:
Operating system (CmdExec)
```

Command:

```cmd
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\DBA\Scripts\Sync-AgLogins.ps1" -SqlInstance "SQLNODE01" -AvailabilityGroup "AG_PROD" -Mode "Audit" -ReportPath "C:\DBA\Logs\AGLoginSync"
```

For PowerShell 7:

```cmd
"C:\Program Files\PowerShell\7\pwsh.exe" -NoProfile -File "C:\DBA\Scripts\Sync-AgLogins.ps1" -SqlInstance "SQLNODE01" -AvailabilityGroup "AG_PROD" -Mode "Audit" -ReportPath "C:\DBA\Logs\AGLoginSync"
```

---

# 30. Why CmdExec Is Recommended

CmdExec provides explicit control over:

```text
PowerShell executable
PowerShell version
Script location
Command-line parameters
Service account context
Execution behavior
Output handling
```

It also prevents dependency on an interactive DBA PowerShell profile when `-NoProfile` is used.

---

# 31. SQL Agent Execution Account

If no Proxy is configured, the operating-system job step normally executes under the SQL Server Agent service security context.

Example:

```text
DOMAIN\SQLAgentSvc
```

That account must have:

```text
SQLNODE01 access
SQLNODE02 access
SQLNODE03 access

C:\DBA\Scripts - Read/Execute

C:\DBA\Logs\AGLoginSync - Modify
```

It must also have the required SQL permissions.

---

# 32. Recommended SQL Agent Proxy Design

For better security isolation:

```text
DOMAIN\DBA_Automation
          |
          v
   SQL Credential
          |
          v
   SQL Agent Proxy
          |
          v
    CmdExec Step
          |
          v
 Sync-AgLogins.ps1
```

Example Proxy name:

```text
DBA_AG_LoginSync_Proxy
```

Configure the job step:

```text
Run As:
DBA_AG_LoginSync_Proxy
```

This prevents the login synchronization process from unnecessarily depending on the general SQL Agent service account.

---

# 33. SQL Agent Schedule

Example Audit schedule:

```text
Frequency: Recurring
Interval: Every 15 or 30 minutes
```

Example Sync schedule:

```text
Frequency: Recurring
Interval: Every 30 minutes
```

A reasonable starting configuration is:

| Job                   | Schedule         |
| --------------------- | ---------------- |
| AG Login Audit        | Every 15 minutes |
| Controlled Login Sync | Every 30 minutes |

Adjust according to the organization's failover readiness requirements.

---

# 34. Retry Configuration

Under:

```text
Job Step
→ Advanced
```

Example:

```text
Retry Attempts: 3
Retry Interval: 5 minutes
```

Retries help with temporary conditions such as:

```text
Network interruption
Replica restart
SQL Server restart
AG role transition
Temporary Secondary outage
Transient authentication issue
```

Permanent security/configuration errors should still be investigated rather than endlessly retried.

---

# 35. Job Output

Configure an output file such as:

```text
C:\DBA\Logs\AGLoginSync\SQLAgent_AgLoginSync.log
```

The SQL Agent execution account must have write permission.

The CSV files generated by the script remain the detailed drift/synchronization reports.

---

# 36. Exit Codes

The script currently uses:

```text
Exit 0
    =
No Critical/High login drift

Exit 2
    =
Critical/High login drift detected
```

This can be used operationally:

```text
Audit
  |
  +---- Exit 0 ----> Healthy
  |
  +---- Exit 2 ----> Job Failure
                         |
                         v
                     DBA Alert
```

This behavior should be considered when configuring SQL Agent notifications.

---

# 37. SQL Agent Notifications

Configure a DBA Operator.

Example:

```text
DBA Operations
```

Then configure:

```text
Job Properties
→ Notifications
→ Email
→ When the job fails
```

Critical login drift can therefore become an operational alert.

---

# 38. Windows Task Scheduler Alternative

If SQL Server Agent is not appropriate, Windows Task Scheduler can execute the same script.

Architecture:

```text
Windows Task Scheduler
          |
          v
DOMAIN\DBA_Automation
          |
          v
    powershell.exe
          |
          v
 Sync-AgLogins.ps1
          |
          v
     SQL AG Replicas
```

---

# 39. Create Scheduled Task

Open:

```text
Task Scheduler
→ Task Scheduler Library
→ Create Task
```

Name:

```text
DBA - SQL AG Login Synchronization
```

Select:

```text
Run whether user is logged on or not
```

Use:

```text
DOMAIN\DBA_Automation
```

Enable:

```text
Run with highest privileges
```

where required by the approved implementation.

---

# 40. Task Scheduler Trigger

Example:

```text
Daily

Repeat task every:
30 minutes

Duration:
Indefinitely
```

Select a schedule appropriate to the operational requirement.

---

# 41. Task Scheduler Action

Action:

```text
Start a program
```

Program:

```text
powershell.exe
```

Arguments:

```text
-NoProfile -ExecutionPolicy Bypass -File "C:\DBA\Scripts\Sync-AgLogins.ps1" -SqlInstance "SQLNODE01" -AvailabilityGroup "AG_PROD" -Mode "Audit" -ReportPath "C:\DBA\Logs\AGLoginSync"
```

Start In:

```text
C:\DBA\Scripts
```

---

# 42. PowerShell 7 Task Scheduler Configuration

Program:

```text
C:\Program Files\PowerShell\7\pwsh.exe
```

Arguments:

```text
-NoProfile -File "C:\DBA\Scripts\Sync-AgLogins.ps1" -SqlInstance "SQLNODE01" -AvailabilityGroup "AG_PROD" -Mode "Audit" -ReportPath "C:\DBA\Logs\AGLoginSync"
```

---

# 43. Prevent Concurrent Executions

Under Task Scheduler settings:

```text
If the task is already running:
Do not start a new instance
```

This is strongly recommended.

Avoid:

```text
Run 1 -------- still executing
          \
Run 2 -----+---- executing
             \
Run 3 --------+--- executing
```

Instead:

```text
Run 1
  |
  | still executing
  |
Run 2 skipped
```

Login synchronization should have a single controlled execution path.

---

# 44. Missed Schedule Handling

Recommended:

```text
Allow task to be run on demand
```

and:

```text
Run task as soon as possible
after a scheduled start is missed
```

This helps after server maintenance or restart.

---

# 45. Task Scheduler Validation

Manually run the task:

```text
Task Scheduler
→ Task
→ Run
```

or:

```cmd
schtasks /run /tn "DBA - SQL AG Login Synchronization"
```

Verify:

```text
Last Run Result = 0x0
```

for a healthy execution.

Also verify that new files appear under:

```text
C:\DBA\Logs\AGLoginSync
```

---

# 46. Post-Synchronization Validation

After a synchronization execution, run Audit again.

```powershell
C:\DBA\Scripts\Sync-AgLogins.ps1 `
    -SqlInstance SQLNODE01 `
    -AvailabilityGroup AG_PROD `
    -Mode Audit `
    -ReportPath C:\DBA\Logs\AGLoginSync
```

Expected:

```text
Before Sync

APP_Login
SQLNODE01 = Correct
SQLNODE02 = Missing
SQLNODE03 = SID mismatch


After Sync

APP_Login
SQLNODE01 = Correct
SQLNODE02 = Correct
SQLNODE03 = Correct
```

Do not rely only on a successful PowerShell exit.

Validate the actual resulting SQL configuration.

---

# 47. Application Validation

For critical application logins, verify:

```text
Authentication
       |
       v
AG Listener
       |
       v
Current Primary
       |
       v
AG Database
       |
       v
Application Query
```

For read-only workloads also validate:

```text
Application
    |
ApplicationIntent=ReadOnly
    |
    v
AG Listener
    |
    v
Readable Secondary
    |
    v
Login succeeds
```

Login synchronization is successful only when the required application access works on the intended replica.

---

# 48. Failover Validation

Before enabling full production automation, conduct a controlled AG failover test.

### Before failover

Run:

```text
AG Login Audit
```

Confirm required logins are synchronized.

### Perform controlled failover

Example:

```text
SQLNODE01 PRIMARY
       |
       | Failover
       v
SQLNODE02 PRIMARY
```

### After failover

Run Audit again.

Validate:

* Login authentication
* Database-user mapping
* Application connectivity
* Listener connectivity
* Read-only routing where applicable
* SQL Agent dependencies
* Required server permissions

---

# 49. Failure Handling

Possible failures include:

| Failure                          | Required Action                                      |
| -------------------------------- | ---------------------------------------------------- |
| Replica unreachable              | Verify network/SQL service                           |
| Authentication failure           | Verify execution account                             |
| AG not found                     | Verify AG name and instance                          |
| Primary not identified           | Validate AG health                                   |
| dbatools unavailable             | Validate module installation                         |
| Login copy failure               | Review login/security dependencies                   |
| SID mismatch                     | Review before forced remediation                     |
| Password mismatch                | Validate SQL Login synchronization                   |
| Report write failure             | Check directory permissions                          |
| Primary changed during execution | Allow script to stop; rerun against current topology |

---

# 50. Primary Change During Execution

If the script reports that the Primary changed:

```text
AG primary changed from SQLNODE01 to SQLNODE02.
Aborting writes.
```

Do not force the old execution to continue.

Allow the execution to terminate.

The next run should rediscover:

```text
SQLNODE02 = PRIMARY
```

and use it as the source.

---

# 51. Rollback Strategy

Because login synchronization affects server-level security, rollback must be planned.

Before broad remediation:

1. Maintain the Audit report.
2. Maintain the approved login baseline.
3. Record the Primary configuration.
4. Test one login first.
5. Avoid broad `-ForceExisting`.
6. Maintain change records.
7. Validate database-user SID mappings.
8. Validate dependent jobs/owners.
9. Re-run Audit after remediation.

For critical privileged accounts, remediation should be handled through an approved DBA change rather than unrestricted automatic replacement.

---

# 52. Security Controls

The implementation must follow these controls:

* Use a dedicated automation identity.
* Apply least privilege where practical.
* Restrict access to the script directory.
* Restrict modification rights to the script.
* Protect report files containing security metadata.
* Do not write plaintext passwords into scripts.
* Do not store SQL credentials directly in `.ps1` files.
* Restrict `-ForceExisting`.
* Maintain login exclusions.
* Audit privileged-login changes.
* Monitor automation failures.
* Review synchronization scope periodically.

---

# 53. Credentials

Preferred authentication:

```text
Windows Integrated Authentication
```

Example:

```text
DOMAIN\DBA_Automation
        |
        +---- SQLNODE01
        +---- SQLNODE02
        +---- SQLNODE03
```

Avoid hard-coded credentials such as:

```powershell
$password = "MyPassword123"
```

inside production scripts.

---

# 54. Monitoring Requirements

At minimum monitor:

```text
Last execution
Last successful execution
Current Primary
Replica connectivity
Drift count
Critical drift count
Synchronization failures
Pending remediation
Repeated failures
```

A healthy process should answer:

```text
Which server is Primary?

Which replicas were checked?

Which logins differ?

Which logins were changed?

Which replicas failed?

When was the last successful run?

Are we ready for failover?
```

---

# 55. Recommended Operational Model

Use three logical stages.

```text
+------------------+
| 1. DETECT        |
| Audit Only       |
+--------+---------+
         |
         v
+------------------+
| 2. REMEDIATE     |
| Controlled Sync  |
+--------+---------+
         |
         v
+------------------+
| 3. VALIDATE      |
| Audit Again      |
+--------+---------+
         |
         v
+------------------+
| FAILOVER READY   |
+------------------+
```

This is safer than treating synchronization as a simple copy job.

---

# 56. Production Rollout Plan

## Phase 1 – Discovery

Deploy:

```text
Sync-AgLogins.ps1
```

Validate:

```text
dbatools
Connectivity
AG discovery
Permissions
Report directory
```

No synchronization.

---

## Phase 2 – Audit Only

Run:

```text
Mode = Audit
```

for several execution cycles.

Identify:

```text
Expected differences
Unexpected differences
Replica-specific accounts
Application accounts
DBA accounts
Service accounts
False positives
```

Create the approved exclusion/inclusion policy.

---

## Phase 3 – Single Login Test

Select:

```text
Non-critical test login
```

Execute:

```text
Audit
   ↓
WhatIf
   ↓
Sync
   ↓
Audit
```

Confirm correct results.

---

## Phase 4 – Application Login Group

Expand to:

```text
APP_*
ETL_*
DOMAIN\AppSvc*
```

Continue monitoring.

---

## Phase 5 – Failover Test

Perform controlled failover.

Validate:

```text
Login
SID
Authentication
Database access
Listener
Application
Read-only routing
```

---

## Phase 6 – Production Automation

Enable:

```text
Scheduled Audit
```

followed by:

```text
Controlled Scheduled Sync
```

for the approved login population.

---

# 57. Recommended Production Configuration

A good starting architecture is:

```text
                   AG_PROD
                      |
          +-----------+-----------+
          |           |           |
      SQLNODE01   SQLNODE02   SQLNODE03
          |
          v
  Current Primary Discovery
          |
          v
   Login Inventory
          |
          v
      Comparison
          |
     +----+----+
     |         |
     v         v
   Clean      Drift
     |         |
     |         v
     |      Report
     |         |
     |     Approved?
     |       /    \
     |     No      Yes
     |     |        |
     |   Alert      v
     |          Remediate
     |              |
     +------+-------+
            |
            v
        Re-Audit
            |
            v
     Failover Ready
```

---

# 58. Recommended Scheduling

Initial production configuration:

| Process             |                  Frequency | Action                 |
| ------------------- | -------------------------: | ---------------------- |
| Login Audit         |        Every 15–30 minutes | Detect drift           |
| Login Sync          |           Every 30 minutes | Correct approved drift |
| Post-Sync Audit     |      After synchronization | Verify result          |
| Pre-Failover Check  |                  On demand | Validate readiness     |
| Post-Failover Check | Immediately after failover | Validate new Primary   |

Frequency should ultimately be based on the organization's RTO/RPO and security requirements.

---

# 59. SQL Server Agent vs Task Scheduler

| Capability                | SQL Server Agent | Task Scheduler   |
| ------------------------- | ---------------- | ---------------- |
| SQL DBA visibility        | Excellent        | Moderate         |
| Scheduling                | Excellent        | Excellent        |
| Job history               | Built in         | Available        |
| Retry support             | Built in         | Available        |
| SQL notifications         | Strong           | Additional setup |
| Proxy execution           | Supported        | Windows account  |
| Independent of SQL Agent  | No               | Yes              |
| PowerShell control        | Good             | Excellent        |
| DBA operational ownership | Excellent        | Good             |

### Recommended

For a normal enterprise SQL Server environment:

```text
SQL Server Agent
       +
CmdExec
       +
Dedicated Proxy Account
       +
PowerShell/dbatools
```

is the preferred implementation.

Use Windows Task Scheduler when SQL Server Agent is unavailable or when centralized Windows automation is the organization's standard.

---

# 60. Production Acceptance Criteria

The solution should not be considered production-ready until all of the following are validated:

* [ ] dbatools installed and tested
* [ ] Script deployed to controlled directory
* [ ] Service account configured
* [ ] Folder permissions configured
* [ ] SQL permissions approved
* [ ] All AG replicas reachable
* [ ] Current Primary correctly discovered
* [ ] Multiple Secondaries correctly discovered
* [ ] Audit completes successfully
* [ ] Login drift report reviewed
* [ ] Include/exclude policy defined
* [ ] Single-login synchronization tested
* [ ] `WhatIf` tested
* [ ] Password/SID preservation validated
* [ ] Existing-login remediation tested separately
* [ ] SQL Agent/Task Scheduler account tested
* [ ] Retry behavior tested
* [ ] Failure alerting tested
* [ ] Concurrent execution prevented
* [ ] Planned failover tested
* [ ] New Primary authentication validated
* [ ] Application connectivity validated
* [ ] Read-only routing validated where applicable
* [ ] Rollback procedure documented
* [ ] Security approval completed
* [ ] Production change approval completed

---

# 61. Operational Runbook Summary

For normal DBA operations:

```text
1. Job Starts
      |
2. Discover Current Primary
      |
3. Discover Secondary Replicas
      |
4. Inventory Logins
      |
5. Compare Primary vs Secondaries
      |
6. Apply Include/Exclude Policy
      |
7. Record Drift
      |
8. If Audit Mode
      |
      +----> Report Only
      |
9. If Sync Mode
      |
10. Revalidate Current Primary
      |
11. Synchronize Approved Logins
      |
12. Record Results
      |
13. Re-Audit
      |
14. Alert on Remaining Critical Drift
      |
15. Complete
```

---

# 62. Final Technical Recommendation

Treat AG login synchronization as a **security reconciliation process**, not simply as a login-copy script.

The production implementation should follow:

```text
DISCOVER
   ↓
INVENTORY
   ↓
COMPARE
   ↓
CLASSIFY
   ↓
REPORT
   ↓
APPROVE / POLICY
   ↓
REMEDIATE
   ↓
VALIDATE
   ↓
AUDIT
```

The most important design principle is:

> **AG database synchronization does not guarantee server-level login readiness. A Secondary should be considered failover-ready only after required login identity, authentication, permissions, mappings, and application access have been validated.**

For the initial production release, keep **Audit as the default**, use an explicit login scope, avoid unrestricted `-ForceExisting`, and enable automatic remediation only after the expected replica differences and security exceptions have been baselined.

=============================================================================================================

Script that sends DBA team an **HTML email whenever login synchronization actually occurs** between the AG Primary and one or more Secondary replicas.

[Download the updated script with HTML notification](sandbox:/mnt/data/Sync-AgLogins-WithHtmlNotification.ps1)

The notification flow is:

```text
AG Login Sync Job
      |
      v
Discover Current Primary
      |
      v
Compare Primary vs Secondaries
      |
      v
Any Login Requires Sync?
     / \
   No   Yes
   |     |
   |     v
   |  Copy-DbaLogin
   |     |
   |     v
   |  Capture Results
   |     |
   |     v
   |  Generate HTML Table
   |     |
   |     v
   |  SQL Database Mail
   |     |
   |     v
   |  DBA Team Email
   |
   v
No Sync Email
```

The script sends **one consolidated HTML email per execution**, rather than one email for every individual login. That avoids flooding the DBA mailbox when several logins are synchronized together.

### New parameters

```powershell
-NotifyOnSync
-MailSqlInstance
-DatabaseMailProfile
-DbaEmailTo
-DbaEmailCc
```

For example:

```powershell
C:\DBA\Scripts\Sync-AgLogins-WithHtmlNotification.ps1 `
    -SqlInstance "SQLNODE01" `
    -AvailabilityGroup "AG_PROD" `
    -Mode Sync `
    -IncludeLogin "APP_*","ETL_*","DOMAIN\AppSvc*" `
    -ReportPath "C:\DBA\Logs\AGLoginSync" `
    -NotifyOnSync `
    -MailSqlInstance "SQLDBAUTILITY01" `
    -DatabaseMailProfile "DBA_Mail_Profile" `
    -DbaEmailTo "DBATeam@company.com" `
    -DbaEmailCc "SQLSupport@company.com"
```

### What the DBA email contains

The subject will look like:

```text
[SQL AG Login Sync] AG_PROD - 3 login action(s)
```

The HTML body contains a summary such as:

| Item               | Value           |
| ------------------ | --------------- |
| Availability Group | AG_PROD         |
| Current Primary    | SQLNODE01       |
| Run ID             | 20260821_221500 |
| Total Actions      | 3               |
| Successful         | 3               |
| Other/Failed       | 0               |
| Execution Server   | DBAAUTOMATION01 |

Then it includes detailed synchronization information:

| Date/Time          | Source    | Destination | Source Login | Destination Login | Status     | Notes        |
| ------------------ | --------- | ----------- | ------------ | ----------------- | ---------- | ------------ |
| 8/21/2026 10:15 PM | SQLNODE01 | SQLNODE02   | APP_Login    | APP_Login         | Successful | Login copied |
| 8/21/2026 10:15 PM | SQLNODE01 | SQLNODE03   | APP_Login    | APP_Login         | Successful | Login copied |
| 8/21/2026 10:15 PM | SQLNODE01 | SQLNODE02   | ETL_Login    | ETL_Login         | Successful | Login copied |

### Database Mail prerequisite

I recommend using **SQL Server Database Mail** instead of putting SMTP credentials inside PowerShell.

On the SQL instance identified by:

```powershell
-MailSqlInstance "SQLDBAUTILITY01"
```

Database Mail must already be configured.

For example, verify profiles:

```sql
SELECT
    profile_id,
    name,
    description
FROM msdb.dbo.sysmail_profile;
```

Confirm your profile exists:

```text
DBA_Mail_Profile
```

Test it manually:

```sql
EXEC msdb.dbo.sp_send_dbmail
     @profile_name = 'DBA_Mail_Profile',
     @recipients = 'DBATeam@company.com',
     @subject = 'SQL Database Mail Test',
     @body = '<h3>Database Mail Test Successful</h3>
              <p>This is a test from SQL Server.</p>',
     @body_format = 'HTML';
```

Then verify Database Mail history:

```sql
SELECT TOP 20
       sent_status,
       send_request_date,
       sent_date,
       recipients,
       subject
FROM msdb.dbo.sysmail_allitems
ORDER BY send_request_date DESC;
```

For errors:

```sql
SELECT TOP 50
       log_date,
       event_type,
       description
FROM msdb.dbo.sysmail_event_log
ORDER BY log_date DESC;
```

### SQL Agent command

For your SQL Agent `CmdExec` step, use:

```cmd
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\DBA\Scripts\Sync-AgLogins-WithHtmlNotification.ps1" -SqlInstance "SQLNODE01" -AvailabilityGroup "AG_PROD" -Mode "Sync" -ReportPath "C:\DBA\Logs\AGLoginSync" -NotifyOnSync -MailSqlInstance "SQLDBAUTILITY01" -DatabaseMailProfile "DBA_Mail_Profile" -DbaEmailTo "DBATeam@company.com" -DbaEmailCc "SQLSupport@company.com"
```

If you use `IncludeLogin` patterns, the PowerShell job step is easier to read than putting everything on one CmdExec line:

```powershell
#NOSQLPS

& "C:\DBA\Scripts\Sync-AgLogins-WithHtmlNotification.ps1" `
    -SqlInstance "SQLNODE01" `
    -AvailabilityGroup "AG_PROD" `
    -Mode Sync `
    -IncludeLogin "APP_*","ETL_*","DOMAIN\AppSvc*" `
    -ReportPath "C:\DBA\Logs\AGLoginSync" `
    -NotifyOnSync `
    -MailSqlInstance "SQLDBAUTILITY01" `
    -DatabaseMailProfile "DBA_Mail_Profile" `
    -DbaEmailTo "DBATeam@company.com" `
    -DbaEmailCc "SQLSupport@company.com"

exit $LASTEXITCODE
```

### Recommended behavior

I suggest keeping these notification conditions:

```text
Audit found drift but no synchronization
        ↓
No "Sync Completed" email

No drift detected
        ↓
No email

Login synchronized successfully
        ↓
Send HTML email

Multiple logins synchronized
        ↓
One consolidated HTML email

Multiple secondaries synchronized
        ↓
One consolidated HTML email

Synchronization completed but email failed
        ↓
Write warning to job history
        ↓
Do NOT treat successful login sync as failed solely because mail failed
```

That last behavior is already built into the updated script. A mail failure is logged as a warning, while the login synchronization itself remains recorded.

One further production improvement I recommend is having **three different HTML notification types**: 

green **Sync Successful**, red **Sync Failed**, and amber **Critical Drift Detected but Not Remediated**. 

That gives the DBA team a complete operational view instead of receiving mail only for successful synchronization.

==============================================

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
