/* =====================================================================
   01_Stage.sql
   Run FIRST (and again before every SSIS run: the package appends rows).
   Creates the database and an EMPTY staging table.
   The SSIS package Load_Crashes.dtsx fills dbo.Stg_Crashes.
   ===================================================================== */
IF DB_ID('NYC_Crashes_DW') IS NULL CREATE DATABASE NYC_Crashes_DW;
GO
USE NYC_Crashes_DW;
GO
IF OBJECT_ID('dbo.Stg_Crashes') IS NOT NULL DROP TABLE dbo.Stg_Crashes;
GO
CREATE TABLE dbo.Stg_Crashes (
    collision_id        VARCHAR(32)  NOT NULL,  -- source id (Data Conversion: DT_WSTR -> DT_STR)
    crash_date          DATE         NOT NULL,  -- Derived Column: '2024-12-31T00:00:00.000' text -> DATE
    crash_time          VARCHAR(5)   NOT NULL,  -- 'HH:MM' (Data Conversion: DT_STR)
    borough             VARCHAR(30)  NOT NULL,  -- Derived Column: TRIM + UPPER, blank -> 'UNKNOWN'
    contributing_factor VARCHAR(100) NOT NULL,  -- Derived Column: TRIM + UPPER, blank -> 'UNSPECIFIED'
    persons_injured     INT          NOT NULL   -- Data Conversion: text -> DT_I4
);
GO
