# Technical SOP — Execution Plans in SQL Server 2025 (17.x)

**Database Engine:** Microsoft SQL Server 2025 (17.x)

**Practical Lab Database:** AdventureWorks2025

**Primary audience:** SQL Server DBAs, Database Engineers, Developers, Performance Engineers, Technical Architects

**Level:** Fundamentals → Intermediate → Advanced → Production Troubleshooting

**Documentation policy:** Microsoft official documentation only

---

# 1. Purpose

An execution plan shows how the SQL Server Database Engine processes a Transact-SQL statement.

Execution plans are one of the most important tools available when troubleshooting SQL Server performance.

A good execution-plan analysis should help answer questions such as:

* Which tables and indexes did SQL Server access?
* Did SQL Server choose an Index Seek or Scan?
* Why did SQL Server select Nested Loops, Hash Match, or Merge Join?
* Were estimated rows close to actual rows?
* Are statistics producing reasonable cardinality estimates?
* Did SQL Server request an excessive or insufficient memory grant?
* Did Sort or Hash operators spill to `tempdb`?
* Did SQL Server choose parallel execution?
* Is a Key Lookup creating excessive repeated I/O?
* Is an expression preventing efficient index access?
* Is parameter sensitivity affecting plan selection?
* Is the cached execution plan appropriate for the current parameter?
* Has the plan changed?
* Can Query Store identify the regression?
* Is SQL Server 2025 using newer Intelligent Query Processing capabilities?

Execution plans should therefore be treated as a representation of the optimizer's strategy, not simply as a graphical diagram.

**Microsoft reference:**
[Query Processing Architecture Guide — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/query-processing-architecture-guide?view=sql-server-ver17)

**Microsoft reference:**
[Display and Save Execution Plans — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/performance/display-and-save-execution-plans?view=sql-server-ver17)

---

# 2. Scope

This SOP covers execution-plan analysis from fundamentals through advanced production troubleshooting.

The major areas are:

1. SQL Server query-processing architecture
2. Query compilation and optimization
3. Estimated execution plans
4. Actual execution plans
5. Live Query Statistics
6. Graphical execution plans
7. XML Showplan
8. Execution-plan operators
9. Index Seek vs. Scan
10. Seek and residual predicates
11. Key Lookup
12. Join algorithms
13. Sort operators
14. Aggregation operators
15. Spools
16. Statistics
17. Cardinality estimation
18. Estimated vs. actual row analysis
19. SARGability
20. Implicit conversions
21. Memory grants
22. Sort and Hash spills
23. Parallel execution plans
24. Parameter sensitivity
25. Parameter Sensitive Plan optimization
26. Optional Parameter Plan Optimization
27. Plan cache
28. Query Store
29. Plan forcing
30. Query hints
31. Intelligent Query Processing
32. SQL Server 2025-specific optimizer behavior
33. SQL Server 2025 Preview functionality
34. Production troubleshooting methodology
35. AdventureWorks2025 practical labs

---

# 3. Versioning Rules Used Throughout This SOP

Execution-plan behavior must not be attributed to SQL Server 2025 simply because the demonstration is performed on SQL Server 2025.

Throughout this SOP, functionality is classified as one of the following.

| Classification              | Meaning                                                    |
| --------------------------- | ---------------------------------------------------------- |
| Core SQL Server behavior    | Established behavior that predates SQL Server 2025         |
| Earlier-version feature     | Feature introduced before SQL Server 2025                  |
| SQL Server 2025 enhancement | Existing area enhanced specifically in SQL Server 2025     |
| SQL Server 2025 feature     | Functionality introduced for SQL Server 2025               |
| **SQL Server 2025 Preview** | Microsoft currently documents the functionality as Preview |

This distinction is particularly important for Intelligent Query Processing.

For example:

**Parameter Sensitive Plan optimization is not originally a SQL Server 2025 feature.**

It was introduced before SQL Server 2025.

SQL Server 2025 adds further PSP functionality when the required database compatibility level is used.

Likewise, any Microsoft feature still documented as Preview will be explicitly marked:

> **SQL Server 2025 Preview**

and will not be described as generally available.

**Microsoft reference:**
[What's New in SQL Server 2025 — Microsoft Learn](https://learn.microsoft.com/en-us/sql/sql-server/what-s-new-in-sql-server-2025?view=sql-server-ver17)

**Microsoft reference:**
[SQL Server 2025 Release Notes — Microsoft Learn](https://learn.microsoft.com/en-us/sql/sql-server/sql-server-2025-release-notes?view=sql-server-ver17)

---

# 4. AdventureWorks2025 Lab Environment

Microsoft provides AdventureWorks sample databases for SQL Server learning and demonstrations.

The examples in this SOP use:

```text
AdventureWorks2025
```

where the standard AdventureWorks schema supports the scenario.

Common objects used include:

```text
Person.Person
Person.Address

Production.Product
Production.ProductInventory

Sales.Customer
Sales.SalesOrderHeader
Sales.SalesOrderDetail

HumanResources.Employee
```

**Microsoft reference:**
[AdventureWorks Sample Databases — Microsoft Learn](https://learn.microsoft.com/en-us/sql/samples/adventureworks-install-configure?view=sql-server-ver17)

---

# 5. Validate the SQL Server 2025 Environment

Before performing optimizer testing, confirm the Database Engine version.

```sql
SELECT
    SERVERPROPERTY('ProductVersion') AS ProductVersion,
    SERVERPROPERTY('ProductLevel') AS ProductLevel,
    SERVERPROPERTY('Edition') AS Edition;
GO
```

You can also run:

```sql
SELECT @@VERSION;
GO
```

Then confirm the AdventureWorks database:

```sql
USE AdventureWorks2025;
GO

SELECT DB_NAME() AS CurrentDatabase;
GO
```

Check its compatibility level:

```sql
SELECT
    name,
    compatibility_level
FROM sys.databases
WHERE name = N'AdventureWorks2025';
GO
```

For SQL Server 2025-specific optimizer tests that require compatibility level 170:

```sql
ALTER DATABASE AdventureWorks2025
SET COMPATIBILITY_LEVEL = 170;
GO
```

## Production warning

Do not change the compatibility level of a production database merely because SQL Server was upgraded.

The concepts are different:

```text
SQL Server Engine Version
             ≠
Database Compatibility Level
```

A database can run on a newer Database Engine while retaining an older compatibility level.

That distinction matters because optimizer behavior and Intelligent Query Processing features can depend on database compatibility level.

**Microsoft reference:**
[ALTER DATABASE Compatibility Level — Microsoft Learn](https://learn.microsoft.com/en-us/sql/t-sql/statements/alter-database-transact-sql-compatibility-level?view=sql-server-ver17)

---

# 6. SQL Server Query Processing Architecture

At a simplified level:

```text
Application
     |
     v
T-SQL Statement
     |
     v
Parser
     |
     v
Binding / Algebrization
     |
     v
Query Optimizer
     |
     +------------------------+
     |                        |
     v                        v
Statistics              Available indexes
     |                        |
     +-----------+------------+
                 |
                 v
        Cardinality Estimates
                 |
                 v
          Cost Evaluation
                 |
                 v
        Selected Query Plan
                 |
                 v
          Execution Engine
                 |
                 v
               Rows
```

The Query Optimizer considers alternative strategies for processing the query.

Its decisions can be influenced by information such as:

* query predicates;
* available indexes;
* statistics;
* estimated cardinality;
* join possibilities;
* ordering requirements;
* required output columns;
* estimated CPU and I/O costs;
* available transformations;
* optimizer rules.

The optimizer doesn't simply search indefinitely until it mathematically proves that it has found the best possible plan.

Optimization itself has a cost.

SQL Server therefore attempts to find a sufficiently efficient execution strategy within its optimization process.

**Microsoft reference:**
[Query Processing Architecture Guide — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/query-processing-architecture-guide?view=sql-server-ver17)

---

# 7. What Is an Execution Plan?

An execution plan is a tree of operators describing how SQL Server processes a statement.

Example:

```text
SELECT
   |
Nested Loops
   |
   +----------------+
   |                |
Index Seek      Key Lookup
```

Operators can perform activities such as:

```text
Access data
Filter rows
Join rowsets
Sort rows
Aggregate rows
Calculate expressions
Move rows between parallel workers
Store intermediate results
Return results
```

Execution plans are therefore much more than an index recommendation mechanism.

They expose the interaction between:

```text
Query
+
Indexes
+
Statistics
+
Cardinality estimation
+
Optimizer decisions
+
Runtime behavior
```

**Microsoft reference:**
[Showplan Logical and Physical Operators Reference — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/showplan-logical-and-physical-operators-reference?view=sql-server-ver17)

---

# 8. Logical and Physical Operators

Microsoft distinguishes between logical and physical operators.

A **logical operator** describes a relational operation.

A **physical operator** describes the implementation used by SQL Server to perform that operation.

Common physical operators include:

```text
Clustered Index Scan
Clustered Index Seek
Index Scan
Index Seek
Key Lookup
Nested Loops
Hash Match
Merge Join
Sort
Filter
Compute Scalar
Stream Aggregate
Table Spool
Index Spool
Parallelism
Concatenation
Top
```

When troubleshooting, don't judge an operator simply from its name.

An operator must be interpreted together with:

```text
Estimated rows
Actual rows
Number of executions
Predicates
Seek predicates
Object accessed
Output columns
Warnings
Memory information
Parent operators
Child operators
```

**Microsoft reference:**
[Showplan Logical and Physical Operators Reference — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/showplan-logical-and-physical-operators-reference?view=sql-server-ver17)

---

# 9. Estimated, Actual, and Live Execution Information

SQL Server provides several ways to inspect execution plans.

| Method                   | Executes statement? | Runtime information |
| ------------------------ | ------------------: | ------------------: |
| Estimated execution plan |                  No |                  No |
| Actual execution plan    |                 Yes |                 Yes |
| Live Query Statistics    |                 Yes |    During execution |

These views serve different troubleshooting purposes.

**Microsoft reference:**
[Display and Save Execution Plans — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/performance/display-and-save-execution-plans?view=sql-server-ver17)

---

# 10. Estimated Execution Plan

An estimated execution plan is generated without executing the statement.

In SQL Server Management Studio:

```text
Query
    -> Display Estimated Execution Plan
```

Typical shortcut:

```text
Ctrl + L
```

A T-SQL alternative is:

```sql
SET SHOWPLAN_XML ON;
GO

SELECT
    SalesOrderID,
    OrderDate,
    CustomerID,
    TotalDue
FROM Sales.SalesOrderHeader
WHERE CustomerID = 11000;
GO

SET SHOWPLAN_XML OFF;
GO
```

When `SHOWPLAN_XML` is enabled, SQL Server returns plan information instead of executing the statement.

## When estimated plans are useful

Use them when:

* executing the query is unsafe;
* the statement changes data;
* the query is extremely expensive;
* you want to inspect compilation behavior;
* you want to examine estimated cardinality;
* you're reviewing a query before deployment.

## Limitation

An estimated plan cannot tell you what actually happened during execution.

For example, it cannot provide actual row counts from an execution that never occurred.

**Microsoft reference:**
[Display the Estimated Execution Plan — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/performance/display-the-estimated-execution-plan?view=sql-server-ver17)

---

# 11. Actual Execution Plan

An actual execution plan requires execution of the statement.

In SSMS:

```text
Query
    -> Include Actual Execution Plan
```

Typical shortcut:

```text
Ctrl + M
```

Then execute:

```sql
USE AdventureWorks2025;
GO

SELECT
    SalesOrderID,
    OrderDate,
    CustomerID,
    TotalDue
FROM Sales.SalesOrderHeader
WHERE CustomerID = 11000;
GO
```

The resulting plan contains runtime execution information in addition to compiled-plan information.

Important properties can include:

```text
Estimated Number of Rows
Actual Number of Rows
Actual Number of Rows for All Executions
Number of Executions
Actual Elapsed Time
Actual CPU Time
Warnings
Memory Grant information
```

For performance troubleshooting, comparing:

```text
Estimated Rows
      vs.
Actual Rows
```

is particularly important.

Large differences can indicate that assumptions made during optimization don't match runtime reality.

That can affect downstream decisions involving:

```text
Join algorithm
Memory grant
Parallelism
Access method
Operator selection
```

**Microsoft reference:**
[Display an Actual Execution Plan — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/performance/display-an-actual-execution-plan?view=sql-server-ver17)

---

# 12. SHOWPLAN Permission

Viewing plans requires appropriate permissions.

For execution plans involving referenced databases, `SHOWPLAN` permissions can be required.

Example:

```sql
GRANT SHOWPLAN TO [PerformanceEngineer];
GO
```

Production environments should follow least privilege.

A performance engineer should not automatically receive broader database permissions simply because execution-plan access is required.

**Microsoft reference:**
[SHOWPLAN Permission — Microsoft Learn](https://learn.microsoft.com/en-us/sql/t-sql/statements/grant-database-permissions-transact-sql?view=sql-server-ver17)

---

# 13. How to Read a Graphical Execution Plan

For most traditional graphical SQL Server plans, begin at the right-side leaf operators and follow row flow toward the left-side root.

Example:

```text
                      +--> Index Seek
                      |
SELECT <-- Nested Loops
                      |
                      +--> Key Lookup
```

Leaf operators frequently access underlying indexes or tables.

Intermediate operators:

```text
join
filter
sort
aggregate
calculate
redistribute
```

the rows.

The root returns the final result.

## Do not troubleshoot only by percentage cost

A common mistake is:

> Find the operator with the highest percentage and assume that operator is the problem.

The displayed cost is an **optimizer estimate**.

It isn't equivalent to measured elapsed runtime.

Instead inspect the complete operator context.

Important properties include:

```text
Actual Rows
Estimated Rows
Actual Executions
Seek Predicates
Predicate
Object
Output List
Warnings
Ordered
Execution Mode
Memory Grant
Spill information
Parallelism
```

**Microsoft reference:**
[Showplan Logical and Physical Operators Reference — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/showplan-logical-and-physical-operators-reference?view=sql-server-ver17)

---

# 14. Practical Lab — First Execution Plan

Use AdventureWorks2025.

```sql
USE AdventureWorks2025;
GO

SELECT
    SalesOrderID,
    OrderDate,
    CustomerID,
    TotalDue
FROM Sales.SalesOrderHeader
WHERE CustomerID = 11000;
GO
```

Capture the actual execution plan.

Inspect:

```text
1. Access operator
2. Object name
3. Index name
4. Estimated rows
5. Actual rows
6. Seek predicate
7. Number of executions
8. Output list
```

Do not begin by trying to "fix" the query.

The first goal is to understand:

```text
What SQL Server expected
        versus
What SQL Server actually processed
```

---

# 15. Index Seek

An Index Seek means SQL Server can use an index access path to locate a qualifying range of rows.

Conceptually:

```text
Index root
    |
    v
Intermediate pages
    |
    v
Relevant leaf range
```

Example:

```sql
SELECT
    BusinessEntityID,
    FirstName,
    LastName
FROM Person.Person
WHERE BusinessEntityID = 100;
GO
```

The predicate can potentially use the indexed access structure associated with `BusinessEntityID`.

However:

> An Index Seek isn't automatically an efficient plan.

A seek that returns a very large number of rows can still be expensive.

**Microsoft reference:**
[Index Seek Showplan Operator — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/showplan-logical-and-physical-operators-reference?view=sql-server-ver17)

---

# 16. Index Scan

An Index Scan reads rows from an index rather than directly navigating only to a narrow qualifying range.

Example:

```sql
SELECT
    BusinessEntityID,
    FirstName,
    LastName
FROM Person.Person
WHERE FirstName LIKE N'%John%';
GO
```

The leading wildcard can make normal B-tree navigation unsuitable for directly locating the required starting range.

But this doesn't mean:

```text
Scan = bad
```

A scan can be the appropriate access method when the query needs a large proportion of the object.

Likewise:

```text
Seek = good
```

is not universally correct.

A plan containing:

```text
Index Seek
    +
Key Lookup executed 500,000 times
```

might be less efficient than scanning the required data once.

The correct question is:

> Is SQL Server's access method appropriate for the amount and distribution of data required by this query?

**Microsoft reference:**
[Showplan Logical and Physical Operators Reference — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/showplan-logical-and-physical-operators-reference?view=sql-server-ver17)

---

# 17. Seek Predicate vs. Residual Predicate

This distinction is extremely important.

An access operator can contain both:

```text
Seek Predicates
```

and:

```text
Predicate
```

A seek predicate helps SQL Server navigate the index.

A residual predicate can require SQL Server to evaluate additional filtering after rows are accessed.

Conceptually:

```text
Index
  |
  |-- Seek Predicate
  |       |
  |       v
  |   locate candidate range
  |
  +-- Predicate
          |
          v
      additional filtering
```

Therefore, simply seeing an `Index Seek` icon doesn't prove that SQL Server read only the final number of returned rows.

Inspect the operator properties.

**Microsoft reference:**
[Showplan Logical and Physical Operators Reference — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/showplan-logical-and-physical-operators-reference?view=sql-server-ver17)

---

# 18. Key Lookup

A Key Lookup commonly appears when a nonclustered index helps locate qualifying rows but doesn't contain every column required by the query.

Conceptually:

```text
Nonclustered Index Seek
          |
          v
      matching keys
          |
          v
      Nested Loops
          |
          v
       Key Lookup
          |
          v
Additional columns retrieved
```

Example scenario:

```sql
SELECT
    SalesOrderID,
    CustomerID,
    OrderDate,
    TotalDue
FROM Sales.SalesOrderHeader
WHERE CustomerID = 11000;
GO
```

Suppose an index efficiently locates `CustomerID`, but additional output columns aren't available from that index.

SQL Server may perform lookups into another access structure to retrieve those columns.

A small number of lookups may be completely reasonable.

The concern is generally:

```text
Lookup cost
       ×
Number of executions
```

not merely the presence of a lookup operator.

---

# 19. Practical Lab — Demonstrating a Covering Index

Before creating lab indexes, verify existing indexes:

```sql
SELECT
    i.name,
    i.type_desc,
    i.is_unique
FROM sys.indexes AS i
WHERE i.object_id = OBJECT_ID(N'Sales.SalesOrderHeader')
ORDER BY i.index_id;
GO
```

For a controlled lab, create a temporary demonstration index only if an equivalent index doesn't already exist:

```sql
CREATE INDEX IX_Lab_SalesOrderHeader_CustomerID
ON Sales.SalesOrderHeader(CustomerID);
GO
```

Execute:

```sql
SELECT
    CustomerID,
    OrderDate,
    TotalDue
FROM Sales.SalesOrderHeader
WHERE CustomerID = 11000;
GO
```

Inspect whether additional lookups are required.

Then compare with a covering index:

```sql
DROP INDEX IX_Lab_SalesOrderHeader_CustomerID
ON Sales.SalesOrderHeader;
GO

CREATE INDEX IX_Lab_SalesOrderHeader_CustomerID
ON Sales.SalesOrderHeader(CustomerID)
INCLUDE (OrderDate, TotalDue);
GO
```

Execute the query again.

Compare:

```text
Logical reads
Plan shape
Lookup operators
Estimated cost
Actual runtime
Index size implications
```

Finally clean up:

```sql
DROP INDEX IX_Lab_SalesOrderHeader_CustomerID
ON Sales.SalesOrderHeader;
GO
```

## Production lesson

Don't automatically create every covering index suggested by a plan.

Additional indexes have costs:

```text
Storage
INSERT maintenance
UPDATE maintenance
DELETE maintenance
Statistics maintenance
Backup size
Buffer pool usage
```

Index design should consider the workload, not one query in isolation.

**Microsoft reference:**
[Index Architecture and Design Guide — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/sql-server-index-design-guide?view=sql-server-ver17)

---

# 20. Statistics

Statistics are fundamental to query optimization.

SQL Server uses statistics describing data distribution to estimate cardinality.

Conceptually:

```text
Statistics
     |
     v
Cardinality estimate
     |
     +-------------------+
     |                   |
     v                   v
Join strategy       Access strategy
     |                   |
     +---------+---------+
               |
               v
          Memory Grant
               |
               v
        Execution Plan
```

Inspect statistics associated with an AdventureWorks table:

```sql
SELECT
    s.name AS StatisticsName,
    s.auto_created,
    s.user_created,
    s.has_filter,
    STATS_DATE(s.object_id, s.stats_id) AS LastUpdated
FROM sys.stats AS s
WHERE s.object_id = OBJECT_ID(N'Sales.SalesOrderHeader')
ORDER BY s.name;
GO
```

Then inspect an individual statistics object:

```sql
DBCC SHOW_STATISTICS
(
    'Sales.SalesOrderHeader',
    '<statistics_name>'
);
GO
```

`DBCC SHOW_STATISTICS` exposes information including:

```text
Header
Density Vector
Histogram
```

Statistics quality matters because poor estimates can influence:

```text
Join selection
Memory grants
Parallelism
Access methods
Operator selection
```

**Microsoft reference:**
[Statistics — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/statistics/statistics?view=sql-server-ver17)

**Microsoft reference:**
[DBCC SHOW_STATISTICS — Microsoft Learn](https://learn.microsoft.com/en-us/sql/t-sql/database-console-commands/dbcc-show-statistics-transact-sql?view=sql-server-ver17)

---

# 21. Cardinality Estimation

Cardinality means the number of rows flowing through a relational operation.

The optimizer must estimate cardinality before execution.

Example:

```text
Optimizer estimate:       10 rows
Actual execution:    250,000 rows
```

That difference can matter significantly.

Suppose SQL Server expects:

```text
10 rows
```

and chooses:

```text
Nested Loops
```

but execution actually processes:

```text
250,000 rows
```

The chosen strategy might become expensive.

Likewise, an incorrect row estimate can contribute to an inappropriate memory grant.

The core troubleshooting comparison is therefore:

```text
Estimated Number of Rows
             vs.
Actual Number of Rows
```

**Microsoft reference:**
[Cardinality Estimation — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/performance/cardinality-estimation-sql-server?view=sql-server-ver17)

---

# 22. Join Operators

SQL Server commonly uses three physical join strategies:

```text
Nested Loops
Merge Join
Hash Match
```

None should automatically be classified as good or bad.

The appropriate join depends on:

```text
Input sizes
Indexes
Ordering
Predicates
Cardinality estimates
Available memory
Cost estimates
```

**Microsoft reference:**
[Joins — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/performance/joins?view=sql-server-ver17)

---

# 23. Nested Loops

Conceptually:

```text
Outer input
    |
    v
Read one row
    |
    v
Search inner input
    |
    v
Repeat
```

Nested Loops can work particularly well when the outer input is relatively small and the inner input can be accessed efficiently.

Example:

```sql
SELECT
    soh.SalesOrderID,
    soh.OrderDate,
    sod.ProductID,
    sod.OrderQty
FROM Sales.SalesOrderHeader AS soh
JOIN Sales.SalesOrderDetail AS sod
    ON sod.SalesOrderID = soh.SalesOrderID
WHERE soh.SalesOrderID = 43659;
GO
```

Do not diagnose Nested Loops solely from its presence.

Inspect:

```text
Outer input row count
Inner access method
Number of executions
Actual vs estimated rows
```

---

# 24. Hash Match

A Hash Match join is often useful for larger, unsorted inputs, particularly where useful ordered access isn't available.

Conceptually:

```text
Input A
   |
Build hash table
   |
   +--------------+
                  |
Input B           |
   |              |
Probe hash table--+
   |
   v
Matching rows
```

Hash operations can require substantial memory.

If insufficient memory is available for the operation, runtime behavior can involve `tempdb`.

Therefore inspect:

```text
Memory grant
Actual memory usage
Warnings
Spill information
Input cardinality
```

**Microsoft reference:**
[Joins — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/performance/joins?view=sql-server-ver17)

---

# 25. Merge Join

Merge Join works with sorted inputs.

Conceptually:

```text
Sorted input A ----\
                    >---- Merge Join
Sorted input B ----/
```

Existing index ordering can sometimes make Merge Join attractive.

If SQL Server must introduce expensive Sort operators to obtain the required order, the overall plan must be evaluated rather than considering the Merge Join alone.

---

# 26. SARGability

An important real-world performance issue occurs when a predicate prevents SQL Server from efficiently using an available index access path.

Compare:

```sql
WHERE OrderDate >= '2014-01-01'
  AND OrderDate <  '2015-01-01'
```

with:

```sql
WHERE YEAR(OrderDate) = 2014
```

The first form exposes the column directly in a range predicate.

The second applies a function to the indexed column.

A practical AdventureWorks comparison is:

```sql
SELECT
    SalesOrderID,
    OrderDate,
    CustomerID
FROM Sales.SalesOrderHeader
WHERE YEAR(OrderDate) = 2013;
GO
```

versus:

```sql
SELECT
    SalesOrderID,
    OrderDate,
    CustomerID
FROM Sales.SalesOrderHeader
WHERE OrderDate >= '20130101'
  AND OrderDate <  '20140101';
GO
```

Capture actual plans and compare:

```text
Access operator
Rows read
Rows returned
Predicate
Seek predicate
Logical reads
```

The goal isn't merely to make a Scan icon disappear.

The goal is to give the optimizer a predicate that can use available access structures efficiently.

---

# 27. Implicit Conversions

Datatype mismatches can introduce conversions into execution plans.

Example pattern:

```text
Column datatype
      ≠
Parameter datatype
```

Conversions can affect:

```text
Index usage
Cardinality estimation
CPU
Predicate evaluation
```

Execution plans can expose conversion-related expressions such as:

```text
CONVERT_IMPLICIT
```

When investigating these, compare:

```text
Column datatype
Parameter datatype
Literal datatype
Conversion direction
Predicate
Access method
```

The safest design is normally to use matching datatypes between:

```text
Columns
Parameters
Variables
Join columns
```

**Microsoft reference:**
[Data Type Conversion — Microsoft Learn](https://learn.microsoft.com/en-us/sql/t-sql/data-types/data-type-conversion-database-engine?view=sql-server-ver17)

---

# 28. Memory Grants

Some execution-plan operators require working memory.

Common examples include:

```text
Sort
Hash Join
Hash Aggregate
```

SQL Server can request query-execution memory before execution.

Conceptually:

```text
Estimated rows
      +
Estimated row size
      +
Plan operators
      |
      v
Requested memory grant
      |
      v
Runtime execution
```

Two broad problems can occur.

### Underestimated memory requirement

```text
Grant too small
      |
      v
Operator needs more working space
      |
      v
Possible spill to tempdb
```

### Overestimated memory requirement

```text
Grant much larger than necessary
      |
      v
Memory reserved unnecessarily
      |
      v
Reduced concurrency potential
```

Therefore, memory-grant troubleshooting should consider both **too little** and **too much** memory.

**Microsoft reference:**
[Memory Grants — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/performance/intelligent-query-processing-memory-grant-feedback?view=sql-server-ver17)

---

# 29. Sort and Hash Spills

Sort and Hash operators can require working space beyond the memory available to them during execution.

When this occurs, execution can use `tempdb`.

In actual plans, inspect warnings associated with affected operators.

Conceptually:

```text
Hash / Sort
     |
Memory insufficient
     |
     v
tempdb activity
     |
     v
Additional I/O
```

Do not immediately conclude that the server simply needs more RAM.

Investigate:

```text
Cardinality estimates
Statistics
Query design
Row width
Join strategy
Memory grant
Indexes
Concurrency
```

The spill may be a downstream symptom of a poor estimate rather than the root cause.

---

# 30. Parallel Execution Plans

SQL Server can use multiple workers to execute portions of a query.

A graphical plan may contain Parallelism operators such as:

```text
Distribute Streams
Repartition Streams
Gather Streams
```

Conceptually:

```text
                  Worker 1
                /
Input --> distribute --> Worker 2 --> gather --> output
                \
                  Worker 3
```

Parallel execution can improve performance for suitable workloads, but parallelism isn't automatically beneficial for every query.

Troubleshoot:

```text
Query cost
Row counts
Worker distribution
CPU consumption
Exchange operators
Serial zones
Elapsed time
```

Do not tune `MAXDOP` simply because a plan is parallel.

**Microsoft reference:**
[Configure the Maximum Degree of Parallelism — Microsoft Learn](https://learn.microsoft.com/en-us/sql/database-engine/configure-windows/configure-the-max-degree-of-parallelism-server-configuration-option?view=sql-server-ver17)

---

# 31. Parameter Sensitivity

Consider:

```sql
CREATE OR ALTER PROCEDURE dbo.GetCustomerOrders
    @CustomerID int
AS
BEGIN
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

Different customers may have different amounts of data.

Conceptually:

```text
Customer A --> very few rows
Customer B --> many rows
```

One execution strategy might not be optimal for every parameter distribution.

Historically this can contribute to parameter-sensitive performance behavior when a cached plan is reused for parameter values with substantially different selectivity.

**Microsoft reference:**
[Query Processing Architecture Guide — Parameter Sensitivity — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/query-processing-architecture-guide?view=sql-server-ver17)

---

# 32. Parameter Sensitive Plan Optimization

## Version distinction

**Parameter Sensitive Plan optimization is not new to SQL Server 2025.**

It was introduced in an earlier SQL Server release as part of Intelligent Query Processing.

PSP allows SQL Server to maintain multiple plan variants for parameter-sensitive workloads under supported conditions.

Conceptually:

```text
Parameterized query
       |
       v
Dispatcher
       |
       +--> Parameter range A --> Plan Variant 1
       |
       +--> Parameter range B --> Plan Variant 2
       |
       +--> Parameter range C --> Plan Variant 3
```

## SQL Server 2025 behavior

Microsoft documents additional PSP enhancements for SQL Server 2025 when using the required compatibility level.

Therefore, this SOP distinguishes:

```text
Original PSP capability
```

from:

```text
SQL Server 2025 PSP enhancements
```

rather than presenting the entire feature as new.

**Microsoft reference:**
[Parameter Sensitive Plan Optimization — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/performance/parameter-sensitive-plan-optimization?view=sql-server-ver17)

---

# 33. SQL Server 2025 — Optional Parameter Plan Optimization

SQL Server 2025 introduces important optimizer behavior for optional parameter patterns through Optional Parameter Plan Optimization where documented prerequisites are satisfied.

A common optional-search pattern is:

```sql
WHERE CustomerID = @CustomerID
   OR @CustomerID IS NULL
```

The runtime requirements can be very different.

```text
@CustomerID = specific value
        |
        v
Selective result

@CustomerID = NULL
        |
        v
Broad result
```

A single static plan may not be optimal for both cases.

OPPO belongs to the Multiplan optimization family and can create dispatcher/variant behavior for supported optional parameter scenarios.

## Important

Do not assume OPPO is active merely because SQL Server 2025 is installed.

Verify:

```text
Database compatibility level
Database-scoped configuration
Query eligibility
Actual generated plan
```

**Microsoft reference:**
[Optional Parameter Plan Optimization — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/performance/optional-parameter-optimization?view=sql-server-ver17)

---

# 34. Plan Cache

Compiled plans can be stored and reused.

Conceptually:

```text
Query
 |
 v
Is reusable plan available?
 |
 +---- Yes ---> Reuse cached plan
 |
 +---- No ----> Compile
                  |
                  v
                Cache
```

Plan reuse reduces compilation overhead.

However, a reusable plan isn't necessarily optimal for every runtime situation.

Useful DMVs include:

```sql
sys.dm_exec_cached_plans
sys.dm_exec_query_stats
sys.dm_exec_sql_text
sys.dm_exec_query_plan
```

Example:

```sql
SELECT TOP (20)
    qs.execution_count,
    qs.total_worker_time,
    qs.total_elapsed_time,
    qs.total_logical_reads,
    qs.plan_handle,
    qs.sql_handle
FROM sys.dm_exec_query_stats AS qs
ORDER BY qs.total_worker_time DESC;
GO
```

Production interpretation must consider that DMV information represents currently available cached information and can change as plans enter or leave cache.

**Microsoft reference:**
[sys.dm_exec_query_stats — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-exec-query-stats-transact-sql?view=sql-server-ver17)

---

# 35. Query Store

Query Store maintains historical information about queries, plans, and runtime statistics.

This makes it extremely valuable when the issue is:

> The query was fast yesterday but is slow today.

A single current execution plan may not reveal what changed.

Query Store can help compare:

```text
Query
  |
  +--> Historical Plan A
  |
  +--> Historical Plan B
  |
  +--> Current Plan C
```

This helps investigate plan regressions.

Check Query Store configuration:

```sql
SELECT
    actual_state_desc,
    desired_state_desc,
    current_storage_size_mb,
    max_storage_size_mb
FROM sys.database_query_store_options;
GO
```

Query Store should be part of the normal production execution-plan troubleshooting workflow.

**Microsoft reference:**
[Monitor Performance by Using Query Store — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/performance/monitoring-performance-by-using-the-query-store?view=sql-server-ver17)

---

# 36. Query Store Plan Forcing

When Query Store shows that a known historical plan performs better than a regressed plan, SQL Server provides mechanisms for plan forcing.

However, forcing should be treated as a controlled mitigation rather than a substitute for root-cause analysis.

Before forcing, determine whether the underlying issue is:

```text
Statistics
Index change
Parameter sensitivity
Cardinality estimation
Query change
Schema change
Data distribution
Configuration change
```

A forced plan should also be monitored after implementation.

**Microsoft reference:**
[Query Store Usage Scenarios — Microsoft Learn](https://learn.microsoft.com/en-us/sql/relational-databases/performance/query-store-usage-scenarios?view=sql-server-ver17)

---

# 37. Query Hints

SQL Server supports query hints that influence optimizer behavior.

Examples include:

```text
MAXDOP
RECOMPILE
OPTIMIZE FOR
USE HINT
```

Example:

```sql
SELECT
    SalesOrderID,
    CustomerID,
    OrderDate
FROM Sales.SalesOrderHeader
WHERE CustomerID = 11000
OPTION (RECOMPILE);
GO
```

Hints should not be the first reaction to an undesirable plan.

First understand:

```text
Why did the optimizer choose this plan?
```

A hint can change optimizer behavior without correcting the underlying reason the original plan was selected.

**Microsoft reference:**
[Query Hints — Microsoft Learn](https://learn.microsoft.com/en-us/sql/t-sql/queries/hints-transact-sql-query?view=sql-server-ver17)

---

# 38. Real-Time Scenario — Query Suddenly Becomes Slow

## Incident

Application team reports:

```text
Order lookup API normally completes in 200 ms.
Today some calls require 8 seconds.
```

## Step 1 — Identify the exact query

Do not start by rebuilding indexes.

Identify:

```text
Query text
Database
Parameter values
Execution frequency
Current duration
Normal duration
```

## Step 2 — Capture runtime information

Use appropriate production-safe mechanisms such as:

```text
Query Store
DMVs
Actual plan where appropriate
Extended Events where required
```

## Step 3 — Compare estimated and actual rows

Example:

```text
Estimated rows = 12
Actual rows    = 85,000
```

That is an important clue.

## Step 4 — Follow the impact downstream

The estimate may influence:

```text
Nested Loops selection
Repeated Key Lookups
Small memory grant
Serial execution
Join ordering
```

## Step 5 — Investigate the cause

Check:

```text
Statistics
Parameter sensitivity
Predicate design
Implicit conversions
Recent schema changes
Recent index changes
Data distribution
Compatibility level
Query Store plan history
```

## Step 6 — Compare historical plans

If Query Store contains:

```text
Plan 1 --> historically fast
Plan 2 --> currently slow
```

determine why the optimizer changed plans.

## Step 7 — Correct the root cause

Possible corrections depend on evidence and can include:

```text
Statistics correction
Query rewrite
Index redesign
Datatype correction
PSP/OPPO behavior
Configuration correction
Controlled plan forcing
```

Do not select the fix before establishing the cause.

---

# 39. Real-Time Scenario — High CPU

A production server reports sustained CPU pressure.

Start with expensive cached-query statistics rather than assuming the execution plan itself is the root problem.

Example:

```sql
SELECT TOP (20)
    qs.execution_count,
    qs.total_worker_time,
    qs.total_worker_time /
        NULLIF(qs.execution_count, 0) AS avg_worker_time,
    qs.total_elapsed_time,
    qs.total_logical_reads,
    qs.plan_handle,
    qs.sql_handle
FROM sys.dm_exec_query_stats AS qs
ORDER BY qs.total_worker_time DESC;
GO
```

Then correlate the expensive statements with their SQL text and plans.

Investigate:

```text
Large scans
Repeated lookups
Bad cardinality estimates
Expensive expressions
Excessive executions
Parallelism
Sorts
Hashes
Implicit conversions
```

High CPU troubleshooting should consider both:

```text
Cost per execution
```

and:

```text
Execution frequency
```

A 10 ms query executed millions of times can be more important than a single 10-second query.

---

# 40. Real-Time Scenario — High Logical Reads

Use:

```sql
SET STATISTICS IO ON;
SET STATISTICS TIME ON;
GO
```

Execute the controlled test query.

Then:

```sql
SET STATISTICS IO OFF;
SET STATISTICS TIME OFF;
GO
```

Correlate the numbers with the actual execution plan.

Look for:

```text
Scans reading unnecessary rows
Nonselective predicates
Repeated Key Lookups
Residual predicates
Poor join strategy
Missing or unsuitable indexes
```

Do not optimize only for elapsed time from a single execution.

Caching and server activity can affect elapsed time.

Logical reads provide another important dimension.

**Microsoft reference:**
[SET STATISTICS IO — Microsoft Learn](https://learn.microsoft.com/en-us/sql/t-sql/statements/set-statistics-io-transact-sql?view=sql-server-ver17)

**Microsoft reference:**
[SET STATISTICS TIME — Microsoft Learn](https://learn.microsoft.com/en-us/sql/t-sql/statements/set-statistics-time-transact-sql?view=sql-server-ver17)

---

# 41. Real-Time Scenario — tempdb Spill

Suppose the actual plan reports a warning around a Sort or Hash operator.

Troubleshooting sequence:

```text
Spill warning
      |
      v
Inspect memory grant
      |
      v
Compare estimated vs actual rows
      |
      v
Inspect statistics
      |
      v
Inspect query and predicates
      |
      v
Inspect indexing / ordering
      |
      v
Determine root cause
```

Avoid:

```text
Spill
  |
  v
Immediately add RAM
```

The memory shortage at that operator may have originated from inaccurate cardinality estimates.

---

# 42. Real-Time Scenario — Key Lookup Explosion

Suppose the plan contains:

```text
Index Seek
    |
Nested Loops
    |
Key Lookup
```

At first glance this can appear efficient.

Then inspect:

```text
Actual executions of Key Lookup = 400,000
```

The issue isn't simply:

```text
Key Lookup exists
```

The issue is:

```text
Key Lookup
    ×
400,000 executions
```

Possible investigations include:

```text
Can the result return fewer rows?
Can an existing index be improved?
Would INCLUDE columns make sense?
Is the current access path still appropriate?
Would the additional index cost be justified?
```

Always evaluate the full workload before introducing a wider index.

---

# 43. Real-Time Scenario — Parameter-Sensitive Workload

Procedure:

```sql
CREATE OR ALTER PROCEDURE dbo.GetOrdersByCustomer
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

Test different parameter values.

```sql
EXEC dbo.GetOrdersByCustomer @CustomerID = 11000;
GO
```

Then identify customers with different row distributions:

```sql
SELECT TOP (20)
    CustomerID,
    COUNT(*) AS OrderCount
FROM Sales.SalesOrderHeader
GROUP BY CustomerID
ORDER BY COUNT(*) DESC;
GO
```

Test representative high- and low-cardinality values.

Compare:

```text
Plan variants
Actual rows
Estimated rows
Access methods
Join choices
Query Store information
```

For SQL Server 2025, also determine whether supported PSP behavior is involved rather than treating every parameter-sensitive query as traditional parameter-sniffing behavior.

---

# 44. SQL Server 2025 Features Must Be Verified Separately

For SQL Server 2025-specific analysis, always establish:

```text
1. Engine version
2. Database compatibility level
3. Database-scoped configuration
4. Feature eligibility
5. Actual plan evidence
```

Do not infer:

```text
SQL Server 2025 installed
        =
Every SQL Server 2025 optimizer feature active
```

That assumption can lead to incorrect troubleshooting conclusions.

**Microsoft reference:**
[Database Scoped Configurations — Microsoft Learn](https://learn.microsoft.com/en-us/sql/t-sql/statements/alter-database-scoped-configuration-transact-sql?view=sql-server-ver17)

---

# 45. SQL Server 2025 Preview Features

Any execution-plan or optimizer functionality that Microsoft currently identifies as Preview must be marked in this SOP as:

> **SQL Server 2025 Preview**

Preview functionality must be checked against the current SQL Server 2025 documentation because Preview status can change across releases and cumulative updates.

Preview functionality should not be presented as universally enabled or production-ready simply because the Database Engine itself is generally available.

**Microsoft reference:**
[SQL Server 2025 Release Notes — Microsoft Learn](https://learn.microsoft.com/en-us/sql/sql-server/sql-server-2025-release-notes?view=sql-server-ver17)

---

# 46. Production Execution-Plan Troubleshooting SOP

Use the following order.

```text
1. Identify the exact slow statement
              |
              v
2. Establish normal vs abnormal behavior
              |
              v
3. Capture runtime evidence
              |
              v
4. Review Query Store history
              |
              v
5. Inspect actual execution plan
              |
              v
6. Compare estimated vs actual rows
              |
              v
7. Inspect access methods
              |
              v
8. Inspect predicates
              |
              v
9. Inspect join algorithms
              |
              v
10. Inspect lookups
              |
              v
11. Inspect memory grant
              |
              v
12. Inspect spills
              |
              v
13. Inspect parallelism
              |
              v
14. Inspect statistics
              |
              v
15. Check parameter sensitivity
              |
              v
16. Check SQL Server 2025 IQP behavior
              |
              v
17. Identify root cause
              |
              v
18. Implement controlled correction
              |
              v
19. Compare before/after metrics
              |
              v
20. Monitor for regression
```

---

# 47. What Not to Do During Plan Troubleshooting

Avoid these common mistakes:

```text
Scan exists
    -> create index immediately

Missing-index suggestion
    -> create index immediately

High-cost operator
    -> assume root cause

Parallel plan
    -> reduce MAXDOP immediately

Spill
    -> add memory immediately

Bad plan
    -> clear entire plan cache

Parameter issue
    -> add RECOMPILE everywhere

Plan regression
    -> force old plan permanently without investigation
```

Each of these actions can hide the real cause or create a different production problem.

---

# 48. Before-and-After Validation

Any execution-plan optimization should have measurable evidence.

Capture before:

```text
Execution duration
CPU time
Logical reads
Physical reads where relevant
Actual rows
Estimated rows
Memory grant
Spills
Plan shape
Execution count
```

Apply one controlled change.

Then capture the same measurements after the change.

Example:

```text
Before
--------------------------------
Duration       : 4200 ms
CPU            : 3100 ms
Logical reads  : 180,000
Spill          : Yes

After
--------------------------------
Duration       : 420 ms
CPU            : 260 ms
Logical reads  : 8,500
Spill          : No
```

Do not declare success based only on:

```text
Estimated plan cost decreased.
```

Validate actual runtime behavior.

---

# 49. Advanced Troubleshooting Principle

The most useful way to interpret execution plans is through **cause and effect**.

For example:

```text
Data distribution changed
        |
        v
Statistics no longer represent reality
        |
        v
Incorrect cardinality estimate
        |
        v
Nested Loops selected
        |
        v
Large inner-side execution count
        |
        v
Hundreds of thousands of Key Lookups
        |
        v
High logical reads
        |
        v
High CPU
        |
        v
Slow application request
```

The Key Lookup is visible in the plan.

But it might not be the root cause.

This distinction separates:

```text
Plan reading
```

from:

```text
Plan troubleshooting
```

---

# 50. Recommended Execution-Plan Analysis Checklist

For every important slow query, inspect:

* [ ] SQL Server version
* [ ] Database compatibility level
* [ ] Query text
* [ ] Parameter values
* [ ] Query Store history
* [ ] Estimated rows
* [ ] Actual rows
* [ ] Number of executions
* [ ] Index Seek / Scan behavior
* [ ] Rows read vs rows returned
* [ ] Seek predicates
* [ ] Residual predicates
* [ ] Key Lookups
* [ ] Join operators
* [ ] Sort operators
* [ ] Hash operators
* [ ] Spools
* [ ] Memory grant
* [ ] Spill warnings
* [ ] Parallelism
* [ ] Statistics
* [ ] SARGability
* [ ] Implicit conversions
* [ ] Parameter sensitivity
* [ ] PSP eligibility/behavior
* [ ] OPPO eligibility/behavior
* [ ] SQL Server 2025-specific optimizer behavior
* [ ] Query Store plan regression
* [ ] Before/after CPU
* [ ] Before/after logical reads
* [ ] Before/after elapsed time

---

# 51. Core Microsoft Documentation Used Throughout This SOP

Technical references are intentionally placed beside the relevant sections rather than relying only on this summary.

Primary official documentation includes:

**Query processing architecture**
[Query Processing Architecture Guide](https://learn.microsoft.com/en-us/sql/relational-databases/query-processing-architecture-guide?view=sql-server-ver17)

**Execution plans**
[Display and Save Execution Plans](https://learn.microsoft.com/en-us/sql/relational-databases/performance/display-and-save-execution-plans?view=sql-server-ver17)

**Execution-plan operators**
[Showplan Logical and Physical Operators Reference](https://learn.microsoft.com/en-us/sql/relational-databases/showplan-logical-and-physical-operators-reference?view=sql-server-ver17)

**Statistics**
[Statistics](https://learn.microsoft.com/en-us/sql/relational-databases/statistics/statistics?view=sql-server-ver17)

**Cardinality estimation**
[Cardinality Estimation](https://learn.microsoft.com/en-us/sql/relational-databases/performance/cardinality-estimation-sql-server?view=sql-server-ver17)

**Joins**
[Joins](https://learn.microsoft.com/en-us/sql/relational-databases/performance/joins?view=sql-server-ver17)

**Indexes**
[Index Architecture and Design Guide](https://learn.microsoft.com/en-us/sql/relational-databases/sql-server-index-design-guide?view=sql-server-ver17)

**Query Store**
[Monitor Performance by Using Query Store](https://learn.microsoft.com/en-us/sql/relational-databases/performance/monitoring-performance-by-using-the-query-store?view=sql-server-ver17)

**Parameter Sensitive Plan optimization**
[Parameter Sensitive Plan Optimization](https://learn.microsoft.com/en-us/sql/relational-databases/performance/parameter-sensitive-plan-optimization?view=sql-server-ver17)

**Optional Parameter Plan Optimization**
[Optional Parameter Plan Optimization](https://learn.microsoft.com/en-us/sql/relational-databases/performance/optional-parameter-optimization?view=sql-server-ver17)

**Query hints**
[Query Hints](https://learn.microsoft.com/en-us/sql/t-sql/queries/hints-transact-sql-query?view=sql-server-ver17)

**SQL Server 2025**
[What's New in SQL Server 2025](https://learn.microsoft.com/en-us/sql/sql-server/what-s-new-in-sql-server-2025?view=sql-server-ver17)

**SQL Server 2025 release status**
[SQL Server 2025 Release Notes](https://learn.microsoft.com/en-us/sql/sql-server/sql-server-2025-release-notes?view=sql-server-ver17)

**AdventureWorks**
[AdventureWorks Sample Databases](https://learn.microsoft.com/en-us/sql/samples/adventureworks-install-configure?view=sql-server-ver17)

---

# 52. Final SOP Principle

An execution plan should never be reduced to:

```text
Seek = good
Scan = bad
```

or:

```text
Highest percentage operator = problem
```

or:

```text
Missing index recommendation = solution
```

Professional SQL Server plan analysis follows the chain:

```text
Business symptom
       |
       v
Query workload
       |
       v
Runtime evidence
       |
       v
Execution plan
       |
       v
Cardinality estimates
       |
       v
Statistics / parameters / predicates
       |
       v
Optimizer decision
       |
       v
Runtime consequence
       |
       v
Root cause
       |
       v
Controlled correction
       |
       v
Measured validation
```

The objective isn't to make an execution plan **look better**.

The objective is to understand why SQL Server selected that plan, determine whether the strategy is appropriate for the real workload, correct the actual cause when necessary, and prove the improvement using measurable runtime evidence.
