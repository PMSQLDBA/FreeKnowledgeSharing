# SQL Server 2025 Update Statistics

## Fundamentals to Advanced Technical SOP with AdventureWorks2025 Real-Time Scenarios

**Platform:** Microsoft SQL Server 2025 (17.x)
**Sample Database:** AdventureWorks2025
**Audience:** SQL Server DBAs, Database Engineers, Developers, Performance Engineers, Technical Architects
**Document Type:** Standard Operating Procedure (SOP)

---

## 1. Purpose

This SOP explains SQL Server query optimization statistics from fundamentals through advanced production troubleshooting.

The objective is not simply to learn how to execute:

```sql
UPDATE STATISTICS;
```

The objective is to understand:

* What SQL Server statistics are.
* Why the Query Optimizer needs statistics.
* How histograms and density information work.
* How statistics are created.
* How SQL Server automatically updates statistics.
* How to identify stale statistics.
* How to manually update statistics.
* When to use default sampling, `SAMPLE`, `FULLSCAN`, or `RESAMPLE`.
* How `PERSIST_SAMPLE_PERCENT` works.
* How statistics affect cardinality estimates and execution plans.
* The relationship between index maintenance and statistics maintenance.
* How `sp_updatestats` behaves.
* How to troubleshoot production performance problems caused by statistics.
* How to handle partitioned tables and incremental statistics.
* What SQL Server 2025 changes should be considered.
* How statistics behave with readable secondary replicas.
* How to build a practical statistics maintenance strategy.

Microsoft states that statistics contain information about the distribution of values in columns and are used by the Query Optimizer to estimate the cardinality, or number of rows, in query results.

**Microsoft Reference:**
[https://learn.microsoft.com/en-us/sql/relational-databases/statistics/statistics?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/statistics/statistics?view=sql-server-ver17)

---

# 2. Lab Environment

Use SQL Server 2025 (17.x) and Microsoft's AdventureWorks2025 OLTP sample database.

Validate the SQL Server version:

```sql
SELECT
    @@SERVERNAME AS ServerName,
    @@VERSION AS SQLServerVersion;
GO
```

Validate the database:

```sql
SELECT
    name,
    compatibility_level,
    is_auto_create_stats_on,
    is_auto_update_stats_on,
    is_auto_update_stats_async_on
FROM sys.databases
WHERE name = N'AdventureWorks2025';
GO
```

Switch to the database:

```sql
USE AdventureWorks2025;
GO
```

Microsoft provides AdventureWorks sample databases and recommends using the OLTP version that matches the SQL Server version for normal SQL Server examples.

**Microsoft References:**
[https://learn.microsoft.com/en-us/sql/samples/adventureworks-install-configure?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/samples/adventureworks-install-configure?view=sql-server-ver17)

[https://learn.microsoft.com/en-us/sql/sql-server/what-s-new-in-sql-server-2025?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/sql-server/what-s-new-in-sql-server-2025?view=sql-server-ver17)

---

# 3. What Are Statistics?

A statistic is an object containing information about the distribution of values in one or more table or indexed-view columns.

The SQL Server Query Optimizer uses this information when estimating how many rows different parts of a query will return.

Consider:

```sql
SELECT *
FROM Sales.SalesOrderHeader
WHERE CustomerID = 11000;
```

Before SQL Server decides whether to use:

* an index seek,
* an index scan,
* a table or clustered index scan,
* nested loops,
* hash join,
* merge join,
* parallel execution,

it needs to estimate how many rows satisfy:

```sql
CustomerID = 11000
```

Statistics provide information that helps SQL Server make that estimate.

```text
SQL Query
   |
   v
Query Optimizer
   |
   +---- Statistics
   |       |
   |       +---- Histogram
   |       +---- Density information
   |
   v
Cardinality Estimate
   |
   v
Cost Calculations
   |
   v
Execution Plan
```

Bad statistics can lead to bad cardinality estimates.

Bad estimates can then lead to inappropriate execution plans.

---

# 4. Statistics Are Not Indexes

This distinction is fundamental.

An **index** is a physical access structure used to locate rows efficiently.

A **statistics object** describes data distribution for the Query Optimizer.

Creating an index normally creates associated index statistics, but SQL Server can also maintain statistics that do not have an index.

Examples include:

* Index statistics
* Automatically created column statistics
* User-created statistics

List the statistics on `Sales.SalesOrderHeader`:

```sql
SELECT
    OBJECT_SCHEMA_NAME(s.object_id) AS SchemaName,
    OBJECT_NAME(s.object_id) AS TableName,
    s.stats_id,
    s.name AS StatisticsName,
    s.auto_created,
    s.user_created,
    s.no_recompute,
    s.has_filter,
    s.filter_definition,
    s.is_incremental,
    s.has_persisted_sample
FROM sys.stats AS s
WHERE s.object_id = OBJECT_ID(N'Sales.SalesOrderHeader')
ORDER BY s.stats_id;
GO
```

---

# 5. How SQL Server Creates Statistics

Statistics can come from several sources.

## 5.1 Statistics Created for Indexes

When SQL Server creates an index, it also creates statistics for the index key.

Example:

```sql
CREATE INDEX IX_SalesOrderHeader_OrderDate_Demo
ON Sales.SalesOrderHeader(OrderDate);
GO
```

Check it:

```sql
SELECT
    s.name,
    s.auto_created,
    s.user_created
FROM sys.stats AS s
WHERE s.object_id = OBJECT_ID(N'Sales.SalesOrderHeader')
  AND s.name = N'IX_SalesOrderHeader_OrderDate_Demo';
GO
```

---

## 5.2 Automatically Created Statistics

When:

```text
AUTO_CREATE_STATISTICS = ON
```

SQL Server can automatically create single-column statistics when the Query Optimizer determines they are useful.

Check the configuration:

```sql
SELECT
    name,
    is_auto_create_stats_on
FROM sys.databases
WHERE name = DB_NAME();
GO
```

Microsoft recommends leaving automatic statistics creation enabled in most environments.

---

## 5.3 User-Created Statistics

A DBA or developer can explicitly create statistics.

Example:

```sql
CREATE STATISTICS ST_SalesOrderHeader_OrderDate_CustomerID
ON Sales.SalesOrderHeader(OrderDate, CustomerID);
GO
```

Microsoft notes that the Query Optimizer already generates necessary statistics for many workloads, so additional statistics should be created for a specific reason.

**Microsoft Reference:**
[https://learn.microsoft.com/en-us/sql/t-sql/statements/create-statistics-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/t-sql/statements/create-statistics-transact-sql?view=sql-server-ver17)

---

# 6. Anatomy of a Statistics Object

A statistics object contains three important areas:

```text
Statistics Object
|
+-- Header
|
+-- Density Vector
|
+-- Histogram
```

Inspect them with:

```sql
DBCC SHOW_STATISTICS
(
    'Sales.SalesOrderHeader',
    'IX_SalesOrderHeader_OrderDate_Demo'
);
GO
```

Microsoft documents three primary result sets:

* Statistics header
* Density vector
* Histogram

**Microsoft Reference:**
[https://learn.microsoft.com/en-us/sql/t-sql/database-console-commands/dbcc-show-statistics-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/t-sql/database-console-commands/dbcc-show-statistics-transact-sql?view=sql-server-ver17)

---

# 7. Statistics Header

Execute:

```sql
DBCC SHOW_STATISTICS
(
    'Sales.SalesOrderHeader',
    'IX_SalesOrderHeader_OrderDate_Demo'
)
WITH STAT_HEADER;
GO
```

Important values include:

| Property                 | Meaning                                |
| ------------------------ | -------------------------------------- |
| Updated                  | Last statistics update                 |
| Rows                     | Approximate number of rows represented |
| Rows Sampled             | Number of rows sampled                 |
| Steps                    | Number of histogram steps              |
| Density                  | Density information                    |
| Average Key Length       | Average key size                       |
| Filter Expression        | Predicate for filtered statistics      |
| Unfiltered Rows          | Rows before filtering                  |
| Persisted Sample Percent | Persisted sampling percentage          |

If:

```text
Rows        = 31,465
Rows Sampled= 31,465
```

all rows were sampled.

If:

```text
Rows        = 50,000,000
Rows Sampled= 5,000,000
```

SQL Server used a sample.

---

# 8. Histogram Fundamentals

View only the histogram:

```sql
DBCC SHOW_STATISTICS
(
    'Sales.SalesOrderHeader',
    'IX_SalesOrderHeader_OrderDate_Demo'
)
WITH HISTOGRAM;
GO
```

Histogram columns include:

```text
RANGE_HI_KEY
RANGE_ROWS
EQ_ROWS
DISTINCT_RANGE_ROWS
AVG_RANGE_ROWS
```

### RANGE_HI_KEY

Upper-bound value for the histogram step.

### EQ_ROWS

Estimated number of rows equal to `RANGE_HI_KEY`.

### RANGE_ROWS

Estimated rows between the previous boundary and current boundary.

### DISTINCT_RANGE_ROWS

Estimated distinct values inside that range.

### AVG_RANGE_ROWS

Average rows for each distinct value within the range.

---

# 9. Histogram Is Built on the First Statistics Column

Suppose:

```sql
CREATE STATISTICS ST_OrderDate_Customer
ON Sales.SalesOrderHeader
(
    OrderDate,
    CustomerID
);
```

The histogram is built on:

```text
OrderDate
```

not independently on both columns.

The additional columns contribute density information.

Column order therefore matters when designing multi-column statistics.

---

# 10. Inspect Histogram Programmatically

SQL Server provides:

```sql
sys.dm_db_stats_histogram
```

Example:

```sql
DECLARE @StatsID int;

SELECT @StatsID = stats_id
FROM sys.stats
WHERE object_id = OBJECT_ID(N'Sales.SalesOrderHeader')
  AND name = N'IX_SalesOrderHeader_OrderDate_Demo';

SELECT *
FROM sys.dm_db_stats_histogram
(
    OBJECT_ID(N'Sales.SalesOrderHeader'),
    @StatsID
);
GO
```

**Microsoft Reference:**
[https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-db-stats-histogram-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-db-stats-histogram-transact-sql?view=sql-server-ver17)

---

# 11. Density Vector

Run:

```sql
DBCC SHOW_STATISTICS
(
    'Sales.SalesOrderHeader',
    'ST_SalesOrderHeader_OrderDate_CustomerID'
)
WITH DENSITY_VECTOR;
GO
```

Density information helps the optimizer estimate selectivity, especially for combinations of columns represented by the statistics object.

Conceptually:

```text
Lower density
    =
more distinct values
    =
higher selectivity
```

---

# 12. Why Statistics Become Stale

Statistics describe data at a point in time.

Suppose an order table contains:

```text
January    1,000,000 rows
February   1,200,000 rows
March      1,400,000 rows
```

Statistics are created.

Then the application loads:

```text
April      8,000,000 rows
```

The distribution has changed significantly.

If statistics do not reflect the newer distribution, the optimizer may estimate rows incorrectly.

Operations that can change data distribution include:

```sql
INSERT
UPDATE
DELETE
MERGE
```

**Microsoft Reference:**
[https://learn.microsoft.com/en-us/sql/relational-databases/statistics/statistics?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/statistics/statistics?view=sql-server-ver17)

---

# 13. Real-Time Scenario: Stale Statistics

Imagine AdventureWorks is a production e-commerce database.

This query normally executes quickly:

```sql
SELECT
    SalesOrderID,
    CustomerID,
    OrderDate,
    TotalDue
FROM Sales.SalesOrderHeader
WHERE OrderDate >= '2025-01-01';
```

After a large ETL load, the plan shows:

```text
Actual Rows    = 3,000,000
Estimated Rows = 25,000
```

That estimation error can affect:

```text
Join choice
Memory grant
Parallelism
Access method
Join order
Sort/hash sizing
```

Troubleshooting flow:

```text
Query suddenly slow
      |
      v
Inspect actual execution plan
      |
      v
Compare Estimated Rows vs Actual Rows
      |
      v
Inspect statistics
      |
      v
Check last update + modification counter
      |
      v
Update relevant statistics
      |
      v
Retest query
```

---

# 14. AUTO_UPDATE_STATISTICS

Check:

```sql
SELECT
    name,
    is_auto_update_stats_on
FROM sys.databases
WHERE name = DB_NAME();
GO
```

Enable it if needed:

```sql
ALTER DATABASE AdventureWorks2025
SET AUTO_UPDATE_STATISTICS ON;
GO
```

When enabled, SQL Server determines when statistics may be out of date and updates them when required.

**Microsoft Reference:**
[https://learn.microsoft.com/en-us/sql/t-sql/statements/alter-database-transact-sql-set-options?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/t-sql/statements/alter-database-transact-sql-set-options?view=sql-server-ver17)

---

# 15. Synchronous vs Asynchronous Auto Statistics Updates

Check:

```sql
SELECT
    name,
    is_auto_update_stats_on,
    is_auto_update_stats_async_on
FROM sys.databases
WHERE name = DB_NAME();
GO
```

When:

```text
AUTO_UPDATE_STATISTICS_ASYNC = OFF
```

a query may wait for the statistics update before compilation continues.

When:

```text
AUTO_UPDATE_STATISTICS_ASYNC = ON
```

the query can compile with existing statistics while the update occurs asynchronously.

Enable:

```sql
ALTER DATABASE AdventureWorks2025
SET AUTO_UPDATE_STATISTICS_ASYNC ON;
GO
```

Choose this based on workload behavior, not simply because asynchronous sounds faster.

---

# 16. ASYNC_STATS_UPDATE_WAIT_AT_LOW_PRIORITY

Check:

```sql
SELECT
    name,
    value,
    value_for_secondary
FROM sys.database_scoped_configurations
WHERE name = N'ASYNC_STATS_UPDATE_WAIT_AT_LOW_PRIORITY';
GO
```

Enable:

```sql
ALTER DATABASE SCOPED CONFIGURATION
SET ASYNC_STATS_UPDATE_WAIT_AT_LOW_PRIORITY = ON;
GO
```

This option is designed to reduce blocking or concurrency impact associated with asynchronous statistics updates.

**Microsoft Reference:**
[https://learn.microsoft.com/en-us/sql/t-sql/statements/alter-database-scoped-configuration-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/t-sql/statements/alter-database-scoped-configuration-transact-sql?view=sql-server-ver17)

---

# 17. Find Last Statistics Update

Using `STATS_DATE`:

```sql
SELECT
    s.name AS StatisticsName,
    STATS_DATE(s.object_id, s.stats_id) AS LastUpdated
FROM sys.stats AS s
WHERE s.object_id = OBJECT_ID(N'Sales.SalesOrderHeader')
ORDER BY LastUpdated;
GO
```

**Microsoft Reference:**
[https://learn.microsoft.com/en-us/sql/t-sql/functions/stats-date-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/t-sql/functions/stats-date-transact-sql?view=sql-server-ver17)

---

# 18. sys.dm_db_stats_properties

This DMF is highly useful for operational troubleshooting.

```sql
SELECT
    OBJECT_SCHEMA_NAME(s.object_id) AS SchemaName,
    OBJECT_NAME(s.object_id) AS TableName,
    s.name AS StatisticsName,
    sp.last_updated,
    sp.rows,
    sp.rows_sampled,
    sp.steps,
    sp.unfiltered_rows,
    sp.modification_counter,
    sp.persisted_sample_percent
FROM sys.stats AS s
CROSS APPLY sys.dm_db_stats_properties
(
    s.object_id,
    s.stats_id
) AS sp
WHERE s.object_id = OBJECT_ID(N'Sales.SalesOrderHeader')
ORDER BY sp.last_updated;
GO
```

Important columns:

```text
last_updated
rows
rows_sampled
steps
unfiltered_rows
modification_counter
persisted_sample_percent
```

**Microsoft Reference:**
[https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-db-stats-properties-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-db-stats-properties-transact-sql?view=sql-server-ver17)

---

# 19. DBA Statistics Health Report

```sql
SELECT
    SCHEMA_NAME(o.schema_id) AS SchemaName,
    o.name AS TableName,
    s.name AS StatisticsName,
    s.auto_created,
    s.user_created,
    s.no_recompute,
    s.has_filter,
    s.is_incremental,
    s.has_persisted_sample,
    sp.last_updated,
    sp.rows,
    sp.rows_sampled,
    sp.steps,
    sp.modification_counter,
    sp.persisted_sample_percent
FROM sys.objects AS o
JOIN sys.stats AS s
    ON o.object_id = s.object_id
OUTER APPLY sys.dm_db_stats_properties
(
    s.object_id,
    s.stats_id
) AS sp
WHERE o.type = 'U'
ORDER BY
    sp.modification_counter DESC,
    sp.last_updated;
GO
```

---

# 20. UPDATE STATISTICS Syntax

Update all statistics on a table:

```sql
UPDATE STATISTICS Sales.SalesOrderHeader;
GO
```

Update one statistics object:

```sql
UPDATE STATISTICS Sales.SalesOrderHeader
    IX_SalesOrderHeader_OrderDate_Demo;
GO
```

**Microsoft Reference:**
[https://learn.microsoft.com/en-us/sql/t-sql/statements/update-statistics-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/t-sql/statements/update-statistics-transact-sql?view=sql-server-ver17)

---

# 21. Default Sampling

```sql
UPDATE STATISTICS Sales.SalesOrderHeader
    IX_SalesOrderHeader_OrderDate_Demo;
GO
```

If you do not specify:

```text
SAMPLE
FULLSCAN
RESAMPLE
```

SQL Server chooses the sampling size.

For many workloads, this is appropriate.

---

# 22. FULLSCAN

```sql
UPDATE STATISTICS Sales.SalesOrderHeader
    IX_SalesOrderHeader_OrderDate_Demo
WITH FULLSCAN;
GO
```

`FULLSCAN` reads all rows for statistics generation.

Potential impact:

```text
More I/O
More CPU
Longer maintenance
Higher resource usage
```

Use it when testing or workload evidence justifies it.

---

# 23. SAMPLE

Example:

```sql
UPDATE STATISTICS Sales.SalesOrderHeader
    IX_SalesOrderHeader_OrderDate_Demo
WITH SAMPLE 50 PERCENT;
GO
```

Or:

```sql
UPDATE STATISTICS Sales.SalesOrderHeader
    IX_SalesOrderHeader_OrderDate_Demo
WITH SAMPLE 10000 ROWS;
GO
```

Sampling can reduce maintenance cost on very large tables.

---

# 24. RESAMPLE

```sql
UPDATE STATISTICS Sales.SalesOrderHeader
    IX_SalesOrderHeader_OrderDate_Demo
WITH RESAMPLE;
GO
```

`RESAMPLE` uses the sampling rate from the most recent statistics update.

---

# 25. PERSIST_SAMPLE_PERCENT

```sql
UPDATE STATISTICS Sales.SalesOrderHeader
    IX_SalesOrderHeader_OrderDate_Demo
WITH
    SAMPLE 75 PERCENT,
    PERSIST_SAMPLE_PERCENT = ON;
GO
```

Verify:

```sql
SELECT
    s.name,
    s.has_persisted_sample,
    sp.persisted_sample_percent
FROM sys.stats AS s
CROSS APPLY sys.dm_db_stats_properties
(
    s.object_id,
    s.stats_id
) AS sp
WHERE s.object_id = OBJECT_ID(N'Sales.SalesOrderHeader')
  AND s.name = N'IX_SalesOrderHeader_OrderDate_Demo';
GO
```

**Microsoft Reference:**
[https://learn.microsoft.com/en-us/sql/t-sql/statements/update-statistics-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/t-sql/statements/update-statistics-transact-sql?view=sql-server-ver17)

---

# 26. sp_updatestats

```sql
USE AdventureWorks2025;
GO

EXEC sys.sp_updatestats;
GO
```

`sp_updatestats` updates statistics throughout the current database.

Do not interpret it as:

```text
FULLSCAN every statistic
```

**Microsoft Reference:**
[https://learn.microsoft.com/en-us/sql/relational-databases/system-stored-procedures/sp-updatestats-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/system-stored-procedures/sp-updatestats-transact-sql?view=sql-server-ver17)

---

# 27. Index Rebuild vs Statistics Update

Rebuilding an index updates the statistics associated with that index.

However, it does not automatically refresh every independent statistics object on the table.

Examples:

```text
Clustered index statistics
Nonclustered index statistics
Auto-created statistics
User-created statistics
```

---

# 28. Index Reorganize vs Statistics

Index reorganize does not update statistics.

```sql
ALTER INDEX IX_Name
ON dbo.TableName
REORGANIZE;
```

Therefore:

```text
REORGANIZE
    !=
UPDATE STATISTICS
```

**Microsoft Reference:**
[https://learn.microsoft.com/en-us/sql/relational-databases/indexes/reorganize-and-rebuild-indexes?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/reorganize-and-rebuild-indexes?view=sql-server-ver17)

---

# 29. Index Fragmentation and Stale Statistics Are Different Problems

```text
Index fragmentation
        !=
Stale statistics
```

A system can have:

```text
Low fragmentation + stale statistics
```

or:

```text
High fragmentation + current statistics
```

Troubleshoot them separately.

---

# 30. Real-Time Scenario 1 — Query Becomes Slow After Bulk Load

### Situation

Before load:

```text
SalesOrderHeader = 5 million rows
```

After load:

```text
SalesOrderHeader = 8 million rows
```

A reporting query becomes much slower.

### Step 1

```sql
SELECT
    s.name,
    sp.last_updated,
    sp.rows,
    sp.rows_sampled,
    sp.modification_counter
FROM sys.stats AS s
CROSS APPLY sys.dm_db_stats_properties
(
    s.object_id,
    s.stats_id
) AS sp
WHERE s.object_id = OBJECT_ID(N'Sales.SalesOrderHeader')
ORDER BY sp.modification_counter DESC;
GO
```

### Step 2

Inspect estimated rows versus actual rows.

### Step 3

Update the relevant statistic:

```sql
UPDATE STATISTICS Sales.SalesOrderHeader
    IX_SalesOrderHeader_OrderDate_Demo
WITH FULLSCAN;
GO
```

### Step 4

Retest:

```text
Execution time
CPU
Logical reads
Estimated rows
Actual rows
Join strategy
Memory grant
```

---

# 31. Real-Time Scenario 2 — Ascending Date Column

```sql
SELECT *
FROM Sales.SalesOrderHeader
WHERE OrderDate >= '2025-07-01';
```

If recent rows were loaded after the previous statistics update, the histogram may not represent the newest range well enough.

Recommended checks:

1. Statistics last update.
2. Modification counter.
3. Histogram boundaries.
4. Estimated versus actual rows.
5. Query plan before and after targeted statistics update.

---

# 32. Real-Time Scenario 3 — Skewed Data

Suppose:

```text
Status = Completed    95%
Status = Pending       4%
Status = Failed        1%
```

These predicates can have very different selectivity:

```sql
WHERE Status = 'Completed'
```

```sql
WHERE Status = 'Failed'
```

Accurate statistics help the optimizer understand this distribution.

---

# 33. Real-Time Scenario 4 — FULLSCAN Improves Estimates

Before:

```text
Estimated Rows = 10
Actual Rows    = 200,000
```

After:

```sql
UPDATE STATISTICS dbo.LargeOrderTable
    ST_OrderStatus
WITH FULLSCAN;
```

the estimate becomes much closer.

Possible long-term actions:

```text
Persist a higher sample percentage
Use targeted FULLSCAN
Create better targeted statistics
Review query predicates
Review index/statistics design
```

---

# 34. Real-Time Scenario 5 — Statistics Updated but Query Still Slow

If:

```sql
UPDATE STATISTICS dbo.TableName WITH FULLSCAN;
```

does not fix the query, continue troubleshooting.

Potential causes:

```text
Missing indexes
Poor index choice
Parameter sensitivity
Blocking
Memory grant issues
Large scans
Non-SARGable predicates
Implicit conversions
Data skew
Query design
Plan forcing
Resource contention
```

---

# 35. Statistics and Query Recompilation

Updating statistics can cause affected query plans to be recompiled.

Conceptually:

```text
Old cached plan
      |
      v
Statistics updated
      |
      v
Plan recompilation
      |
      v
New optimization
      |
      v
Potentially different execution plan
```

Updating statistics too frequently can create unnecessary recompilation overhead.

**Microsoft Reference:**
[https://learn.microsoft.com/en-us/sql/relational-databases/statistics/update-statistics?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/statistics/update-statistics?view=sql-server-ver17)

---

# 36. Evidence-Based Statistics Maintenance

Avoid blindly running:

```sql
EXEC sys.sp_updatestats;
```

or:

```sql
UPDATE STATISTICS dbo.EveryTable WITH FULLSCAN;
```

without evidence.

Better process:

```text
Observe
   |
   v
Measure modifications
   |
   v
Identify important statistics
   |
   v
Check estimates
   |
   v
Update where justified
   |
   v
Measure results
```

---

# 37. Identify Highly Modified Statistics

```sql
SELECT
    SCHEMA_NAME(o.schema_id) AS SchemaName,
    o.name AS TableName,
    s.name AS StatisticsName,
    sp.last_updated,
    sp.rows,
    sp.rows_sampled,
    sp.modification_counter,
    CAST
    (
        100.0 * sp.modification_counter /
        NULLIF(sp.rows, 0)
        AS decimal(10,2)
    ) AS ModificationPercent
FROM sys.objects AS o
JOIN sys.stats AS s
    ON o.object_id = s.object_id
CROSS APPLY sys.dm_db_stats_properties
(
    s.object_id,
    s.stats_id
) AS sp
WHERE o.type = 'U'
  AND sp.rows > 0
ORDER BY ModificationPercent DESC;
GO
```

Use this for prioritization, not as an automatic update rule.

---

# 38. NORECOMPUTE

```sql
UPDATE STATISTICS Sales.SalesOrderHeader
    IX_SalesOrderHeader_OrderDate_Demo
WITH FULLSCAN, NORECOMPUTE;
GO
```

Check:

```sql
SELECT
    name,
    no_recompute
FROM sys.stats
WHERE object_id = OBJECT_ID(N'Sales.SalesOrderHeader');
GO
```

Use `NORECOMPUTE` carefully.

---

# 39. Filtered Statistics

```sql
CREATE STATISTICS ST_SalesOrderHeader_HighValue
ON Sales.SalesOrderHeader(TotalDue)
WHERE TotalDue >= 10000;
GO
```

Check:

```sql
SELECT
    name,
    has_filter,
    filter_definition
FROM sys.stats
WHERE object_id = OBJECT_ID(N'Sales.SalesOrderHeader')
  AND has_filter = 1;
GO
```

Filtered statistics can help when a workload frequently accesses a selective subset of skewed data.

---

# 40. Multi-Column Statistics

```sql
CREATE STATISTICS ST_Customer_OrderDate
ON Sales.SalesOrderHeader
(
    CustomerID,
    OrderDate
);
GO
```

Remember:

```text
Histogram -> first statistics column
Density   -> additional column-combination information
```

Column order matters.

---

# 41. Partitioned Tables and Incremental Statistics

Check incremental statistics:

```sql
SELECT
    name,
    is_incremental
FROM sys.stats
WHERE object_id = OBJECT_ID(N'dbo.PartitionedOrders');
GO
```

Inspect partition-level properties:

```sql
SELECT *
FROM sys.dm_db_incremental_stats_properties
(
    OBJECT_ID(N'dbo.PartitionedOrders'),
    1
);
GO
```

**Microsoft Reference:**
[https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-db-incremental-stats-properties-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-db-incremental-stats-properties-transact-sql?view=sql-server-ver17)

---

# 42. Incremental Statistics Limitations

Incremental statistics are not supported in every scenario.

Always verify support when working with:

* non-partition-aligned indexes,
* filtered indexes,
* views,
* read-only scenarios,
* internal tables,
* spatial indexes,
* XML indexes,
* readable secondary configurations.

**Microsoft Reference:**
[https://learn.microsoft.com/en-us/sql/t-sql/statements/create-index-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/t-sql/statements/create-index-transact-sql?view=sql-server-ver17)

---

# 43. SQL Server 2025 Readable Secondary Statistics

SQL Server 2025 includes improvements around statistics for readable secondary replicas.

Microsoft documents persisted statistics for readable secondaries and configuration related to temporary statistics creation.

Check:

```sql
SELECT
    name,
    value,
    value_for_secondary
FROM sys.database_scoped_configurations
WHERE name = N'READABLE_SECONDARY_TEMPORARY_STATS_AUTO_CREATE';
GO
```

This is important in Always On environments where read-only reporting workloads run on secondary replicas.

**Microsoft References:**
[https://learn.microsoft.com/en-us/sql/relational-databases/performance/persisted-stats-secondary-replicas?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/performance/persisted-stats-secondary-replicas?view=sql-server-ver17)

[https://learn.microsoft.com/en-us/sql/t-sql/statements/alter-database-scoped-configuration-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/t-sql/statements/alter-database-scoped-configuration-transact-sql?view=sql-server-ver17)

---

# 44. Production Troubleshooting Workflow

```text
1. Confirm performance regression
        |
        v
2. Capture actual execution plan
        |
        v
3. Compare estimated vs actual rows
        |
        v
4. Identify relevant statistics
        |
        v
5. Check last_updated
        |
        v
6. Check rows / rows_sampled
        |
        v
7. Check modification_counter
        |
        v
8. Inspect histogram if needed
        |
        v
9. Update targeted statistics
        |
        v
10. Retest
        |
        v
11. Compare duration, CPU, reads, estimates
        |
        v
12. Define permanent strategy
```

---

# 45. AdventureWorks2025 End-to-End Lab

## Step 1 — Select Database

```sql
USE AdventureWorks2025;
GO
```

## Step 2 — Inspect Configuration

```sql
SELECT
    name,
    compatibility_level,
    is_auto_create_stats_on,
    is_auto_update_stats_on,
    is_auto_update_stats_async_on
FROM sys.databases
WHERE database_id = DB_ID();
GO
```

## Step 3 — List Statistics

```sql
SELECT
    s.stats_id,
    s.name,
    s.auto_created,
    s.user_created,
    s.no_recompute,
    s.has_filter,
    s.is_incremental,
    s.has_persisted_sample
FROM sys.stats AS s
WHERE s.object_id = OBJECT_ID(N'Sales.SalesOrderHeader')
ORDER BY s.stats_id;
GO
```

## Step 4 — Create Lab Statistics

```sql
CREATE STATISTICS ST_Lab_OrderDate_Customer
ON Sales.SalesOrderHeader
(
    OrderDate,
    CustomerID
);
GO
```

## Step 5 — Inspect

```sql
DBCC SHOW_STATISTICS
(
    'Sales.SalesOrderHeader',
    'ST_Lab_OrderDate_Customer'
);
GO
```

## Step 6 — Query Statistics Properties

```sql
DECLARE @StatsID int;

SELECT @StatsID = stats_id
FROM sys.stats
WHERE object_id = OBJECT_ID(N'Sales.SalesOrderHeader')
  AND name = N'ST_Lab_OrderDate_Customer';

SELECT *
FROM sys.dm_db_stats_properties
(
    OBJECT_ID(N'Sales.SalesOrderHeader'),
    @StatsID
);
GO
```

## Step 7 — Default Sampling

```sql
UPDATE STATISTICS Sales.SalesOrderHeader
    ST_Lab_OrderDate_Customer;
GO
```

## Step 8 — FULLSCAN

```sql
UPDATE STATISTICS Sales.SalesOrderHeader
    ST_Lab_OrderDate_Customer
WITH FULLSCAN;
GO
```

## Step 9 — Persisted Sample

```sql
UPDATE STATISTICS Sales.SalesOrderHeader
    ST_Lab_OrderDate_Customer
WITH
    SAMPLE 75 PERCENT,
    PERSIST_SAMPLE_PERCENT = ON;
GO
```

## Step 10 — Verify

```sql
SELECT
    s.name,
    sp.last_updated,
    sp.rows,
    sp.rows_sampled,
    sp.modification_counter,
    sp.persisted_sample_percent
FROM sys.stats AS s
CROSS APPLY sys.dm_db_stats_properties
(
    s.object_id,
    s.stats_id
) AS sp
WHERE s.object_id = OBJECT_ID(N'Sales.SalesOrderHeader')
  AND s.name = N'ST_Lab_OrderDate_Customer';
GO
```

## Step 11 — Inspect Histogram

```sql
SELECT *
FROM sys.dm_db_stats_histogram
(
    OBJECT_ID(N'Sales.SalesOrderHeader'),
    @StatsID
);
GO
```

## Step 12 — Cleanup

```sql
DROP STATISTICS
    Sales.SalesOrderHeader.ST_Lab_OrderDate_Customer;
GO
```

---

# 46. Production Statistics Diagnostic Query

```sql
SELECT
    DB_NAME() AS DatabaseName,
    SCHEMA_NAME(o.schema_id) AS SchemaName,
    o.name AS TableName,
    s.name AS StatisticsName,

    CASE
        WHEN s.auto_created = 1 THEN 'Auto Created'
        WHEN s.user_created = 1 THEN 'User Created'
        ELSE 'Index Statistics'
    END AS StatisticsType,

    s.no_recompute,
    s.has_filter,
    s.filter_definition,
    s.is_incremental,
    s.has_persisted_sample,

    sp.last_updated,
    sp.rows,
    sp.rows_sampled,
    sp.steps,
    sp.unfiltered_rows,
    sp.modification_counter,
    sp.persisted_sample_percent,

    CAST
    (
        CASE
            WHEN sp.rows > 0
            THEN 100.0 * sp.modification_counter / sp.rows
        END
        AS decimal(10,2)
    ) AS ModificationPercent

FROM sys.objects AS o
JOIN sys.stats AS s
    ON o.object_id = s.object_id
OUTER APPLY sys.dm_db_stats_properties
(
    s.object_id,
    s.stats_id
) AS sp
WHERE o.type = 'U'
ORDER BY
    ModificationPercent DESC,
    sp.modification_counter DESC;
GO
```

---

# 47. Recommended Production Decision Matrix

| Scenario                              | Recommended Action                                          |
| ------------------------------------- | ----------------------------------------------------------- |
| Normal OLTP workload                  | Keep automatic statistics enabled                           |
| Small/moderate table                  | Default auto-update/default sampling is normally sufficient |
| Large table with stable estimates     | Avoid unnecessary `FULLSCAN`                                |
| Large data load                       | Check relevant statistics after load                        |
| Estimated-vs-actual row mismatch      | Inspect relevant statistics and histogram                   |
| Known poor sample                     | Test higher sampling                                        |
| Repeated need for fixed sampling      | Consider `PERSIST_SAMPLE_PERCENT`                           |
| Critical skewed statistic             | Consider targeted `FULLSCAN`                                |
| Index reorganized                     | Statistics were not updated                                 |
| Index rebuilt                         | Associated index statistics are updated                     |
| Auto/user statistics stale            | Update separately when needed                               |
| Large partitioned table               | Evaluate incremental statistics                             |
| Async stats concurrency issue         | Evaluate `ASYNC_STATS_UPDATE_WAIT_AT_LOW_PRIORITY`          |
| SQL Server 2025 readable secondary    | Review secondary statistics configuration                   |
| Query remains slow after stats update | Continue root-cause analysis                                |

---

# 48. What Not to Do

Do not disable automatic statistics casually.

```sql
ALTER DATABASE AdventureWorks2025
SET AUTO_UPDATE_STATISTICS OFF;
```

Do not run database-wide `FULLSCAN` without evidence.

Do not treat `REORGANIZE` as statistics maintenance.

Do not assume an index rebuild updates every independent statistic.

Do not update statistics just because the last update date looks old.

Do not use modification percentage as the only maintenance rule.

---

# 49. Recommended DBA SOP

## Daily

Review critical regressions and high-change objects.

```sql
SELECT
    SCHEMA_NAME(o.schema_id) AS SchemaName,
    o.name AS TableName,
    s.name AS StatisticsName,
    sp.last_updated,
    sp.rows,
    sp.rows_sampled,
    sp.modification_counter
FROM sys.objects AS o
JOIN sys.stats AS s
    ON o.object_id = s.object_id
CROSS APPLY sys.dm_db_stats_properties
(
    s.object_id,
    s.stats_id
) AS sp
WHERE o.type = 'U'
ORDER BY sp.modification_counter DESC;
GO
```

## After Large ETL or Bulk Loads

Review:

```text
Rows
Rows sampled
Modification counter
Statistics update time
Estimated rows
Actual rows
```

Then update only the statistics that need attention.

## Weekly Review

Review:

```text
Critical statistics
Large tables
Highly modified tables
Persisted sampling
NORECOMPUTE statistics
Filtered statistics
Incremental statistics
Query regressions
```

---

# 50. Advanced Troubleshooting Checklist

* [ ] Is `AUTO_CREATE_STATISTICS` enabled?
* [ ] Is `AUTO_UPDATE_STATISTICS` enabled?
* [ ] Is asynchronous auto-update enabled?
* [ ] When was the relevant statistic last updated?
* [ ] How many rows does it represent?
* [ ] How many rows were sampled?
* [ ] What is the modification counter?
* [ ] Is it auto-created, user-created, or index-based?
* [ ] Does it have `NORECOMPUTE`?
* [ ] Is it filtered?
* [ ] Is it incremental?
* [ ] Does it use a persisted sample percentage?
* [ ] Does the histogram cover the important leading column?
* [ ] Is the data skewed?
* [ ] Are actual and estimated rows far apart?
* [ ] Was there a recent ETL or bulk load?
* [ ] Was the index rebuilt or only reorganized?
* [ ] Does targeted `UPDATE STATISTICS` improve the estimate?
* [ ] Does `FULLSCAN` materially improve the estimate?
* [ ] Is another issue such as blocking, indexing, parameter sensitivity, or memory grant pressure involved?

---

# 51. SQL Server 2025 Architecture Takeaways

1. Statistics are core inputs to the Query Optimizer.
2. Statistics help estimate cardinality; they do not physically retrieve rows.
3. Histograms are based on the first statistics key column.
4. Statistics can become stale when data distribution changes.
5. Automatic statistics should normally remain enabled.
6. `FULLSCAN` is not always the right production choice.
7. `sys.dm_db_stats_properties` is one of the most useful statistics troubleshooting tools.
8. Index fragmentation and stale statistics are different problems.
9. `REORGANIZE` does not update statistics.
10. Index rebuild updates statistics associated with the rebuilt index.
11. `PERSIST_SAMPLE_PERCENT` can help when a specific sampling rate is proven useful.
12. Incremental statistics can help on supported partitioned tables.
13. SQL Server 2025 introduces important readable-secondary statistics enhancements.
14. Statistics maintenance should be based on evidence, not blanket scheduling rules.

---

# 52. Final Production Workflow

```text
                   SQL Query Slow
                         |
                         v
                 Check Execution Plan
                         |
                         v
              Estimated Rows vs Actual
                         |
               +---------+---------+
               |                   |
          Estimates OK        Estimates Bad
               |                   |
               v                   v
      Investigate other       Identify relevant
      performance areas         statistics
                                   |
                                   v
                         dm_db_stats_properties
                                   |
                         +---------+---------+
                         |                   |
                   Stats Healthy       Stats Suspect
                         |                   |
                         v                   v
                 Continue query       Inspect histogram
                 investigation              |
                                             v
                                      Update targeted
                                        statistics
                                             |
                                             v
                                         Retest
                                             |
                                  +----------+----------+
                                  |                     |
                              Improved             Not Improved
                                  |                     |
                                  v                     v
                           Define permanent      Continue root-
                           stats strategy        cause analysis
```

The key production principle is:

> **Do not update statistics simply because a schedule says they are old. Update them when workload behavior, data change, sampling quality, and execution-plan evidence show that an update is useful.**

---

# 53. Microsoft Official References

**Statistics Fundamentals**
[https://learn.microsoft.com/en-us/sql/relational-databases/statistics/statistics?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/statistics/statistics?view=sql-server-ver17)

**Update Statistics Overview**
[https://learn.microsoft.com/en-us/sql/relational-databases/statistics/update-statistics?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/statistics/update-statistics?view=sql-server-ver17)

**UPDATE STATISTICS**
[https://learn.microsoft.com/en-us/sql/t-sql/statements/update-statistics-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/t-sql/statements/update-statistics-transact-sql?view=sql-server-ver17)

**CREATE STATISTICS**
[https://learn.microsoft.com/en-us/sql/t-sql/statements/create-statistics-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/t-sql/statements/create-statistics-transact-sql?view=sql-server-ver17)

**View Statistics Properties**
[https://learn.microsoft.com/en-us/sql/relational-databases/statistics/view-statistics-properties?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/statistics/view-statistics-properties?view=sql-server-ver17)

**DBCC SHOW_STATISTICS**
[https://learn.microsoft.com/en-us/sql/t-sql/database-console-commands/dbcc-show-statistics-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/t-sql/database-console-commands/dbcc-show-statistics-transact-sql?view=sql-server-ver17)

**sys.dm_db_stats_properties**
[https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-db-stats-properties-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-db-stats-properties-transact-sql?view=sql-server-ver17)

**sys.dm_db_stats_histogram**
[https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-db-stats-histogram-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-db-stats-histogram-transact-sql?view=sql-server-ver17)

**STATS_DATE**
[https://learn.microsoft.com/en-us/sql/t-sql/functions/stats-date-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/t-sql/functions/stats-date-transact-sql?view=sql-server-ver17)

**sys.stats Catalog View**
[https://learn.microsoft.com/en-us/sql/relational-databases/system-catalog-views/sys-stats-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/system-catalog-views/sys-stats-transact-sql?view=sql-server-ver17)

**ALTER DATABASE SET Options**
[https://learn.microsoft.com/en-us/sql/t-sql/statements/alter-database-transact-sql-set-options?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/t-sql/statements/alter-database-transact-sql-set-options?view=sql-server-ver17)

**ALTER DATABASE SCOPED CONFIGURATION**
[https://learn.microsoft.com/en-us/sql/t-sql/statements/alter-database-scoped-configuration-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/t-sql/statements/alter-database-scoped-configuration-transact-sql?view=sql-server-ver17)

**sp_updatestats**
[https://learn.microsoft.com/en-us/sql/relational-databases/system-stored-procedures/sp-updatestats-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/system-stored-procedures/sp-updatestats-transact-sql?view=sql-server-ver17)

**Index Reorganize and Rebuild**
[https://learn.microsoft.com/en-us/sql/relational-databases/indexes/reorganize-and-rebuild-indexes?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/reorganize-and-rebuild-indexes?view=sql-server-ver17)

**Incremental Statistics Properties**
[https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-db-incremental-stats-properties-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-db-incremental-stats-properties-transact-sql?view=sql-server-ver17)

**Partitioned Tables and Indexes**
[https://learn.microsoft.com/en-us/sql/relational-databases/partitions/partitioned-tables-and-indexes?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/partitions/partitioned-tables-and-indexes?view=sql-server-ver17)

**CREATE INDEX**
[https://learn.microsoft.com/en-us/sql/t-sql/statements/create-index-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/t-sql/statements/create-index-transact-sql?view=sql-server-ver17)

**SQL Server 2025 What's New**
[https://learn.microsoft.com/en-us/sql/sql-server/what-s-new-in-sql-server-2025?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/sql-server/what-s-new-in-sql-server-2025?view=sql-server-ver17)

**Persisted Statistics for Readable Secondary Replicas**
[https://learn.microsoft.com/en-us/sql/relational-databases/performance/persisted-stats-secondary-replicas?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/performance/persisted-stats-secondary-replicas?view=sql-server-ver17)

**AdventureWorks Sample Databases**
[https://learn.microsoft.com/en-us/sql/samples/adventureworks-install-configure?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/samples/adventureworks-install-configure?view=sql-server-ver17)

---

## Conclusion

A sustainable SQL Server statistics strategy is not:

```text
FULLSCAN everything every night
```

It is:

```text
Automatic Statistics
        +
Workload Monitoring
        +
Cardinality Estimate Analysis
        +
Modification Tracking
        +
Targeted Statistics Maintenance
        +
Appropriate Sampling
        +
Partition-Aware Maintenance
        +
SQL Server 2025 Secondary-Replica Awareness
        =
Sustainable Statistics Management
```

For production systems, start with Microsoft-supported automatic statistics behavior, monitor the workload, identify exceptions, and apply targeted manual maintenance only where evidence supports it.

All reference URLs above are clean Microsoft Learn links. There is no `chatgpt.com` tracking parameter in any URL.
