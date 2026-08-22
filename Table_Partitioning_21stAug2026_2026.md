# Technical SOP – SQL Server Monthly Partitioning for FinanceDB.TransactionHistory

Here’s the basic outline needed to set up SQL Server table partitioning:

1. **Choose the partition key**

   * Example: `TransactionDate`
   * Best when queries and retention are date-based.

2. **Choose partition frequency**

   * Example: Monthly
   * Decide how much data each partition should hold.

3. **Create the Partition Function**

   * Defines the boundary values.
   * Example: first day of each month.
   * Choose `RANGE RIGHT` or `RANGE LEFT`.

4. **Create the Partition Scheme**

   * Maps partitions to filegroups.
   * For a simple setup, all partitions can use `PRIMARY`.

5. **Create or rebuild the table on the partition scheme**

   * Place the table on:

   ```sql
   ON PS_TransactionDate(TransactionDate)
   ```

6. **Align indexes with the partition scheme**

   * Clustered and supporting indexes should normally use the same partition key/scheme.
   * Unique indexes usually need the partition column included in the key.

7. **Load or migrate data**

   * Insert new data directly, or migrate data from the existing non-partitioned table.

8. **Validate partition distribution**

   * Check partition boundaries, row counts, and date ranges.
   * Use `$PARTITION` and `sys.partitions`.

9. **Test partition elimination**

   * Run queries using the partition key:

   ```sql
   WHERE TransactionDate >= '2026-06-01'
     AND TransactionDate <  '2026-09-01'
   ```

10. **Set up ongoing maintenance**

* Create future partitions with `SPLIT`.
* Retire old partitions using `SWITCH`.
* Remove old boundaries with `MERGE`.
* Schedule through SQL Server Agent if needed.

In short, the minimum building blocks are:

```text
Partition Key
     ↓
Partition Function
     ↓
Partition Scheme
     ↓
Partitioned Table
     ↓
Aligned Indexes
     ↓
Validation
     ↓
SPLIT / SWITCH / MERGE Maintenance
```


### Advantages

* Faster management of very large tables by splitting data month-wise.
* Better performance for date-filtered queries through partition elimination.
* Easier 3-year retention using `SWITCH`, `TRUNCATE`, and `MERGE` instead of large `DELETE` operations.
* Lower transaction log impact during old-data cleanup.
* Easier archiving of historical monthly data.
* Partition-level index maintenance is possible.
* Better scalability as the table grows toward hundreds of millions or billions of rows.
* Future partitions can be created automatically through SQL Agent.

### Disadvantages

* More complex design and administration than a normal table.
* Partitioning does not automatically make every query faster.
* Queries without `TransactionDate` may still scan many partitions.
* `SWITCH` requires source and staging tables/indexes to be compatible.
* Monthly partition maintenance must be monitored carefully.
* Incorrect `SPLIT`, `MERGE`, or retention logic can affect large amounts of data.
* More testing and operational procedures are required.

**Bottom line:** 

For your workload, the main benefit is **easier management, retention, and archiving of very large transaction data**. Query performance improvement is an additional benefit when queries filter properly on `TransactionDate`.


## 1. Purpose

This SOP defines the design, implementation, validation, and ongoing maintenance of monthly table partitioning for:

* Database: `FinanceDB`
* Schema: `dbo`
* Table: `TransactionHistory`
* Partition column: `TransactionDate`
* Partition frequency: Monthly
* Partition method: `RANGE RIGHT`
* Data retention: 3 years

The objective is to improve data lifecycle management, simplify retention and archiving, support partition elimination for date-based queries, and make maintenance more manageable as the table grows.

---

# 2. Current Environment

| Item                | Current Value      |
| ------------------- | ------------------ |
| Database            | FinanceDB          |
| Schema              | dbo                |
| Table               | TransactionHistory |
| Current Size        | ~50 GB             |
| Current Rows        | ~10 million        |
| Daily Growth        | ~1 million rows    |
| Retention           | 3 years            |
| Partition Key       | TransactionDate    |
| Partition Frequency | Monthly            |
| Partition Style     | RANGE RIGHT        |

Application query pattern:

| Query Type             | Workload |
| ---------------------- | -------: |
| Last 90 days           |      80% |
| Current financial year |      15% |
| Historical reporting   |       5% |

At a sustained 1 million rows per day:

```text
Daily        ≈ 1 million rows
Monthly      ≈ 28–31 million rows
Yearly       ≈ 365 million rows
3 Years      ≈ 1.095 billion rows
```

Therefore, the current 10-million-row environment should be treated as a POC/test volume rather than the expected long-term production volume.

---

# 3. Existing Table – Before Partitioning

Existing table definition:

```sql
CREATE TABLE dbo.TransactionHistory
(
    TransactionID      BIGINT          NOT NULL,
    AccountID          BIGINT          NOT NULL,
    TransactionDate    DATE            NOT NULL,
    TransactionType    VARCHAR(30)     NOT NULL,
    Amount             DECIMAL(19,4)   NOT NULL,
    Status             VARCHAR(20)     NOT NULL,
    CreatedDate        DATETIME2(3)    NOT NULL
);
```

## Before Partitioning – Challenges

Without partitioning, the complete 3-year dataset is managed as one large table.

Typical challenges include:

* Retention requires deleting millions of expired rows.
* Large `DELETE` operations can generate significant transaction log activity.
* Large deletes can cause locking and blocking.
* Index maintenance may need to operate against the entire table.
* Historical and current data are physically managed together.
* Archiving older months is more difficult.
* Maintenance windows can become longer as the table approaches hundreds of millions or billions of rows.
* Date-based queries cannot benefit from partition elimination.
* Removing a complete historical month is a row-level operation instead of a partition-level operation.

Example traditional retention operation:

```sql
DELETE FROM dbo.TransactionHistory
WHERE TransactionDate < @RetentionDate;
```

At approximately 30 million rows per month, this can become expensive.

---

# 4. Target Architecture – After Partitioning

The target design is:

```text
FinanceDB
|
+-- dbo.TransactionHistory
|      |
|      +-- Partition Key: TransactionDate
|      +-- Monthly partitions
|      +-- RANGE RIGHT
|      +-- 3-year retention
|
+-- PF_TransactionDate
|      Partition Function
|
+-- PS_TransactionDate
|      Partition Scheme
|
+-- dbo.TransactionHistory_RetentionStage
|      Staging table for SWITCH operations
|
+-- dbo.PartitionMaintenanceLog
|      Audit/maintenance history
|
+-- usp_CreateFutureTransactionPartition
|
+-- usp_RetireOldTransactionPartition
|
+-- usp_MonthlyTransactionPartitionMaintenance
|
+-- SQL Server Agent Job
       Monthly maintenance
```

Logical monthly structure:

```text
Past                                                Future

[Old] [Aug-2023] [Sep-2023] ... [Jul-2026] [Aug-2026] [Sep-2026]
          ↑                                        ↑
      oldest retained                         future capacity
```

---

# 5. Step 1 – Create FinanceDB

> Use this database recreation script only in a POC, lab, or test environment.

```sql
USE master;
GO

IF DB_ID('FinanceDB') IS NOT NULL
BEGIN
    ALTER DATABASE FinanceDB
        SET SINGLE_USER
        WITH ROLLBACK IMMEDIATE;

    DROP DATABASE FinanceDB;
END
GO

CREATE DATABASE FinanceDB;
GO

ALTER DATABASE FinanceDB
SET RECOVERY SIMPLE;
GO

USE FinanceDB;
GO
```

Production systems should not normally drop and recreate the database.

---

# 6. Step 2 – Create Monthly Partition Function

The partitioning column is:

```text
TransactionDate
```

Partition type:

```text
Monthly
```

Partition method:

```text
RANGE RIGHT
```

Create the partition function:

```sql
USE FinanceDB;
GO

CREATE PARTITION FUNCTION PF_TransactionDate (DATE)
AS RANGE RIGHT
FOR VALUES
(
    '2023-01-01',
    '2023-02-01',
    '2023-03-01',
    '2023-04-01',
    '2023-05-01',
    '2023-06-01',
    '2023-07-01',
    '2023-08-01',
    '2023-09-01',
    '2023-10-01',
    '2023-11-01',
    '2023-12-01',

    '2024-01-01',
    '2024-02-01',
    '2024-03-01',
    '2024-04-01',
    '2024-05-01',
    '2024-06-01',
    '2024-07-01',
    '2024-08-01',
    '2024-09-01',
    '2024-10-01',
    '2024-11-01',
    '2024-12-01',

    '2025-01-01',
    '2025-02-01',
    '2025-03-01',
    '2025-04-01',
    '2025-05-01',
    '2025-06-01',
    '2025-07-01',
    '2025-08-01',
    '2025-09-01',
    '2025-10-01',
    '2025-11-01',
    '2025-12-01',

    '2026-01-01',
    '2026-02-01',
    '2026-03-01',
    '2026-04-01',
    '2026-05-01',
    '2026-06-01',
    '2026-07-01',
    '2026-08-01',
    '2026-09-01',
    '2026-10-01',
    '2026-11-01',
    '2026-12-01',

    '2027-01-01',
    '2027-02-01'
);
GO
```

## RANGE RIGHT Behavior

For a boundary:

```text
2026-08-01
```

the value:

```text
2026-08-01
```

belongs to the partition on the right.

Conceptually:

```text
2026-07-31 → July partition

2026-08-01 → August partition

2026-08-31 → August partition
```

This is well suited to monthly date partitions.

---

# 7. Step 3 – Create Partition Scheme

For the POC, all partitions are stored on the `PRIMARY` filegroup.

```sql
CREATE PARTITION SCHEME PS_TransactionDate
AS PARTITION PF_TransactionDate
ALL TO ([PRIMARY]);
GO
```

In production, multiple filegroups can be considered if there is a storage, backup, recovery, or administration requirement.

Partitioning alone does not require separate filegroups.

---

# 8. Step 4 – Create Partitioned TransactionHistory Table

```sql
CREATE TABLE dbo.TransactionHistory
(
    TransactionID      BIGINT          NOT NULL,
    AccountID          BIGINT          NOT NULL,
    TransactionDate    DATE            NOT NULL,
    TransactionType    VARCHAR(30)     NOT NULL,
    Amount             DECIMAL(19,4)   NOT NULL,
    Status             VARCHAR(20)     NOT NULL,
    CreatedDate        DATETIME2(3)    NOT NULL,

    CONSTRAINT PK_TransactionHistory
        PRIMARY KEY CLUSTERED
        (
            TransactionDate,
            TransactionID
        )
)
ON PS_TransactionDate(TransactionDate);
GO
```

The partitioning column is included in the unique clustered primary key:

```text
TransactionDate
TransactionID
```

This keeps the unique clustered index aligned with the partitioning design.

---

# 9. Step 5 – Create Supporting Index

The majority of application activity is expected to be recent transactions, often associated with an account.

Create the following initial index:

```sql
CREATE NONCLUSTERED INDEX
IX_TransactionHistory_AccountID_TransactionDate
ON dbo.TransactionHistory
(
    AccountID,
    TransactionDate
)
INCLUDE
(
    TransactionType,
    Amount,
    Status
)
ON PS_TransactionDate(TransactionDate);
GO
```

Example workload:

```sql
SELECT
    TransactionID,
    TransactionDate,
    TransactionType,
    Amount,
    Status
FROM dbo.TransactionHistory
WHERE AccountID = 10001
  AND TransactionDate >=
      DATEADD(DAY, -90, CAST(GETDATE() AS DATE));
GO
```

Do not create excessive indexes without reviewing the real workload.

With approximately 1 million inserts per day, every additional index increases:

* Insert overhead
* Transaction logging
* Storage
* Maintenance cost

---

# 10. Step 6 – Load 10 Million Test Rows

The following script generates approximately three years of synthetic data.

Data is loaded in batches of 100,000 rows.

```sql
USE FinanceDB;
GO

SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

DECLARE
    @TotalRows       BIGINT = 10000000,
    @BatchSize       INT = 100000,
    @CurrentRow      BIGINT = 1,
    @RowsThisBatch   INT,
    @StartDate       DATE,
    @EndDate         DATE,
    @NumberOfDays    INT;

SET @EndDate = CAST(GETDATE() AS DATE);

SET @StartDate =
    DATEADD(YEAR, -3, @EndDate);

SET @NumberOfDays =
    DATEDIFF(DAY, @StartDate, @EndDate) + 1;

PRINT '===============================================';
PRINT 'TransactionHistory Data Load';
PRINT '===============================================';
PRINT 'Start Date : '
    + CONVERT(VARCHAR(10), @StartDate, 120);

PRINT 'End Date   : '
    + CONVERT(VARCHAR(10), @EndDate, 120);

PRINT 'Target Rows: '
    + FORMAT(@TotalRows, 'N0');

PRINT '===============================================';

WHILE @CurrentRow <= @TotalRows
BEGIN

    SET @RowsThisBatch =
        CASE
            WHEN @CurrentRow + @BatchSize - 1 > @TotalRows
                THEN CAST(
                    @TotalRows - @CurrentRow + 1
                    AS INT
                )
            ELSE @BatchSize
        END;

    ;WITH Numbers AS
    (
        SELECT TOP (@RowsThisBatch)
            ROW_NUMBER()
            OVER
            (
                ORDER BY (SELECT NULL)
            ) AS rn
        FROM sys.all_objects a
        CROSS JOIN sys.all_objects b
    )

    INSERT INTO dbo.TransactionHistory
    (
        TransactionID,
        AccountID,
        TransactionDate,
        TransactionType,
        Amount,
        Status,
        CreatedDate
    )

    SELECT
        @CurrentRow + rn - 1,

        1 +
        ABS(
            CAST(CHECKSUM(NEWID()) AS BIGINT)
        ) % 500000,

        d.TransactionDate,

        CASE
            ABS(
                CAST(CHECKSUM(NEWID()) AS BIGINT)
            ) % 10

            WHEN 0 THEN 'DEPOSIT'
            WHEN 1 THEN 'WITHDRAWAL'
            WHEN 2 THEN 'TRANSFER'
            WHEN 3 THEN 'PAYMENT'
            WHEN 4 THEN 'PURCHASE'
            WHEN 5 THEN 'REFUND'
            WHEN 6 THEN 'FEE'
            WHEN 7 THEN 'INTEREST'
            WHEN 8 THEN 'DIRECT_DEBIT'
            ELSE 'CREDIT'
        END,

        CAST
        (
            (
                10000 +
                ABS(
                    CAST(CHECKSUM(NEWID()) AS BIGINT)
                ) % 499990000
            ) / 10000.0

            AS DECIMAL(19,4)
        ),

        CASE
            WHEN s.StatusValue < 90
                THEN 'COMPLETED'
            WHEN s.StatusValue < 94
                THEN 'PENDING'
            WHEN s.StatusValue < 98
                THEN 'FAILED'
            ELSE
                'CANCELLED'
        END,

        DATEADD
        (
            SECOND,
            ABS(
                CAST(CHECKSUM(NEWID()) AS BIGINT)
            ) % 86400,

            CAST(
                d.TransactionDate
                AS DATETIME2(3)
            )
        )

    FROM Numbers n

    CROSS APPLY
    (
        SELECT
            DATEADD
            (
                DAY,
                ABS(
                    CAST(CHECKSUM(NEWID()) AS BIGINT)
                ) % @NumberOfDays,
                @StartDate
            )
    ) d(TransactionDate)

    CROSS APPLY
    (
        SELECT
            ABS(
                CAST(CHECKSUM(NEWID()) AS BIGINT)
            ) % 100
    ) s(StatusValue);

    SET @CurrentRow =
        @CurrentRow + @RowsThisBatch;

    PRINT
        'Loaded: '
        +
        FORMAT
        (
            CASE
                WHEN @CurrentRow - 1 > @TotalRows
                    THEN @TotalRows
                ELSE @CurrentRow - 1
            END,
            'N0'
        )
        +
        ' rows';
END;
GO
```

---

# 11. Step 7 – Validate Total Rows

```sql
SELECT
    COUNT_BIG(*) AS TotalRows,
    MIN(TransactionDate) AS OldestTransactionDate,
    MAX(TransactionDate) AS NewestTransactionDate,
    MIN(TransactionID) AS MinTransactionID,
    MAX(TransactionID) AS MaxTransactionID
FROM dbo.TransactionHistory;
GO
```

Expected test result:

```text
TotalRows              ≈ 10,000,000
OldestTransactionDate  ≈ 3 years ago
NewestTransactionDate  ≈ current date
MinTransactionID       = 1
MaxTransactionID       = 10,000,000
```

---

# 12. Step 8 – Validate Monthly Data Distribution

Use this corrected query.

Do not use an unquoted alias such as `RowCount` if it causes a parsing issue in the target environment.

```sql
SELECT
    $PARTITION.PF_TransactionDate(TransactionDate)
        AS PartitionNumber,

    YEAR(TransactionDate)
        AS TransactionYear,

    MONTH(TransactionDate)
        AS TransactionMonth,

    COUNT_BIG(*)
        AS TotalRows,

    MIN(TransactionDate)
        AS MinTransactionDate,

    MAX(TransactionDate)
        AS MaxTransactionDate

FROM dbo.TransactionHistory

GROUP BY
    $PARTITION.PF_TransactionDate(TransactionDate),
    YEAR(TransactionDate),
    MONTH(TransactionDate)

ORDER BY
    TransactionYear,
    TransactionMonth;
GO
```

A simpler partition validation query is:

```sql
SELECT
    $PARTITION.PF_TransactionDate(TransactionDate)
        AS PartitionNumber,

    MIN(TransactionDate)
        AS MinTransactionDate,

    MAX(TransactionDate)
        AS MaxTransactionDate,

    COUNT_BIG(*)
        AS TotalRows

FROM dbo.TransactionHistory

GROUP BY
    $PARTITION.PF_TransactionDate(TransactionDate)

ORDER BY
    PartitionNumber;
GO
```

---

# 13. Step 9 – Validate Physical Rows Per Partition

Use metadata when only physical row counts are required.

```sql
SELECT
    p.partition_number AS PartitionNumber,
    p.rows AS TotalRows
FROM sys.partitions p
WHERE p.object_id =
      OBJECT_ID('dbo.TransactionHistory')
  AND p.index_id = 1
ORDER BY
    p.partition_number;
GO
```

This avoids scanning the entire table.

---

# 14. Step 10 – Validate Partition Boundaries

```sql
SELECT
    pf.name AS PartitionFunction,
    prv.boundary_id AS BoundaryID,
    CONVERT(DATE, prv.value) AS BoundaryDate
FROM sys.partition_functions pf
INNER JOIN sys.partition_range_values prv
    ON pf.function_id = prv.function_id
WHERE pf.name = 'PF_TransactionDate'
ORDER BY
    prv.boundary_id;
GO
```

---

# 15. Step 11 – Validate RANGE RIGHT

```sql
SELECT
    $PARTITION.PF_TransactionDate
    (
        CAST('2026-07-31' AS DATE)
    ) AS July31Partition,

    $PARTITION.PF_TransactionDate
    (
        CAST('2026-08-01' AS DATE)
    ) AS August01Partition,

    $PARTITION.PF_TransactionDate
    (
        CAST('2026-08-31' AS DATE)
    ) AS August31Partition;
GO
```

Expected behavior:

```text
2026-07-31 → July partition

2026-08-01 → August partition

2026-08-31 → August partition
```

---

# 16. Step 12 – Test Partition Elimination

Enable statistics:

```sql
SET STATISTICS IO ON;
SET STATISTICS TIME ON;
GO
```

Run a date-based query:

```sql
SELECT
    TransactionID,
    AccountID,
    TransactionDate,
    TransactionType,
    Amount,
    Status
FROM dbo.TransactionHistory
WHERE TransactionDate >= '2026-06-01'
  AND TransactionDate <  '2026-09-01';
GO
```

Disable statistics:

```sql
SET STATISTICS IO OFF;
SET STATISTICS TIME OFF;
GO
```

Review the actual execution plan.

The optimizer should be able to eliminate monthly partitions that cannot contain rows matching the date predicate.

---

# 17. Step 13 – Typical Last-90-Day Query

This workload represents approximately 80% of application queries.

```sql
SELECT
    TransactionID,
    AccountID,
    TransactionDate,
    TransactionType,
    Amount,
    Status
FROM dbo.TransactionHistory
WHERE TransactionDate >=
      DATEADD(DAY, -90, CAST(GETDATE() AS DATE));
GO
```

Where possible, application queries should directly filter on `TransactionDate`.

---

# 18. Step 14 – Current Financial-Year Query

For a calendar-year example:

```sql
DECLARE @StartOfYear DATE =
    DATEFROMPARTS(YEAR(GETDATE()), 1, 1);

SELECT
    TransactionID,
    AccountID,
    TransactionDate,
    TransactionType,
    Amount,
    Status
FROM dbo.TransactionHistory
WHERE TransactionDate >= @StartOfYear
  AND TransactionDate <
      DATEADD(YEAR, 1, @StartOfYear);
GO
```

If the organization's financial year does not begin in January, replace this with the correct business-defined fiscal-year start date.

---

# 19. Step 15 – Create Partition Maintenance Log

Create an audit table for partition maintenance operations.

```sql
CREATE TABLE dbo.PartitionMaintenanceLog
(
    LogID             BIGINT IDENTITY(1,1)
                      PRIMARY KEY,

    OperationType     VARCHAR(30)    NOT NULL,
    BoundaryDate      DATE           NULL,
    PartitionNumber   INT            NULL,
    RowsAffected      BIGINT         NULL,
    Status            VARCHAR(20)    NOT NULL,
    Message           NVARCHAR(2000) NULL,

    CreatedDate       DATETIME2(3) NOT NULL
        CONSTRAINT DF_PartitionMaintenanceLog_CreatedDate
        DEFAULT SYSUTCDATETIME()
);
GO
```

---

# 20. Step 16 – Create Retention Staging Table

This table receives the expired monthly partition during a `SWITCH`.

```sql
CREATE TABLE dbo.TransactionHistory_RetentionStage
(
    TransactionID      BIGINT          NOT NULL,
    AccountID          BIGINT          NOT NULL,
    TransactionDate    DATE            NOT NULL,
    TransactionType    VARCHAR(30)     NOT NULL,
    Amount             DECIMAL(19,4)   NOT NULL,
    Status             VARCHAR(20)     NOT NULL,
    CreatedDate        DATETIME2(3)    NOT NULL,

    CONSTRAINT PK_TransactionHistory_RetentionStage
        PRIMARY KEY CLUSTERED
        (
            TransactionDate,
            TransactionID
        )
);
GO
```

## Important SWITCH Requirement

For a production `SWITCH`, the source and target structures must satisfy SQL Server's partition-switch compatibility rules.

If additional indexes, constraints, compression, or storage properties are added to `TransactionHistory`, review the staging-table definition accordingly before implementing automated switching.

---

# 21. Step 17 – Create Future Partition Procedure

The system should prepare partitions before new monthly data arrives.

```sql
CREATE OR ALTER PROCEDURE dbo.usp_CreateFutureTransactionPartition
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE
        @BoundaryDate DATE,
        @SQL          NVARCHAR(MAX);

    SET @BoundaryDate =
        DATEADD
        (
            MONTH,
            DATEDIFF(MONTH, 0, GETDATE()) + 2,
            0
        );

    IF EXISTS
    (
        SELECT 1
        FROM sys.partition_functions pf
        INNER JOIN sys.partition_range_values prv
            ON pf.function_id = prv.function_id
        WHERE pf.name = 'PF_TransactionDate'
          AND CONVERT(DATE, prv.value) = @BoundaryDate
    )
    BEGIN
        INSERT dbo.PartitionMaintenanceLog
        (
            OperationType,
            BoundaryDate,
            Status,
            Message
        )
        VALUES
        (
            'SPLIT',
            @BoundaryDate,
            'SKIPPED',
            'Partition boundary already exists.'
        );

        RETURN;
    END;

    BEGIN TRY

        ALTER PARTITION SCHEME PS_TransactionDate
        NEXT USED [PRIMARY];

        SET @SQL =
            N'ALTER PARTITION FUNCTION PF_TransactionDate()
              SPLIT RANGE ('''
            + CONVERT(NVARCHAR(10), @BoundaryDate, 120)
            + N''');';

        EXEC sys.sp_executesql @SQL;

        INSERT dbo.PartitionMaintenanceLog
        (
            OperationType,
            BoundaryDate,
            Status,
            Message
        )
        VALUES
        (
            'SPLIT',
            @BoundaryDate,
            'SUCCESS',
            'Future partition created successfully.'
        );

    END TRY

    BEGIN CATCH

        INSERT dbo.PartitionMaintenanceLog
        (
            OperationType,
            BoundaryDate,
            Status,
            Message
        )
        VALUES
        (
            'SPLIT',
            @BoundaryDate,
            'FAILED',
            ERROR_MESSAGE()
        );

        THROW;

    END CATCH;
END;
GO
```

Run:

```sql
EXEC dbo.usp_CreateFutureTransactionPartition;
GO
```

---

# 22. Step 18 – Sliding-Window Retention Concept

The monthly lifecycle is:

```text
Create future boundary
        |
        v
New month receives transactions
        |
        v
Oldest month reaches retention limit
        |
        v
Validate old partition
        |
        v
SWITCH partition to staging
        |
        +------> Archive if required
        |
        v
TRUNCATE staging after approval
        |
        v
MERGE obsolete partition boundary
```

This replaces large row-by-row retention deletes with controlled partition-level operations.

---

# 23. Step 19 – Determine Three-Year Retention Boundary

For monthly partitions, retention should operate on whole months.

```sql
DECLARE @RetentionBoundary DATE;

SET @RetentionBoundary =
    DATEADD
    (
        MONTH,
        DATEDIFF(MONTH, 0, GETDATE()) - 36,
        0
    );

SELECT @RetentionBoundary AS RetentionBoundary;
GO
```

Example:

```text
Current month        August 2026
Retention boundary   August 1, 2023
```

The exact business rule must be confirmed.

For example, determine whether August 2023 should be removed:

* At the beginning of August 2026, or
* Only after the complete month has become older than 3 years.

For financial data, this decision should be approved by the appropriate data-retention/compliance owner.

---

# 24. Step 20 – Identify Partition Number

```sql
DECLARE @OldBoundary DATE = '2023-08-01';

SELECT
    $PARTITION.PF_TransactionDate(@OldBoundary)
        AS PartitionNumber;
GO
```

---

# 25. Step 21 – Validate Partition Before Retention

Before switching, confirm its row count and date range.

```sql
DECLARE @PartitionNumber INT = 9;

SELECT
    COUNT_BIG(*) AS TotalRows,
    MIN(TransactionDate) AS MinimumDate,
    MAX(TransactionDate) AS MaximumDate
FROM dbo.TransactionHistory
WHERE $PARTITION.PF_TransactionDate(TransactionDate)
      = @PartitionNumber;
GO
```

Do not proceed if the partition contains dates outside the expected monthly range.

---

# 26. Step 22 – Verify Staging Table Is Empty

```sql
SELECT COUNT_BIG(*) AS StagingRows
FROM dbo.TransactionHistory_RetentionStage;
GO
```

If data is no longer required and previous archival has been validated:

```sql
TRUNCATE TABLE dbo.TransactionHistory_RetentionStage;
GO
```

Do not automatically truncate staged financial data unless retention and archive requirements permit permanent deletion.

---

# 27. Step 23 – SWITCH Expired Partition

Example:

```sql
ALTER TABLE dbo.TransactionHistory
SWITCH PARTITION 9
TO dbo.TransactionHistory_RetentionStage;
GO
```

Conceptually:

```text
Before SWITCH

TransactionHistory Partition 9
≈ 30 million rows


             SWITCH
                |
                v


After SWITCH

TransactionHistory Partition 9       RetentionStage
0 rows                               ≈ 30 million rows
```

`SWITCH` is primarily a metadata operation and is fundamentally different from deleting and reinserting millions of individual rows.

---

# 28. Step 24 – Validate After SWITCH

```sql
SELECT
    COUNT_BIG(*) AS ArchivedRows,
    MIN(TransactionDate) AS MinimumDate,
    MAX(TransactionDate) AS MaximumDate
FROM dbo.TransactionHistory_RetentionStage;
GO
```

Check source partitions:

```sql
SELECT
    p.partition_number AS PartitionNumber,
    p.rows AS TotalRows
FROM sys.partitions p
WHERE p.object_id =
      OBJECT_ID('dbo.TransactionHistory')
  AND p.index_id = 1
ORDER BY
    p.partition_number;
GO
```

The source partition should now be empty.

---

# 29. Step 25 – Archive or Remove Expired Data

Two possible policies exist.

## Option A – Permanent Removal

If data older than three years can legally and operationally be removed:

```sql
TRUNCATE TABLE dbo.TransactionHistory_RetentionStage;
GO
```

## Option B – Long-Term Archive

If financial or regulatory requirements require longer archival:

```text
SWITCH
   ↓
RetentionStage
   ↓
Archive Database / Storage
   ↓
Validate archive
   ↓
TRUNCATE staging
```

Do not truncate the staging table until archive validation is complete.

---

# 30. Step 26 – MERGE Empty Old Boundary

After the old data has been switched out and the relevant partition is empty:

```sql
ALTER PARTITION FUNCTION PF_TransactionDate()
MERGE RANGE ('2023-08-01');
GO
```

Do not merge blindly.

Validate the affected partition and boundary before execution.

---

# 31. Step 27 – Automated Retention Procedure

```sql
CREATE OR ALTER PROCEDURE dbo.usp_RetireOldTransactionPartition
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE
        @RetentionBoundary DATE,
        @NextBoundary      DATE,
        @PartitionNumber   INT,
        @TotalRows         BIGINT,
        @MinDate           DATE,
        @MaxDate           DATE,
        @SQL               NVARCHAR(MAX);

    SET @RetentionBoundary =
        DATEADD
        (
            MONTH,
            DATEDIFF(MONTH, 0, GETDATE()) - 36,
            0
        );

    SET @NextBoundary =
        DATEADD(MONTH, 1, @RetentionBoundary);

    IF NOT EXISTS
    (
        SELECT 1
        FROM sys.partition_functions pf
        INNER JOIN sys.partition_range_values prv
            ON pf.function_id = prv.function_id
        WHERE pf.name = 'PF_TransactionDate'
          AND CONVERT(DATE, prv.value) =
              @RetentionBoundary
    )
    BEGIN

        INSERT dbo.PartitionMaintenanceLog
        (
            OperationType,
            BoundaryDate,
            Status,
            Message
        )
        VALUES
        (
            'RETENTION',
            @RetentionBoundary,
            'SKIPPED',
            'Retention boundary does not exist.'
        );

        RETURN;
    END;

    SET @PartitionNumber =
        $PARTITION.PF_TransactionDate
        (
            @RetentionBoundary
        );

    SELECT
        @TotalRows = COUNT_BIG(*),
        @MinDate = MIN(TransactionDate),
        @MaxDate = MAX(TransactionDate)
    FROM dbo.TransactionHistory
    WHERE $PARTITION.PF_TransactionDate(TransactionDate)
          = @PartitionNumber;

    IF @TotalRows > 0
       AND
       (
           @MinDate < @RetentionBoundary
           OR
           @MaxDate >= @NextBoundary
       )
    BEGIN
        THROW 50001,
        'Retention partition contains unexpected dates. Operation cancelled.',
        1;
    END;

    IF EXISTS
    (
        SELECT 1
        FROM dbo.TransactionHistory_RetentionStage
    )
    BEGIN
        THROW 50002,
        'Retention staging table is not empty.',
        1;
    END;

    BEGIN TRY

        SET @SQL =
            N'ALTER TABLE dbo.TransactionHistory
              SWITCH PARTITION '
            + CAST(@PartitionNumber AS NVARCHAR(20))
            + N'
              TO dbo.TransactionHistory_RetentionStage;';

        EXEC sys.sp_executesql @SQL;

        INSERT dbo.PartitionMaintenanceLog
        (
            OperationType,
            BoundaryDate,
            PartitionNumber,
            RowsAffected,
            Status,
            Message
        )
        VALUES
        (
            'SWITCH',
            @RetentionBoundary,
            @PartitionNumber,
            @TotalRows,
            'SUCCESS',
            'Expired partition switched to staging table.'
        );

        /*
          POC behavior only.

          Production environments should archive or
          obtain required retention approval before
          permanent deletion.
        */

        TRUNCATE TABLE
            dbo.TransactionHistory_RetentionStage;

        INSERT dbo.PartitionMaintenanceLog
        (
            OperationType,
            BoundaryDate,
            PartitionNumber,
            RowsAffected,
            Status,
            Message
        )
        VALUES
        (
            'TRUNCATE',
            @RetentionBoundary,
            @PartitionNumber,
            @TotalRows,
            'SUCCESS',
            'Expired data removed from staging.'
        );

        SET @SQL =
            N'ALTER PARTITION FUNCTION PF_TransactionDate()
              MERGE RANGE ('''
            + CONVERT(
                NVARCHAR(10),
                @RetentionBoundary,
                120
              )
            + N''');';

        EXEC sys.sp_executesql @SQL;

        INSERT dbo.PartitionMaintenanceLog
        (
            OperationType,
            BoundaryDate,
            PartitionNumber,
            RowsAffected,
            Status,
            Message
        )
        VALUES
        (
            'MERGE',
            @RetentionBoundary,
            @PartitionNumber,
            0,
            'SUCCESS',
            'Expired partition boundary removed.'
        );

    END TRY

    BEGIN CATCH

        INSERT dbo.PartitionMaintenanceLog
        (
            OperationType,
            BoundaryDate,
            PartitionNumber,
            RowsAffected,
            Status,
            Message
        )
        VALUES
        (
            'RETENTION',
            @RetentionBoundary,
            @PartitionNumber,
            @TotalRows,
            'FAILED',
            ERROR_MESSAGE()
        );

        THROW;

    END CATCH;
END;
GO
```

---

# 32. Step 28 – Monthly Maintenance Wrapper

```sql
CREATE OR ALTER PROCEDURE
dbo.usp_MonthlyTransactionPartitionMaintenance
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    EXEC dbo.usp_CreateFutureTransactionPartition;

    EXEC dbo.usp_RetireOldTransactionPartition;
END;
GO
```

Manual execution:

```sql
EXEC dbo.usp_MonthlyTransactionPartitionMaintenance;
GO
```

For stricter production controls, future partition creation and retention deletion should be separate jobs so that permanent deletion has its own approval and monitoring process.

---

# 33. Step 29 – Review Maintenance History

```sql
SELECT
    LogID,
    OperationType,
    BoundaryDate,
    PartitionNumber,
    RowsAffected,
    Status,
    Message,
    CreatedDate
FROM dbo.PartitionMaintenanceLog
ORDER BY LogID DESC;
GO
```

Example:

```text
Operation   Boundary      Rows          Status
----------  ------------  ------------  -------
SPLIT       2026-10-01                  SUCCESS
SWITCH      2023-08-01    30,150,221    SUCCESS
TRUNCATE    2023-08-01    30,150,221    SUCCESS
MERGE       2023-08-01                  SUCCESS
```

---

# 34. Step 30 – SQL Server Agent Job

Example schedule:

```text
Monthly
Day 25
02:00 AM
```

This prepares partitions before month-end.

```sql
USE msdb;
GO

EXEC dbo.sp_add_job
    @job_name =
        N'FinanceDB - Monthly Partition Maintenance',
    @enabled = 1,
    @description =
        N'Maintains FinanceDB TransactionHistory monthly partitions.';
GO

EXEC dbo.sp_add_jobstep
    @job_name =
        N'FinanceDB - Monthly Partition Maintenance',

    @step_name =
        N'Maintain TransactionHistory Partitions',

    @subsystem =
        N'TSQL',

    @database_name =
        N'FinanceDB',

    @command =
        N'EXEC dbo.usp_MonthlyTransactionPartitionMaintenance;',

    @on_success_action = 1,
    @on_fail_action = 2;
GO

EXEC dbo.sp_add_schedule
    @schedule_name =
        N'FinanceDB Monthly Partition Schedule',

    @enabled = 1,

    @freq_type = 16,

    @freq_interval = 25,

    @freq_recurrence_factor = 1,

    @active_start_time = 020000;
GO

EXEC dbo.sp_attach_schedule
    @job_name =
        N'FinanceDB - Monthly Partition Maintenance',

    @schedule_name =
        N'FinanceDB Monthly Partition Schedule';
GO

EXEC dbo.sp_add_jobserver
    @job_name =
        N'FinanceDB - Monthly Partition Maintenance';
GO
```

---

# 35. Recommended Production Maintenance Flow

```text
Day 25 of Month
       |
       v
Check Future Boundary
       |
       +-- Exists → Log SKIPPED
       |
       +-- Missing
              |
              v
          NEXT USED
              |
              v
          SPLIT RANGE
              |
              v
      Future Partition Ready


Retention Cycle
       |
       v
Calculate 3-Year Boundary
       |
       v
Validate Boundary Exists
       |
       v
Identify Partition Number
       |
       v
Check MIN/MAX Date
       |
       v
Check Stage Is Empty
       |
       v
SWITCH Old Partition
       |
       +------> Archive if required
       |
       v
Validate Archived Rows
       |
       v
TRUNCATE Stage
       |
       v
MERGE Old Boundary
       |
       v
Write Audit Log
```

---

# 36. Before vs After Partitioning

| Area              | Before Partitioning                      | After Partitioning                         |
| ----------------- | ---------------------------------------- | ------------------------------------------ |
| Data organization | One large table                          | Monthly logical partitions                 |
| Retention         | Large row-level DELETE                   | Partition SWITCH + TRUNCATE + MERGE        |
| Recent queries    | Entire table/index structure considered  | Unneeded date partitions may be eliminated |
| Historical data   | Mixed with active data                   | Naturally separated by month               |
| Archiving         | Requires row-level movement              | Whole monthly partition can be switched    |
| Maintenance       | Large-table focused                      | Partition-level maintenance possible       |
| Index maintenance | Potentially whole index                  | Selected partitions can be targeted        |
| Data lifecycle    | More manual                              | Sliding-window process                     |
| Future capacity   | Reactive                                 | Future partitions prepared in advance      |
| Retention audit   | Custom/manual                            | Maintenance log captures operations        |
| Monthly cleanup   | Potentially expensive                    | Metadata-oriented partition operations     |
| Scalability       | Harder as table reaches billions of rows | Better manageability for very large tables |

---

# 37. Advantage 1 – Efficient Retention

Before:

```sql
DELETE FROM dbo.TransactionHistory
WHERE TransactionDate < @RetentionDate;
```

Potential effects:

```text
Millions of row deletes
        ↓
Large transaction log usage
        ↓
Locking / Blocking
        ↓
Large amount of I/O
        ↓
Index changes
        ↓
Longer maintenance window
```

After:

```text
Old Monthly Partition
        ↓
      SWITCH
        ↓
  Retention Stage
        ↓
 Archive / TRUNCATE
        ↓
      MERGE
```

This is one of the largest operational advantages of the partitioned design.

---

# 38. Advantage 2 – Partition Elimination

A date-range query such as:

```sql
WHERE TransactionDate >= '2026-06-01'
  AND TransactionDate <  '2026-09-01'
```

can allow SQL Server to avoid partitions that cannot contain matching rows.

Conceptually:

```text
2023 partitions  → Eliminated
2024 partitions  → Eliminated
2025 partitions  → Eliminated

Jun-2026          → Accessed
Jul-2026          → Accessed
Aug-2026          → Accessed
```

This is particularly relevant because approximately 80% of application queries access only the last 90 days.

---

# 39. Advantage 3 – Easier Historical Archiving

Only about 5% of workload is historical reporting.

Partitioning makes older monthly data easier to:

* Switch out
* Archive
* Compress differently
* Move to archive storage
* Retire when retention expires

This provides a clear separation between operational and historical data lifecycle management.

---

# 40. Advantage 4 – Targeted Maintenance

Without partitioning:

```text
1-billion-row table
       ↓
Maintenance potentially affects very large indexes
```

With partitioning:

```text
Current Month      → Active
Previous Month     → Active
Last 90 Days       → High query activity
Older Months       → Stable
Historical         → Low activity
```

Maintenance can focus on partitions that actually require attention.

---

# 41. Advantage 5 – Better Index Maintenance Options

Partition-aligned indexes can support partition-level maintenance.

This allows the DBA team to consider rebuilding or reorganizing only selected partitions rather than always treating the entire historical dataset as one maintenance unit.

Historical partitions that no longer change may require significantly less maintenance.

---

# 42. Advantage 6 – Predictable Monthly Data Lifecycle

The architecture creates a repeating operational pattern:

```text
New Month
   ↓
Prepared Empty Partition
   ↓
Transactions Loaded
   ↓
Partition Becomes Historical
   ↓
3-Year Retention Reached
   ↓
SWITCH Out
   ↓
Archive / Delete
```

This gives operations teams a predictable process rather than ad hoc cleanup of very large historical data volumes.

---

# 43. Advantage 7 – Better Future Scalability

Projected three-year volume:

```text
~1.095 billion rows
```

Managing more than one billion rows as monthly logical segments is operationally easier than treating retention, archiving, and all maintenance as row-level operations against one undivided structure.

Partitioning does not remove the need for:

* Good indexing
* Query tuning
* Statistics maintenance
* Capacity planning
* Storage planning
* Backup planning

It improves manageability of the large dataset.

---

# 44. Important Limitation – Partitioning Does Not Make Every Query Faster

Partitioning is not automatically a performance optimization.

For example:

```sql
SELECT *
FROM dbo.TransactionHistory
WHERE Status = 'FAILED';
```

This query has no `TransactionDate` condition.

SQL Server may need to access many or all partitions.

A more partition-friendly query is:

```sql
SELECT *
FROM dbo.TransactionHistory
WHERE Status = 'FAILED'
  AND TransactionDate >= '2026-06-01'
  AND TransactionDate <  '2026-09-01';
```

Therefore, application queries should include the partition key when it is logically appropriate.

Indexes must still be designed for actual query patterns.

---

# 45. Production Recommendations

Before production implementation:

1. Confirm the exact three-year retention interpretation with the business/compliance owner.

2. Test the implementation using production-like monthly volumes.

3. Test at least one partition containing approximately 28–31 million rows.

4. Validate all indexes are correctly aligned where partition switching requires alignment.

5. Validate `SWITCH` using the exact production source and staging-table definitions.

6. Review actual execution plans for last-90-day and financial-year queries.

7. Confirm partition elimination occurs for expected date predicates.

8. Maintain at least one future empty partition before the next month's data arrives.

9. Do not automatically delete staged financial records unless archival and retention requirements permit it.

10. Keep future partition creation and destructive retention processes separate where change-control standards require independent approval.

11. Monitor partition sizes, transaction-log growth, index fragmentation, statistics, storage growth, and SQL Agent job execution.

12. Ensure SQL Server Agent failure alerts are configured for partition-maintenance jobs.

---

# 46. Recommended Production Safety Model

A safer enterprise implementation is:

```text
Job 1 – Future Partition Preparation
             |
             v
        Low Risk
             |
             v
       SPLIT only


Job 2 – Retention Pre-Check
             |
             v
Report:
- Boundary
- Partition
- Date range
- Row count
             |
             v
       Approval


Job 3 – Retention Execution
             |
             v
          SWITCH
             |
             v
          Archive
             |
             v
         Validate
             |
             v
         TRUNCATE
             |
             v
          MERGE
```

This provides better operational control than performing creation and permanent deletion in one unattended process.

---

# 47. Final Architecture Summary

## Before

```text
FinanceDB
   |
   v
TransactionHistory
   |
   +-- All 3 years of data together
   |
   +-- Large DELETE for retention
   |
   +-- Historical and active data mixed
   |
   +-- Large maintenance scope
   |
   +-- Difficult monthly archiving
```

## After

```text
FinanceDB
   |
   +-- TransactionHistory
   |      |
   |      +-- Monthly RANGE RIGHT partitions
   |      +-- TransactionDate partition key
   |      +-- Partition-aligned clustered index
   |      +-- Supporting account/date index
   |
   +-- PF_TransactionDate
   |
   +-- PS_TransactionDate
   |
   +-- RetentionStage
   |
   +-- PartitionMaintenanceLog
   |
   +-- Future Partition Procedure
   |
   +-- Retention Procedure
   |
   +-- Monthly Maintenance Procedure
   |
   +-- SQL Server Agent
          |
          +-- Future SPLIT
          +-- Retention SWITCH
          +-- Archive / TRUNCATE
          +-- MERGE
```

## Result

The partitioned design provides:

* Monthly data lifecycle management
* Better handling of approximately 1 million new rows per day
* Efficient three-year retention management
* Easier historical archiving
* Potential partition elimination for recent-date queries
* More targeted index maintenance
* Better operational scalability toward billion-row volumes
* Automated future partition preparation
* Auditable partition maintenance
* Reduced dependency on very large row-by-row retention deletes

The main reason for implementing this design is **manageability at scale**. 

Query-performance improvements are possible when SQL Server can perform partition elimination, but partitioning should be used together with proper indexing and query design rather than as a replacement for them.
