/* =====================================================================
   02_Warehouse.sql
   Project  : NYC Motor Vehicle Collisions - Evening Rush Injury Analysis
   Decision : Which borough / contributing factor should NYPD Traffic Safety
              prioritise for weekday evening-rush enforcement (4-8 PM)?
   KPI      : Total persons injured
   Grain    : ONE fact row = ONE police-reported crash (collision_id)
   Run order: 01_Stage.sql -> SSIS package Load_Crashes.dtsx -> this file
   Source   : NYC Open Data, Motor Vehicle Collisions - Crashes (h9gi-nx95)
              crash_date from 2022-01-01 to 2024-12-31
   ===================================================================== */
USE NYC_Crashes_DW;
GO
SET LANGUAGE us_english;   -- makes DATENAME() return English month/day names
GO

/* ---------------------------------------------------------------------
   0. Drop old objects (so the script can be re-run from scratch)
   --------------------------------------------------------------------- */
IF OBJECT_ID('dbo.vw_CrashReport', 'V') IS NOT NULL DROP VIEW  dbo.vw_CrashReport;
IF OBJECT_ID('dbo.Fact_Crash', 'U')     IS NOT NULL DROP TABLE dbo.Fact_Crash;
IF OBJECT_ID('dbo.Dim_Date', 'U')       IS NOT NULL DROP TABLE dbo.Dim_Date;
IF OBJECT_ID('dbo.Dim_Borough', 'U')    IS NOT NULL DROP TABLE dbo.Dim_Borough;
IF OBJECT_ID('dbo.Dim_ContributingFactor', 'U') IS NOT NULL DROP TABLE dbo.Dim_ContributingFactor;
GO

/* ---------------------------------------------------------------------
   1. Checks on the staging table BEFORE loading the warehouse
   --------------------------------------------------------------------- */
-- 1a. Row count, distinct ids and duplicates
SELECT COUNT(*)                                   AS staging_rows,
       COUNT(DISTINCT collision_id)               AS distinct_collision_ids,
       COUNT(*) - COUNT(DISTINCT collision_id)    AS duplicate_ids
FROM dbo.Stg_Crashes;

-- 1b. Missing values (blanks were replaced in SSIS by UNKNOWN / UNSPECIFIED)
SELECT SUM(CASE WHEN borough = 'UNKNOWN'                    THEN 1 ELSE 0 END) AS unknown_borough,
       SUM(CASE WHEN contributing_factor = 'UNSPECIFIED'    THEN 1 ELSE 0 END) AS unspecified_factor,
       SUM(CASE WHEN TRY_CONVERT(TIME(0), crash_time) IS NULL THEN 1 ELSE 0 END) AS bad_crash_time,
       SUM(CASE WHEN persons_injured < 0                    THEN 1 ELSE 0 END) AS negative_injured
FROM dbo.Stg_Crashes;
GO

/* ---------------------------------------------------------------------
   2. Create the star schema (3 dimensions + 1 fact)
   --------------------------------------------------------------------- */
CREATE TABLE dbo.Dim_Date (
    DateKey      INT          NOT NULL CONSTRAINT PK_Dim_Date PRIMARY KEY,  -- yyyymmdd
    FullDate     DATE         NOT NULL CONSTRAINT UQ_Dim_Date_FullDate UNIQUE,
    MonthNumber  TINYINT      NOT NULL,
    MonthName    VARCHAR(15)  NOT NULL,
    YearNumber   SMALLINT     NOT NULL,
    DayName      VARCHAR(15)  NOT NULL
);

CREATE TABLE dbo.Dim_Borough (
    BoroughKey   INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_Dim_Borough PRIMARY KEY,
    BoroughName  VARCHAR(30)       NOT NULL CONSTRAINT UQ_Dim_Borough_Name UNIQUE
);

CREATE TABLE dbo.Dim_ContributingFactor (
    FactorKey    INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_Dim_Factor PRIMARY KEY,
    FactorName   VARCHAR(100)      NOT NULL CONSTRAINT UQ_Dim_Factor_Name UNIQUE
);

CREATE TABLE dbo.Fact_Crash (
    CrashKey       INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_Fact_Crash PRIMARY KEY,
    CollisionID    VARCHAR(32)  NOT NULL CONSTRAINT UQ_Fact_CollisionID UNIQUE,  -- source id
    CrashTime      TIME(0)      NOT NULL,   -- kept for the evening-rush filter
    PersonsInjured INT          NOT NULL,   -- additive measure
    DateKey        INT NOT NULL CONSTRAINT FK_Fact_Date    FOREIGN KEY REFERENCES dbo.Dim_Date(DateKey),
    BoroughKey     INT NOT NULL CONSTRAINT FK_Fact_Borough FOREIGN KEY REFERENCES dbo.Dim_Borough(BoroughKey),
    FactorKey      INT NOT NULL CONSTRAINT FK_Fact_Factor  FOREIGN KEY REFERENCES dbo.Dim_ContributingFactor(FactorKey)
);
GO

/* ---------------------------------------------------------------------
   3. Load: distinct dimension members first, then the fact table
   --------------------------------------------------------------------- */
INSERT INTO dbo.Dim_Date (DateKey, FullDate, MonthNumber, MonthName, YearNumber, DayName)
SELECT DISTINCT
       CONVERT(INT, CONVERT(CHAR(8), crash_date, 112)),
       crash_date,
       MONTH(crash_date),
       DATENAME(MONTH, crash_date),
       YEAR(crash_date),
       DATENAME(WEEKDAY, crash_date)
FROM dbo.Stg_Crashes;

INSERT INTO dbo.Dim_Borough (BoroughName)
SELECT DISTINCT borough FROM dbo.Stg_Crashes;

INSERT INTO dbo.Dim_ContributingFactor (FactorName)
SELECT DISTINCT contributing_factor FROM dbo.Stg_Crashes;

INSERT INTO dbo.Fact_Crash (CollisionID, CrashTime, PersonsInjured, DateKey, BoroughKey, FactorKey)
SELECT s.collision_id,
       TRY_CONVERT(TIME(0), s.crash_time),
       s.persons_injured,
       d.DateKey,
       b.BoroughKey,
       f.FactorKey
FROM dbo.Stg_Crashes s
JOIN dbo.Dim_Date               d ON d.FullDate    = s.crash_date
JOIN dbo.Dim_Borough            b ON b.BoroughName = s.borough
JOIN dbo.Dim_ContributingFactor f ON f.FactorName  = s.contributing_factor;

-- Stop with an error if any staging row was lost
IF (SELECT COUNT(*) FROM dbo.Fact_Crash) <> (SELECT COUNT(*) FROM dbo.Stg_Crashes)
    THROW 50001, 'Fact row count does not match staging row count.', 1;
GO

/* ---------------------------------------------------------------------
   4. Reporting view (INNER JOIN fact + 3 dimensions, one row per fact)
   --------------------------------------------------------------------- */
CREATE VIEW dbo.vw_CrashReport
AS
SELECT f.CrashKey,
       f.CollisionID,
       d.FullDate                   AS CrashDate,
       d.YearNumber,
       d.MonthNumber,
       d.MonthName,
       d.DayName,
       f.CrashTime,
       DATEPART(HOUR, f.CrashTime)  AS CrashHour,
       b.BoroughName,
       c.FactorName,
       f.PersonsInjured
FROM dbo.Fact_Crash f
INNER JOIN dbo.Dim_Date               d ON d.DateKey    = f.DateKey
INNER JOIN dbo.Dim_Borough            b ON b.BoroughKey = f.BoroughKey
INNER JOIN dbo.Dim_ContributingFactor c ON c.FactorKey  = f.FactorKey;
GO

/* ---------------------------------------------------------------------
   5. Final checks: staging = fact = view (rows AND measure totals)
   --------------------------------------------------------------------- */
SELECT 'Staging' AS layer, COUNT(*) AS row_count, SUM(CAST(persons_injured AS BIGINT)) AS total_injured FROM dbo.Stg_Crashes
UNION ALL
SELECT 'Fact',             COUNT(*),              SUM(CAST(PersonsInjured  AS BIGINT))                 FROM dbo.Fact_Crash
UNION ALL
SELECT 'View',             COUNT(*),              SUM(CAST(PersonsInjured  AS BIGINT))                 FROM dbo.vw_CrashReport;

-- Staging rows that did not reach the fact table (expected: 0)
SELECT COUNT(*) AS staging_rows_missing_in_fact
FROM dbo.Stg_Crashes s
WHERE NOT EXISTS (SELECT 1 FROM dbo.Fact_Crash f WHERE f.CollisionID = s.collision_id);

-- Dimension sizes and period covered
SELECT (SELECT COUNT(*) FROM dbo.Dim_Date)                AS dim_date_rows,
       (SELECT COUNT(*) FROM dbo.Dim_Borough)             AS dim_borough_rows,
       (SELECT COUNT(*) FROM dbo.Dim_ContributingFactor)  AS dim_factor_rows,
       (SELECT MIN(FullDate) FROM dbo.Dim_Date)           AS first_date,
       (SELECT MAX(FullDate) FROM dbo.Dim_Date)           AS last_date;
GO

/* =====================================================================
   6. FOUR BUSINESS QUESTIONS
   Common filter ("weekday evening rush in 2024"):
       YearNumber = 2024, DayName not Saturday/Sunday, CrashHour 16-19 (4-8 PM)
   ===================================================================== */

-- Q1 (LEFT JOIN): In 2024, how many weekday evening-rush crashes and injured
--    persons are there for EACH contributing factor, including factors with
--    zero crashes in that window? (time filters are in the join condition)
SELECT c.FactorName,
       COUNT(v.CrashKey)                  AS RushCrashes,
       COALESCE(SUM(v.PersonsInjured), 0) AS RushInjured
FROM dbo.Dim_ContributingFactor c
LEFT JOIN dbo.vw_CrashReport v
       ON  v.FactorName = c.FactorName
       AND v.YearNumber = 2024
       AND v.DayName NOT IN ('Saturday', 'Sunday')
       AND v.CrashHour BETWEEN 16 AND 19
GROUP BY c.FactorName
ORDER BY RushInjured DESC, c.FactorName;

-- Q2 (Non-correlated subquery): Which contributing factors caused MORE
--    evening-rush injuries in 2024 than the average factor total?
--    The benchmark is calculated independently in the inner subquery
--    (average over factors that have at least one rush-hour crash).
SELECT v.FactorName,
       SUM(v.PersonsInjured) AS RushInjured
FROM dbo.vw_CrashReport v
WHERE v.YearNumber = 2024
  AND v.DayName NOT IN ('Saturday', 'Sunday')
  AND v.CrashHour BETWEEN 16 AND 19
GROUP BY v.FactorName
HAVING SUM(v.PersonsInjured) > (
        SELECT AVG(CAST(t.FactorInjured AS FLOAT))
        FROM (SELECT SUM(PersonsInjured) AS FactorInjured
              FROM dbo.vw_CrashReport
              WHERE YearNumber = 2024
                AND DayName NOT IN ('Saturday', 'Sunday')
                AND CrashHour BETWEEN 16 AND 19
              GROUP BY FactorName) t)
ORDER BY RushInjured DESC;

-- Q3 (Correlated subquery): In which months of 2024 did each borough exceed
--    ITS OWN average monthly evening-rush injuries? The subquery refers to
--    the outer borough (m.BoroughName). Only months with at least one rush-hour
--    crash are counted in the average (months with no activity are excluded).
SELECT m.BoroughName, m.MonthNumber, m.MonthName, m.MonthInjured
FROM (SELECT BoroughName, MonthNumber, MonthName,
             SUM(PersonsInjured) AS MonthInjured
      FROM dbo.vw_CrashReport
      WHERE YearNumber = 2024
        AND DayName NOT IN ('Saturday', 'Sunday')
        AND CrashHour BETWEEN 16 AND 19
      GROUP BY BoroughName, MonthNumber, MonthName) m
WHERE m.MonthInjured > (
        SELECT AVG(CAST(x.MonthInjured AS FLOAT))
        FROM (SELECT BoroughName, MonthNumber,
                     SUM(PersonsInjured) AS MonthInjured
              FROM dbo.vw_CrashReport
              WHERE YearNumber = 2024
                AND DayName NOT IN ('Saturday', 'Sunday')
                AND CrashHour BETWEEN 16 AND 19
              GROUP BY BoroughName, MonthNumber) x
        WHERE x.BoroughName = m.BoroughName)
ORDER BY m.BoroughName, m.MonthNumber;

-- Q4 (Window function): Within each borough, how do contributing factors rank
--    by weekday evening-rush injuries in 2024? DENSE_RANK keeps ties at the
--    same rank. Top 3 factors per borough are shown.
WITH factor_totals AS (
    SELECT BoroughName, FactorName,
           SUM(PersonsInjured) AS RushInjured
    FROM dbo.vw_CrashReport
    WHERE YearNumber = 2024
      AND DayName NOT IN ('Saturday', 'Sunday')
      AND CrashHour BETWEEN 16 AND 19
    GROUP BY BoroughName, FactorName
),
ranked AS (
    SELECT BoroughName, FactorName, RushInjured,
           DENSE_RANK() OVER (PARTITION BY BoroughName
                              ORDER BY RushInjured DESC) AS RankInBorough
    FROM factor_totals
)
SELECT BoroughName, RankInBorough, FactorName, RushInjured
FROM ranked
WHERE RankInBorough <= 3
ORDER BY BoroughName, RankInBorough, FactorName;
