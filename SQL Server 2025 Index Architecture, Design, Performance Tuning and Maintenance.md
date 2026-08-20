# Technical SOP — SQL Server 2025 Index Architecture, Design, Performance Tuning and Maintenance

## Clustered, Nonclustered, Covering, Filtered, Columnstore and Advanced Index Types

**Database Platform:** Microsoft SQL Server 2025 (17.x)

**Sample Databases:** WideWorldImporters / WideWorldImportersDW

**Audience:** SQL Server DBAs, Database Engineers, Developers, Technical Architects, Production Support Engineers

**Level:** Fundamentals → Intermediate → Advanced → Production Operations

---

# 1. Purpose

Indexes are one of the most important SQL Server performance components.

A correctly designed index can change a query from reading millions of rows to reading only a few pages. A badly designed indexing strategy can have the opposite effect by increasing:

* storage;
* memory usage;
* transaction-log generation;
* `INSERT` cost;
* `UPDATE` cost;
* `DELETE` cost;
* blocking;
* maintenance duration.

This SOP explains SQL Server 2025 indexing from fundamentals through production-level design and troubleshooting.

The article covers:

1. Index fundamentals
2. Heap architecture
3. Clustered indexes
4. Nonclustered indexes
5. Composite indexes
6. Included columns
7. Covering indexes
8. Unique indexes
9. Filtered indexes
10. Computed-column indexes
11. Rowstore versus columnstore
12. Clustered columnstore indexes
13. Nonclustered columnstore indexes
14. Ordered columnstore indexes
15. Indexed views
16. XML indexes
17. Spatial indexes
18. Full-text indexes
19. Memory-optimized indexes
20. SQL Server 2025 JSON indexes
21. SQL Server 2025 vector indexes
22. Execution-plan analysis
23. Key lookups
24. SARGability
25. Missing-index DMVs
26. Index-usage DMVs
27. Index operational statistics
28. Fragmentation
29. Statistics
30. Reorganize versus rebuild
31. Online and resumable operations
32. Fill factor
33. Compression
34. Duplicate/overlapping indexes
35. Production index-design methodology
36. WideWorldImporters practical scenarios
37. Troubleshooting workflow
38. Production checklist

---

# 2. Microsoft Reference Baseline

The primary Microsoft reference for index architecture and design is:

**Microsoft Learn — SQL Server Index Architecture and Design Guide**

[https://learn.microsoft.com/en-us/sql/relational-databases/sql-server-index-design-guide?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/sql-server-index-design-guide?view=sql-server-ver17)

Additional Microsoft references are provided throughout this SOP.

SQL Server 2025 is version **17.x**.

For SQL Server 2025-specific functionality:

[https://learn.microsoft.com/en-us/sql/sql-server/what-s-new-in-sql-server-2025?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/sql-server/what-s-new-in-sql-server-2025?view=sql-server-ver17)

---

# 3. WideWorldImporters Lab Environment

Microsoft provides WideWorldImporters as a SQL Server sample workload.

Two databases are particularly useful.

## 3.1 WideWorldImporters

`WideWorldImporters` represents an OLTP workload.

Typical tables include:

```text
Sales.Customers
Sales.Orders
Sales.OrderLines
Purchasing.PurchaseOrders
Purchasing.PurchaseOrderLines
Warehouse.StockItems
Warehouse.StockItemTransactions
Application.People
```

Use this database for:

* clustered indexes;
* nonclustered indexes;
* composite indexes;
* covering indexes;
* filtered indexes;
* lookup demonstrations;
* OLTP query tuning.

Microsoft installation documentation:

[https://learn.microsoft.com/en-us/sql/samples/wide-world-importers-oltp-install-configure?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/samples/wide-world-importers-oltp-install-configure?view=sql-server-ver17)

---

## 3.2 WideWorldImportersDW

`WideWorldImportersDW` represents an analytical/data-warehouse workload.

It uses a star-schema design and contains fact and dimension tables.

It is better suited for:

* columnstore indexes;
* analytical queries;
* aggregation;
* large scans;
* segment elimination;
* warehouse workloads.

Microsoft database catalog:

[https://learn.microsoft.com/en-us/sql/samples/wide-world-importers-dw-database-catalog?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/samples/wide-world-importers-dw-database-catalog?view=sql-server-ver17)

Microsoft installation documentation:

[https://learn.microsoft.com/en-us/sql/samples/wide-world-importers-dw-install-configure?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/samples/wide-world-importers-dw-install-configure?view=sql-server-ver17)

---

# 4. Verify SQL Server Version

Run:

```sql
SELECT
    @@SERVERNAME AS ServerName,
    @@VERSION AS SQLServerVersion;
GO
```

Verify database compatibility:

```sql
SELECT
    name,
    compatibility_level
FROM sys.databases
WHERE name IN
(
    N'WideWorldImporters',
    N'WideWorldImportersDW'
);
GO
```

Select the OLTP database:

```sql
USE WideWorldImporters;
GO
```

---

# 5. Index Fundamentals

Consider a table containing:

```text
10,000,000 Orders
```

Suppose the application executes:

```sql
SELECT
    OrderID,
    CustomerID,
    OrderDate
FROM Sales.Orders
WHERE CustomerID = 832;
```

Without a useful access path, SQL Server might need to examine a large portion of the table.

Conceptually:

```text
                    Query
                      |
                      v
              Query Optimizer
                      |
          +-----------+-----------+
          |                       |
          v                       v
        Scan                     Seek
          |                       |
    Read many rows          Navigate B-tree
                                  |
                                  v
                            Required rows
```

An index gives SQL Server another possible way of locating data.

However, an index isn't automatically used just because it exists.

The **Query Optimizer** evaluates available alternatives and estimates which execution strategy has the lowest cost.

---

# 6. Indexes Have a Cost

An index improves some read operations but introduces additional work.

Suppose a table has:

```text
1 clustered index
8 nonclustered indexes
```

An `INSERT` might require SQL Server to modify:

```text
Base table / clustered index
+
Nonclustered index 1
+
Nonclustered index 2
+
...
+
Nonclustered index 8
```

Therefore:

> Do not create indexes only because an individual query becomes faster.

Index design must consider the complete workload.

Important considerations include:

```text
SELECT performance
INSERT performance
UPDATE performance
DELETE performance
Storage
Memory
Transaction log
Maintenance
Concurrency
Business importance
Query frequency
```

---

# 7. SQL Server Rowstore B-Tree Architecture

Traditional clustered and nonclustered SQL Server indexes use a B-tree-style structure.

Simplified architecture:

```text
                    ROOT
                      |
             +--------+--------+
             |                 |
      INTERMEDIATE       INTERMEDIATE
             |                 |
         +---+---+          +--+---+
         |       |          |      |
         v       v          v      v
       LEAF    LEAF       LEAF    LEAF
```

SQL Server can navigate from the root toward the required leaf pages.

This is why an index can locate a small subset of rows without scanning an entire table.

---

# 8. Heap

A **heap** is a table without a clustered index.

In `sys.indexes`:

```text
index_id = 0
```

represents a heap.

Check:

```sql
SELECT
    s.name AS SchemaName,
    t.name AS TableName,
    i.index_id,
    i.name AS IndexName,
    i.type_desc
FROM sys.tables AS t
JOIN sys.schemas AS s
    ON s.schema_id = t.schema_id
LEFT JOIN sys.indexes AS i
    ON i.object_id = t.object_id
WHERE t.name = N'Orders'
ORDER BY i.index_id;
GO
```

A heap isn't automatically bad.

Potential heap scenarios include:

* staging tables;
* transient ETL tables;
* bulk-load staging;
* tables that are loaded and completely consumed;
* specialized workloads.

But a heap should normally be an intentional design decision rather than something created accidentally.

---

# 9. Clustered Index

A clustered index determines how table rows are organized according to the clustered key.

The leaf level contains the actual data rows.

Conceptually:

```text
Clustered Index

             Root
              |
       +------+------+
       |             |
       v             v
 Intermediate    Intermediate
       |             |
       v             v

     LEAF LEVEL
+-----------------------+
| Actual table rows     |
+-----------------------+
```

A table can have only **one clustered index**.

Microsoft reference:

[https://learn.microsoft.com/en-us/sql/relational-databases/indexes/clustered-and-nonclustered-indexes-described?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/clustered-and-nonclustered-indexes-described?view=sql-server-ver17)

---

# 10. Clustered Index Example

Create a demonstration table:

```sql
CREATE TABLE dbo.OrderIndexDemo
(
    OrderID      bigint        NOT NULL,
    CustomerID   int           NOT NULL,
    OrderDate    date          NOT NULL,
    TotalAmount  decimal(18,2) NOT NULL
);
GO
```

Create the clustered index:

```sql
CREATE UNIQUE CLUSTERED INDEX CX_OrderIndexDemo_OrderID
ON dbo.OrderIndexDemo(OrderID);
GO
```

Now `OrderID` becomes the clustered key.

---

# 11. Selecting a Clustered Key

A good OLTP clustered key is often:

```text
Narrow
Stable
Unique
Frequently useful
Preferably increasing
```

## Narrow

Smaller keys consume less space.

This becomes especially important because the clustered key participates in locating rows from nonclustered indexes.

## Stable

Avoid changing the clustered key frequently.

Changing it can cause substantial additional work.

## Unique

A unique clustered key avoids SQL Server having to internally distinguish duplicate clustered-key values.

## Increasing

Sequential keys often make insert behavior easier to manage than highly random insertion patterns, although workload characteristics must always be considered.

---

# 12. Poor Clustered-Key Example

Consider:

```sql
CREATE CLUSTERED INDEX CX_Customer_Bad
ON dbo.CustomerDemo
(
    CustomerName,
    AddressLine1,
    AddressLine2,
    PostalCode
);
```

Potential problems:

```text
Wide key
Potentially mutable values
Large nonclustered row locators
More storage
More memory
More I/O
Higher update cost
```

Do not choose a clustered key merely because users frequently see that column.

---

# 13. Nonclustered Index

A nonclustered index is separate from the underlying table structure.

Simplified:

```text
NONCLUSTERED INDEX

CustomerID
---------------------
100  -> Row locator
105  -> Row locator
110  -> Row locator
832  -> Row locator
900  -> Row locator
```

The leaf level contains:

```text
Nonclustered key
+
Row locator
+
Included columns, when defined
```

Microsoft reference:

[https://learn.microsoft.com/en-us/sql/relational-databases/indexes/create-nonclustered-indexes?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/create-nonclustered-indexes?view=sql-server-ver17)

---

# 14. Row Locator

The row locator depends on the underlying table.

## Clustered table

The nonclustered index uses the clustered key to locate the base row.

```text
Nonclustered index
        |
        v
Clustered key
        |
        v
Clustered index
        |
        v
Actual row
```

## Heap

The nonclustered index uses a row identifier that points toward the heap row.

This architectural difference is important when analyzing execution plans.

---

# 15. WideWorldImporters Nonclustered Index Scenario

Suppose an application frequently searches orders by customer.

```sql
SELECT
    OrderID,
    CustomerID,
    OrderDate,
    ExpectedDeliveryDate
FROM Sales.Orders
WHERE CustomerID = 832;
GO
```

First inspect existing indexes.

```sql
SELECT
    i.index_id,
    i.name,
    i.type_desc,
    i.is_unique,
    i.is_primary_key,
    i.is_unique_constraint
FROM sys.indexes AS i
WHERE i.object_id = OBJECT_ID(N'Sales.Orders')
ORDER BY i.index_id;
GO
```

Also inspect the indexed columns:

```sql
SELECT
    i.name AS IndexName,
    ic.key_ordinal,
    ic.is_included_column,
    c.name AS ColumnName
FROM sys.indexes AS i
JOIN sys.index_columns AS ic
    ON i.object_id = ic.object_id
   AND i.index_id = ic.index_id
JOIN sys.columns AS c
    ON ic.object_id = c.object_id
   AND ic.column_id = c.column_id
WHERE i.object_id = OBJECT_ID(N'Sales.Orders')
ORDER BY
    i.index_id,
    ic.key_ordinal,
    ic.index_column_id;
GO
```

Never blindly create an index without checking existing indexes.

---

# 16. Index Seek

An Index Seek means SQL Server can navigate to a relevant portion of an index.

Conceptually:

```text
                Root
                 |
          Customer ranges
                 |
          CustomerID 832
                 |
                 v
           Matching rows
```

For highly selective predicates, this can be efficient.

---

# 17. Index Scan

An Index Scan means SQL Server reads a broader portion of an index.

```text
Index
 |
 +--> Page
 +--> Page
 +--> Page
 +--> Page
 +--> Page
```

A scan isn't automatically a performance problem.

Suppose:

```text
Table rows      = 10,000,000
Required rows   = 9,000,000
```

Reading most of the table can be more efficient than performing millions of individual seeks and lookups.

Therefore:

> Seek = good and Scan = bad is an oversimplification.

Always evaluate:

```text
Rows read
Rows returned
I/O
CPU
Elapsed time
Predicate selectivity
Execution-plan estimates
```

---

# 18. Key Lookup

Consider:

```sql
SELECT
    CustomerID,
    OrderDate,
    ExpectedDeliveryDate,
    Comments
FROM Sales.Orders
WHERE CustomerID = 832;
```

Suppose the available nonclustered index contains only:

```text
CustomerID
```

SQL Server can locate qualifying index rows, but it still needs:

```text
OrderDate
ExpectedDeliveryDate
Comments
```

It might perform:

```text
Nonclustered Index Seek
          |
          v
      Key Lookup
          |
          v
        Result
```

A lookup isn't automatically bad.

For:

```text
3 rows
```

a lookup might be ideal.

For:

```text
300,000 rows
```

repeated lookups can become expensive.

---

# 19. Covering Index

A covering index contains the columns necessary to satisfy a query without retrieving additional columns from the base structure.

Example:

```sql
CREATE NONCLUSTERED INDEX IX_Orders_CustomerID_Cover
ON Sales.Orders(CustomerID)
INCLUDE
(
    OrderDate,
    ExpectedDeliveryDate
);
GO
```

Query:

```sql
SELECT
    CustomerID,
    OrderDate,
    ExpectedDeliveryDate
FROM Sales.Orders
WHERE CustomerID = 832;
GO
```

Potential execution:

```text
Before

Index Seek
    |
Key Lookup
    |
Result


After

Index Seek
    |
Result
```

Microsoft reference:

[https://learn.microsoft.com/en-us/sql/relational-databases/indexes/create-indexes-with-included-columns?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/create-indexes-with-included-columns?view=sql-server-ver17)

---

# 20. Key Columns Versus INCLUDE Columns

Consider:

```sql
CREATE NONCLUSTERED INDEX IX_Orders_Customer_OrderDate
ON Sales.Orders
(
    CustomerID,
    OrderDate
)
INCLUDE
(
    ExpectedDeliveryDate,
    ContactPersonID
);
GO
```

The architecture is:

```text
KEY COLUMNS
--------------------
CustomerID
OrderDate

INCLUDED COLUMNS
--------------------
ExpectedDeliveryDate
ContactPersonID
```

Key columns participate in the ordered index key.

Included columns don't form part of the search key.

Use included columns primarily to cover output requirements without unnecessarily increasing the key width.

---

# 21. Composite Index

A composite index contains multiple key columns.

Example:

```sql
CREATE INDEX IX_Orders_Customer_OrderDate
ON Sales.Orders
(
    CustomerID,
    OrderDate
);
GO
```

Conceptually:

```text
CustomerID
    |
    +---- OrderDate
```

Column order matters.

This index can naturally support:

```sql
WHERE CustomerID = 832;
```

and:

```sql
WHERE CustomerID = 832
  AND OrderDate >= '2016-01-01';
```

It isn't equivalent to:

```sql
CREATE INDEX IX_Orders_OrderDate_Customer
ON Sales.Orders
(
    OrderDate,
    CustomerID
);
```

The two indexes support different access patterns.

---

# 22. Composite Index Real-Time Scenario

Application query:

```sql
SELECT
    OrderID,
    OrderDate,
    ExpectedDeliveryDate
FROM Sales.Orders
WHERE CustomerID = 832
  AND OrderDate >= '2016-01-01'
ORDER BY OrderDate;
GO
```

Potential design:

```sql
CREATE INDEX IX_Orders_Customer_OrderDate
ON Sales.Orders
(
    CustomerID,
    OrderDate
)
INCLUDE
(
    ExpectedDeliveryDate
);
GO
```

Reasoning:

```text
CustomerID
    -> Equality predicate

OrderDate
    -> Range predicate
    -> Ordering requirement

ExpectedDeliveryDate
    -> Output only
```

This illustrates an important design principle:

```text
Predicate / ordering requirements
        |
        v
Candidate key columns

Output-only requirements
        |
        v
Candidate INCLUDE columns
```

It isn't a universal formula. Production design must consider the entire workload.

---

# 23. ASC and DESC Keys

SQL Server supports ascending and descending key definitions.

Example:

```sql
CREATE INDEX IX_Orders_Customer_OrderDate_DESC
ON Sales.Orders
(
    CustomerID ASC,
    OrderDate DESC
);
GO
```

Potential workload:

```sql
SELECT TOP (10)
    OrderID,
    OrderDate
FROM Sales.Orders
WHERE CustomerID = 832
ORDER BY OrderDate DESC;
GO
```

This can be useful for:

```text
Latest orders
Latest transactions
Latest audit entries
Latest messages
Recent events
```

---

# 24. Unique Index

A unique index guarantees uniqueness of its key.

Example:

```sql
CREATE UNIQUE INDEX UX_CustomerDemo_AccountNumber
ON dbo.CustomerDemo(AccountNumber);
```

Typical business scenarios:

```text
AccountNumber
EmployeeNumber
InvoiceNumber
ExternalTransactionID
```

Use uniqueness only when it represents a real business rule.

Microsoft reference:

[https://learn.microsoft.com/en-us/sql/relational-databases/indexes/create-unique-indexes?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/create-unique-indexes?view=sql-server-ver17)

---

# 25. PRIMARY KEY and UNIQUE Constraints

SQL Server creates supporting indexes for primary-key and unique constraints.

Example:

```sql
CREATE TABLE dbo.CustomerDemo
(
    CustomerID int NOT NULL
        CONSTRAINT PK_CustomerDemo
        PRIMARY KEY,

    CustomerCode varchar(30) NOT NULL
        CONSTRAINT UQ_CustomerDemo_CustomerCode
        UNIQUE
);
GO
```

Before creating another index on `CustomerID` or `CustomerCode`, check what SQL Server already created.

Otherwise you can accidentally introduce redundant indexes.

---

# 26. Filtered Index

A filtered index contains only rows satisfying its filter predicate.

Imagine:

```text
Orders = 100,000,000

Completed = 99,500,000
Active       = 500,000
```

If the application mainly requests active orders, indexing all 100 million rows might be unnecessary.

Potential design:

```sql
CREATE INDEX IX_Orders_Active
ON dbo.Orders
(
    CustomerID,
    OrderDate
)
WHERE Status = 'ACTIVE';
```

Conceptually:

```text
FULL INDEX

Completed
Completed
Completed
Active
Completed
Active
Completed
...


FILTERED INDEX

Active
Active
Active
Active
```

Potential benefits:

```text
Smaller index
Less storage
Smaller statistics
Reduced maintenance
Efficient access to targeted subset
```

Microsoft reference:

[https://learn.microsoft.com/en-us/sql/relational-databases/indexes/create-filtered-indexes?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/create-filtered-indexes?view=sql-server-ver17)

---

# 27. WideWorldImporters Filtered Index Lab

Do not alter the original sample unnecessarily.

Create a lab copy:

```sql
SELECT
    OrderID,
    CustomerID,
    OrderDate,
    ExpectedDeliveryDate,
    PickingCompletedWhen
INTO dbo.Orders_IndexLab
FROM Sales.Orders;
GO
```

Create:

```sql
CREATE INDEX IX_Orders_IndexLab_Unpicked
ON dbo.Orders_IndexLab
(
    CustomerID,
    OrderDate
)
INCLUDE
(
    ExpectedDeliveryDate
)
WHERE PickingCompletedWhen IS NULL;
GO
```

Test:

```sql
SELECT
    CustomerID,
    OrderDate,
    ExpectedDeliveryDate
FROM dbo.Orders_IndexLab
WHERE PickingCompletedWhen IS NULL
  AND CustomerID = 832;
GO
```

Cleanup:

```sql
DROP TABLE dbo.Orders_IndexLab;
GO
```

---

# 28. Computed-Column Index

SQL Server can index eligible computed columns.

Example:

```sql
CREATE TABLE dbo.SalesAmountDemo
(
    SalesID    bigint        NOT NULL,
    Quantity   int           NOT NULL,
    UnitPrice  decimal(18,2) NOT NULL,

    ExtendedAmount AS
        CONVERT(decimal(18,2), Quantity * UnitPrice)
);
GO
```

Create:

```sql
CREATE INDEX IX_SalesAmountDemo_ExtendedAmount
ON dbo.SalesAmountDemo(ExtendedAmount);
GO
```

Query:

```sql
SELECT
    SalesID,
    Quantity,
    UnitPrice,
    ExtendedAmount
FROM dbo.SalesAmountDemo
WHERE ExtendedAmount >= 1000;
GO
```

Computed-column indexing has requirements involving:

* determinism;
* precision;
* data types;
* ownership;
* connection `SET` options.

Do not assume every expression can be indexed.

Microsoft reference:

[https://learn.microsoft.com/en-us/sql/relational-databases/indexes/indexes-on-computed-columns?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/indexes-on-computed-columns?view=sql-server-ver17)

---

# 29. Rowstore Versus Columnstore

This is a fundamental architecture decision.

## Rowstore

Traditional rowstore stores values together by row.

```text
Row 1 -> OrderID | CustomerID | Date | Amount
Row 2 -> OrderID | CustomerID | Date | Amount
Row 3 -> OrderID | CustomerID | Date | Amount
```

Excellent for typical OLTP operations:

```text
Get one order
Get one customer
Update one transaction
Insert one transaction
Small range lookup
```

---

## Columnstore

Columnstore organizes data by column.

Conceptually:

```text
OrderID column
--------------
1
2
3
4
5

CustomerID column
-----------------
100
105
100
832
200

Amount column
-------------
10.50
40.00
22.75
99.95
11.20
```

This architecture is particularly effective when analytical queries access a subset of columns across very large row counts.

Microsoft reference:

[https://learn.microsoft.com/en-us/sql/relational-databases/indexes/columnstore-indexes-overview?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/columnstore-indexes-overview?view=sql-server-ver17)

---

# 30. Why Columnstore Helps Analytics

Consider:

```sql
SELECT
    [Customer Key],
    SUM([Total Including Tax])
FROM Fact.Sale
GROUP BY [Customer Key];
```

An analytical query might process millions of rows while needing only:

```text
Customer Key
Total Including Tax
```

A rowstore representation may involve retrieving additional row data.

Columnstore can operate on the relevant columns and provides significant compression opportunities.

Microsoft describes columnstore as the standard storage approach for large data-warehouse fact tables.

---

# 31. Clustered Columnstore Index

A clustered columnstore index, or CCI, makes columnstore the primary storage structure of the table.

Conceptually:

```text
TABLE
 |
 +-- Rowgroup
 |     |
 |     +-- Column Segment A
 |     +-- Column Segment B
 |     +-- Column Segment C
 |
 +-- Rowgroup
       |
       +-- Column Segment A
       +-- Column Segment B
       +-- Column Segment C
```

Example syntax:

```sql
CREATE CLUSTERED COLUMNSTORE INDEX CCI_FactSales
ON dbo.FactSales;
GO
```

Microsoft reference:

[https://learn.microsoft.com/en-us/sql/t-sql/statements/create-columnstore-index-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/t-sql/statements/create-columnstore-index-transact-sql?view=sql-server-ver17)

---

# 32. WideWorldImportersDW Columnstore Scenario

Switch databases:

```sql
USE WideWorldImportersDW;
GO
```

Inspect tables:

```sql
SELECT
    s.name AS SchemaName,
    t.name AS TableName,
    SUM(p.rows) AS ApproxRows
FROM sys.tables AS t
JOIN sys.schemas AS s
    ON s.schema_id = t.schema_id
JOIN sys.partitions AS p
    ON p.object_id = t.object_id
   AND p.index_id IN (0,1)
GROUP BY
    s.name,
    t.name
ORDER BY ApproxRows DESC;
GO
```

Inspect existing columnstore indexes:

```sql
SELECT
    OBJECT_SCHEMA_NAME(i.object_id) AS SchemaName,
    OBJECT_NAME(i.object_id) AS TableName,
    i.name,
    i.type_desc
FROM sys.indexes AS i
WHERE i.type_desc LIKE '%COLUMNSTORE%'
ORDER BY
    SchemaName,
    TableName;
GO
```

Do this before attempting to create additional indexes.

---

# 33. Nonclustered Columnstore Index

A nonclustered columnstore index, or NCCI, can coexist with a rowstore table.

Architecture:

```text
OLTP Table
   |
   +---- Clustered/Rowstore
   |
   +---- Nonclustered Columnstore
              |
              v
        Analytical queries
```

This supports scenarios commonly described as operational analytics.

For example:

```text
Application workload
    -> rowstore

Reporting workload
    -> columnstore
```

Potential syntax:

```sql
CREATE NONCLUSTERED COLUMNSTORE INDEX NCCI_OrderAnalytics
ON dbo.OrderAnalytics
(
    CustomerID,
    OrderDate,
    TotalAmount
);
GO
```

Microsoft reference:

[https://learn.microsoft.com/en-us/sql/t-sql/statements/create-columnstore-index-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/t-sql/statements/create-columnstore-index-transact-sql?view=sql-server-ver17)

---

# 34. Columnstore Rowgroups

Columnstore data is organized into rowgroups.

Inspect them:

```sql
SELECT
    OBJECT_SCHEMA_NAME(rg.object_id) AS SchemaName,
    OBJECT_NAME(rg.object_id) AS TableName,
    i.name AS IndexName,
    rg.row_group_id,
    rg.state_desc,
    rg.total_rows,
    rg.deleted_rows,
    rg.size_in_bytes
FROM sys.dm_db_column_store_row_group_physical_stats AS rg
JOIN sys.indexes AS i
    ON rg.object_id = i.object_id
   AND rg.index_id = i.index_id
ORDER BY
    TableName,
    rg.row_group_id;
GO
```

Important states can include:

```text
OPEN
CLOSED
COMPRESSED
TOMBSTONE
```

Understanding rowgroup health is important when troubleshooting columnstore performance.

---

# 35. Columnstore Segment Elimination

Columnstore maintains metadata that can allow SQL Server to avoid reading segments that can't contain requested values.

Imagine:

```text
Segment 1
OrderDate: Jan - Mar

Segment 2
OrderDate: Apr - Jun

Segment 3
OrderDate: Jul - Sep

Segment 4
OrderDate: Oct - Dec
```

Query:

```sql
WHERE OrderDate >= '2026-10-01'
```

SQL Server might avoid segments whose metadata proves they don't contain qualifying values.

This is called **segment elimination**.

It is one of the most important columnstore performance concepts.

---

# 36. Ordered Columnstore Indexes

Modern SQL Server supports ordered columnstore indexes.

SQL Server 2025 further expands columnstore ordering capabilities, including ordered nonclustered columnstore scenarios documented by Microsoft.

Ordering can improve segment elimination when the order corresponds to important filtering patterns.

Example concept:

```sql
CREATE CLUSTERED COLUMNSTORE INDEX CCI_Sales
ON dbo.LargeSales
ORDER
(
    OrderDate,
    CustomerID
);
GO
```

Do not automatically order every columnstore index.

The ordering should reflect actual workload requirements and data-loading behavior.

Microsoft reference:

[https://learn.microsoft.com/en-us/sql/relational-databases/indexes/ordered-columnstore-indexes?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/ordered-columnstore-indexes?view=sql-server-ver17)

Columnstore version changes:

[https://learn.microsoft.com/en-us/sql/relational-databases/indexes/columnstore-indexes-what-s-new?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/columnstore-indexes-what-s-new?view=sql-server-ver17)

---

# 37. Columnstore Versus Rowstore Decision

Use rowstore primarily when:

```text
Point lookups dominate
Small ranges dominate
Transactions are short
Individual rows change frequently
Low-latency OLTP access is important
```

Consider columnstore when:

```text
Large scans dominate
Aggregation dominates
Fact tables are large
Compression matters
Reporting/analytics dominates
Batch-style processing is common
```

Hybrid designs are also possible.

---

# 38. Indexed Views

SQL Server supports indexes on eligible views.

An indexed view physically persists the indexed result.

Simplified architecture:

```text
Base Tables
    |
    v
View definition
    |
    v
Unique clustered index
    |
    v
Materialized indexed result
```

Potential scenarios include expensive aggregations repeatedly used by the workload.

However, indexed views introduce write overhead because SQL Server must maintain them when underlying data changes.

Use them selectively.

Microsoft reference:

[https://learn.microsoft.com/en-us/sql/relational-databases/views/create-indexed-views?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/views/create-indexed-views?view=sql-server-ver17)

---

# 39. XML Indexes

SQL Server supports XML indexes for columns using the `xml` data type.

The main types include:

```text
Primary XML index

Secondary XML indexes:
    PATH
    VALUE
    PROPERTY
```

Typical architecture:

```text
XML Column
    |
Primary XML Index
    |
    +---- PATH
    +---- VALUE
    +---- PROPERTY
```

Use them when XML querying is an important part of the workload.

Do not create XML indexes simply because a table contains an XML column.

Microsoft reference:

[https://learn.microsoft.com/en-us/sql/relational-databases/xml/xml-indexes-sql-server?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/xml/xml-indexes-sql-server?view=sql-server-ver17)

---

# 40. Spatial Indexes

Spatial indexes support SQL Server spatial data types such as:

```text
geometry
geography
```

Typical applications include:

```text
Store locator
Geographic boundaries
Delivery zones
Mapping
Distance searches
Location-based applications
```

Example conceptual query:

```text
Find stores within a geographic area
```

Spatial indexes aren't traditional B-tree replacements. They are specialized access structures for spatial operations.

Microsoft reference:

[https://learn.microsoft.com/en-us/sql/relational-databases/spatial/spatial-indexes-overview?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/spatial/spatial-indexes-overview?view=sql-server-ver17)

---

# 41. Full-Text Indexes

Full-text indexing is designed for linguistic searching over text.

It is different from a normal B-tree index.

Typical searches include:

```text
Words
Phrases
Inflectional forms
Proximity
Linguistic matching
```

WideWorldImporters can demonstrate full-text functionality.

Microsoft's WideWorldImporters installation documentation states that full-text functionality can be enabled through:

```sql
EXECUTE Application.Configuration_ApplyFullTextIndexing;
GO
```

Full-Text Search must be installed appropriately on SQL Server.

Microsoft WideWorldImporters setup:

[https://learn.microsoft.com/en-us/sql/samples/wide-world-importers-oltp-install-configure?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/samples/wide-world-importers-oltp-install-configure?view=sql-server-ver17)

Full-text documentation:

[https://learn.microsoft.com/en-us/sql/relational-databases/search/full-text-search?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/search/full-text-search?view=sql-server-ver17)

---

# 42. Memory-Optimized Indexes

Memory-optimized tables use index structures designed for In-Memory OLTP.

Important choices include:

```text
Hash index
Memory-optimized nonclustered index
```

---

# 43. Hash Index

Hash indexes are designed primarily for equality searches.

Conceptually:

```text
Hash(Key)
   |
   v
Bucket
   |
   v
Matching row(s)
```

Good pattern:

```sql
WHERE CustomerID = @CustomerID
```

Less appropriate for:

```sql
WHERE CustomerID BETWEEN 100 AND 500
```

because hash indexes aren't designed as ordered range structures.

Bucket-count sizing is an important design consideration.

Microsoft reference:

[https://learn.microsoft.com/en-us/sql/relational-databases/in-memory-oltp/indexes-for-memory-optimized-tables?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/in-memory-oltp/indexes-for-memory-optimized-tables?view=sql-server-ver17)

---

# 44. Memory-Optimized Nonclustered Index

For range access, ordered access and broader predicate patterns, memory-optimized nonclustered indexes can be more appropriate than hash indexes.

Decision concept:

```text
Equality-only lookup
        |
        +--> Consider HASH

Range/order requirement
        |
        +--> Consider memory-optimized NONCLUSTERED
```

Always validate against actual workload characteristics.

---

# 45. SQL Server 2025 JSON Index

SQL Server 2025 introduces `CREATE JSON INDEX`.

**Important:** Microsoft currently documents JSON indexes as a **Preview** capability in SQL Server 2025 (17.x).

Do not treat Preview functionality as equivalent to long-established production functionality without checking your organization's preview-feature policy and Microsoft's current support status.

Microsoft reference:

[https://learn.microsoft.com/en-us/sql/t-sql/statements/create-json-index-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/t-sql/statements/create-json-index-transact-sql?view=sql-server-ver17)

---

# 46. JSON Index Architecture

A JSON index is designed to optimize supported searches over JSON documents stored in a JSON column.

Example SQL Server 2025 syntax:

```sql
CREATE JSON INDEX json_content_index
ON dbo.Documents(Content);
GO
```

Specific JSON paths can also be indexed.

Conceptually:

```text
JSON Document
      |
      +-- $.customer.id
      +-- $.order.status
      +-- $.order.total
             |
             v
         JSON Index
```

Microsoft currently documents several important limitations.

For example:

* JSON indexes are Preview in SQL Server 2025.
* The table requires a clustered primary key.
* Only one JSON index can be created for a particular JSON column.
* Online creation/rebuild/drop isn't currently supported for JSON indexes.

Always check the current Microsoft page because Preview restrictions can change.

---

# 47. Traditional JSON Computed-Column Indexing

JSON optimization isn't limited to SQL Server 2025's new JSON index.

A traditional technique is:

```text
JSON_VALUE()
    |
Computed column
    |
Normal B-tree index
```

Microsoft documents this technique here:

[https://learn.microsoft.com/en-us/sql/relational-databases/json/index-json-data?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/json/index-json-data?view=sql-server-ver17)

This remains an important design to understand when supporting applications that store JSON as character data or when native JSON indexing isn't appropriate.

---

# 48. SQL Server 2025 Vector Index

SQL Server 2025 adds vector storage/search capabilities and approximate vector indexing.

**Important:** Microsoft currently documents approximate vector indexes/search as **Preview** functionality.

Vector indexes are conceptually very different from traditional relational B-tree indexes.

They support similarity search.

Example use cases:

```text
Semantic search
Document similarity
Product similarity
Recommendation systems
Retrieval-augmented generation
AI applications
```

Microsoft reference:

[https://learn.microsoft.com/en-us/sql/sql-server/ai/vectors?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/sql-server/ai/vectors?view=sql-server-ver17)

---

# 49. Vector Search Concept

Traditional relational lookup:

```text
CustomerID = 832
```

asks:

> Which row has this exact/range value?

Vector search asks something closer to:

> Which stored vectors are mathematically most similar to this vector?

Conceptually:

```text
Query text
    |
Embedding model
    |
Query vector
    |
    v
Vector Index
    |
    v
Nearest vectors
    |
    v
Similar content
```

Microsoft documents SQL Server vector indexes as graph-based approximate indexes using DiskANN technology.

This means:

> A vector index isn't a B-tree index and shouldn't be evaluated using traditional seek/scan thinking alone.

---

# 50. SARGability

Index design alone cannot fix every query.

A query also needs to be written in a way that allows SQL Server to use useful access paths.

Consider:

```sql
WHERE YEAR(OrderDate) = 2016;
```

The function operates on the indexed column.

A better form is often:

```sql
WHERE OrderDate >= '20160101'
  AND OrderDate <  '20170101';
```

This provides a searchable range.

The general principle is commonly called **SARGability**.

---

# 51. Another SARGability Example

Potential problem:

```sql
WHERE UPPER(CustomerName) = 'CONTOSO';
```

Potentially better, depending on collation and business requirements:

```sql
WHERE CustomerName = 'CONTOSO';
```

Another problem:

```sql
WHERE ISNULL(Status, 'X') = 'ACTIVE';
```

Whenever functions or implicit conversions appear around indexed columns, investigate whether they prevent efficient index access.

---

# 52. Implicit Conversion

Suppose:

```text
Database column = varchar
Application parameter = nvarchar
```

or:

```text
Database column = int
Application parameter = varchar
```

SQL Server might need to perform implicit conversion.

This can:

* affect cardinality estimation;
* increase CPU;
* prevent an efficient seek in some cases;
* introduce plan warnings.

Indexes cannot compensate for every data-type mismatch.

Always align application parameter types with database column types where practical.

---

# 53. Reading an Actual Execution Plan

In SSMS, enable:

```text
Include Actual Execution Plan
```

Then execute the query.

Important operators include:

```text
Clustered Index Seek
Clustered Index Scan
Index Seek
Index Scan
Table Scan
Key Lookup
RID Lookup
Sort
Hash Match
Nested Loops
Merge Join
Filter
Compute Scalar
```

For indexing analysis, pay particular attention to:

```text
Actual Rows
Estimated Rows
Number of Executions
Predicate
Seek Predicates
Output List
Warnings
Logical Reads
Lookup frequency
```

---

# 54. SET STATISTICS IO

Use:

```sql
SET STATISTICS IO ON;
GO
```

Execute:

```sql
SELECT
    OrderID,
    CustomerID,
    OrderDate
FROM Sales.Orders
WHERE CustomerID = 832;
GO
```

Then:

```sql
SET STATISTICS IO OFF;
GO
```

Logical reads are often more useful than elapsed time for controlled index comparisons because elapsed time can be affected by:

```text
Server load
Caching
CPU contention
Storage latency
Concurrent sessions
Parallelism
```

---

# 55. SET STATISTICS TIME

Use:

```sql
SET STATISTICS TIME ON;
GO

-- Query here

SET STATISTICS TIME OFF;
GO
```

This helps evaluate CPU and elapsed-time characteristics.

Do not judge performance using only one execution.

---

# 56. Missing-Index DMVs

SQL Server collects information about potentially useful indexes.

Important DMVs include:

```text
sys.dm_db_missing_index_details
sys.dm_db_missing_index_groups
sys.dm_db_missing_index_group_stats
```

Example:

```sql
SELECT
    DB_NAME(mid.database_id) AS DatabaseName,
    OBJECT_SCHEMA_NAME(mid.object_id, mid.database_id) AS SchemaName,
    OBJECT_NAME(mid.object_id, mid.database_id) AS TableName,
    migs.user_seeks,
    migs.user_scans,
    migs.avg_total_user_cost,
    migs.avg_user_impact,
    mid.equality_columns,
    mid.inequality_columns,
    mid.included_columns
FROM sys.dm_db_missing_index_group_stats AS migs
JOIN sys.dm_db_missing_index_groups AS mig
    ON migs.group_handle = mig.index_group_handle
JOIN sys.dm_db_missing_index_details AS mid
    ON mig.index_handle = mid.index_handle
WHERE mid.database_id = DB_ID()
ORDER BY
    migs.avg_user_impact DESC;
GO
```

Microsoft reference:

[https://learn.microsoft.com/en-us/sql/relational-databases/indexes/tune-nonclustered-missing-index-suggestions?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/tune-nonclustered-missing-index-suggestions?view=sql-server-ver17)

---

# 57. Never Blindly Create Missing Index Recommendations

This is a major production rule.

Suppose SQL Server recommends:

```text
Index A:
(CustomerID)
INCLUDE (OrderDate)

Index B:
(CustomerID, OrderDate)
INCLUDE (ExpectedDeliveryDate)

Index C:
(CustomerID)
INCLUDE (OrderDate, ExpectedDeliveryDate)
```

Creating all three might be unnecessary.

Instead, evaluate whether a single well-designed index can support multiple important queries.

Missing-index recommendations should be treated as:

> Evidence requiring engineering review.

Not:

> Automatic DDL instructions.

---

# 58. Index Usage Statistics

Use:

```sql
SELECT
    OBJECT_SCHEMA_NAME(i.object_id) AS SchemaName,
    OBJECT_NAME(i.object_id) AS TableName,
    i.name AS IndexName,
    i.type_desc,
    COALESCE(us.user_seeks, 0) AS UserSeeks,
    COALESCE(us.user_scans, 0) AS UserScans,
    COALESCE(us.user_lookups, 0) AS UserLookups,
    COALESCE(us.user_updates, 0) AS UserUpdates
FROM sys.indexes AS i
LEFT JOIN sys.dm_db_index_usage_stats AS us
    ON us.database_id = DB_ID()
   AND us.object_id = i.object_id
   AND us.index_id = i.index_id
WHERE
    i.object_id > 0
    AND OBJECTPROPERTY(i.object_id, 'IsUserTable') = 1
ORDER BY
    UserUpdates DESC;
GO
```

This can identify indexes with patterns such as:

```text
Reads = very low
Writes = extremely high
```

Such an index becomes a candidate for investigation.

Not immediate deletion.

---

# 59. Why "Unused Index" Requires Caution

An index showing:

```text
0 seeks
0 scans
50,000,000 updates
```

looks suspicious.

But before dropping it, ask:

```text
When did SQL Server restart?
When did the database come online?
Was there a failover?
Is this index used by a monthly report?
Is it required for quarter-end?
Does it enforce uniqueness?
Is it used by maintenance?
Is it required during ETL?
Is the observation period representative?
```

Production decisions require sufficient workload history.

---

# 60. Index Size

Use:

```sql
SELECT
    OBJECT_SCHEMA_NAME(i.object_id) AS SchemaName,
    OBJECT_NAME(i.object_id) AS TableName,
    i.name AS IndexName,
    SUM(ps.used_page_count) * 8.0 / 1024 AS UsedMB
FROM sys.dm_db_partition_stats AS ps
JOIN sys.indexes AS i
    ON ps.object_id = i.object_id
   AND ps.index_id = i.index_id
WHERE
    i.object_id > 0
GROUP BY
    i.object_id,
    i.name
ORDER BY
    UsedMB DESC;
GO
```

Large indexes deserve additional scrutiny because they affect:

```text
Buffer pool
Backup size
Storage
Maintenance
Recovery
I/O
```

---

# 61. Fragmentation

Inspect physical index statistics:

```sql
SELECT
    OBJECT_SCHEMA_NAME(ips.object_id) AS SchemaName,
    OBJECT_NAME(ips.object_id) AS TableName,
    i.name AS IndexName,
    ips.index_type_desc,
    ips.page_count,
    ips.avg_fragmentation_in_percent,
    ips.avg_page_space_used_in_percent
FROM sys.dm_db_index_physical_stats
(
    DB_ID(),
    NULL,
    NULL,
    NULL,
    'LIMITED'
) AS ips
JOIN sys.indexes AS i
    ON ips.object_id = i.object_id
   AND ips.index_id = i.index_id
WHERE
    ips.index_id > 0
ORDER BY
    ips.page_count DESC;
GO
```

Microsoft reference:

[https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-db-index-physical-stats-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-db-index-physical-stats-transact-sql?view=sql-server-ver17)

---

# 62. Do Not Maintain Indexes Only by Fragmentation Percentage

A simplistic rule such as:

```text
5%  -> REORGANIZE
30% -> REBUILD
```

shouldn't be treated as a universal production law.

Also evaluate:

```text
Page count
Storage architecture
Workload
Read patterns
Write patterns
Maintenance window
Statistics requirements
Columnstore versus rowstore
Availability requirements
Business SLA
```

A tiny index can show high percentage fragmentation while having almost no meaningful performance impact.

---

# 63. ALTER INDEX REORGANIZE

Example:

```sql
ALTER INDEX IX_Orders_Customer_OrderDate
ON Sales.Orders
REORGANIZE;
GO
```

Reorganize is generally a lighter operation than a complete rebuild.

Its exact suitability depends on the index type and workload.

---

# 64. ALTER INDEX REBUILD

Example:

```sql
ALTER INDEX IX_Orders_Customer_OrderDate
ON Sales.Orders
REBUILD;
GO
```

A rebuild recreates the index structure.

It can require significant:

```text
CPU
I/O
Transaction log
Temporary space
Memory
Locking/resources
```

Never schedule mass rebuilds without understanding their production impact.

Microsoft reference:

[https://learn.microsoft.com/en-us/sql/relational-databases/indexes/reorganize-and-rebuild-indexes?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/reorganize-and-rebuild-indexes?view=sql-server-ver17)

---

# 65. Online Index Operations

Where supported, online index operations can reduce periods where the table is unavailable during index operations.

Example:

```sql
ALTER INDEX IX_Orders_Customer_OrderDate
ON Sales.Orders
REBUILD
WITH
(
    ONLINE = ON
);
GO
```

But `ONLINE = ON` doesn't mean:

```text
zero locking
zero resource consumption
zero business impact
```

Check edition, index type and SQL Server version requirements.

Microsoft reference:

[https://learn.microsoft.com/en-us/sql/relational-databases/indexes/perform-index-operations-online?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/perform-index-operations-online?view=sql-server-ver17)

---

# 66. Resumable Index Operations

SQL Server supports resumable operations for supported index operations.

Concept:

```text
Start rebuild
     |
     v
Pause
     |
Maintenance window closes
     |
     v
Resume later
```

This can be valuable for very large indexes and constrained maintenance windows.

Microsoft reference:

[https://learn.microsoft.com/en-us/sql/relational-databases/indexes/perform-index-operations-online?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/perform-index-operations-online?view=sql-server-ver17)

Always verify whether the specific operation/index type supports the requested resumable behavior.

---

# 67. Fill Factor

Fill factor controls how full SQL Server makes leaf pages during index creation or rebuild.

Example:

```sql
CREATE INDEX IX_Demo
ON dbo.DemoTable(OrderDate)
WITH
(
    FILLFACTOR = 90
);
GO
```

This doesn't mean SQL Server permanently maintains pages at exactly 90% fullness.

It controls page fullness when the index is built/rebuilt.

Lower fill factor can leave room for future inserts but increases:

```text
Index size
Pages
I/O
Memory consumption
```

Therefore:

> Do not globally set low fill factors to "fix fragmentation."

Tune fill factor only when evidence supports it.

Microsoft reference:

[https://learn.microsoft.com/en-us/sql/relational-databases/indexes/specify-fill-factor-for-an-index?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/specify-fill-factor-for-an-index?view=sql-server-ver17)

---

# 68. Sequential-Key Insert Contention

Very high insert concurrency against a sequential clustered key can produce last-page contention.

SQL Server provides `OPTIMIZE_FOR_SEQUENTIAL_KEY` for applicable indexes.

Example:

```sql
CREATE UNIQUE CLUSTERED INDEX CX_Demo_ID
ON dbo.HighInsertTable(ID)
WITH
(
    OPTIMIZE_FOR_SEQUENTIAL_KEY = ON
);
GO
```

Do not enable it everywhere.

It targets specific high-concurrency sequential-key contention scenarios.

Microsoft reference:

[https://learn.microsoft.com/en-us/sql/t-sql/statements/create-index-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/t-sql/statements/create-index-transact-sql?view=sql-server-ver17)

---

# 69. Index Compression

SQL Server supports data-compression options for eligible rowstore indexes.

Examples include:

```text
ROW
PAGE
```

Example:

```sql
ALTER INDEX IX_Demo
ON dbo.DemoTable
REBUILD
WITH
(
    DATA_COMPRESSION = PAGE
);
GO
```

Compression can reduce:

```text
Storage
I/O
Buffer-pool footprint
```

but can increase CPU requirements.

Evaluate workload behavior rather than enabling compression blindly.

Microsoft reference:

[https://learn.microsoft.com/en-us/sql/relational-databases/data-compression/data-compression?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/data-compression/data-compression?view=sql-server-ver17)

---

# 70. Statistics and Indexes

Indexes and statistics are related but aren't the same thing.

The Query Optimizer uses statistics to estimate:

```text
How many rows?
How selective?
Which join strategy?
Seek or scan?
Serial or parallel?
```

A perfectly designed index with poor cardinality estimates can still participate in a poor execution plan.

Inspect:

```sql
DBCC SHOW_STATISTICS
(
    'Sales.Orders',
    'YourIndexName'
);
GO
```

Microsoft reference:

[https://learn.microsoft.com/en-us/sql/relational-databases/statistics/statistics?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/statistics/statistics?view=sql-server-ver17)

---

# 71. Statistics Components

Important statistics concepts include:

```text
Statistics header
Density information
Histogram
```

The histogram helps SQL Server estimate value distribution.

Understanding statistics becomes especially important when troubleshooting:

```text
Estimated Rows = 10

Actual Rows = 1,000,000
```

That difference can fundamentally change the appropriate execution strategy.

---

# 72. Duplicate Indexes

Consider:

```sql
IX_A(CustomerID)

IX_B(CustomerID)
```

These might be exact duplicates.

But now consider:

```sql
IX_A(CustomerID)

IX_B(CustomerID, OrderDate)
```

They aren't exact duplicates.

Whether both are necessary depends on:

```text
Workload
Index width
INCLUDE columns
Uniqueness
Filter
Sort direction
Usage
Write cost
Query frequency
```

Never identify duplicates based only on index names.

---

# 73. Overlapping Indexes

Example:

```text
Index A
(CustomerID)
INCLUDE(OrderDate)

Index B
(CustomerID, OrderDate)
INCLUDE(ExpectedDeliveryDate)

Index C
(CustomerID)
INCLUDE(OrderDate, ExpectedDeliveryDate)
```

These overlap.

A consolidation exercise might determine that fewer indexes can satisfy the workload.

But consolidation must be tested.

A wider index isn't automatically an ideal replacement for a narrower one because wider indexes consume more resources.

---

# 74. Over-Indexing

Symptoms include:

```text
Very slow INSERT
Very slow UPDATE
Very slow DELETE
Large transaction log
Large database size
Long maintenance windows
Many similar indexes
Low read-to-write ratios
```

Production principle:

> Every index must earn its maintenance cost.

---

# 75. Foreign-Key Indexing

SQL Server doesn't automatically create an index for every foreign key.

Foreign-key columns can frequently benefit from indexing because they participate in:

```text
Joins
Parent/child lookups
Referential-integrity checks
Deletes/updates of parent rows
```

But don't create one automatically without evaluating the workload.

---

# 76. Query Design Scenario — Customer Order History

Business requirement:

> Customer Service needs all recent orders for one customer.

Query:

```sql
SELECT
    OrderID,
    OrderDate,
    ExpectedDeliveryDate
FROM Sales.Orders
WHERE CustomerID = @CustomerID
ORDER BY OrderDate DESC;
```

Candidate index:

```sql
CREATE INDEX IX_Orders_Customer_OrderDate
ON Sales.Orders
(
    CustomerID,
    OrderDate DESC
)
INCLUDE
(
    ExpectedDeliveryDate
);
```

Reasoning:

```text
CustomerID
    -> equality search

OrderDate
    -> required ordering

ExpectedDeliveryDate
    -> returned value
```

---

# 77. Scenario — Order Lookup by ID

Requirement:

> API retrieves exactly one order using `OrderID`.

Query:

```sql
SELECT *
FROM Sales.Orders
WHERE OrderID = @OrderID;
```

If `OrderID` is already the primary/clustered access key, creating another index on `OrderID` is likely redundant.

Lesson:

> Always inventory existing indexes and constraints before creating new ones.

---

# 78. Scenario — Active Work Queue

Requirement:

> Warehouse workers only query unprocessed records.

Data distribution:

```text
Processed     99%
Unprocessed    1%
```

Candidate:

```sql
CREATE INDEX IX_WorkQueue_Unprocessed
ON dbo.WorkQueue
(
    WarehouseID,
    CreatedDate
)
INCLUDE
(
    WorkItemID
)
WHERE ProcessedDate IS NULL;
```

A filtered index can be much smaller than indexing the entire queue.

---

# 79. Scenario — Reporting Dashboard

Requirement:

> Dashboard aggregates hundreds of millions of fact rows.

Typical query:

```sql
SELECT
    CustomerKey,
    SUM(SalesAmount)
FROM dbo.FactSales
WHERE OrderDate >= @StartDate
GROUP BY CustomerKey;
```

Candidate architecture:

```text
Large warehouse fact table
        |
Clustered Columnstore
        |
Batch analytical processing
        |
Segment elimination
        |
Aggregation
```

This is fundamentally different from an OLTP point-lookup workload.

---

# 80. Scenario — Operational Analytics

Requirement:

```text
OLTP application continuously writes orders.

Management dashboard needs near-real-time analytics.
```

Potential architecture:

```text
                 Orders
                   |
         +---------+---------+
         |                   |
         v                   v
      Rowstore          Nonclustered
       OLTP              Columnstore
         |                   |
Application CRUD         Analytics
```

This is one reason nonclustered columnstore indexes exist.

---

# 81. Scenario — JSON Application Data

SQL Server 2025 application stores structured JSON documents.

Queries repeatedly filter on JSON paths.

Options include:

```text
Traditional computed-column + B-tree approach

or

SQL Server 2025 JSON index
```

The SQL Server 2025 JSON index is currently documented as Preview.

Microsoft reference:

[https://learn.microsoft.com/en-us/sql/t-sql/statements/create-json-index-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/t-sql/statements/create-json-index-transact-sql?view=sql-server-ver17)

---

# 82. Scenario — Semantic Product Search

Requirement:

> Find products semantically similar to a natural-language search.

Traditional index:

```text
ProductID B-tree
```

doesn't solve semantic similarity.

Potential SQL Server 2025 architecture:

```text
Product description
       |
       v
Embedding
       |
       v
Vector column
       |
       v
Vector index
       |
       v
Approximate similarity search
```

Microsoft reference:

[https://learn.microsoft.com/en-us/sql/sql-server/ai/vectors?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/sql-server/ai/vectors?view=sql-server-ver17)

Approximate vector indexing/search is currently documented as Preview functionality.

---

# 83. Production Index Design Methodology

Use the following workflow.

## Step 1 — Capture the Problem

Record:

```text
Query
Stored procedure
Execution frequency
Duration
CPU
Logical reads
Business SLA
Blocking
Concurrency
Rows returned
```

---

## Step 2 — Obtain Actual Execution Plan

Look for:

```text
Scans
Lookups
Large estimates vs actual differences
Sorts
Warnings
Conversions
Expensive joins
Residual predicates
```

---

## Step 3 — Measure I/O

Use:

```sql
SET STATISTICS IO ON;
SET STATISTICS TIME ON;
```

Record baseline numbers.

---

## Step 4 — Inventory Existing Indexes

Use:

```sql
SELECT
    i.index_id,
    i.name,
    i.type_desc,
    i.is_unique,
    i.is_primary_key,
    i.has_filter,
    i.filter_definition
FROM sys.indexes AS i
WHERE i.object_id = OBJECT_ID(N'Sales.Orders');
GO
```

---

## Step 5 — Inspect Columns

```sql
SELECT
    i.name,
    ic.key_ordinal,
    ic.is_included_column,
    c.name
FROM sys.indexes AS i
JOIN sys.index_columns AS ic
    ON i.object_id = ic.object_id
   AND i.index_id = ic.index_id
JOIN sys.columns AS c
    ON ic.object_id = c.object_id
   AND ic.column_id = c.column_id
WHERE i.object_id = OBJECT_ID(N'Sales.Orders')
ORDER BY
    i.index_id,
    ic.key_ordinal,
    ic.index_column_id;
GO
```

---

## Step 6 — Check SARGability

Look for:

```text
Functions around indexed columns
Implicit conversion
Data-type mismatch
Leading wildcard
Complex expression
Unnecessary calculations
```

Fixing the query might be better than creating another index.

---

## Step 7 — Evaluate Candidate Index

Consider:

```text
Equality columns
Range columns
Ordering
Join columns
Grouping
Output columns
Selectivity
Index width
Existing indexes
Write overhead
```

---

## Step 8 — Test Safely

Prefer a development/performance environment representative of production.

Measure:

```text
Before logical reads
After logical reads

Before CPU
After CPU

Before duration
After duration

Execution plan before
Execution plan after
```

---

## Step 9 — Test Write Impact

Measure:

```text
INSERT
UPDATE
DELETE
Bulk load
ETL
Maintenance
```

A read-performance improvement can still be unacceptable if write overhead becomes excessive.

---

## Step 10 — Production Deployment

Plan:

```text
Maintenance/change window
ONLINE support
Resumable support
Required disk space
Transaction-log growth
Tempdb impact
Blocking risk
Rollback plan
Monitoring
```

---

# 84. Production Troubleshooting Flow

Use this sequence:

```text
Slow Query
    |
    v
Capture actual execution plan
    |
    v
Check logical reads / CPU / duration
    |
    v
Is access path inefficient?
    |
    +---- NO ----> Investigate joins, statistics,
    |             blocking, memory, parallelism,
    |             spills, parameter sensitivity, etc.
    |
    +---- YES
           |
           v
    Check existing indexes
           |
           v
    Check SARGability
           |
           v
    Check statistics/cardinality
           |
           v
    Evaluate candidate index
           |
           v
    Compare against overlapping indexes
           |
           v
    Test
           |
           v
    Validate write impact
           |
           v
    Deploy
           |
           v
    Monitor
```

---

# 85. Index Design Anti-Patterns

Avoid these habits.

### Anti-pattern 1

```text
Create every missing index SQL Server recommends.
```

### Anti-pattern 2

```text
Create one index per WHERE clause.
```

### Anti-pattern 3

```text
Put every SELECT column into the index key.
```

### Anti-pattern 4

```text
Every scan is bad.
```

### Anti-pattern 5

```text
Every lookup is bad.
```

### Anti-pattern 6

```text
Rebuild every index every night.
```

### Anti-pattern 7

```text
Set FILLFACTOR = 70 everywhere.
```

### Anti-pattern 8

```text
Drop indexes immediately when DMV seeks = 0.
```

### Anti-pattern 9

```text
Use columnstore for every table because it compresses well.
```

### Anti-pattern 10

```text
Create wide covering indexes for every query.
```

---

# 86. Index Naming Convention

A consistent naming strategy helps operational support.

Example:

```text
PK_<Table>
CX_<Table>_<Columns>
IX_<Table>_<KeyColumns>
UX_<Table>_<Columns>
NCCI_<Table>_<Purpose>
CCI_<Table>
```

Examples:

```text
PK_Orders
CX_Orders_OrderID
IX_Orders_CustomerID_OrderDate
UX_Customers_AccountNumber
CCI_FactSales
NCCI_Orders_Analytics
```

Naming doesn't affect performance, but consistency improves administration and troubleshooting.

---

# 87. Safe WideWorldImporters Lab Pattern

Avoid changing Microsoft sample structures unnecessarily.

Create a lab copy:

```sql
USE WideWorldImporters;
GO

DROP TABLE IF EXISTS dbo.Orders_IndexLab;
GO

SELECT
    OrderID,
    CustomerID,
    SalespersonPersonID,
    ContactPersonID,
    OrderDate,
    ExpectedDeliveryDate,
    CustomerPurchaseOrderNumber,
    PickingCompletedWhen
INTO dbo.Orders_IndexLab
FROM Sales.Orders;
GO
```

Check:

```sql
SELECT COUNT(*)
FROM dbo.Orders_IndexLab;
GO
```

---

# 88. Establish Baseline

Execute:

```sql
SET STATISTICS IO ON;
SET STATISTICS TIME ON;
GO

SELECT
    OrderID,
    CustomerID,
    OrderDate,
    ExpectedDeliveryDate
FROM dbo.Orders_IndexLab
WHERE CustomerID = 832
ORDER BY OrderDate DESC;
GO
```

Capture:

```text
Execution plan
Logical reads
CPU
Elapsed time
```

---

# 89. Add Clustered Index

```sql
CREATE UNIQUE CLUSTERED INDEX CX_Orders_IndexLab_OrderID
ON dbo.Orders_IndexLab(OrderID);
GO
```

Repeat the query.

Do not assume this alone will optimize `CustomerID`.

The clustered index is organized by:

```text
OrderID
```

while the query searches by:

```text
CustomerID
```

---

# 90. Add Targeted Nonclustered Index

```sql
CREATE NONCLUSTERED INDEX IX_Orders_IndexLab_CustomerID_OrderDate
ON dbo.Orders_IndexLab
(
    CustomerID,
    OrderDate DESC
)
INCLUDE
(
    ExpectedDeliveryDate
);
GO
```

Run:

```sql
SELECT
    OrderID,
    CustomerID,
    OrderDate,
    ExpectedDeliveryDate
FROM dbo.Orders_IndexLab
WHERE CustomerID = 832
ORDER BY OrderDate DESC;
GO
```

Compare the execution plan and logical reads.

This lab demonstrates:

```text
Heap
    |
Clustered index
    |
Targeted nonclustered index
    |
Covering strategy
```

---

# 91. Demonstrate Lookup Behavior

Create a narrower index:

```sql
DROP INDEX IF EXISTS
    IX_Orders_IndexLab_CustomerID_OrderDate
ON dbo.Orders_IndexLab;
GO

CREATE INDEX IX_Orders_IndexLab_CustomerID
ON dbo.Orders_IndexLab(CustomerID);
GO
```

Then request additional columns:

```sql
SELECT
    OrderID,
    CustomerID,
    OrderDate,
    ExpectedDeliveryDate,
    CustomerPurchaseOrderNumber
FROM dbo.Orders_IndexLab
WHERE CustomerID = 832;
GO
```

Inspect whether SQL Server chooses a lookup.

Then create a covering alternative and compare.

---

# 92. Demonstrate Filtered Index

```sql
CREATE INDEX IX_Orders_IndexLab_Unpicked
ON dbo.Orders_IndexLab
(
    CustomerID,
    OrderDate
)
INCLUDE
(
    ExpectedDeliveryDate
)
WHERE PickingCompletedWhen IS NULL;
GO
```

Query:

```sql
SELECT
    CustomerID,
    OrderDate,
    ExpectedDeliveryDate
FROM dbo.Orders_IndexLab
WHERE
    PickingCompletedWhen IS NULL
    AND CustomerID = 832;
GO
```

Compare index size and execution characteristics against an equivalent unfiltered design.

---

# 93. Inspect Lab Indexes

```sql
SELECT
    i.index_id,
    i.name,
    i.type_desc,
    i.is_unique,
    i.has_filter,
    i.filter_definition
FROM sys.indexes AS i
WHERE i.object_id = OBJECT_ID(N'dbo.Orders_IndexLab')
ORDER BY i.index_id;
GO
```

---

# 94. Inspect Index Usage

```sql
SELECT
    i.name,
    us.user_seeks,
    us.user_scans,
    us.user_lookups,
    us.user_updates,
    us.last_user_seek,
    us.last_user_scan,
    us.last_user_lookup,
    us.last_user_update
FROM sys.indexes AS i
LEFT JOIN sys.dm_db_index_usage_stats AS us
    ON us.database_id = DB_ID()
   AND us.object_id = i.object_id
   AND us.index_id = i.index_id
WHERE i.object_id = OBJECT_ID(N'dbo.Orders_IndexLab');
GO
```

---

# 95. Clean Up Lab

```sql
SET STATISTICS IO OFF;
SET STATISTICS TIME OFF;
GO

DROP TABLE IF EXISTS dbo.Orders_IndexLab;
GO
```

---

# 96. Clustered vs Nonclustered vs Columnstore Summary

| Characteristic     | Clustered Rowstore       | Nonclustered Rowstore    | Clustered Columnstore       | Nonclustered Columnstore          |
| ------------------ | ------------------------ | ------------------------ | --------------------------- | --------------------------------- |
| Main organization  | B-tree rowstore          | Separate B-tree          | Columnstore                 | Secondary columnstore             |
| Table data at leaf | Yes                      | No                       | Primary table storage       | No                                |
| Number per table   | One                      | Multiple possible        | One                         | Multiple subject to support rules |
| Best-known use     | OLTP base organization   | Targeted access          | Large analytics             | Operational analytics             |
| Point lookup       | Strong with suitable key | Strong with suitable key | Usually not primary purpose | Not primary purpose               |
| Large aggregation  | Workload dependent       | Workload dependent       | Excellent candidate         | Excellent candidate               |
| Compression        | Row/page options         | Row/page options         | Columnstore compression     | Columnstore compression           |
| Maintenance cost   | Yes                      | Yes                      | Yes                         | Yes                               |

---

# 97. Index Type Selection Matrix

| Requirement                                             | Candidate                     |
| ------------------------------------------------------- | ----------------------------- |
| Primary OLTP row organization                           | Clustered rowstore            |
| Search by secondary attribute                           | Nonclustered                  |
| Query needs extra output columns                        | INCLUDE / covering            |
| Multi-column search                                     | Composite                     |
| Enforce uniqueness                                      | Unique                        |
| Query small stable subset                               | Filtered                      |
| Search deterministic expression                         | Computed-column index         |
| Massive analytical fact table                           | Clustered columnstore         |
| Analytics over OLTP rowstore                            | Nonclustered columnstore      |
| Improve columnstore elimination through useful ordering | Ordered columnstore           |
| Repeated eligible materialized view workload            | Indexed view                  |
| XML queries                                             | XML index                     |
| Geographic queries                                      | Spatial index                 |
| Linguistic text search                                  | Full-text index               |
| Memory-optimized equality lookup                        | Hash index                    |
| Memory-optimized range access                           | Memory-optimized nonclustered |
| SQL Server 2025 JSON-path optimization                  | JSON index — Preview          |
| SQL Server 2025 semantic similarity                     | Vector index — Preview        |

---

# 98. DBA Pre-Deployment Checklist

Before creating an index in production:

* [ ] Capture the actual query.
* [ ] Capture the actual execution plan.
* [ ] Capture `STATISTICS IO`.
* [ ] Capture `STATISTICS TIME`.
* [ ] Confirm the business SLA.
* [ ] Confirm query execution frequency.
* [ ] Check existing indexes.
* [ ] Check primary/unique constraints.
* [ ] Check overlapping indexes.
* [ ] Check missing-index information.
* [ ] Check index usage.
* [ ] Check index size.
* [ ] Check SARGability.
* [ ] Check implicit conversions.
* [ ] Check statistics/cardinality.
* [ ] Evaluate key-column order.
* [ ] Evaluate INCLUDE columns.
* [ ] Consider a filtered index when appropriate.
* [ ] Estimate additional storage.
* [ ] Estimate write overhead.
* [ ] Test `INSERT`.
* [ ] Test `UPDATE`.
* [ ] Test `DELETE`.
* [ ] Test ETL/bulk-load impact.
* [ ] Test concurrency.
* [ ] Validate transaction-log requirements.
* [ ] Validate disk-space requirements.
* [ ] Validate online/resumable support.
* [ ] Prepare rollback procedure.
* [ ] Deploy through change control.
* [ ] Validate execution plan after deployment.
* [ ] Monitor production behavior.

---

# 99. DBA Post-Deployment Validation

After creating the index:

```text
1. Verify index creation.
2. Execute representative workload.
3. Capture actual plan.
4. Compare logical reads.
5. Compare CPU.
6. Compare duration.
7. Check blocking.
8. Check write performance.
9. Check Query Store where available/appropriate.
10. Check index usage over representative time.
11. Confirm no major regression.
12. Document the change.
```

Do not consider index deployment complete simply because:

```sql
CREATE INDEX
```

returned successfully.

---

# 100. Final Architecture Principles

## Principle 1

Indexes are workload-specific.

There is no universal "best index."

---

## Principle 2

Clustered and nonclustered indexes solve different problems.

```text
Clustered
    -> base row organization

Nonclustered
    -> additional access path
```

---

## Principle 3

Column order matters.

```text
(A, B)
```

isn't equivalent to:

```text
(B, A)
```

---

## Principle 4

Use INCLUDE deliberately.

```text
Search / join / order
        -> key candidate

Output only
        -> INCLUDE candidate
```

---

## Principle 5

Covering indexes are powerful but can become expensive.

Do not turn every query into a massive covering index.

---

## Principle 6

Filtered indexes are powerful when a small, predictable subset dominates access.

---

## Principle 7

Columnstore is an architectural choice, not merely another B-tree.

Use it for the workload patterns it is designed to address.

---

## Principle 8

Missing-index DMVs provide recommendations, not commands.

Review, consolidate and test.

---

## Principle 9

"Unused" indexes require a representative observation period before removal.

---

## Principle 10

Query design and index design must be evaluated together.

A badly written predicate can prevent an otherwise useful index from being effective.

---

## Principle 11

Statistics matter.

The Query Optimizer needs good cardinality information to make good index-access decisions.

---

## Principle 12

Every index has a write cost.

The goal isn't:

```text
Maximum number of indexes
```

The goal is:

```text
Minimum effective index set
        +
Maximum workload benefit
        +
Acceptable write overhead
```

---

# 101. Microsoft Official Reference Library

The following references are all Microsoft official documentation.

### SQL Server Index Architecture and Design

[https://learn.microsoft.com/en-us/sql/relational-databases/sql-server-index-design-guide?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/sql-server-index-design-guide?view=sql-server-ver17)

### SQL Server Indexes Overview

[https://learn.microsoft.com/en-us/sql/relational-databases/indexes/indexes?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/indexes?view=sql-server-ver17)

### Clustered and Nonclustered Indexes

[https://learn.microsoft.com/en-us/sql/relational-databases/indexes/clustered-and-nonclustered-indexes-described?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/clustered-and-nonclustered-indexes-described?view=sql-server-ver17)

### Create Nonclustered Indexes

[https://learn.microsoft.com/en-us/sql/relational-databases/indexes/create-nonclustered-indexes?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/create-nonclustered-indexes?view=sql-server-ver17)

### Included Columns

[https://learn.microsoft.com/en-us/sql/relational-databases/indexes/create-indexes-with-included-columns?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/create-indexes-with-included-columns?view=sql-server-ver17)

### Unique Indexes

[https://learn.microsoft.com/en-us/sql/relational-databases/indexes/create-unique-indexes?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/create-unique-indexes?view=sql-server-ver17)

### Filtered Indexes

[https://learn.microsoft.com/en-us/sql/relational-databases/indexes/create-filtered-indexes?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/create-filtered-indexes?view=sql-server-ver17)

### Computed-Column Indexes

[https://learn.microsoft.com/en-us/sql/relational-databases/indexes/indexes-on-computed-columns?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/indexes-on-computed-columns?view=sql-server-ver17)

### Columnstore Overview

[https://learn.microsoft.com/en-us/sql/relational-databases/indexes/columnstore-indexes-overview?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/columnstore-indexes-overview?view=sql-server-ver17)

### CREATE COLUMNSTORE INDEX

[https://learn.microsoft.com/en-us/sql/t-sql/statements/create-columnstore-index-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/t-sql/statements/create-columnstore-index-transact-sql?view=sql-server-ver17)

### Ordered Columnstore Indexes

[https://learn.microsoft.com/en-us/sql/relational-databases/indexes/ordered-columnstore-indexes?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/ordered-columnstore-indexes?view=sql-server-ver17)

### What's New in Columnstore

[https://learn.microsoft.com/en-us/sql/relational-databases/indexes/columnstore-indexes-what-s-new?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/columnstore-indexes-what-s-new?view=sql-server-ver17)

### Indexed Views

[https://learn.microsoft.com/en-us/sql/relational-databases/views/create-indexed-views?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/views/create-indexed-views?view=sql-server-ver17)

### XML Indexes

[https://learn.microsoft.com/en-us/sql/relational-databases/xml/xml-indexes-sql-server?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/xml/xml-indexes-sql-server?view=sql-server-ver17)

### Spatial Indexes

[https://learn.microsoft.com/en-us/sql/relational-databases/spatial/spatial-indexes-overview?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/spatial/spatial-indexes-overview?view=sql-server-ver17)

### Full-Text Search

[https://learn.microsoft.com/en-us/sql/relational-databases/search/full-text-search?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/search/full-text-search?view=sql-server-ver17)

### Memory-Optimized Indexes

[https://learn.microsoft.com/en-us/sql/relational-databases/in-memory-oltp/indexes-for-memory-optimized-tables?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/in-memory-oltp/indexes-for-memory-optimized-tables?view=sql-server-ver17)

### Missing Index Recommendations

[https://learn.microsoft.com/en-us/sql/relational-databases/indexes/tune-nonclustered-missing-index-suggestions?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/tune-nonclustered-missing-index-suggestions?view=sql-server-ver17)

### Index Physical Statistics

[https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-db-index-physical-stats-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-db-index-physical-stats-transact-sql?view=sql-server-ver17)

### Reorganize and Rebuild Indexes

[https://learn.microsoft.com/en-us/sql/relational-databases/indexes/reorganize-and-rebuild-indexes?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/reorganize-and-rebuild-indexes?view=sql-server-ver17)

### Online Index Operations

[https://learn.microsoft.com/en-us/sql/relational-databases/indexes/perform-index-operations-online?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/perform-index-operations-online?view=sql-server-ver17)

### Fill Factor

[https://learn.microsoft.com/en-us/sql/relational-databases/indexes/specify-fill-factor-for-an-index?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/specify-fill-factor-for-an-index?view=sql-server-ver17)

### CREATE INDEX

[https://learn.microsoft.com/en-us/sql/t-sql/statements/create-index-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/t-sql/statements/create-index-transact-sql?view=sql-server-ver17)

### Statistics

[https://learn.microsoft.com/en-us/sql/relational-databases/statistics/statistics?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/statistics/statistics?view=sql-server-ver17)

### Data Compression

[https://learn.microsoft.com/en-us/sql/relational-databases/data-compression/data-compression?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/data-compression/data-compression?view=sql-server-ver17)

### SQL Server 2025 What's New

[https://learn.microsoft.com/en-us/sql/sql-server/what-s-new-in-sql-server-2025?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/sql-server/what-s-new-in-sql-server-2025?view=sql-server-ver17)

### SQL Server 2025 CREATE JSON INDEX

[https://learn.microsoft.com/en-us/sql/t-sql/statements/create-json-index-transact-sql?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/t-sql/statements/create-json-index-transact-sql?view=sql-server-ver17)

### Index JSON Data

[https://learn.microsoft.com/en-us/sql/relational-databases/json/index-json-data?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/relational-databases/json/index-json-data?view=sql-server-ver17)

### SQL Server Vector Search and Vector Indexes

[https://learn.microsoft.com/en-us/sql/sql-server/ai/vectors?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/sql-server/ai/vectors?view=sql-server-ver17)

### WideWorldImporters Installation

[https://learn.microsoft.com/en-us/sql/samples/wide-world-importers-oltp-install-configure?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/samples/wide-world-importers-oltp-install-configure?view=sql-server-ver17)

### WideWorldImportersDW Installation

[https://learn.microsoft.com/en-us/sql/samples/wide-world-importers-dw-install-configure?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/samples/wide-world-importers-dw-install-configure?view=sql-server-ver17)

### WideWorldImportersDW Database Catalog

[https://learn.microsoft.com/en-us/sql/samples/wide-world-importers-dw-database-catalog?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/samples/wide-world-importers-dw-database-catalog?view=sql-server-ver17)

### Microsoft SQL Server Samples

[https://learn.microsoft.com/en-us/sql/samples/sql-samples-where-are?view=sql-server-ver17](https://learn.microsoft.com/en-us/sql/samples/sql-samples-where-are?view=sql-server-ver17)

---

# 102. SOP Conclusion

SQL Server indexing should be approached as an architecture and workload-design problem rather than as a collection of `CREATE INDEX` statements.

For transactional systems:

```text
Good clustered key
        +
Small number of targeted nonclustered indexes
        +
Appropriate covering
        +
Filtered indexes where justified
        +
Good statistics
        +
SARGable SQL
```

is usually a stronger architecture than creating large numbers of overlapping indexes.

For analytical systems:

```text
Columnstore
        +
Appropriate rowgroup quality
        +
Segment elimination
        +
Useful ordering
        +
Correct partition/data-load strategy
```

becomes more important.

SQL Server 2025 extends the indexing landscape further with modern JSON and vector capabilities, but Microsoft currently identifies the new JSON index and approximate vector-index/search functionality as **Preview**. These features should therefore be evaluated separately from mature rowstore and columnstore indexing when defining production standards.

The production engineering cycle should always be:

```text
Measure
   |
Understand
   |
Design
   |
Test
   |
Compare
   |
Deploy
   |
Monitor
   |
Re-evaluate
```

That process—not simply creating more indexes—is the foundation of a reliable SQL Server indexing strategy.

I also cross-checked the SQL Server 2025-specific sections against current Microsoft documentation: `CREATE JSON INDEX` is documented for SQL Server 2025 and currently marked **Preview**, while approximate vector indexes/search are also currently **Preview**. ([Microsoft Learn][1])

The WideWorldImporters guidance is based on Microsoft's current sample documentation; Microsoft describes WideWorldImporters as its OLTP sample and WideWorldImportersDW as the analytical/star-schema counterpart. ([Microsoft Learn][2])

[1]: https://learn.microsoft.com/en-us/sql/t-sql/statements/create-json-index-transact-sql?view=sql-server-ver17&utm_source=chatgpt.com "CREATE JSON INDEX (Transact-SQL) - SQL Server | Microsoft Learn"
[2]: https://learn.microsoft.com/en-us/sql/samples/wide-world-importers-oltp-install-configure?view=sql-server-ver17&utm_source=chatgpt.com "Install and configure WideWorldImporters sample database - SQL Server | Microsoft Learn"
