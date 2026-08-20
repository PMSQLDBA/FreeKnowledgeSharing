# Technical SOP — SQL Server 2025 Parameter Sensitive Plan Optimization, Intelligent Query Processing, Query Store, and Performance Features

**Platform:** Microsoft SQL Server 2025 (17.x)

**Primary lab database:** AdventureWorks sample database

**Target compatibility level:** `170`

**Audience:** SQL Server DBAs, Database Engineers, Developers, Performance Engineers, Technical Architects

**Coverage:** Fundamentals → configuration → practical labs → diagnostics → advanced troubleshooting → production implementation

> **Source policy:** Every external reference in this SOP is from official Microsoft Learn / SQL Server documentation only. 
SQL Server 2025-specific behavior is separated from earlier releases. Features Microsoft identifies as Preview are explicitly marked **Preview**.

---

# 1. Purpose

This SOP provides an end-to-end operational guide for modern SQL Server query performance management, focusing on:

* Parameter Sensitive Plan optimization — PSP/PSPO
* SQL Server 2025 PSP enhancements
* Optional Parameter Plan Optimization — OPPO
* Intelligent Query Processing — IQP
* Query Store
* Query Store hints
* Query Store query variants
* Memory Grant Feedback
* Degree of Parallelism Feedback
* Cardinality Estimation Feedback
* Cardinality Estimation Feedback for expressions
* Optimized plan forcing
* Query Store for readable secondary replicas
* `ABORT_QUERY_EXECUTION`
* Optimized `sp_executesql`
* SQL Server 2025 performance improvements
* Production troubleshooting and operational practices

Microsoft describes Intelligent Query Processing as a family of Database Engine features intended to improve existing workload performance with minimal implementation effort.

**Microsoft reference:**
[Intelligent Query Processing — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/performance/intelligent-query-processing?view=sql-server-ver17)

---

# 2. SQL Server 2025 Baseline

SQL Server 2025 is Database Engine major version **17.x**.

For SQL Server 2025, the native database compatibility level is:

```sql
170
```

This distinction is important:

```text
SQL Server Engine = SQL Server 2025 / 17.x
Database compatibility level = 160
```

is not equivalent to:

```text
SQL Server Engine = SQL Server 2025 / 17.x
Database compatibility level = 170
```

Installing or upgrading the SQL Server instance does not automatically mean that an existing database receives every compatibility-level-dependent SQL Server 2025 optimizer feature.

## 2.1 Verify SQL Server version

```sql
SELECT
    @@SERVERNAME AS ServerName,
    @@VERSION AS SQLServerVersion;
GO
```

## 2.2 Verify database compatibility level

```sql
SELECT
    name,
    compatibility_level
FROM sys.databases
ORDER BY name;
GO
```

For the lab database:

```sql
SELECT
    name,
    compatibility_level
FROM sys.databases
WHERE name = N'AdventureWorks2025';
GO
```

If your Microsoft AdventureWorks backup uses a different database name, substitute that name throughout the labs.

## 2.3 Set compatibility level 170

```sql
ALTER DATABASE AdventureWorks2025
SET COMPATIBILITY_LEVEL = 170;
GO
```

Verify:

```sql
SELECT
    name,
    compatibility_level
FROM sys.databases
WHERE name = N'AdventureWorks2025';
GO
```

> **Production rule:** Do not change compatibility level merely because the SQL Server engine was upgraded. Establish a Query Store baseline, validate the workload, test the new compatibility level, and monitor for regressions.

**Microsoft references:**
[What's new in SQL Server 2025 — Microsoft Learn](https://learn.microsoft.com/en-us/sql/sql-server/what-s-new-in-sql-server-2025?view=sql-server-ver17)

[ALTER DATABASE compatibility level — Microsoft Learn](https://learn.microsoft.com/en-us/sql/t-sql/statements/alter-database-transact-sql-compatibility-level?view=sql-server-ver17)

---

# 3. Query Optimization Fundamentals

Before working with PSP, OPPO, Query Store, and IQP, it is important to understand the basic SQL Server query lifecycle.

At a simplified level:

```text
Application
    |
    v
T-SQL statement
    |
    v
Parsing / Binding
    |
    v
Query Optimizer
    |
    +---- Statistics
    +---- Cardinality Estimation
    +---- Indexes
    +---- Constraints
    +---- Parameter values
    +---- Database configuration
    |
    v
Execution Plan
    |
    v
Plan Cache
    |
    v
Execution Engine
    |
    v
Results
```

The optimizer doesn't simply find the theoretically perfect plan by evaluating every possible alternative. Query optimization is cost based, and SQL Server searches the plan space for an efficient execution strategy.

The quality of that decision depends heavily on estimated row counts.

---

# 4. Cardinality Estimation Fundamentals

**Cardinality** is the number of rows expected at a particular point in a query execution plan.

Suppose:

```sql
SELECT *
FROM Sales.SalesOrderHeader
WHERE CustomerID = 11000;
```

The optimizer must estimate:

```text
How many rows will CustomerID = 11000 return?
```

The answer affects decisions such as:

```text
Index Seek vs Index Scan

Nested Loops vs Hash Match

Serial plan vs Parallel plan

Memory grant size

Join order

Physical join algorithms
```

For example:

```text
Estimated rows = 1
Actual rows    = 1
```

is usually a healthy estimate.

But:

```text
Estimated rows = 1
Actual rows    = 100,000
```

can cause a very different execution problem.

Poor estimates can lead to:

* inefficient join choices;
* excessive logical reads;
* insufficient memory grants;
* excessive memory grants;
* spills to `tempdb`;
* unnecessary parallelism;
* CPU pressure;
* unstable execution times.

**Microsoft reference:**
[Query Processing Architecture Guide — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/query-processing-architecture-guide?view=sql-server-ver17)

---

# 5. What Is Parameter Sniffing?

Parameter sniffing itself is normal SQL Server behavior.

Consider:

```sql
CREATE OR ALTER PROCEDURE dbo.usp_GetOrdersByCustomer
    @CustomerID int
AS
BEGIN
    SET NOCOUNT ON;

    SELECT
        SalesOrderID,
        OrderDate,
        CustomerID,
        TotalDue
    FROM Sales.SalesOrderHeader
    WHERE CustomerID = @CustomerID;
END;
GO
```

The first execution might be:

```sql
EXEC dbo.usp_GetOrdersByCustomer
    @CustomerID = 11000;
GO
```

During compilation, SQL Server can use the supplied parameter value when estimating cardinality.

This is commonly called **parameter sniffing**.

SQL Server might then cache the resulting plan.

A later execution:

```sql
EXEC dbo.usp_GetOrdersByCustomer
    @CustomerID = 29825;
GO
```

can potentially reuse the previously compiled plan.

That is usually beneficial because SQL Server avoids recompiling every execution.

The problem appears when different parameter values require substantially different execution strategies.

---

# 6. Parameter Sensitivity — The Actual Problem

Consider a table with highly uneven data distribution:

```text
CustomerID      Number of rows
----------      --------------
100             5
200             8
300             12
999             2,000,000
```

A selective customer might benefit from:

```text
Index Seek
   |
Nested Loops
```

while a very common customer might be better served by something closer to:

```text
Scan
  |
Hash processing
```

A single cached execution plan may therefore be unsuitable for both parameter populations.

This is a **parameter-sensitive plan problem**.

The classic problem can be represented as:

```text
                     One parameterized query
                              |
                              v
                      One cached plan
                              |
               +--------------+--------------+
               |                             |
          Small result                  Large result
               |                             |
          Plan works                     Plan performs
             well                          poorly
```

Historically, DBAs and developers addressed these situations using techniques such as:

```sql
OPTION (RECOMPILE)
```

or:

```sql
OPTIMIZE FOR
```

or:

```sql
OPTIMIZE FOR UNKNOWN
```

or dynamic SQL, application changes, procedure redesign, plan forcing, or other targeted approaches.

These approaches remain useful in specific circumstances, but modern SQL Server can handle an important class of parameter-sensitive workloads automatically through **Parameter Sensitive Plan optimization**.

**Microsoft reference:**
[Parameter Sensitive Plan optimization — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/performance/parameter-sensitive-plan-optimization?view=sql-server-ver17)

---

# 7. Parameter Sensitive Plan Optimization — PSP

Parameter Sensitive Plan optimization is part of Intelligent Query Processing.

It was introduced for SQL Server 2022 and enables SQL Server to maintain multiple active cached plans for a single parameterized statement when the optimizer identifies a suitable parameter-sensitive scenario.

Instead of:

```text
Query
 |
 v
One plan
```

PSP allows an architecture conceptually similar to:

```text
                    Parameterized Query
                           |
                           v
                    Dispatcher Plan
                           |
              +------------+------------+
              |            |            |
              v            v            v
          Variant 1    Variant 2    Variant 3
          Small        Medium       Large
          values       values       values
```

The dispatcher evaluates the runtime parameter and routes execution to an appropriate query variant.

This is part of Microsoft's **Multiplan** infrastructure.

---

# 8. Dispatcher Plan

The dispatcher plan contains the information SQL Server needs to determine which query variant should execute for a runtime parameter value.

Conceptually:

```text
EXEC procedure @CustomerID = X
                |
                v
        Dispatcher expression
                |
      +---------+---------+
      |         |         |
    Bucket 1  Bucket 2  Bucket 3
      |         |         |
      v         v         v
    Plan A    Plan B    Plan C
```

The dispatcher plan contains information derived from statistics that divides parameter values into ranges.

The individual plans generated for those ranges are called **query variants**.

The implementation is automatic. Application code doesn't need to contain the internal dispatcher hint used by SQL Server.

---

# 9. Query Variants

Each query variant has its own execution plan.

For example:

```text
Variant 1
Customer population: highly selective
Strategy: seek-oriented plan

Variant 2
Customer population: moderate
Strategy: different join/access strategy

Variant 3
Customer population: high cardinality
Strategy: scan-oriented plan
```

This is fundamentally different from maintaining one compromise plan for every parameter value.

Query Store integration is particularly useful because the parent query and its variants can be investigated through Query Store metadata.

---

# 10. SQL Server 2022 PSP vs SQL Server 2025 PSP

This distinction is important for SQL Server 2025 architecture reviews.

## SQL Server 2022

PSP was introduced in SQL Server 2022.

The main use case was parameter-sensitive equality predicates in eligible `SELECT` queries.

Database compatibility level `160` enables the relevant PSP behavior.

## SQL Server 2025

Starting with **SQL Server 2025 (17.x) and database compatibility level 170**, Microsoft documents four important PSP improvements.

### 10.1 DML support

PSP support expands to Data Manipulation Language statements including:

```text
DELETE
INSERT
MERGE
UPDATE
```

This is a significant difference from the original SQL Server 2022 implementation.

### 10.2 Expanded tempdb support

SQL Server 2025 expands PSP support involving `tempdb`.

### 10.3 Multiple eligible predicates

SQL Server 2025 gives additional consideration to situations where multiple eligible predicates exist on the same table.

For example, conceptually:

```sql
WHERE CustomerID = @CustomerID
  AND TerritoryID = @TerritoryID
```

The optimizer has more sophisticated PSP consideration than the earlier implementation.

### 10.4 Extended Events changes

SQL Server 2025 changes information surfaced through the:

```text
query_with_parameter_sensitivity
```

Extended Event.

Microsoft documents fields including information about interesting predicates and whether PSP optimization is supported.

> **Important limitation:** PSP currently targets equality predicates. Do not assume that every parameterized predicate automatically becomes a PSP dispatcher.

**Microsoft reference:**
[Parameter Sensitive Plan optimization — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/performance/parameter-sensitive-plan-optimization?view=sql-server-ver17)

---

# 11. PSP Prerequisites

For the SQL Server 2025 labs:

```sql
USE master;
GO

ALTER DATABASE AdventureWorks2025
SET COMPATIBILITY_LEVEL = 170;
GO
```

Check PSP configuration:

```sql
USE AdventureWorks2025;
GO

SELECT
    name,
    value,
    value_for_secondary
FROM sys.database_scoped_configurations
WHERE name = 'PARAMETER_SENSITIVE_PLAN_OPTIMIZATION';
GO
```

PSP can be disabled at database scope with:

```sql
ALTER DATABASE SCOPED CONFIGURATION
SET PARAMETER_SENSITIVE_PLAN_OPTIMIZATION = OFF;
GO
```

Enable it again:

```sql
ALTER DATABASE SCOPED CONFIGURATION
SET PARAMETER_SENSITIVE_PLAN_OPTIMIZATION = ON;
GO
```

For this SOP's labs, leave it enabled.

---

# 12. Relationship Between Parameter Sniffing and PSP

An important operational point is that PSP depends on parameter-sensitive compilation behavior.

If parameter sniffing is disabled through mechanisms documented by Microsoft, PSP isn't available to the associated workload.

For example, disabling parameter sniffing globally or applying:

```sql
USE HINT('DISABLE_PARAMETER_SNIFFING')
```

works against the mechanism PSP needs to identify parameter-sensitive alternatives.

Therefore, a common production mistake is:

```text
Problem:
Parameter-sensitive query

Response:
Disable parameter sniffing everywhere

Result:
PSP can no longer optimize the affected workload automatically.
```

The better process is:

```text
Identify the problematic query
        |
        v
Determine whether PSP engages
        |
        v
Inspect variants and runtime performance
        |
        v
Use a targeted intervention only if necessary
```

**Microsoft reference:**
[Parameter Sensitive Plan optimization — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/performance/parameter-sensitive-plan-optimization?view=sql-server-ver17)

---

# 13. AdventureWorks PSP Lab — Understanding Data Skew

The standard AdventureWorks sample database is intentionally small. Therefore, it doesn't always contain enough skew to make every PSP demonstration engage predictably.

That is an important distinction between:

```text
Demonstrating PSP syntax and diagnostics
```

and:

```text
Forcing the optimizer to generate PSP variants
```

The first step is therefore to inspect actual data distribution.

```sql
USE AdventureWorks2025;
GO

SELECT TOP (20)
    CustomerID,
    COUNT_BIG(*) AS OrderCount
FROM Sales.SalesOrderHeader
GROUP BY CustomerID
ORDER BY OrderCount DESC, CustomerID;
GO
```

Now inspect low-frequency values:

```sql
SELECT TOP (20)
    CustomerID,
    COUNT_BIG(*) AS OrderCount
FROM Sales.SalesOrderHeader
GROUP BY CustomerID
ORDER BY OrderCount ASC, CustomerID;
GO
```

The goal is to identify:

```text
high-frequency parameter
versus
low-frequency parameter
```

Do not hard-code a customer ID from an article without first checking your AdventureWorks copy.

---

# 14. Create an AdventureWorks PSP Test Procedure

```sql
USE AdventureWorks2025;
GO

CREATE OR ALTER PROCEDURE dbo.usp_PSP_OrderHistory
    @CustomerID int
AS
BEGIN
    SET NOCOUNT ON;

    SELECT
        soh.SalesOrderID,
        soh.OrderDate,
        soh.DueDate,
        soh.CustomerID,
        soh.SalesPersonID,
        soh.TerritoryID,
        soh.SubTotal,
        soh.TaxAmt,
        soh.Freight,
        soh.TotalDue
    FROM Sales.SalesOrderHeader AS soh
    WHERE soh.CustomerID = @CustomerID;
END;
GO
```

Execute with values discovered from the distribution query.

Example pattern:

```sql
EXEC dbo.usp_PSP_OrderHistory
    @CustomerID = <LowFrequencyCustomer>;
GO

EXEC dbo.usp_PSP_OrderHistory
    @CustomerID = <HighFrequencyCustomer>;
GO
```

Repeat each execution several times while capturing:

```sql
SET STATISTICS IO ON;
SET STATISTICS TIME ON;
```

For example:

```sql
SET STATISTICS IO ON;
SET STATISTICS TIME ON;
GO

EXEC dbo.usp_PSP_OrderHistory
    @CustomerID = <LowFrequencyCustomer>;

EXEC dbo.usp_PSP_OrderHistory
    @CustomerID = <HighFrequencyCustomer>;
GO

SET STATISTICS IO OFF;
SET STATISTICS TIME OFF;
GO
```

Observe:

* logical reads;
* CPU time;
* elapsed time;
* estimated rows;
* actual rows;
* access method;
* join choices;
* Query Store plans.

> **Lab expectation:** A small AdventureWorks database might not generate a dramatic enough distribution for PSP to create multiple variants. This does not prove that PSP is disabled or malfunctioning. Optimizer eligibility and data distribution determine whether PSP engages.

---

# 15. PSP Production Scenario

Consider an order platform with:

```text
Customer A = 3 orders
Customer B = 15 orders
Customer C = 125 orders
Customer D = 8,000,000 orders
```

Application query:

```sql
SELECT
    OrderID,
    OrderDate,
    Amount
FROM dbo.Orders
WHERE CustomerID = @CustomerID;
```

Historically:

```text
First compilation for Customer A
              |
              v
        Seek-oriented plan
              |
              v
          cached plan
              |
              v
Customer D reuses the same plan
              |
              v
Millions of lookups / high CPU / high reads
```

With an eligible PSP workload:

```text
                 Query
                   |
                   v
             Dispatcher
          /        |        \
         /         |         \
 Small customer Medium     Large customer
       |            |             |
       v            v             v
   Variant 1    Variant 2      Variant 3
```

The optimizer can therefore maintain alternatives instead of forcing all customer populations through one cached strategy.

---

# 16. Query Store — Foundation for Modern Performance Management

Query Store is one of the most important SQL Server performance features for operating modern workloads.

Conceptually, Query Store acts like a **flight recorder for query performance**.

It captures information including:

```text
Query text
    |
    +---- Query identity
    |
    +---- Execution plans
    |
    +---- Runtime statistics
    |
    +---- Wait statistics
    |
    +---- Historical behavior
```

Without Query Store, a DBA frequently sees only the current state.

With Query Store, the DBA can answer questions such as:

```text
What plan was used yesterday?

Did this query become slower after deployment?

Did the optimizer select a new plan?

What was the previous plan?

Which queries regressed?

Which queries consume the most resources?

What happened before the SQL Server restart?
```

Starting with SQL Server 2022, Query Store is enabled by default for newly created databases. Existing/upgraded databases still require operational verification rather than assumption.

**Microsoft reference:**
[Monitor performance by using Query Store — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/performance/monitoring-performance-by-using-the-query-store?view=sql-server-ver17)

---

# 17. Enable Query Store

For the AdventureWorks lab:

```sql
ALTER DATABASE AdventureWorks2025
SET QUERY_STORE = ON;
GO
```

Configure it explicitly:

```sql
ALTER DATABASE AdventureWorks2025
SET QUERY_STORE
(
    OPERATION_MODE = READ_WRITE,
    QUERY_CAPTURE_MODE = AUTO
);
GO
```

Verify configuration:

```sql
SELECT
    actual_state_desc,
    desired_state_desc,
    current_storage_size_mb,
    max_storage_size_mb,
    query_capture_mode_desc,
    stale_query_threshold_days,
    interval_length_minutes
FROM sys.database_query_store_options;
GO
```

Production teams should monitor:

```text
actual_state_desc

desired_state_desc

current_storage_size_mb

max_storage_size_mb

query_capture_mode_desc
```

Do not merely enable Query Store and forget it.

---

# 18. Core Query Store Catalog Views

The main Query Store objects include:

```sql
sys.query_store_query_text
sys.query_store_query
sys.query_store_plan
sys.query_store_runtime_stats
sys.query_store_runtime_stats_interval
sys.query_store_wait_stats
```

Their relationship can be visualized as:

```text
query_store_query_text
          |
          v
 query_store_query
          |
          v
  query_store_plan
          |
          v
query_store_runtime_stats
```

---

# 19. Find Expensive Queries Using Query Store

A practical investigation query:

```sql
SELECT TOP (20)
    q.query_id,
    p.plan_id,
    qt.query_sql_text,
    rs.count_executions,
    rs.avg_duration,
    rs.avg_cpu_time,
    rs.avg_logical_io_reads,
    rs.avg_physical_io_reads,
    rs.avg_query_max_used_memory
FROM sys.query_store_query_text AS qt
JOIN sys.query_store_query AS q
    ON qt.query_text_id = q.query_text_id
JOIN sys.query_store_plan AS p
    ON q.query_id = p.query_id
JOIN sys.query_store_runtime_stats AS rs
    ON p.plan_id = rs.plan_id
ORDER BY rs.avg_duration DESC;
GO
```

> Query Store runtime values need to be interpreted according to the documented units for the specific catalog column. Do not label raw values as milliseconds or another unit without checking the catalog documentation.

---

# 20. Query Store Plan History

Suppose a business team reports:

```text
"The order report was fast yesterday.
Today it takes 40 seconds."
```

Traditional troubleshooting may start with:

```text
Current execution plan
Current waits
Current statistics
Current indexes
```

Query Store adds historical context:

```text
Yesterday
Query 125
Plan 8
Average duration = low

Today
Query 125
Plan 14
Average duration = high
```

That immediately suggests:

```text
Plan regression
```

rather than automatically assuming:

```text
hardware problem
blocking
network problem
storage problem
```

This historical capability is one of the main reasons Query Store should be central to a SQL Server performance troubleshooting process.

---

# 21. Query Store and PSP

Query Store integrates with PSP.

A parameter-sensitive query can be represented conceptually as:

```text
Parent query
     |
     +------ Query Variant A
     |
     +------ Query Variant B
     |
     +------ Query Variant C
```

This provides observability into the multiple plans generated through PSP.

A DBA investigating parameter sensitivity should therefore combine:

```text
Execution plan inspection
+
Query Store
+
Runtime statistics
+
Wait statistics
+
Parameter distribution analysis
```

rather than diagnosing parameter sensitivity from one execution alone.

---

# 22. Query Store Hints

Query Store hints allow a DBA to influence query behavior without modifying the application query text.

This is particularly valuable when:

```text
Application code cannot be changed immediately

Vendor SQL cannot be edited

Emergency mitigation is required

A production deployment takes days or weeks

A temporary query-level intervention is needed
```

The core procedure is:

```sql
sys.sp_query_store_set_hints
```

For example:

```sql
EXEC sys.sp_query_store_set_hints
    @query_id = <QueryID>,
    @query_hints = N'OPTION(RECOMPILE)';
GO
```

Another example:

```sql
EXEC sys.sp_query_store_set_hints
    @query_id = <QueryID>,
    @query_hints = N'OPTION(MAXDOP 1)';
GO
```

Inspect configured hints:

```sql
SELECT *
FROM sys.query_store_query_hints;
GO
```

Remove a hint:

```sql
EXEC sys.sp_query_store_clear_hints
    @query_id = <QueryID>;
GO
```

This changes the operational model from:

```text
DBA identifies problem
        |
Developer changes source code
        |
Build
        |
Test
        |
Deployment
```

to a possible emergency mitigation path:

```text
DBA identifies query_id
        |
        v
Apply supported Query Store hint
        |
        v
Validate
        |
        v
Monitor
```

This should still follow change-management procedures. Query Store hints are not a substitute for understanding the root cause.

**Microsoft reference:**
[Query Store hints — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/performance/query-store-hints?view=sql-server-ver17)

---

# 23. SQL Server 2025 — ABORT_QUERY_EXECUTION

SQL Server 2025 expands the operational value of Query Store hints through:

```text
ABORT_QUERY_EXECUTION
```

This hint can be used to prevent future execution of a known problematic query.

A practical scenario is:

```text
Vendor application
       |
       v
Accidentally generates an extremely expensive query
       |
       v
Consumes excessive CPU / I/O
       |
       v
Application patch cannot be deployed immediately
```

Instead of repeatedly killing sessions after the query begins consuming resources, the DBA can identify the Query Store query and apply an appropriate Query Store hint to prevent execution.

Example pattern:

```sql
EXEC sys.sp_query_store_set_hints
    @query_id = <ProblemQueryID>,
    @query_hints = N'OPTION (USE HINT(''ABORT_QUERY_EXECUTION''))';
GO
```

Inspect:

```sql
SELECT *
FROM sys.query_store_query_hints
WHERE query_id = <ProblemQueryID>;
GO
```

When the application is corrected, remove the hint:

```sql
EXEC sys.sp_query_store_clear_hints
    @query_id = <ProblemQueryID>;
GO
```

### Production control

Do not apply this casually.

Before using it, record:

```text
query_id
query text
application
business owner
reason for blocking
time applied
change ticket
rollback condition
```

A blocked query could represent a critical business operation.

**Microsoft reference:**
[Query Store hints — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/performance/query-store-hints?view=sql-server-ver17)

---

# 24. Optional Parameter Plan Optimization — OPPO

One of the major SQL Server 2025 IQP capabilities is **Optional Parameter Plan Optimization**.

OPPO addresses a specific parameter-sensitive pattern commonly found in search procedures.

Example:

```sql
WHERE CustomerID = @CustomerID
   OR @CustomerID IS NULL
```

This usually means:

```text
@CustomerID has a value
        |
        v
Filter by customer

@CustomerID IS NULL
        |
        v
Return all customers
```

These two cases can need radically different execution strategies.

---

# 25. Why Optional Parameters Cause Problems

Consider:

```sql
CREATE OR ALTER PROCEDURE dbo.usp_SearchOrders
    @CustomerID int = NULL
AS
BEGIN
    SELECT
        SalesOrderID,
        OrderDate,
        CustomerID,
        TotalDue
    FROM Sales.SalesOrderHeader
    WHERE CustomerID = @CustomerID
       OR @CustomerID IS NULL;
END;
GO
```

Execution 1:

```sql
EXEC dbo.usp_SearchOrders
    @CustomerID = 11000;
```

might return relatively few rows.

Execution 2:

```sql
EXEC dbo.usp_SearchOrders
    @CustomerID = NULL;
```

returns every qualifying row.

Conceptually:

```text
                 Same SQL statement
                        |
             +----------+----------+
             |                     |
      @CustomerID = value    @CustomerID = NULL
             |                     |
             v                     v
      Selective lookup         Broad scan
```

A single plan can be a poor compromise.

---

# 26. OPPO Architecture

OPPO uses the adaptive Multiplan infrastructure introduced with PSP.

Conceptually:

```text
Optional parameter query
          |
          v
     Dispatcher
       /      \
      /        \
NULL case    NOT NULL case
   |              |
   v              v
Variant A      Variant B
```

SQL Server can therefore choose a plan appropriate for whether the optional parameter is `NULL` or not `NULL`.

---

# 27. OPPO Requirements in SQL Server 2025

For SQL Server 2025:

```text
Database compatibility level = 170
```

and the following database-scoped configuration must be enabled:

```text
OPTIONAL_PARAMETER_OPTIMIZATION
```

Microsoft documents this configuration as enabled by default for the applicable SQL Server 2025 compatibility-level behavior.

Check it:

```sql
SELECT
    name,
    value,
    value_for_secondary
FROM sys.database_scoped_configurations
WHERE name = 'OPTIONAL_PARAMETER_OPTIMIZATION';
GO
```

Enable explicitly if required:

```sql
ALTER DATABASE SCOPED CONFIGURATION
SET OPTIONAL_PARAMETER_OPTIMIZATION = ON;
GO
```

Disable:

```sql
ALTER DATABASE SCOPED CONFIGURATION
SET OPTIONAL_PARAMETER_OPTIMIZATION = OFF;
GO
```

**Microsoft reference:**
[Optional Parameter Plan Optimization — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/performance/optional-parameter-optimization?view=sql-server-ver17)

---

# 28. AdventureWorks OPPO Practical Lab

Create a procedure:

```sql
USE AdventureWorks2025;
GO

CREATE OR ALTER PROCEDURE dbo.usp_SearchSalesOrders
    @CustomerID int = NULL
AS
BEGIN
    SET NOCOUNT ON;

    SELECT
        SalesOrderID,
        OrderDate,
        CustomerID,
        TerritoryID,
        TotalDue
    FROM Sales.SalesOrderHeader
    WHERE CustomerID = @CustomerID
       OR @CustomerID IS NULL;
END;
GO
```

Execute a selective request:

```sql
EXEC dbo.usp_SearchSalesOrders
    @CustomerID = 11000;
GO
```

Then execute the unfiltered case:

```sql
EXEC dbo.usp_SearchSalesOrders
    @CustomerID = NULL;
GO
```

Repeat both executions.

Use:

```sql
SET STATISTICS IO ON;
SET STATISTICS TIME ON;
GO
```

and inspect actual execution plans.

Then examine Query Store for the query and its plans.

The expected architecture, when the query qualifies, is conceptually:

```text
             Dispatcher
                |
       +--------+--------+
       |                 |
 CustomerID NULL   CustomerID NOT NULL
       |                 |
       v                 v
 broad variant     selective variant
```

This is especially useful for procedures implementing application search screens.

---

# 29. Real-Time OPPO Scenario — Search API

A typical application procedure might contain:

```sql
WHERE
    (CustomerID = @CustomerID OR @CustomerID IS NULL)
AND (TerritoryID = @TerritoryID OR @TerritoryID IS NULL)
AND (SalesPersonID = @SalesPersonID OR @SalesPersonID IS NULL);
```

The application supports many combinations:

```text
Customer only

Territory only

Salesperson only

Customer + Territory

No filters

All filters
```

Historically, teams often implemented:

```text
OPTION(RECOMPILE)

Dynamic SQL

Multiple procedures

IF/ELSE branching
```

OPPO allows SQL Server 2025 to optimize an important class of optional-parameter workloads through its Multiplan infrastructure without requiring those application patterns solely to address the optional parameter problem.

This does **not** mean dynamic SQL or recompilation is obsolete. Complex search workloads still require measurement and design decisions.

---

# 30. PSP vs OPPO

| Characteristic                                   | PSP                               | OPPO                                        |
| ------------------------------------------------ | --------------------------------- | ------------------------------------------- |
| Main problem                                     | Data skew across parameter values | Optional `NULL`/non-`NULL` filters          |
| Multiplan infrastructure                         | Yes                               | Yes                                         |
| Dispatcher concept                               | Yes                               | Yes                                         |
| Multiple query variants                          | Yes                               | Yes                                         |
| SQL Server 2022 support                          | Yes                               | No                                          |
| SQL Server 2025 support                          | Yes                               | Yes                                         |
| Compatibility level for SQL Server 2025 behavior | 170                               | 170                                         |
| Typical predicate                                | `Column = @Parameter`             | `Column = @Parameter OR @Parameter IS NULL` |

A simple rule:

```text
PSP
"Different values need different plans."

OPPO
"NULL and NOT NULL optional-filter cases need different plans."
```

**Microsoft references:**
[Parameter Sensitive Plan optimization — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/performance/parameter-sensitive-plan-optimization?view=sql-server-ver17)

[Optional Parameter Plan Optimization — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/performance/optional-parameter-optimization?view=sql-server-ver17)

---

# 31. Intelligent Query Processing — IQP

PSP and OPPO are part of the larger Intelligent Query Processing family.

IQP isn't one feature.

It is a collection of optimizer and execution-engine improvements that allow SQL Server to make better decisions using information available during compilation and execution.

A useful architectural model is:

```text
                    Intelligent Query Processing
                              |
      +-----------------------+----------------------+
      |                       |                      |
 Adaptive planning        Better estimates      Runtime feedback
      |                       |                      |
 PSP / OPPO              CE improvements      Memory / DOP / CE
```

Other IQP capabilities across modern SQL Server versions include:

* Batch mode Adaptive Joins
* Interleaved execution for multi-statement table-valued functions
* Scalar UDF inlining
* Table variable deferred compilation
* Batch mode on rowstore
* Approximate query processing
* Memory Grant Feedback
* DOP Feedback
* CE Feedback
* PSP optimization
* Optimized plan forcing
* OPPO in SQL Server 2025

Not every IQP feature was introduced in SQL Server 2025. SQL Server 2025 builds on several generations of IQP investment.

**Microsoft references:**
[Intelligent Query Processing — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/performance/intelligent-query-processing?view=sql-server-ver17)

[Intelligent Query Processing features in detail — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/performance/intelligent-query-processing-details?view=sql-server-ver17)

---

# 32. Memory Grant Fundamentals

Certain operators require memory while a query executes.

Typical examples include:

```text
Sort

Hash Join

Hash Aggregate
```

SQL Server estimates the required memory during compilation and requests a **memory grant**.

Conceptually:

```text
Estimated rows
      |
      v
Estimated data size
      |
      v
Required memory
      |
      v
Memory grant
```

If estimates are wrong, the grant can also be wrong.

---

# 33. Memory Grant Too Small

Suppose SQL Server estimates:

```text
10,000 rows
```

but actually processes:

```text
10,000,000 rows
```

The query might receive insufficient workspace memory.

The consequence can be:

```text
Insufficient memory
       |
       v
Sort / hash cannot remain in memory
       |
       v
Spill to tempdb
       |
       v
Additional I/O
       |
       v
Longer execution
```

---

# 34. Memory Grant Too Large

The reverse is also problematic.

Suppose SQL Server grants:

```text
2 GB
```

but the query only needs:

```text
50 MB
```

The individual query might run successfully, but concurrency suffers.

```text
Oversized memory grant
        |
        v
Memory held unnecessarily
        |
        v
Other queries wait for workspace memory
        |
        v
RESOURCE_SEMAPHORE pressure
```

Therefore:

```text
More memory != always better.
```

The goal is an appropriately sized grant.

---

# 35. Memory Grant Feedback

Memory Grant Feedback uses execution information to adjust future memory grants for repeating queries.

Conceptually:

```text
Execution 1
Estimate grant
     |
     v
Observe actual memory behavior
     |
     v
Was grant too large or too small?
     |
     v
Adjust feedback
     |
     v
Execution 2+
Improved grant
```

This represents a major shift from:

```text
Compile once and assume forever
```

toward:

```text
Compile
Execute
Observe
Learn
Adjust
```

That feedback philosophy is central to modern IQP.

**Microsoft reference:**
[Intelligent Query Processing features in detail — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/performance/intelligent-query-processing-details?view=sql-server-ver17)

---

# 36. Degree of Parallelism Feedback

Parallelism can improve large analytical queries, but excessive parallelism can also waste resources.

For example:

```text
Query
 |
 v
MAXDOP 8
 |
 v
Execution finishes only slightly faster
but consumes substantially more CPU
```

DOP Feedback evaluates repeating query behavior and can adjust the degree of parallelism when the observed execution suggests that a lower DOP would be more efficient.

Conceptually:

```text
Query execution
      |
      v
Observe elapsed time + parallelism behavior
      |
      v
Is current DOP efficient?
      |
      v
Persist feedback
      |
      v
Future execution uses adjusted DOP
```

This is different from manually forcing:

```sql
OPTION (MAXDOP 1)
```

for every problematic query.

The SQL Server feature is feedback driven.

---

# 37. Cardinality Estimation Feedback

CE Feedback addresses recurring situations where the optimizer's cardinality estimation model choices produce poor estimates.

Conceptually:

```text
Optimizer estimate
       |
       v
Execute query
       |
       v
Compare estimate behavior with runtime behavior
       |
       v
Identify useful CE adjustment
       |
       v
Persist feedback
       |
       v
Use improved choice on future executions
```

Query Store is important to the persistence and observability of several modern feedback mechanisms.

---

# 38. SQL Server 2025 — CE Feedback for Expressions

SQL Server 2025 extends CE Feedback to expression scenarios.

Expressions can make estimation more difficult than straightforward column predicates.

Conceptually:

```sql
WHERE <expression involving column> = @value
```

or other repeating expression patterns can produce estimates that don't align well with actual data behavior.

SQL Server 2025 extends CE feedback so the engine can learn from previous executions and apply suitable CE model choices to future executions of repeating expressions.

This capability is part of the SQL Server 2025 IQP improvements.

> **Compatibility note:** Do not assume that every SQL Server 2025 IQP enhancement has the same compatibility-level prerequisite. Microsoft documents the requirement per feature; validate the specific feature rather than treating `170` as a universal prerequisite for every IQP behavior.

**Microsoft reference:**
[Intelligent Query Processing — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/performance/intelligent-query-processing?view=sql-server-ver17)

---

# 39. Optimized Plan Forcing

Traditional Query Store plan forcing allows a known execution plan to be forced for a query.

However, generating the forced plan can itself involve optimization work.

Optimized plan forcing reduces compilation overhead for repeating forced queries by storing an **optimization replay script**.

Conceptually:

```text
Original compilation
        |
        v
Optimizer performs compilation work
        |
        v
Plan selected
        |
        +---- Plan stored
        |
        +---- Optimization replay information stored
```

When applicable, SQL Server can use the replay information rather than repeating the full optimization process.

This is particularly useful when compilation itself is expensive.

---

# 40. Check Optimized Plan Forcing Configuration

```sql
SELECT
    name,
    value,
    value_for_secondary
FROM sys.database_scoped_configurations
WHERE name = 'OPTIMIZED_PLAN_FORCING';
GO
```

Disable at database scope:

```sql
ALTER DATABASE SCOPED CONFIGURATION
SET OPTIMIZED_PLAN_FORCING = OFF;
GO
```

Enable:

```sql
ALTER DATABASE SCOPED CONFIGURATION
SET OPTIMIZED_PLAN_FORCING = ON;
GO
```

A query can also disable optimized plan forcing through the documented query hint:

```sql
USE HINT('DISABLE_OPTIMIZED_PLAN_FORCING')
```

Optimized plan forcing requires Query Store to be enabled and operating in read-write mode.

**Microsoft reference:**
[Optimized plan forcing with Query Store — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/performance/optimized-plan-forcing-query-store?view=sql-server-ver17)

---

# 41. SQL Server 2025 — Query Store for Readable Secondary Replicas

> **PREVIEW**

Microsoft currently documents **Query Store for readable secondary replicas as Preview**.

Do not describe this capability as generally available production functionality while Microsoft documentation continues to identify it as Preview.

The feature is available starting with SQL Server 2025 for the documented supported configuration.

Historically, Query Store observability centered on the primary replica.

This created a monitoring gap when applications routed substantial read workloads to readable secondaries.

The SQL Server 2025 architecture allows execution information from secondary workloads to be sent to the primary, where Query Store data is persisted.

Conceptually:

```text
              Availability Group
                    |
        +-----------+-----------+
        |                       |
     Primary                 Secondary
        |                       |
   Query Store              Read workload
        ^                       |
        |                       |
        +---- telemetry --------+
```

This makes it possible to analyze the performance of read-only workloads running against secondary replicas.

---

# 42. Enable Query Store for Readable Secondaries

First, Query Store must be enabled and in `READ_WRITE` mode on the primary database.

Example:

```sql
ALTER DATABASE AdventureWorks2025
SET QUERY_STORE = ON
(
    OPERATION_MODE = READ_WRITE
);
GO
```

Then, from the primary, the documented SQL Server 2025 syntax for enabling Query Store for readable secondary replicas is:

```sql
ALTER DATABASE AdventureWorks2025
FOR SECONDARY
SET QUERY_STORE = ON
(
    OPERATION_MODE = READ_WRITE
);
GO
```

The primary persists Query Store information for the replica set.

> **PREVIEW warning:** Validate Microsoft's current Preview support statement, cumulative update requirements, and known issues before using this feature in any production architecture.

**Microsoft reference:**
[Query Store for readable secondary replicas — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/performance/query-store-for-secondary-replicas?view=sql-server-ver17)

---

# 43. Query Store Hints and Secondary Replicas

SQL Server 2025 extends Query Store hint capabilities when Query Store for secondary replicas is enabled.

This introduces replica-aware administration.

A useful catalog view is:

```sql
sys.query_store_replicas
```

For example:

```sql
SELECT *
FROM sys.query_store_replicas;
GO
```

Replica-specific operations can use:

```text
replica_group_id
```

This allows a DBA to distinguish workload behavior across replicas rather than assuming that a query must behave identically on primary and secondary workloads.

A realistic architecture might have:

```text
Primary
Transactional OLTP
Short queries
High concurrency

Secondary
Reporting
Large SELECT statements
Different concurrency
Different performance requirements
```

Replica-specific Query Store management therefore becomes operationally valuable.

**Microsoft references:**
[Query Store hints — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/performance/query-store-hints?view=sql-server-ver17)

[sys.query_store_replicas — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/system-catalog-views/sys-query-store-replicas?view=sql-server-ver17)

---

# 44. SQL Server 2025 — Optimized sp_executesql

SQL Server 2025 introduces an important feature for environments that experience **compilation storms**:

```text
OPTIMIZED_SP_EXECUTESQL
```

A compilation storm can occur when many concurrent sessions execute equivalent parameterized dynamic SQL and compile the same statement simultaneously.

Traditional pattern:

```text
Session 1 ---- compile query X
Session 2 ---- compile query X
Session 3 ---- compile query X
Session 4 ---- compile query X
Session 5 ---- compile query X
```

This can create unnecessary compilation CPU and resource contention.

With optimized `sp_executesql`, SQL Server can serialize compilation behavior for identical batches so that the compiled plan can be reused more effectively.

Conceptually:

```text
Session 1 ---> compile
                  |
                  v
             cached plan
             /    |    \
            /     |     \
Session 2 reuse   |   Session 4 reuse
Session 3 reuse   |
             Session 5 reuse
```

This makes `sp_executesql` behave more like stored procedures and triggers from the compilation serialization perspective.

---

# 45. Check Optimized sp_executesql

Check the database-scoped configuration:

```sql
SELECT
    name,
    value,
    value_for_secondary
FROM sys.database_scoped_configurations
WHERE name = 'OPTIMIZED_SP_EXECUTESQL';
GO
```

Enable it:

```sql
ALTER DATABASE SCOPED CONFIGURATION
SET OPTIMIZED_SP_EXECUTESQL = ON;
GO
```

Verify:

```sql
SELECT
    name,
    value
FROM sys.database_scoped_configurations
WHERE name = 'OPTIMIZED_SP_EXECUTESQL';
GO
```

A typical application query might be:

```sql
DECLARE @SQL nvarchar(max);

SET @SQL = N'
SELECT
    SalesOrderID,
    OrderDate,
    CustomerID,
    TotalDue
FROM Sales.SalesOrderHeader
WHERE CustomerID = @CustomerID;
';

EXEC sys.sp_executesql
    @SQL,
    N'@CustomerID int',
    @CustomerID = 11000;
GO
```

The major benefit appears under concurrent workloads where many sessions execute identical parameterized batches.

A single SSMS session isn't a realistic compilation-storm test.

**Microsoft reference:**
[What's new in SQL Server 2025 — Microsoft Learn](https://learn.microsoft.com/en-us/sql/sql-server/what-s-new-in-sql-server-2025?view=sql-server-ver17)

---

# 46. Why Parameterized sp_executesql Matters

Compare:

```sql
EXEC(N'
SELECT *
FROM Sales.SalesOrderHeader
WHERE CustomerID = 11000;
');
```

with:

```sql
DECLARE @SQL nvarchar(max) =
N'
SELECT *
FROM Sales.SalesOrderHeader
WHERE CustomerID = @CustomerID;
';

EXEC sys.sp_executesql
    @SQL,
    N'@CustomerID int',
    @CustomerID = 11000;
```

Parameterized SQL generally gives SQL Server a better opportunity for plan reuse than generating unique SQL text containing different literals on every execution.

For example:

```text
WHERE CustomerID = 11000
WHERE CustomerID = 11001
WHERE CustomerID = 11002
```

can create very different plan-cache behavior from repeatedly executing a consistently parameterized statement.

This matters for:

```text
Plan cache efficiency
Compilation CPU
PSP opportunities
Application scalability
```

**Microsoft reference:**
[Query Processing Architecture Guide — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/query-processing-architecture-guide?view=sql-server-ver17)

---

# 47. Automatic Plan Correction

Query Store also supports automatic tuning capabilities.

Automatic plan correction detects plan regressions and can force a previously known good plan when configured appropriately.

Conceptually:

```text
Query running well
      |
      v
Plan A
      |
      v
Optimizer later selects Plan B
      |
      v
Performance regression
      |
      v
Automatic tuning detects regression
      |
      v
Last known good plan can be forced
```

This is different from PSP.

```text
PSP:
Multiple plans are intentionally valid for different parameter populations.

Automatic Plan Correction:
A new plan caused a regression and a known good plan can be restored.
```

These concepts should not be confused.

**Microsoft reference:**
[Automatic tuning — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/automatic-tuning/automatic-tuning?view=sql-server-ver17)

---

# 48. Production Troubleshooting Workflow

When a SQL Server 2025 query becomes slow, do not immediately:

```text
rebuild every index
clear the entire plan cache
restart SQL Server
disable parameter sniffing globally
force MAXDOP 1
update every statistic
```

Use a structured workflow.

```text
1. Identify the query
        |
        v
2. Check Query Store history
        |
        v
3. Determine whether the plan changed
        |
        v
4. Compare estimated vs actual cardinality
        |
        v
5. Check parameter distribution
        |
        v
6. Determine PSP / OPPO applicability
        |
        v
7. Check IQP feedback
        |
        v
8. Review waits / CPU / I/O / memory
        |
        v
9. Apply the smallest safe correction
        |
        v
10. Validate through Query Store
```

---

# 49. Scenario — Parameter-Sensitive Stored Procedure

**Incident:**

```text
Procedure normally executes in 200 ms.

Several times per day it takes 30 seconds.

No blocking is observed.

CPU rises during the slow execution.
```

Investigation:

### Step 1 — Find the query in Query Store

Identify:

```text
query_id
plan_id
execution count
duration history
CPU history
logical read history
```

### Step 2 — Compare plans

Determine whether:

```text
one plan serves every parameter
```

or:

```text
PSP dispatcher + variants exist
```

### Step 3 — Analyze parameter distribution

```sql
SELECT
    CustomerID,
    COUNT_BIG(*) AS RowCount
FROM Sales.SalesOrderHeader
GROUP BY CustomerID
ORDER BY RowCount DESC;
GO
```

### Step 4 — Inspect cardinality

Compare:

```text
Estimated rows
Actual rows
```

### Step 5 — Verify PSP

```sql
SELECT
    name,
    value
FROM sys.database_scoped_configurations
WHERE name = 'PARAMETER_SENSITIVE_PLAN_OPTIMIZATION';
GO
```

### Step 6 — Verify compatibility

```sql
SELECT
    name,
    compatibility_level
FROM sys.databases
WHERE name = DB_NAME();
GO
```

### Step 7 — Avoid premature workaround

Do not immediately add:

```sql
OPTION(RECOMPILE)
```

until you understand why PSP did or did not solve the workload.

---

# 50. Scenario — Optional Search Procedure

Application:

```text
Order Search screen

Customer = optional
Territory = optional
Salesperson = optional
Date = optional
```

Procedure contains:

```sql
WHERE
    (CustomerID = @CustomerID OR @CustomerID IS NULL)
```

Problem:

```text
Specific customer search = slow
No-filter search = acceptable
```

or the reverse.

SQL Server 2025 investigation:

```text
1. Compatibility level 170?
2. OPTIONAL_PARAMETER_OPTIMIZATION enabled?
3. Query qualifies for OPPO?
4. Dispatcher generated?
5. Query variants visible?
6. Query Store runtime difference?
```

Do not automatically rewrite the procedure before determining whether SQL Server 2025 OPPO already handles the optional predicate.

---

# 51. Scenario — Compilation Storm

Symptoms:

```text
High CPU
High compilation rate
Many concurrent requests
Parameterized dynamic SQL
Identical sp_executesql batches compiling concurrently
```

Investigation:

```text
Application query pattern
        |
        v
sp_executesql?
        |
        v
Parameterized correctly?
        |
        v
Many simultaneous compilations?
        |
        v
OPTIMIZED_SP_EXECUTESQL enabled?
```

Potential SQL Server 2025 configuration:

```sql
ALTER DATABASE SCOPED CONFIGURATION
SET OPTIMIZED_SP_EXECUTESQL = ON;
GO
```

Then compare:

```text
compilation rate
CPU
request latency
plan reuse
concurrency behavior
```

before and after under representative load.

---

# 52. Scenario — Dangerous Query from Vendor Application

Problem:

```text
Vendor application generates query
that scans billions of rows.

Application fix ETA = 2 weeks.

Query periodically saturates the server.
```

Workflow:

```text
Query Store
    |
    v
Identify query_id
    |
    v
Validate exact query
    |
    v
Business approval
    |
    v
ABORT_QUERY_EXECUTION
    |
    v
Monitor rejected executions
    |
    v
Vendor fixes application
    |
    v
Clear Query Store hint
```

This is safer than maintaining a manual operational process where DBAs repeatedly wait for the query to start and then kill the session.

However, it must be treated as a controlled production change.

---

# 53. Scenario — Reporting on Availability Group Secondary

Architecture:

```text
Primary
  |
  +---- OLTP application

Readable Secondary
  |
  +---- Power BI / reporting workload
```

Historical challenge:

```text
Query Store visibility primarily centered on primary workload.
```

SQL Server 2025 introduces Query Store support for readable secondary workloads.

> **PREVIEW**

This allows secondary execution information to flow to the primary Query Store infrastructure, providing much better visibility into reporting workloads.

Operational questions now become easier to investigate:

```text
Which query is slow only on secondary?

Which plan does the reporting workload use?

Did performance change after failover?

Which replica generated the workload?

Should a Query Store intervention target a particular replica group?
```

**Microsoft reference:**
[Query Store for readable secondary replicas — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/performance/query-store-for-secondary-replicas?view=sql-server-ver17)

---

# 54. SQL Server 2025 Feature Classification

A production architecture document should distinguish features by release rather than referring to all IQP capabilities as "SQL Server 2025 features."

| Capability                                          | Release context                                     |
| --------------------------------------------------- | --------------------------------------------------- |
| Query Store                                         | Earlier SQL Server releases                         |
| Automatic plan correction                           | Earlier SQL Server releases                         |
| Batch mode Adaptive Joins                           | Earlier IQP generation                              |
| Scalar UDF inlining                                 | Earlier IQP generation                              |
| Table variable deferred compilation                 | Earlier IQP generation                              |
| Memory Grant Feedback                               | Earlier IQP generation, enhanced over releases      |
| PSP optimization                                    | Introduced SQL Server 2022                          |
| DOP Feedback                                        | SQL Server 2022 generation                          |
| CE Feedback                                         | SQL Server 2022 generation                          |
| Optimized plan forcing                              | SQL Server 2022 generation                          |
| PSP DML/tempdb/multiple-predicate enhancements      | **SQL Server 2025**                                 |
| OPPO                                                | **SQL Server 2025**                                 |
| CE Feedback for expressions                         | **SQL Server 2025 enhancement**                     |
| Optimized `sp_executesql`                           | **SQL Server 2025**                                 |
| Query Store for readable secondaries                | **SQL Server 2025 availability; currently Preview** |
| `ABORT_QUERY_EXECUTION` Query Store hint capability | **SQL Server 2025-era Query Store enhancement**     |

Always check the current Microsoft documentation before production deployment because feature status and servicing guidance can change.

---

# 55. SQL Server 2025 Performance Architecture

The modern SQL Server performance model can be summarized as:

```text
                         Application
                              |
                              v
                     Parameterized SQL
                              |
                              v
                       Query Optimizer
                              |
           +------------------+------------------+
           |                  |                  |
           v                  v                  v
          PSP                OPPO          CE improvements
           |                  |                  |
           +------------------+------------------+
                              |
                              v
                       Execution Plan
                              |
                              v
                         Execution
                              |
             +----------------+----------------+
             |                |                |
             v                v                v
        Memory Grant      DOP Feedback      CE Feedback
         Feedback
             |                |                |
             +----------------+----------------+
                              |
                              v
                         Query Store
                              |
       +----------------------+----------------------+
       |                      |                      |
       v                      v                      v
Historical analysis       Plan forcing          Query hints
       |                                             |
       |                                      ABORT_QUERY_EXECUTION
       |
       v
Regression analysis
```

The important architectural change is that performance tuning is increasingly:

```text
adaptive
historical
feedback-driven
query-specific
```

instead of depending entirely on static configuration.

---

# 56. Anti-Pattern — Clearing the Entire Plan Cache

A common response to parameter-sensitive problems is:

```sql
DBCC FREEPROCCACHE;
```

This is not a proper root-cause solution.

On a production server, clearing the entire plan cache can force many unrelated queries to compile again.

Possible consequences:

```text
Compilation CPU spike

Loss of useful cached plans

Temporary latency increase

Compilation storm

Masking rather than solving the original issue
```

Use targeted troubleshooting instead.

Modern SQL Server gives DBAs more precise tools:

```text
PSP
OPPO
Query Store
Query Store hints
Plan forcing
IQP feedback
```

The operational principle should be:

```text
Smallest effective intervention
instead of
server-wide disruption.
```

---

# 57. Anti-Pattern — Disable Parameter Sniffing Globally

Another common reaction is:

```text
"Parameter sniffing caused a problem,
so disable parameter sniffing."
```

That can remove useful optimizer information and interfere with PSP opportunities.

A better decision tree is:

```text
Parameter-sensitive problem?
       |
       v
Is PSP eligible and active?
       |
   +---+---+
   |       |
  Yes      No
   |       |
Inspect   Determine why
variants  and evaluate
   |      targeted alternatives
   v
Validate runtime behavior
```

Global settings should not be changed to fix one poorly understood query.

---

# 58. Anti-Pattern — Force One Plan for a PSP Workload Without Analysis

PSP exists because different parameter populations can legitimately require different plans.

If you force one variant universally, you may recreate the original problem:

```text
Small parameters --> excellent
Large parameters --> terrible
```

or:

```text
Large parameters --> excellent
Small parameters --> excessive work
```

Before forcing a plan, determine:

```text
Is this a genuine regression?

Or is SQL Server intentionally selecting different variants?
```

Query Store makes this distinction easier to investigate.

---

# 59. Production Deployment SOP

Before enabling SQL Server 2025 optimizer behavior for an upgraded database:

### Phase 1 — Baseline

Capture:

```text
Top CPU queries

Top duration queries

Top logical-read queries

Query Store plan history

Wait statistics

Compilation rate

Memory grant waits

tempdb behavior

Parallelism behavior
```

### Phase 2 — Confirm Query Store

```sql
SELECT
    actual_state_desc,
    desired_state_desc,
    query_capture_mode_desc,
    current_storage_size_mb,
    max_storage_size_mb
FROM sys.database_query_store_options;
GO
```

### Phase 3 — Validate SQL Server build

```sql
SELECT @@VERSION;
GO
```

Confirm the current supported SQL Server 2025 servicing level and review relevant Microsoft release documentation.

### Phase 4 — Test compatibility level 170

In a representative non-production environment:

```sql
ALTER DATABASE YourDatabase
SET COMPATIBILITY_LEVEL = 170;
GO
```

### Phase 5 — Exercise representative workload

Include:

```text
OLTP queries

Stored procedures

Optional search procedures

Dynamic SQL

Reporting queries

High-concurrency workloads

DML workloads

Parameter-sensitive queries
```

### Phase 6 — Compare Query Store

Compare:

```text
Plans
CPU
duration
logical reads
waits
regressions
```

### Phase 7 — Validate IQP behavior

Specifically inspect:

```text
PSP

OPPO

Memory Grant Feedback

DOP Feedback

CE Feedback

Optimized plan forcing

Optimized sp_executesql
```

where relevant.

### Phase 8 — Production rollout

Use:

```text
change control
rollback plan
monitoring window
Query Store baseline
application owner validation
```

---

# 60. Post-Upgrade Verification Script

```sql
SELECT
    @@SERVERNAME AS ServerName,
    @@VERSION AS SQLServerVersion;
GO

SELECT
    name,
    compatibility_level,
    is_query_store_on
FROM sys.databases
WHERE name = N'AdventureWorks2025';
GO

USE AdventureWorks2025;
GO

SELECT
    actual_state_desc,
    desired_state_desc,
    query_capture_mode_desc,
    current_storage_size_mb,
    max_storage_size_mb
FROM sys.database_query_store_options;
GO

SELECT
    name,
    value,
    value_for_secondary
FROM sys.database_scoped_configurations
WHERE name IN
(
    'PARAMETER_SENSITIVE_PLAN_OPTIMIZATION',
    'OPTIONAL_PARAMETER_OPTIMIZATION',
    'OPTIMIZED_PLAN_FORCING',
    'OPTIMIZED_SP_EXECUTESQL'
)
ORDER BY name;
GO
```

This provides a useful first-pass validation of the core features discussed in this SOP.

---

# 61. Advanced Diagnostic Checklist

When investigating a slow SQL Server 2025 query, collect the following information before changing configuration:

```text
SQL Server build

Database compatibility level

Query Store status

Query ID

Plan ID

Query text

Current execution plan

Historical execution plans

Estimated rows

Actual rows

Parameter values

Data distribution

Statistics freshness

Indexes

Logical reads

Physical reads

CPU

Elapsed time

Memory grant

Spills

Waits

DOP

PSP status

OPPO status

Query variants

Query Store hints

Forced plan state

IQP feedback state
```

The central rule is:

```text
Evidence first.
Configuration change second.
```

---

# 62. Recommended DBA Decision Framework

Use this mapping during incidents.

| Symptom                                              | First areas to investigate                         |
| ---------------------------------------------------- | -------------------------------------------------- |
| Same procedure fast for some values, slow for others | PSP, data skew, statistics, cardinality            |
| `NULL` search fast but specific value slow           | OPPO                                               |
| Specific value fast but `NULL` search slow           | OPPO                                               |
| Query became slow after plan change                  | Query Store regression analysis                    |
| Forced query has high compile overhead               | Optimized plan forcing                             |
| Dynamic SQL compilation storm                        | Optimized `sp_executesql`                          |
| Sort/hash spilling                                   | Cardinality + Memory Grant Feedback                |
| Query uses excessive parallelism                     | DOP Feedback                                       |
| Persistent estimate problem                          | CE Feedback                                        |
| Repeating expression estimate issue                  | SQL Server 2025 CE Feedback for expressions        |
| Dangerous recurring query                            | Query Store hint / `ABORT_QUERY_EXECUTION`         |
| Reporting query slow only on AG secondary            | Query Store for readable secondaries **(Preview)** |

---

# 63. Recommended Learning Lab Sequence

For engineers learning SQL Server 2025, execute the labs in this order:

```text
Lab 1
Verify SQL Server 2025 / compatibility 170

        ↓

Lab 2
Enable and inspect Query Store

        ↓

Lab 3
Understand parameter sniffing

        ↓

Lab 4
Measure AdventureWorks data skew

        ↓

Lab 5
Test PSP

        ↓

Lab 6
Inspect dispatcher and query variants

        ↓

Lab 7
Build optional-parameter procedure

        ↓

Lab 8
Test OPPO

        ↓

Lab 9
Inspect Query Store plans

        ↓

Lab 10
Apply and remove Query Store hint

        ↓

Lab 11
Study Memory Grant Feedback

        ↓

Lab 12
Study DOP and CE Feedback

        ↓

Lab 13
Test parameterized sp_executesql

        ↓

Lab 14
Load-test OPTIMIZED_SP_EXECUTESQL

        ↓

Lab 15
Test regression mitigation and rollback
```

---

# 64. Core Microsoft Documentation

The following references are the authoritative Microsoft documentation used throughout this SOP.

### SQL Server 2025

[What's new in SQL Server 2025](https://learn.microsoft.com/en-us/sql/sql-server/what-s-new-in-sql-server-2025?view=sql-server-ver17)

### Intelligent Query Processing

[Intelligent Query Processing](https://learn.microsoft.com/en-us/sql/relational-databases/performance/intelligent-query-processing?view=sql-server-ver17)

[Intelligent Query Processing features in detail](https://learn.microsoft.com/en-us/sql/relational-databases/performance/intelligent-query-processing-details?view=sql-server-ver17)

### Parameter Sensitive Plan Optimization

[Parameter Sensitive Plan optimization](https://learn.microsoft.com/en-us/sql/relational-databases/performance/parameter-sensitive-plan-optimization?view=sql-server-ver17)

### Optional Parameter Plan Optimization

[Optional Parameter Plan Optimization](https://learn.microsoft.com/en-us/sql/relational-databases/performance/optional-parameter-optimization?view=sql-server-ver17)

### Query Store

[Monitor performance by using Query Store](https://learn.microsoft.com/en-us/sql/relational-databases/performance/monitoring-performance-by-using-the-query-store?view=sql-server-ver17)

### Query Store Hints

[Query Store hints](https://learn.microsoft.com/en-us/sql/relational-databases/performance/query-store-hints?view=sql-server-ver17)

### Optimized Plan Forcing

[Optimized plan forcing with Query Store](https://learn.microsoft.com/en-us/sql/relational-databases/performance/optimized-plan-forcing-query-store?view=sql-server-ver17)

### Query Store on Readable Secondary Replicas — Preview

[Query Store for readable secondary replicas](https://learn.microsoft.com/en-us/sql/relational-databases/performance/query-store-for-secondary-replicas?view=sql-server-ver17)

### Query Processing Architecture

[Query Processing Architecture Guide](https://learn.microsoft.com/en-us/sql/relational-databases/query-processing-architecture-guide?view=sql-server-ver17)

### Automatic Tuning

[Automatic tuning](https://learn.microsoft.com/en-us/sql/relational-databases/automatic-tuning/automatic-tuning?view=sql-server-ver17)

---

# 65. Final Architecture Summary

SQL Server performance tuning has evolved from a primarily static model:

```text
Compile
   |
   v
Cache one plan
   |
   v
Reuse it
```

toward an increasingly adaptive model:

```text
                         Query
                           |
                           v
                      Compilation
                           |
              +------------+------------+
              |                         |
             PSP                       OPPO
              |                         |
              +------------+------------+
                           |
                           v
                       Execution
                           |
          +----------------+----------------+
          |                |                |
          v                v                v
     Memory Grant       DOP Feedback     CE Feedback
       Feedback
          |                |                |
          +----------------+----------------+
                           |
                           v
                       Query Store
                           |
            +--------------+--------------+
            |              |              |
            v              v              v
         History        Variants       Regression
            |              |              |
            +--------------+--------------+
                           |
                           v
                     DBA Intervention
                           |
             +-------------+-------------+
             |             |             |
             v             v             v
        Query hint     Plan forcing    Abort query
```

The most important SQL Server 2025 operational lesson is therefore not:

```text
"Find one execution plan and make every execution use it."
```

It is:

```text
Understand the workload,
understand parameter populations,
preserve historical evidence,
allow adaptive optimization where appropriate,
and intervene only when measured evidence shows intervention is required.
```

For parameter-sensitive workloads, **PSP** allows multiple plans for different parameter populations.

For optional search predicates, **OPPO** extends the Multiplan model to important `NULL` versus non-`NULL` scenarios.

For runtime adaptation, **Memory Grant Feedback, DOP Feedback, and CE Feedback** allow SQL Server to learn from execution behavior.

For historical observability and controlled intervention, **Query Store** provides the foundation.

For dynamic SQL compilation pressure, SQL Server 2025 adds **optimized `sp_executesql`**.

For Availability Group read workloads, SQL Server 2025 introduces **Query Store for readable secondary replicas**, which Microsoft currently identifies as **Preview**.

Together, these features move SQL Server performance engineering toward a model that is:

**adaptive, evidence-based, historical, workload-aware, and increasingly precise.**

All references above use clean `learn.microsoft.com` destinations only. The SQL Server 2025 PSP improvements, OPPO requirements, optimized `sp_executesql`, and the current **Preview** status of Query Store for readable secondary replicas were cross-checked against Microsoft's current SQL Server 2025 documentation. ([Microsoft Learn][1])

[1]: https://learn.microsoft.com/en-us/sql/sql-server/what-s-new-in-sql-server-2025?view=sql-server-ver17 "What's New in SQL Server 2025 - SQL Server | Microsoft Learn"
