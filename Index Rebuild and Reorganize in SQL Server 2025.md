# Technical SOP: Index Rebuild and Reorganize in SQL Server 2025

**SQL Server Version:** SQL Server 2025 (17.x)
**Sample Database:** AdventureWorks2025
**Document Type:** Technical Standard Operating Procedure
**Target Audience:** SQL Server DBAs, Database Engineers, Production Support Engineers, Technical Architects
**Reference Policy:** Microsoft official documentation only

---

# 1. Purpose

This SOP explains SQL Server index maintenance from fundamentals through production-level implementation.

It covers:

* Index architecture fundamentals
* Index fragmentation
* Page density
* Page splits
* Fill factor
* `REORGANIZE`
* `REBUILD`
* Offline rebuild
* Online rebuild
* Resumable online rebuild
* `WAIT_AT_LOW_PRIORITY`
* `MAXDOP`
* Transaction-log considerations
* `tempdb` considerations
* Statistics behavior
* Partition-level maintenance
* Columnstore maintenance
* Monitoring
* Validation
* Troubleshooting
* Automation strategy
* Real-world production scenarios using AdventureWorks2025

A key principle from Microsoft's current guidance is:

**Do not rebuild or reorganize indexes simply because they cross a fixed fragmentation percentage.**

Microsoft recommends evaluating index maintenance based on the actual workload and considering fragmentation, page density, query patterns, storage characteristics, available resources, and the cost of maintenance. ([Microsoft Learn][1])

Microsoft also states that `REORGANIZE` is less resource-intensive than `REBUILD` and should generally be preferred unless there is a specific reason to rebuild. ([Microsoft Learn][2])

---

# 2. Lab Environment

Microsoft provides an AdventureWorks2025 backup specifically for SQL Server 2025. ([Microsoft Learn][3])

For this SOP:

```text
SQL Server       : SQL Server 2025 (17.x)
Database         : AdventureWorks2025
Workload         : OLTP
Primary Schemas  : Sales, Production, Person
```

Microsoft's current AdventureWorks download page includes:

```text
AdventureWorks2025.bak
AdventureWorksDW2025.bak
AdventureWorksLT2025.bak
```

([Microsoft Learn][3])

Official Microsoft documentation:

[AdventureWorks Sample Databases — Microsoft Learn](https://learn.microsoft.com/en-us/sql/samples/adventureworks-install-configure?view=sql-server-ver17&utm_source=chatgpt.com)

---

# 3. Restore AdventureWorks2025

A typical Windows restore looks like this:

```sql
USE master;
GO

RESTORE DATABASE AdventureWorks2025
FROM DISK =
N'C:\Program Files\Microsoft SQL Server\MSSQL17.MSSQLSERVER\MSSQL\Backup\AdventureWorks2025.bak'
WITH
    FILE = 1,
    NOUNLOAD,
    STATS = 5;
GO
```

Change the backup location for your environment.

Microsoft provides Windows and Linux restoration examples on the official AdventureWorks page. ([Microsoft Learn][3])

---

# 4. Pre-Maintenance Environment Validation

Before performing index maintenance in production, verify the SQL Server instance.

```sql
SELECT
    @@SERVERNAME AS ServerName,
    @@VERSION AS SQLServerVersion;
GO

SELECT
    SERVERPROPERTY('ProductVersion') AS ProductVersion,
    SERVERPROPERTY('ProductLevel') AS ProductLevel,
    SERVERPROPERTY('Edition') AS Edition,
    SERVERPROPERTY('EngineEdition') AS EngineEdition;
GO
```

Select the database:

```sql
USE AdventureWorks2025;
GO
```

Verify database configuration:

```sql
SELECT
    name,
    compatibility_level,
    recovery_model_desc,
    state_desc,
    user_access_desc,
    is_read_only
FROM sys.databases
WHERE database_id = DB_ID();
GO
```

Do not assume that every index supports every online or resumable operation. Microsoft documents restrictions based on index type, data type, operation, and SQL Server edition. ([Microsoft Learn][4])

---

# 5. Index Fundamentals

## 5.1 What Is an Index?

An index is a data structure that helps SQL Server find rows efficiently.

Traditional SQL Server rowstore indexes use a **B+ tree** structure.

Conceptually:

```text
                       ROOT
                         |
             +-----------+-----------+
             |                       |
       INTERMEDIATE              INTERMEDIATE
             |                       |
       +-----+-----+             +---+---+
       |           |             |       |
      LEAF        LEAF          LEAF    LEAF
```

The root and intermediate pages direct SQL Server toward the appropriate leaf pages.

For a clustered rowstore index, the leaf level contains the data rows.

For a nonclustered rowstore index, the leaf level contains index keys and row locators, plus any included columns.

---

# 6. Inspect AdventureWorks Indexes

Start with:

```sql
USE AdventureWorks2025;
GO

EXEC sys.sp_helpindex 'Sales.SalesOrderDetail';
GO
```

A better catalog query for DBA work is:

```sql
SELECT
    OBJECT_SCHEMA_NAME(i.object_id) AS SchemaName,
    OBJECT_NAME(i.object_id) AS TableName,
    i.index_id,
    i.name AS IndexName,
    i.type_desc AS IndexType,
    i.is_unique,
    i.is_primary_key,
    i.is_unique_constraint,
    i.fill_factor,
    i.is_disabled,
    i.allow_row_locks,
    i.allow_page_locks
FROM sys.indexes AS i
WHERE i.object_id = OBJECT_ID('Sales.SalesOrderDetail')
ORDER BY i.index_id;
GO
```

---

# 7. Clustered vs Nonclustered Index

## Clustered Index

For a clustered rowstore index:

```text
Root
 ↓
Intermediate
 ↓
Leaf = Actual table rows
```

A table can have one clustered index because its rows can participate in only one clustered B+ tree.

## Nonclustered Index

A nonclustered index is a separate index structure.

```text
Nonclustered Root
        ↓
Intermediate
        ↓
Nonclustered Leaf
        ↓
Row Locator
        ↓
Base Row
```

A table can have multiple nonclustered indexes.

---

# 8. What Is Index Fragmentation?

For rowstore indexes, Microsoft describes fragmentation as a condition where the logical ordering of index pages based on key values doesn't match their physical ordering. ([Microsoft Learn][1])

Consider an index logically ordered as:

```text
Page 100
Page 101
Page 102
Page 103
Page 104
```

Physical page placement might become:

```text
100
800
250
620
104
```

The logical sequence still works correctly, but pages aren't physically ordered.

Microsoft exposes rowstore logical fragmentation through:

```text
avg_fragmentation_in_percent
```

in:

```sql
sys.dm_db_index_physical_stats
```

---

# 9. Why Fragmentation Can Matter

Consider:

```sql
SELECT *
FROM Sales.SalesOrderDetail
WHERE SalesOrderID BETWEEN 50000 AND 60000;
```

A range scan might need to read many index pages.

When pages are fragmented, SQL Server might need more small I/O requests instead of fewer large sequential I/O requests.

Microsoft notes that this is particularly relevant when the storage subsystem performs sequential I/O better than random I/O. ([Microsoft Learn][1])

However:

```text
High Fragmentation
       ≠
Automatically Poor Performance
```

Modern storage, buffer cache behavior, workload patterns, query type, and index size all matter.

---

# 10. Page Density

Page density is extremely important.

Microsoft exposes it as:

```text
avg_page_space_used_in_percent
```

Microsoft defines this as average page density/page fullness. ([Microsoft Learn][1])

Example:

```text
Index A

Page 1: [XXXXXXXXXXXXXXXXXXXX]
Page 2: [XXXXXXXXXXXXXXXXXXXX]
Page 3: [XXXXXXXXXXXXXXXXXXXX]

High density
```

versus:

```text
Index B

Page 1: [XXXXXXXXXX          ]
Page 2: [XXXXXXXXXX          ]
Page 3: [XXXXXXXXXX          ]
Page 4: [XXXXXXXXXX          ]
Page 5: [XXXXXXXXXX          ]
Page 6: [XXXXXXXXXX          ]

Low density
```

Both contain approximately the same amount of data, but Index B requires more pages.

That can result in:

```text
More pages
   ↓
More I/O
   ↓
More buffer-pool usage
   ↓
More memory pressure
   ↓
Potentially higher query cost
```

Microsoft specifically notes that, for many workloads, improving page density can provide a greater performance benefit than reducing fragmentation. ([Microsoft Learn][1])

---

# 11. Page Splits

Assume an index page is almost full:

```text
Page A

[1][2][3][4][5][6][7][8][9]
```

An inserted row belongs in the middle:

```text
[1][2][3][4][NEW][5][6][7][8][9]
```

If there isn't enough room, SQL Server might need to split the page.

Conceptually:

```text
Before

Page A
[1][2][3][4][5][6][7][8]


After

Page A                Page B
[1][2][3][4]          [5][6][7][8]
```

Page splits can contribute to:

* fragmentation
* additional I/O
* transaction-log activity
* lower page density

Microsoft notes that inserts, updates, and deletes can modify index structure over time, and inserts can cause pages to split. ([Microsoft Learn][1])

---

# 12. Fill Factor

Fill factor determines how full SQL Server makes leaf-level index pages when creating or rebuilding an index.

Example:

```sql
ALTER INDEX IX_Example
ON dbo.Example
REBUILD
WITH
(
    FILLFACTOR = 90
);
```

Conceptually:

```text
FILLFACTOR = 100

[XXXXXXXXXXXXXXXXXXXX]


FILLFACTOR = 90

[XXXXXXXXXXXXXXXXXX  ]
                  ↑
              Free space
```

That free space can help workloads where inserts occur inside the existing key range.

However, lower fill factor also means:

```text
Lower page density
       ↓
More pages
       ↓
More I/O
       ↓
More memory required
```

Therefore, lowering fill factor isn't automatically beneficial.

Microsoft recommends against using fill-factor values other than `100` or `0` unless there is a specific reason, such as an index experiencing many page splits. ([Microsoft Learn][1])

---

# 13. Measuring Index Health

The primary Microsoft DMF is:

```sql
sys.dm_db_index_physical_stats
```

It provides information including:

```text
avg_fragmentation_in_percent
avg_page_space_used_in_percent
page_count
fragment_count
avg_fragment_size_in_pages
```

Official Microsoft reference:

[sys.dm_db_index_physical_stats — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-db-index-physical-stats-transact-sql?view=sql-server-ver17&utm_source=chatgpt.com)

---

# 14. Scan Modes

`sys.dm_db_index_physical_stats` supports:

```text
LIMITED
SAMPLED
DETAILED
```

General operational approach:

```text
Routine discovery
      ↓
LIMITED / SAMPLED

Detailed investigation
      ↓
DETAILED
```

Do not blindly execute `DETAILED` against every large production database during peak workload periods.

---

# 15. AdventureWorks2025 — Database-Wide Health Check

```sql
USE AdventureWorks2025;
GO

SELECT
    OBJECT_SCHEMA_NAME(ips.object_id) AS SchemaName,
    OBJECT_NAME(ips.object_id) AS TableName,
    i.name AS IndexName,
    i.type_desc AS IndexType,
    ips.partition_number AS PartitionNumber,
    ips.page_count AS PageCount,

    CAST
    (
        ips.avg_fragmentation_in_percent
        AS decimal(10,2)
    ) AS FragmentationPct,

    CAST
    (
        ips.avg_page_space_used_in_percent
        AS decimal(10,2)
    ) AS PageDensityPct,

    ips.fragment_count AS FragmentCount,
    ips.avg_fragment_size_in_pages AS AvgFragmentSizePages

FROM sys.dm_db_index_physical_stats
(
    DB_ID(),
    NULL,
    NULL,
    NULL,
    'SAMPLED'
) AS ips

INNER JOIN sys.indexes AS i
    ON ips.object_id = i.object_id
   AND ips.index_id = i.index_id

WHERE
    ips.index_id > 0
    AND ips.alloc_unit_type_desc = 'IN_ROW_DATA'

ORDER BY
    ips.page_count DESC;
GO
```

Microsoft uses the same fundamental approach—joining `sys.dm_db_index_physical_stats` with `sys.indexes`—in its index-maintenance guidance. ([Microsoft Learn][1])

---

# 16. Page Count Matters

Suppose:

```text
Index A
----------------------
Pages          : 25
Fragmentation  : 80%


Index B
----------------------
Pages          : 2,500,000
Fragmentation  : 25%
```

Rebuilding Index A just because it reports 80% fragmentation can be unnecessary.

Index B deserves much more careful evaluation because of its size and potential workload impact.

Therefore, production decisions should include:

```text
Fragmentation
+
Page Density
+
Page Count
+
Actual Index Usage
+
Query Performance
+
Maintenance Cost
```

---

# 17. Do Not Blindly Use the Old 5% / 30% Rule

A commonly seen DBA script uses:

```text
0–5%       → Nothing
5–30%      → REORGANIZE
>30%       → REBUILD
```

Do **not** treat those percentages as Microsoft's current universal recommendation.

Microsoft's current guidance explicitly says index-maintenance decisions shouldn't be based on fixed fragmentation or page-density thresholds alone. ([Microsoft Learn][1])

A better decision model is:

```text
Is the index large enough to matter?
            ↓
Is page density poor?
            ↓
Is fragmentation significant?
            ↓
Do affected queries actually suffer?
            ↓
Would statistics update solve the issue?
            ↓
What will maintenance cost?
            ↓
REORGANIZE / REBUILD / UPDATE STATISTICS / DO NOTHING
```

---

# 18. REORGANIZE

Basic syntax:

```sql
ALTER INDEX IndexName
ON SchemaName.TableName
REORGANIZE;
```

AdventureWorks example:

```sql
ALTER INDEX PK_ProductPhoto_ProductPhotoID
ON Production.ProductPhoto
REORGANIZE;
GO
```

Microsoft documents `REORGANIZE` as less resource-intensive than rebuilding and as an online operation. ([Microsoft Learn][2])

For rowstore indexes, reorganization works primarily on the leaf level.

---

# 19. REORGANIZE with LOB Compaction

AdventureWorks2025 contains an excellent Microsoft-documented example:

```sql
ALTER INDEX PK_ProductPhoto_ProductPhotoID
ON Production.ProductPhoto
REORGANIZE
WITH
(
    LOB_COMPACTION = ON
);
GO
```

Microsoft's `ALTER INDEX` documentation uses this AdventureWorks2025 example and notes that `LOB_COMPACTION = ON` is the default. ([Microsoft Learn][5])

Official syntax reference:

[ALTER INDEX — Microsoft Learn](https://learn.microsoft.com/en-us/sql/t-sql/statements/alter-index-transact-sql?view=sql-server-ver17&utm_source=chatgpt.com)

---

# 20. REBUILD

Basic syntax:

```sql
ALTER INDEX IndexName
ON SchemaName.TableName
REBUILD;
```

AdventureWorks example:

```sql
ALTER INDEX PK_SalesOrderDetail_SalesOrderID_SalesOrderDetailID
ON Sales.SalesOrderDetail
REBUILD;
GO
```

A rebuild creates a new index structure rather than incrementally rearranging only existing leaf pages.

This generally requires considerably more resources than reorganizing.

---

# 21. REORGANIZE vs REBUILD

| Characteristic                 | REORGANIZE                      | REBUILD                                         |
| ------------------------------ | ------------------------------- | ----------------------------------------------- |
| Basic approach                 | Rearranges existing index pages | Recreates index                                 |
| Resource requirement           | Lower                           | Higher                                          |
| Online behavior                | Online                          | Depends on `ONLINE` option/support              |
| Statistics                     | Doesn't update index statistics | Updates index statistics                        |
| Leaf-level defragmentation     | Yes                             | Entire structure recreated                      |
| Fill factor reapplied          | No                              | Yes                                             |
| Can use `MAXDOP` for operation | No                              | Yes                                             |
| Resumable operation            | No                              | Online rebuild can be resumable where supported |
| Transaction-log impact         | Usually lower                   | Potentially substantial                         |
| Extra storage requirement      | Lower                           | Potentially substantial                         |

Microsoft recommends preferring reorganize when it provides the needed maintenance benefit because it consumes fewer resources. ([Microsoft Learn][2])

---

# 22. Critical Difference: Statistics

This is one of the most important DBA concepts.

## REBUILD

An index rebuild updates statistics associated with the index.

Microsoft explains that rebuilding an index updates its key-column statistics by scanning all rows in the index, equivalent in effect to:

```sql
UPDATE STATISTICS ...
WITH FULLSCAN;
```

for those index statistics. ([Microsoft Learn][1])

## REORGANIZE

`ALTER INDEX ... REORGANIZE` doesn't update statistics. ([Microsoft Learn][6])

Therefore:

```text
REORGANIZE
    ↓
Index structure improved
    ↓
Statistics may still need attention
```

Example:

```sql
ALTER INDEX IX_Example
ON dbo.Example
REORGANIZE;
GO

UPDATE STATISTICS dbo.Example IX_Example;
GO
```

But do not automatically update statistics after every reorganize. Evaluate whether they actually need updating.

---

# 23. Why a REBUILD Sometimes Appears to Fix Performance

Consider this production incident:

```text
10:00 AM
Query takes 25 seconds

10:15 AM
DBA rebuilds index

10:30 AM
Query takes 1 second
```

It is tempting to conclude:

```text
Fragmentation caused the problem.
```

But that conclusion can be wrong.

The rebuild also updates index statistics.

Therefore, the actual improvement could be:

```text
Old statistics
      ↓
Poor cardinality estimate
      ↓
Poor execution plan
      ↓
REBUILD
      ↓
Statistics refreshed
      ↓
Query recompilation
      ↓
Better execution plan
```

Microsoft specifically warns about this interpretation and recommends testing whether `UPDATE STATISTICS` provides the same benefit at substantially lower cost. ([Microsoft Learn][1])

This is a major production troubleshooting lesson.

---

# 24. Real-Time Scenario 1 — Query Suddenly Becomes Slow

Assume:

```text
Application:
AdventureWorks order processing

Table:
Sales.SalesOrderDetail

Symptom:
Order-history report changed
from 2 seconds to 18 seconds.
```

Do **not** immediately execute:

```sql
ALTER INDEX ALL
ON Sales.SalesOrderDetail
REBUILD;
```

Instead investigate.

### Step 1 — Check Index Health

```sql
SELECT
    i.name,
    ips.page_count,
    ips.avg_fragmentation_in_percent,
    ips.avg_page_space_used_in_percent
FROM sys.dm_db_index_physical_stats
(
    DB_ID(),
    OBJECT_ID('Sales.SalesOrderDetail'),
    NULL,
    NULL,
    'SAMPLED'
) AS ips
JOIN sys.indexes AS i
    ON ips.object_id = i.object_id
   AND ips.index_id = i.index_id
WHERE ips.index_id > 0;
GO
```

### Step 2 — Check Statistics

```sql
SELECT
    s.name AS StatisticsName,
    STATS_DATE(s.object_id, s.stats_id) AS StatisticsLastUpdated
FROM sys.stats AS s
WHERE s.object_id =
    OBJECT_ID('Sales.SalesOrderDetail')
ORDER BY StatisticsLastUpdated;
GO
```

### Step 3 — Check Query Plan

Investigate:

```text
Estimated rows
vs
Actual rows
```

Large estimation differences might indicate a statistics problem rather than fragmentation.

### Step 4 — Choose the Least Expensive Fix

Possible outcome:

```text
Fragmentation      : Moderate
Page Density       : Healthy
Statistics         : Old
Cardinality Error  : Large
```

Instead of rebuilding:

```sql
UPDATE STATISTICS
    Sales.SalesOrderDetail;
GO
```

Microsoft recommends considering this approach because statistics updates can produce the same query-plan benefit as rebuilds at much lower resource cost. ([Microsoft Learn][1])

---

# 25. Offline Rebuild

Basic rebuild:

```sql
ALTER INDEX IX_Example
ON dbo.Example
REBUILD
WITH
(
    ONLINE = OFF
);
```

Offline index operations can block access more heavily.

For example, Microsoft explains that an offline clustered index build or rebuild can hold exclusive locks on underlying data, preventing queries and modifications until the operation completes. ([Microsoft Learn][7])

For production OLTP environments, evaluate this carefully.

---

# 26. Online Rebuild

Where supported:

```sql
ALTER INDEX IX_Example
ON dbo.Example
REBUILD
WITH
(
    ONLINE = ON
);
GO
```

Online doesn't mean:

```text
No locks
No blocking
No resource impact
```

It means the underlying data generally remains accessible during most of the operation.

Microsoft notes that online index operations still require locks, including short-duration locks during operation phases. ([Microsoft Learn][4])

Official documentation:

[Perform Index Operations Online — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/perform-index-operations-online?view=sql-server-ver17&utm_source=chatgpt.com)

---

# 27. Real-Time Scenario 2 — 24×7 Order Processing

Assume:

```text
Table:
Sales.SalesOrderHeader

Business:
Orders arrive 24×7.

Requirement:
Index maintenance must not cause long application outages.
```

An offline rebuild might create unacceptable blocking.

Where the index and SQL Server edition support it:

```sql
ALTER INDEX IX_SalesOrderHeader_OrderDate
ON Sales.SalesOrderHeader
REBUILD
WITH
(
    ONLINE = ON
);
GO
```

But production planning must still account for:

```text
CPU
I/O
Transaction log
Temporary disk usage
Locks
Version storage
Maintenance duration
```

---

# 28. WAIT_AT_LOW_PRIORITY

Even online index operations can be blocked while acquiring required locks.

SQL Server supports:

```sql
WAIT_AT_LOW_PRIORITY
```

Example:

```sql
ALTER INDEX IX_Example
ON dbo.Example
REBUILD
WITH
(
    ONLINE = ON
    (
        WAIT_AT_LOW_PRIORITY
        (
            MAX_DURATION = 5 MINUTES,
            ABORT_AFTER_WAIT = SELF
        )
    )
);
GO
```

Microsoft documents three behaviors:

```text
NONE
SELF
BLOCKERS
```

Conceptually:

### NONE

```text
Wait at low priority
       ↓
Time expires
       ↓
Continue normal waiting
```

### SELF

```text
Wait at low priority
       ↓
Time expires
       ↓
Cancel index operation
```

### BLOCKERS

```text
Wait at low priority
       ↓
Time expires
       ↓
Terminate blocking transactions
```

Use:

```text
ABORT_AFTER_WAIT = BLOCKERS
```

with extreme care in production because terminating application transactions can have business impact.

Microsoft documents the locking behavior and syntax for low-priority waits in `ALTER INDEX`. ([Microsoft Learn][5])

---

# 29. Production-Friendly Example

A safer pattern for many OLTP environments is:

```sql
ALTER INDEX IX_Example
ON dbo.Example
REBUILD
WITH
(
    ONLINE = ON
    (
        WAIT_AT_LOW_PRIORITY
        (
            MAX_DURATION = 5 MINUTES,
            ABORT_AFTER_WAIT = SELF
        )
    ),
    MAXDOP = 2
);
GO
```

Meaning:

```text
Try online rebuild
      ↓
Limit parallelism
      ↓
Wait at low priority
      ↓
If lock cannot be obtained
within five minutes
      ↓
Abort maintenance rather
than disrupting application blockers
```

The exact values must be selected according to your workload and service-level requirements.

---

# 30. MAXDOP During Rebuild

Large index rebuilds can consume substantial CPU.

You can control parallelism:

```sql
ALTER INDEX IX_Example
ON dbo.Example
REBUILD
WITH
(
    MAXDOP = 2
);
GO
```

For example:

```text
MAXDOP = 1
```

restricts the rebuild to one processor.

A higher value can reduce elapsed maintenance time but can increase CPU consumption.

Do not copy a universal `MAXDOP` value into every environment.

Evaluate:

```text
Server CPU count
NUMA topology
Current workload
Maintenance window
Concurrent jobs
Storage throughput
Query workload
```

---

# 31. Resumable Online Index Rebuild

For large indexes, SQL Server supports resumable online rebuild operations where the index meets the documented requirements.

```sql
ALTER INDEX IX_Example
ON dbo.Example
REBUILD
WITH
(
    ONLINE = ON,
    RESUMABLE = ON
);
GO
```

Microsoft requires `ONLINE = ON` when using resumable index rebuild. ([Microsoft Learn][5])

---

# 32. Why Resumable Rebuild Is Important

Assume:

```text
Index size:
900 GB

Maintenance window:
2 hours

Full rebuild duration:
6 hours
```

Traditional approach:

```text
Start
 ↓
Run 2 hours
 ↓
Window ends
 ↓
Cancel
 ↓
Next night restart from beginning
```

Resumable approach:

```text
Night 1

Start
 ↓
2 hours
 ↓
PAUSE


Night 2

RESUME
 ↓
Continue previous work
```

Microsoft designed resumable operations specifically to allow maintenance to fit across maintenance windows and to recover from interruptions without restarting the entire operation. ([Microsoft Learn][4])

---

# 33. Configure Automatic Pause

Example:

```sql
ALTER INDEX IX_Example
ON dbo.Example
REBUILD
WITH
(
    ONLINE = ON,
    RESUMABLE = ON,
    MAX_DURATION = 120 MINUTES,
    MAXDOP = 2
);
GO
```

After the configured duration, the resumable operation can pause.

Microsoft documents `MAX_DURATION` for resumable operations. ([Microsoft Learn][5])

---

# 34. Pause a Resumable Rebuild

```sql
ALTER INDEX IX_Example
ON dbo.Example
PAUSE;
GO
```

---

# 35. Resume a Rebuild

```sql
ALTER INDEX IX_Example
ON dbo.Example
RESUME;
GO
```

You can change certain settings when resuming.

Example:

```sql
ALTER INDEX IX_Example
ON dbo.Example
RESUME
WITH
(
    MAXDOP = 2
);
GO
```

Microsoft provides equivalent pause and resume patterns in its `ALTER INDEX` documentation. ([Microsoft Learn][5])

---

# 36. Abort a Resumable Rebuild

If the operation should be permanently stopped:

```sql
ALTER INDEX IX_Example
ON dbo.Example
ABORT;
GO
```

Do not confuse:

```text
PAUSE
```

with:

```text
ABORT
```

`PAUSE` means:

```text
Stop now but retain progress.
```

`ABORT` means:

```text
Terminate the resumable operation.
```

---

# 37. Monitor Resumable Operations

Use:

```sql
SELECT
    *
FROM sys.index_resumable_operations;
GO
```

A more focused query:

```sql
SELECT
    OBJECT_SCHEMA_NAME(object_id) AS SchemaName,
    OBJECT_NAME(object_id) AS TableName,
    name AS IndexName,
    state_desc,
    percent_complete,
    start_time,
    last_pause_time,
    total_execution_time,
    page_count
FROM sys.index_resumable_operations;
GO
```

Always check for unfinished resumable operations as part of maintenance monitoring.

---

# 38. Transaction Log Considerations

Index maintenance can generate substantial transaction-log activity.

Before rebuilding a large production index, check log usage.

```sql
SELECT
    total_log_size_in_bytes / 1024.0 / 1024 AS TotalLogMB,
    used_log_space_in_bytes / 1024.0 / 1024 AS UsedLogMB,
    used_log_space_in_percent AS UsedLogPct
FROM sys.dm_db_log_space_usage;
GO
```

Also check:

```sql
SELECT
    name,
    recovery_model_desc,
    log_reuse_wait_desc
FROM sys.databases
WHERE database_id = DB_ID();
GO
```

Questions before maintenance:

```text
Is sufficient log space available?

Can the log file grow?

Is disk space available for growth?

Is log backup running normally?

What is log_reuse_wait_desc?

Is an availability replica falling behind?

Could maintenance affect RPO/RTO?
```

---

# 39. Do Not Shrink the Log After Every Rebuild

A common anti-pattern is:

```text
REBUILD
 ↓
Log grows
 ↓
DBCC SHRINKFILE
 ↓
Next maintenance
 ↓
Log grows again
 ↓
Shrink again
```

This creates an unnecessary grow/shrink cycle.

Size the transaction log appropriately for normal business and maintenance requirements.

---

# 40. tempdb Considerations

Some index operations can use `tempdb` significantly.

Before a large rebuild, inspect:

```sql
SELECT
    name,
    type_desc,
    size * 8.0 / 1024 AS SizeMB,
    growth,
    is_percent_growth
FROM tempdb.sys.database_files;
GO
```

Production planning should consider:

```text
tempdb capacity
tempdb storage latency
concurrent tempdb workload
sort requirements
online operation requirements
```

SQL Server 2025 also introduces improvements for ordered columnstore index builds where online ordered clustered columnstore sorting can use `tempdb`. ([Microsoft Learn][8])

---

# 41. SORT_IN_TEMPDB

For supported rowstore rebuild operations, you might encounter:

```sql
ALTER INDEX IX_Example
ON dbo.Example
REBUILD
WITH
(
    SORT_IN_TEMPDB = ON
);
GO
```

This can move intermediate sort activity to `tempdb`.

Whether that is beneficial depends heavily on storage architecture and available space.

Do not enable it automatically without understanding:

```text
User database storage
vs
tempdb storage
```

---

# 42. Real-Time Scenario 3 — Rebuild Fills Transaction Log

Incident:

```text
01:00
Maintenance starts.

01:20
Large Sales index rebuild starts.

01:45
Transaction log reaches 95%.

01:50
Application begins failing.
```

Potential root cause:

```text
Large index
+
Large rebuild operation
+
Insufficient log capacity
+
Unexpected log reuse restriction
```

Correct production process:

```text
BEFORE maintenance

Check index size
      ↓
Check free disk
      ↓
Check log size
      ↓
Check log reuse wait
      ↓
Check log backups
      ↓
Estimate maintenance impact
      ↓
Proceed
```

Do not discover storage capacity problems after starting a multi-hundred-GB rebuild.

---

# 43. Partition-Level Maintenance

For partitioned indexes, you don't necessarily need to rebuild the entire index.

Example:

```sql
ALTER INDEX IX_Example
ON dbo.PartitionedTable
REBUILD PARTITION = 12;
GO
```

Or:

```sql
ALTER INDEX IX_Example
ON dbo.PartitionedTable
REORGANIZE PARTITION = 12;
GO
```

This is particularly valuable for large historical tables.

Example:

```text
SalesHistory

Partition 1–35
Historical / rarely changed

Partition 36
Current month / heavily modified
```

Instead of:

```text
REBUILD entire 5 TB index
```

you might maintain only:

```text
Partition 36
```

after verifying that it is the partition requiring maintenance.

---

# 44. Columnstore Indexes Are Different

Do not apply rowstore fragmentation logic blindly to columnstore indexes.

For compressed columnstore rowgroups, Microsoft defines fragmentation based on deleted rows relative to total rows. ([Microsoft Learn][1])

Relevant DMV:

```sql
sys.dm_db_column_store_row_group_physical_stats
```

Example:

```sql
SELECT
    OBJECT_SCHEMA_NAME(object_id) AS SchemaName,
    OBJECT_NAME(object_id) AS TableName,
    index_id,
    partition_number,
    state_desc,
    total_rows,
    deleted_rows,
    size_in_bytes
FROM sys.dm_db_column_store_row_group_physical_stats
WHERE object_id = OBJECT_ID('dbo.YourColumnstoreTable');
GO
```

---

# 45. Columnstore REORGANIZE

Columnstore indexes support:

```sql
ALTER INDEX CCI_Example
ON dbo.Example
REORGANIZE;
GO
```

You can also encounter:

```sql
ALTER INDEX CCI_Example
ON dbo.Example
REORGANIZE
WITH
(
    COMPRESS_ALL_ROW_GROUPS = ON
);
GO
```

Microsoft documents `COMPRESS_ALL_ROW_GROUPS` as a `REORGANIZE` option for columnstore indexes. ([Microsoft Learn][9])

---

# 46. SQL Server 2025 Columnstore Improvements

SQL Server 2025 adds important ordered-columnstore capabilities.

Microsoft documents that SQL Server 2025 supports:

* ordered nonclustered columnstore indexes
* online creation/rebuild of ordered columnstore indexes
* improved sort quality for ordered clustered columnstore indexes

([Microsoft Learn][8])

Official reference:

[What's New in Columnstore Indexes — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/columnstore-indexes-what-s-new?view=sql-server-ver17&utm_source=chatgpt.com)

---

# 47. Monitor Index Operational Activity

Another valuable DMV is:

```sql
sys.dm_db_index_operational_stats
```

It provides low-level locking, latching, and access statistics for index partitions. ([Microsoft Learn][10])

Example:

```sql
SELECT
    OBJECT_SCHEMA_NAME(ios.object_id) AS SchemaName,
    OBJECT_NAME(ios.object_id) AS TableName,
    i.name AS IndexName,
    ios.leaf_insert_count,
    ios.leaf_update_count,
    ios.leaf_delete_count,
    ios.leaf_page_merge_count,
    ios.range_scan_count,
    ios.singleton_lookup_count
FROM sys.dm_db_index_operational_stats
(
    DB_ID(),
    NULL,
    NULL,
    NULL
) AS ios
JOIN sys.indexes AS i
    ON ios.object_id = i.object_id
   AND ios.index_id = i.index_id
WHERE ios.index_id > 0
ORDER BY ios.leaf_insert_count DESC;
GO
```

Official reference:

[sys.dm_db_index_operational_stats — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-db-index-operational-stats-transact-sql?view=sql-server-ver17&utm_source=chatgpt.com)

---

# 48. Pre-Maintenance SOP

Before performing production maintenance:

```text
1. Confirm SQL Server/database health.

2. Confirm database isn't read-only.

3. Confirm adequate database free space.

4. Confirm transaction-log capacity.

5. Confirm log backups are operating correctly.

6. Check log_reuse_wait_desc.

7. Confirm tempdb capacity.

8. Identify large indexes.

9. Measure fragmentation.

10. Measure page density.

11. Review page count.

12. Review query performance.

13. Review statistics.

14. Review index usage.

15. Determine whether maintenance is actually required.

16. Choose REORGANIZE, REBUILD,
    UPDATE STATISTICS, or DO NOTHING.

17. Verify ONLINE support if requested.

18. Verify RESUMABLE support if requested.

19. Select MAXDOP based on environment.

20. Confirm maintenance window.

21. Confirm monitoring and rollback/abort procedure.
```

---

# 49. Production Decision Framework

Use the following reasoning rather than a fixed percentage-only rule:

```text
                    START
                      |
                      v
             Is index meaningful
             to workload?
               /          \
             NO            YES
             |              |
          DO NOTHING        v
                       Is performance
                       degraded?
                       /       \
                     NO         YES
                     |           |
                 MONITOR         v
                            Check stats
                            frag/density
                            size/usage
                                 |
                                 v
                     Could statistics be
                     primary problem?
                       /             \
                     YES              NO
                     |                 |
             UPDATE STATISTICS         v
                                Maintenance
                                  justified?
                                 /       \
                               NO         YES
                               |           |
                          DO NOTHING       v
                                   Can REORGANIZE
                                   achieve goal?
                                     /       \
                                   YES        NO
                                   |           |
                              REORGANIZE    REBUILD
```

This aligns better with Microsoft's current workload-driven maintenance strategy than simple fixed fragmentation thresholds. ([Microsoft Learn][1])

---

# 50. Example Assessment Query

The following query is useful for gathering evidence.

It intentionally **doesn't automatically declare an action based solely on fragmentation**.

```sql
USE AdventureWorks2025;
GO

SELECT
    DB_NAME() AS DatabaseName,
    OBJECT_SCHEMA_NAME(ips.object_id) AS SchemaName,
    OBJECT_NAME(ips.object_id) AS TableName,
    i.name AS IndexName,
    i.type_desc AS IndexType,
    ips.partition_number AS PartitionNumber,

    ips.page_count AS PageCount,

    CAST
    (
        ips.avg_fragmentation_in_percent
        AS decimal(10,2)
    ) AS FragmentationPct,

    CAST
    (
        ips.avg_page_space_used_in_percent
        AS decimal(10,2)
    ) AS PageDensityPct,

    i.fill_factor AS FillFactor,

    STATS_DATE
    (
        i.object_id,
        i.index_id
    ) AS IndexStatisticsLastUpdated

FROM sys.dm_db_index_physical_stats
(
    DB_ID(),
    NULL,
    NULL,
    NULL,
    'SAMPLED'
) AS ips

INNER JOIN sys.indexes AS i
    ON ips.object_id = i.object_id
   AND ips.index_id = i.index_id

WHERE
    ips.index_id > 0
    AND i.type IN (1,2)
    AND ips.alloc_unit_type_desc = 'IN_ROW_DATA'

ORDER BY
    ips.page_count DESC;
GO
```

Use the output as evidence for a maintenance decision rather than turning it directly into a blanket rebuild script.

---

# 51. Real-Time Scenario 4 — Small Index Reports 90% Fragmentation

Output:

```text
Index:
IX_SmallLookup

PageCount:
12

Fragmentation:
91.67%

PageDensity:
72%
```

Old maintenance logic:

```text
91.67% > 30%
       ↓
REBUILD
```

Better analysis:

```text
Only 12 pages
    ↓
Very small index
    ↓
Likely negligible business impact
    ↓
Maintenance may provide no measurable benefit
```

Action:

```text
Usually:
DO NOTHING
```

unless workload evidence demonstrates a real benefit.

---

# 52. Real-Time Scenario 5 — Large Reporting Index

Suppose:

```text
Table:
Sales.SalesOrderDetail

Index:
Large reporting index

Page count:
8,000,000

Fragmentation:
38%

Page density:
62%

Query:
Large range scans

Business impact:
Reports significantly slower
```

Now maintenance has stronger justification.

Evaluate:

```text
Index size
+
Poor density
+
Fragmentation
+
Scan workload
+
Observed performance degradation
```

Depending on available resources and maintenance requirements:

```sql
ALTER INDEX IX_Example
ON Sales.SalesOrderDetail
REBUILD
WITH
(
    ONLINE = ON,
    MAXDOP = 2
);
GO
```

Where online rebuild is supported.

---

# 53. Real-Time Scenario 6 — Maintenance Window Too Short

Environment:

```text
Index size:
1.2 TB

Rebuild duration:
5 hours

Maintenance window:
90 minutes
```

A resumable operation can be a better operational design.

```sql
ALTER INDEX IX_Example
ON dbo.LargeTable
REBUILD
WITH
(
    ONLINE = ON,
    RESUMABLE = ON,
    MAX_DURATION = 80 MINUTES,
    MAXDOP = 2
);
GO
```

Next maintenance window:

```sql
ALTER INDEX IX_Example
ON dbo.LargeTable
RESUME
WITH
(
    MAXDOP = 2,
    MAX_DURATION = 80 MINUTES
);
GO
```

This is one of the strongest use cases for resumable index operations. ([Microsoft Learn][4])

---

# 54. Real-Time Scenario 7 — Online Rebuild Is Blocking

Situation:

```text
ONLINE = ON

but application sessions
are still experiencing blocking.
```

Incorrect assumption:

```text
ONLINE means zero blocking.
```

Correct understanding:

Online index operations still require locks during certain phases. ([Microsoft Learn][4])

Investigate:

```sql
SELECT
    session_id,
    blocking_session_id,
    wait_type,
    wait_time,
    wait_resource,
    status,
    command
FROM sys.dm_exec_requests
WHERE database_id = DB_ID();
GO
```

For appropriate indexes, consider low-priority locking:

```sql
ALTER INDEX IX_Example
ON dbo.Example
REBUILD
WITH
(
    ONLINE = ON
    (
        WAIT_AT_LOW_PRIORITY
        (
            MAX_DURATION = 5 MINUTES,
            ABORT_AFTER_WAIT = SELF
        )
    )
);
GO
```

---

# 55. Real-Time Scenario 8 — Excessive Page Splits

Suppose an index has:

```text
Frequent inserts
Random/nonsequential leading keys
High page-split activity
```

A DBA might immediately change:

```text
FILLFACTOR = 70
```

That can be excessive.

A lower fill factor means lower initial page density and more pages.

Microsoft recommends keeping the default fill factor unless evidence shows that lower fill factor is beneficial for a workload experiencing page splits. ([Microsoft Learn][1])

Test incremental changes based on evidence rather than choosing an aggressive value automatically.

---

# 56. Statistics-Only Maintenance

If fragmentation and page density aren't creating a measurable issue but statistics are stale or poorly sampled, consider:

```sql
UPDATE STATISTICS
    Sales.SalesOrderDetail;
GO
```

Specific statistics:

```sql
UPDATE STATISTICS
    Sales.SalesOrderDetail
    AK_SalesOrderDetail_rowguid;
GO
```

Full scan when justified:

```sql
UPDATE STATISTICS
    Sales.SalesOrderDetail
    AK_SalesOrderDetail_rowguid
WITH FULLSCAN;
GO
```

Microsoft warns against updating statistics too frequently because statistics updates can trigger query recompilation, creating a performance tradeoff. ([Microsoft Learn][11])

Official reference:

[UPDATE STATISTICS — Microsoft Learn](https://learn.microsoft.com/en-us/sql/t-sql/statements/update-statistics-transact-sql?view=sql-server-ver17&utm_source=chatgpt.com)

---

# 57. Post-Maintenance Validation

Never end the maintenance process with:

```text
Command completed successfully.
```

Validate the result.

### Check Fragmentation and Density Again

```sql
SELECT
    i.name,
    ips.page_count,
    CAST
    (
        ips.avg_fragmentation_in_percent
        AS decimal(10,2)
    ) AS FragmentationPct,

    CAST
    (
        ips.avg_page_space_used_in_percent
        AS decimal(10,2)
    ) AS PageDensityPct

FROM sys.dm_db_index_physical_stats
(
    DB_ID(),
    OBJECT_ID('Sales.SalesOrderDetail'),
    NULL,
    NULL,
    'SAMPLED'
) AS ips

JOIN sys.indexes AS i
    ON ips.object_id = i.object_id
   AND ips.index_id = i.index_id

WHERE ips.index_id > 0;
GO
```

---

# 58. Validate Statistics

```sql
SELECT
    s.name AS StatisticsName,
    STATS_DATE
    (
        s.object_id,
        s.stats_id
    ) AS LastUpdated
FROM sys.stats AS s
WHERE
    s.object_id =
    OBJECT_ID('Sales.SalesOrderDetail')
ORDER BY LastUpdated DESC;
GO
```

---

# 59. Validate Database State

```sql
SELECT
    name,
    state_desc,
    recovery_model_desc,
    log_reuse_wait_desc
FROM sys.databases
WHERE database_id = DB_ID();
GO
```

---

# 60. Validate Transaction Log

```sql
SELECT
    total_log_size_in_bytes / 1024.0 / 1024
        AS TotalLogMB,

    used_log_space_in_bytes / 1024.0 / 1024
        AS UsedLogMB,

    used_log_space_in_percent
        AS UsedLogPct

FROM sys.dm_db_log_space_usage;
GO
```

---

# 61. Validate Application Performance

Compare:

```text
Before Maintenance
vs
After Maintenance
```

Measure:

```text
Query duration
CPU time
Logical reads
Physical reads
Execution plans
Waits
Blocking
Application latency
```

Microsoft specifically recommends using workload evidence and Query Store to compare performance before and after index maintenance. ([Microsoft Learn][1])

---

# 62. Production Automation Philosophy

Avoid a job that blindly executes:

```sql
ALTER INDEX ALL
ON EveryTable
REBUILD;
```

every night.

A better architecture:

```text
SQL Agent Job
     |
     v
Collect index metrics
     |
     +--> Page count
     |
     +--> Fragmentation
     |
     +--> Page density
     |
     +--> Index type
     |
     +--> Partition
     |
     +--> Usage / workload relevance
     |
     +--> Statistics state
     |
     v
Decision Engine
     |
     +--> No action
     |
     +--> Update statistics
     |
     +--> Reorganize
     |
     +--> Rebuild
     |
     +--> Online rebuild
     |
     +--> Resumable rebuild
     |
     v
Execution
     |
     v
Logging
     |
     v
Post-validation
```

---

# 63. Maintenance Logging Table

A production implementation should log maintenance operations.

Example:

```sql
CREATE TABLE dbo.IndexMaintenanceHistory
(
    MaintenanceID bigint
        IDENTITY(1,1)
        NOT NULL
        PRIMARY KEY,

    DatabaseName sysname NOT NULL,
    SchemaName sysname NOT NULL,
    TableName sysname NOT NULL,
    IndexName sysname NULL,

    PartitionNumber int NULL,

    PageCountBefore bigint NULL,

    FragmentationBefore decimal(10,2) NULL,
    PageDensityBefore decimal(10,2) NULL,

    MaintenanceAction varchar(30) NOT NULL,

    StartTime datetime2(0) NOT NULL,
    EndTime datetime2(0) NULL,

    FragmentationAfter decimal(10,2) NULL,
    PageDensityAfter decimal(10,2) NULL,

    Status varchar(20) NULL,
    ErrorNumber int NULL,
    ErrorMessage nvarchar(4000) NULL
);
GO
```

This is an operational implementation pattern rather than a Microsoft-required table definition.

---

# 64. Production Error Handling

Maintenance automation should never silently fail.

Example pattern:

```sql
BEGIN TRY

    ALTER INDEX IX_Example
    ON dbo.Example
    REORGANIZE;

END TRY

BEGIN CATCH

    SELECT
        ERROR_NUMBER() AS ErrorNumber,
        ERROR_SEVERITY() AS ErrorSeverity,
        ERROR_STATE() AS ErrorState,
        ERROR_PROCEDURE() AS ErrorProcedure,
        ERROR_LINE() AS ErrorLine,
        ERROR_MESSAGE() AS ErrorMessage;

END CATCH;
GO
```

Production jobs should capture:

```text
Database
Schema
Table
Index
Partition
Operation
Start time
End time
Duration
Before metrics
After metrics
Error number
Error message
```

---

# 65. Common Anti-Patterns

Avoid these approaches.

### Anti-Pattern 1

```text
Fragmentation > 30%
=
Always rebuild
```

Why:

Microsoft doesn't recommend universal fixed thresholds. ([Microsoft Learn][1])

---

### Anti-Pattern 2

```text
Rebuild every index every night.
```

Why:

Index maintenance is resource intensive and may provide little or no performance benefit. ([Microsoft Learn][1])

---

### Anti-Pattern 3

```text
REBUILD fixed performance,
therefore fragmentation was the problem.
```

Why:

The improvement might actually have come from refreshed statistics and query recompilation. ([Microsoft Learn][1])

---

### Anti-Pattern 4

```text
ONLINE = ON
means zero blocking.
```

Why:

Online operations still require locks during operation phases. ([Microsoft Learn][4])

---

### Anti-Pattern 5

```text
Set every index to
FILLFACTOR = 80.
```

Why:

Lower fill factor reduces page density. Microsoft recommends the default unless workload evidence justifies another value. ([Microsoft Learn][1])

---

### Anti-Pattern 6

```text
Rebuild index
+
UPDATE STATISTICS same index
immediately afterward
```

Why:

A rebuild already updates the associated index statistics. ([Microsoft Learn][1])

Other column statistics might be a separate consideration.

---

### Anti-Pattern 7

```text
REORGANIZE means statistics are refreshed.
```

Incorrect.

Microsoft states that `ALTER INDEX REORGANIZE` doesn't update statistics. ([Microsoft Learn][6])

---

### Anti-Pattern 8

```text
Shrink transaction log after every rebuild.
```

This causes unnecessary repeated growth and shrink activity.

Capacity planning is preferable.

---

# 66. Recommended Operational Workflow

```text
                  INDEX MAINTENANCE
                         |
                         v
                 Collect Metrics
                         |
          +--------------+--------------+
          |              |              |
     Fragmentation   Page Density    Page Count
          |              |              |
          +--------------+--------------+
                         |
                         v
                 Workload Analysis
                         |
          +--------------+--------------+
          |                             |
      Performance                    Healthy
       degraded                      workload
          |                             |
          v                             v
   Check Statistics                DO NOTHING
          |
          v
   Stats likely cause?
      /          \
    YES           NO
    |              |
    v              v
UPDATE STATS   Is index maintenance
                justified?
                 /     \
               NO       YES
               |         |
               v         v
          DO NOTHING   Choose lowest-cost
                       effective operation
                            |
                   +--------+--------+
                   |                 |
              REORGANIZE          REBUILD
                                     |
                            +--------+--------+
                            |                 |
                         ONLINE            OFFLINE
                            |
                         RESUMABLE?
                            |
                            v
                       Execute
                            |
                            v
                       Validate
                            |
                            v
                    Compare workload
                            |
                            v
                           END
```

---

# 67. DBA Runbook — Before Execution

Before maintenance:

* [ ] Confirm SQL Server instance.
* [ ] Confirm SQL Server 2025 edition and supported features.
* [ ] Confirm target database.
* [ ] Confirm database state.
* [ ] Confirm maintenance window.
* [ ] Capture fragmentation.
* [ ] Capture page density.
* [ ] Capture page count.
* [ ] Review index usage/workload relevance.
* [ ] Review statistics.
* [ ] Review transaction-log usage.
* [ ] Review `log_reuse_wait_desc`.
* [ ] Confirm log backups.
* [ ] Confirm free database storage.
* [ ] Confirm free log storage.
* [ ] Confirm `tempdb` capacity.
* [ ] Check active blocking.
* [ ] Check availability-replica impact where applicable.
* [ ] Verify online operation support.
* [ ] Verify resumable operation support.
* [ ] Select appropriate `MAXDOP`.
* [ ] Determine abort/pause procedure.

---

# 68. DBA Runbook — During Execution

Monitor:

* [ ] CPU.
* [ ] Storage I/O.
* [ ] Transaction-log usage.
* [ ] `tempdb`.
* [ ] Blocking.
* [ ] Waits.
* [ ] Application response time.
* [ ] Index-operation progress.
* [ ] Availability replica synchronization where applicable.
* [ ] Resumable operation state where applicable.

---

# 69. DBA Runbook — After Execution

Validate:

* [ ] Operation completed successfully.
* [ ] No paused resumable operation remains unexpectedly.
* [ ] Fragmentation after maintenance.
* [ ] Page density after maintenance.
* [ ] Statistics state.
* [ ] Transaction-log health.
* [ ] Database health.
* [ ] Application latency.
* [ ] Critical-query performance.
* [ ] Execution plans where relevant.
* [ ] SQL Agent job status.
* [ ] Maintenance history recorded.

---

# 70. Quick Command Reference

## Check Indexes

```sql
SELECT
    OBJECT_SCHEMA_NAME(ips.object_id),
    OBJECT_NAME(ips.object_id),
    i.name,
    ips.page_count,
    ips.avg_fragmentation_in_percent,
    ips.avg_page_space_used_in_percent
FROM sys.dm_db_index_physical_stats
(
    DB_ID(),
    NULL,
    NULL,
    NULL,
    'SAMPLED'
) AS ips
JOIN sys.indexes AS i
    ON ips.object_id = i.object_id
   AND ips.index_id = i.index_id
WHERE ips.index_id > 0;
```

## Reorganize

```sql
ALTER INDEX IX_Name
ON dbo.TableName
REORGANIZE;
```

## Rebuild

```sql
ALTER INDEX IX_Name
ON dbo.TableName
REBUILD;
```

## Online Rebuild

```sql
ALTER INDEX IX_Name
ON dbo.TableName
REBUILD
WITH
(
    ONLINE = ON
);
```

## Online Rebuild with Low-Priority Lock Wait

```sql
ALTER INDEX IX_Name
ON dbo.TableName
REBUILD
WITH
(
    ONLINE = ON
    (
        WAIT_AT_LOW_PRIORITY
        (
            MAX_DURATION = 5 MINUTES,
            ABORT_AFTER_WAIT = SELF
        )
    )
);
```

## Resumable Rebuild

```sql
ALTER INDEX IX_Name
ON dbo.TableName
REBUILD
WITH
(
    ONLINE = ON,
    RESUMABLE = ON,
    MAX_DURATION = 60 MINUTES,
    MAXDOP = 2
);
```

## Pause

```sql
ALTER INDEX IX_Name
ON dbo.TableName
PAUSE;
```

## Resume

```sql
ALTER INDEX IX_Name
ON dbo.TableName
RESUME;
```

## Abort

```sql
ALTER INDEX IX_Name
ON dbo.TableName
ABORT;
```

## Update Statistics

```sql
UPDATE STATISTICS dbo.TableName;
```

## Check Resumable Operations

```sql
SELECT *
FROM sys.index_resumable_operations;
```

---

# 71. Final Architecture Guidance

For SQL Server 2025, index maintenance should be treated as **performance engineering**, not housekeeping.

The old model was:

```text
Check fragmentation
       ↓
Apply fixed threshold
       ↓
REORGANIZE / REBUILD
```

A better SQL Server 2025 operational model is:

```text
              WORKLOAD
                  |
                  v
          Query Performance
                  |
        +---------+---------+
        |                   |
        v                   v
   Index Health        Statistics Health
        |                   |
        v                   v
 Fragmentation          Cardinality
 Page Density           Sampling
 Page Count             Data Changes
 Usage                  Plan Quality
        |                   |
        +---------+---------+
                  |
                  v
             Root Cause
                  |
                  v
       Lowest-Cost Effective Fix
                  |
      +-----------+-----------+
      |           |           |
      v           v           v
  DO NOTHING   UPDATE      REORGANIZE
               STATS
                              |
                              v
                           REBUILD
                              |
                 +------------+------------+
                 |                         |
               ONLINE                   OFFLINE
                 |
              RESUMABLE
                 |
                 v
              VALIDATE
                 |
                 v
         MEASURE BUSINESS RESULT
```

The most important operational principle is:

**Do not maintain an index merely because a number says it is fragmented. Maintain it when evidence shows that maintenance provides enough benefit to justify its CPU, I/O, locking, logging, storage, and operational cost.**

That principle directly reflects Microsoft's current index-maintenance guidance. ([Microsoft Learn][1])

---

# 72. Microsoft Official References

All references below are Microsoft documentation.

**Index maintenance strategy**

[Optimize Index Maintenance to Improve Query Performance and Reduce Resource Consumption — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/reorganize-and-rebuild-indexes?view=sql-server-ver17&utm_source=chatgpt.com)

**ALTER INDEX syntax**

[ALTER INDEX (Transact-SQL) — Microsoft Learn](https://learn.microsoft.com/en-us/sql/t-sql/statements/alter-index-transact-sql?view=sql-server-ver17&utm_source=chatgpt.com)

**Index fragmentation and physical statistics**

[sys.dm_db_index_physical_stats — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-db-index-physical-stats-transact-sql?view=sql-server-ver17&utm_source=chatgpt.com)

**Online index operations**

[Perform Index Operations Online — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/perform-index-operations-online?view=sql-server-ver17&utm_source=chatgpt.com)

**Online index restrictions and considerations**

[Guidelines for Online Index Operations — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/guidelines-for-online-index-operations?view=sql-server-ver17&utm_source=chatgpt.com)

**Statistics fundamentals**

[Statistics — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/statistics/statistics?view=sql-server-ver17&utm_source=chatgpt.com)

**UPDATE STATISTICS**

[UPDATE STATISTICS (Transact-SQL) — Microsoft Learn](https://learn.microsoft.com/en-us/sql/t-sql/statements/update-statistics-transact-sql?view=sql-server-ver17&utm_source=chatgpt.com)

**Index operational statistics**

[sys.dm_db_index_operational_stats — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-db-index-operational-stats-transact-sql?view=sql-server-ver17&utm_source=chatgpt.com)

**Columnstore architecture**

[Columnstore Indexes Overview — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/columnstore-indexes-overview?view=sql-server-ver17&utm_source=chatgpt.com)

**SQL Server 2025 columnstore changes**

[What's New in Columnstore Indexes — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/columnstore-indexes-what-s-new?view=sql-server-ver17&utm_source=chatgpt.com)

**AdventureWorks2025**

[AdventureWorks Sample Databases — Microsoft Learn](https://learn.microsoft.com/en-us/sql/samples/adventureworks-install-configure?view=sql-server-ver17&utm_source=chatgpt.com)

---

**Document End — SQL Server 2025 Index Rebuild and Reorganize Technical SOP**

[1]: https://learn.microsoft.com/ms-my/sql/relational-databases/indexes/reorganize-and-rebuild-indexes?view=sql-server-ver17&utm_source=chatgpt.com "Maintain Indexes Optimally to Improve Performance and Reduce Resource Utilization - SQL Server | Microsoft Learn"
[2]: https://learn.microsoft.com/ro-ro/sql/relational-databases/indexes/reorganize-and-rebuild-indexes?view=sql-server-2016&utm_source=chatgpt.com "Maintain Indexes Optimally to Improve Performance and Reduce Resource Utilization - SQL Server | Microsoft Learn"
[3]: https://learn.microsoft.com/en-us/sql/samples/adventureworks-install-configure?view=azuresqldb-mi-current&utm_source=chatgpt.com "AdventureWorks Sample Databases - SQL Server | Microsoft Learn"
[4]: https://learn.microsoft.com/en-us/sql/relational-databases/indexes/guidelines-for-online-index-operations?view=sql-server-ver17&utm_source=chatgpt.com "Guidelines for Online Index Operations - SQL Server | Microsoft Learn"
[5]: https://learn.microsoft.com/en-gb/sql/t-sql/statements/alter-index-transact-sql?view=sql-server-ver17&utm_source=chatgpt.com "ALTER INDEX (Transact-SQL) - SQL Server | Microsoft Learn"
[6]: https://learn.microsoft.com/en-us/sql/relational-databases/statistics/statistics?view=sql-server-ver17&utm_source=chatgpt.com "Statistics - SQL Server | Microsoft Learn"
[7]: https://learn.microsoft.com/th-th/sql/relational-databases/indexes/perform-index-operations-online?view=sql-server-ver16&utm_source=chatgpt.com "Perform index operations online - SQL Server | Microsoft Learn"
[8]: https://learn.microsoft.com/en-us/sql/relational-databases/indexes/columnstore-indexes-what-s-new?view=sql-server-ver17&utm_source=chatgpt.com "What's New in Columnstore Indexes - SQL Server | Microsoft Learn"
[9]: https://learn.microsoft.com/sv-se/sql/t-sql/statements/alter-index-transact-sql?view=sql-server-ver17&utm_source=chatgpt.com "ALTER INDEX (Transact-SQL) - SQL Server | Microsoft Learn"
[10]: https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-db-index-operational-stats-transact-sql?view=sql-server-ver17&utm_source=chatgpt.com "sys.dm_db_index_operational_stats (Transact-SQL) - SQL Server | Microsoft Learn"
[11]: https://learn.microsoft.com/en-us/sql/t-sql/statements/update-statistics-transact-sql?view=sql-server-ver17&utm_source=chatgpt.com "UPDATE STATISTICS (Transact-SQL) - SQL Server | Microsoft Learn"
