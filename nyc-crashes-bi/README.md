# NYC Motor Vehicle Collisions: where should NYPD target weekday evening-rush enforcement?

Business Intelligence final practical project · Student: **[Your name]**

## 1. Case and objective

| | |
|---|---|
| **Organization** | NYPD Traffic Safety / NYC Vision Zero |
| **Problem** | 160,216 people were injured in 291,813 reported crashes in 2022–2024, and enforcement hours are limited. |
| **Decision-maker** | Director of NYPD Traffic Safety |
| **Decision** | Which borough and which contributing factor should get enforcement first on weekdays from 4 to 8 PM? |
| **What we want to learn** | Where and why injuries concentrate in the evening rush. |
| **KPI** | Total persons injured (sum of `number_of_persons_injured`). |

## 2. Dataset

| | |
|---|---|
| **Publisher** | NYC Open Data (data from the NYPD) |
| **Dataset page** | https://data.cityofnewyork.us/d/h9gi-nx95 (Motor Vehicle Collisions - Crashes) |
| **File** | `h9gi-nx95.csv` (about 75 MB, not stored in this repository) |
| **Download URL (filtered)** | `https://data.cityofnewyork.us/resource/h9gi-nx95.csv?$where=crash_date between '2022-01-01T00:00:00' and '2024-12-31T23:59:59'&$limit=500000` |
| **Period / filter** | `crash_date` from 2022-01-01 to 2024-12-31 |
| **Rows** | 291,813 data rows (SSIS reads 291,814 lines because the header counts as one) |
| **Grain** | One fact row = one police-reported crash (`collision_id`, no duplicates) |

The CSV is used exactly as downloaded: it is not edited or merged outside SSIS.

## 3. Repository structure

```
README.md
SQL/            01_Stage.sql, 02_Warehouse.sql
SSIS/           NYC_Crashes_SSIS.dtproj, Load_Crashes.dtsx, connection files
PowerBI/        NYC_Crashes_Report.pbix (uses only the view dbo.vw_CrashReport)
Presentation/   NYC_Crashes_Presentation.pptx
screenshots/    SSIS flow, row counts, before/after, final check
```

## 4. How to run it (in this order)

Requirements: SQL Server (Express is fine) + SSMS, Visual Studio with *SQL Server Integration Services Projects*, Power BI Desktop.

1. **Download the CSV** with the URL above and save it anywhere, for example `C:\Data\h9gi-nx95.csv`.
2. **Stage:** open `SQL/01_Stage.sql` in SSMS and run it. It creates the database `NYC_Crashes_DW` and an empty `dbo.Stg_Crashes`. Run it again before every SSIS run, because the package appends rows.
3. **SSIS:** open `SSIS/NYC_Crashes_SSIS.dtproj` in Visual Studio, then open `Load_Crashes.dtsx`.
   - Double-click the Flat File connection `src_Crashes_CSV` and set **File name** to your CSV path. Keep *Text qualifier* = `"`, *Code page* = 65001, and *Column names in the first data row* checked.
   - Double-click the OLE DB connection `...NYC_Crashes_DW` and set **Server name** to your SQL Server instance (for example `localhost\SQLEXPRESS`), Windows Authentication, database `NYC_Crashes_DW`.
   - Click **Start**. All components turn green and the Progress tab shows `"OLE DB Destination" wrote 291813 rows`.
4. **Warehouse:** open `SQL/02_Warehouse.sql` in SSMS and run the whole file. It checks staging, builds the star schema, loads dimensions then the fact table, creates the view `dbo.vw_CrashReport`, runs the final checks, and then the four labelled queries.
5. **Power BI:** open `PowerBI/NYC_Crashes_Report.pbix`, change the data source server (*Transform data → Data source settings*) to your instance, and click **Refresh**. The report loads only `dbo.vw_CrashReport`.

## 5. SSIS flow and transformations

`Flat File Source → Derived Column → Data Conversion → OLE DB Destination (fast load)`

| Component | Transformation | Example |
|---|---|---|
| Derived Column | `crash_date_clean = (DT_DBDATE)SUBSTRING(crash_date,1,10)` | `2024-12-31T00:00:00.000` (text) → `2024-12-31` (DATE) |
| Derived Column | `borough_clean`: trim, `UPPER`, blank → `UNKNOWN` | blank → `UNKNOWN` (92,015 rows) |
| Derived Column | `factor_clean`: trim, `UPPER`, blank → `UNSPECIFIED` | blank → `UNSPECIFIED` (72,414 rows) |
| Data Conversion | `number_of_persons_injured` → `DT_I4` | `"1"` → `1` |
| Data Conversion | `collision_id`, `crash_time`, `borough_clean`, `factor_clean` → `DT_STR` | Unicode → ANSI to match `VARCHAR` |

| Source file | Staging table | Input rows | Rows loaded |
|---|---|---|---|
| `h9gi-nx95.csv` | `dbo.Stg_Crashes` | 291,813 | 291,813 |

## 6. Star schema

- **Fact_Crash**: `CrashKey` (PK), `CollisionID` (unique), `CrashTime`, `PersonsInjured` (additive measure), `DateKey`, `BoroughKey`, `FactorKey` (FKs).
- **Dim_Date**: `DateKey` (PK, yyyymmdd), `FullDate` (unique), `MonthNumber`, `MonthName`, `YearNumber`, `DayName`.
- **Dim_Borough**: `BoroughKey` (PK, identity), `BoroughName` (unique).
- **Dim_ContributingFactor**: `FactorKey` (PK, identity), `FactorName` (unique).
- **View** `dbo.vw_CrashReport`: INNER JOINs the fact with all three dimensions, one row per crash.

## 7. Checks (all passed)

| Check | Result |
|---|---|
| Staging = fact = view rows | 291,813 / 291,813 / 291,813 |
| Staging = fact = view injured | 160,216 / 160,216 / 160,216 |
| Duplicate `collision_id` | 0 |
| Staging rows missing in fact | 0 |
| Dimensions | 1,096 days, 6 boroughs, 56 factors |
| Missing values kept with a label | 92,015 `UNKNOWN` boroughs (31.5%), 72,414 `UNSPECIFIED` factors (24.8%) |

No row was rejected: blank borough and factor values are labelled instead of dropped.

## 8. Four SQL questions (weekday Mon–Fri, 4:00–7:59 PM, 2024)

| | Technique | Question | Answer |
|---|---|---|---|
| Q1 | LEFT JOIN | Crashes and injuries per factor, including factors with zero? | 49 of 56 factors caused injuries, 7 caused none. Driver inattention: 3,987 crashes, 2,608 injured. |
| Q2 | Non-correlated subquery | Which factors exceed the average factor total? | 12 factors beat the ~190-injury average and cause 8,933 of 10,043 injuries (89%). |
| Q3 | Correlated subquery | Which months exceed each borough's own monthly average? | December in all five named boroughs. Brooklyn peaks in November (288). |
| Q4 | `DENSE_RANK()` | How do factors rank inside each borough? | Driver inattention is #1 in Manhattan, Queens, Staten Island and #2 in the Bronx and Brooklyn. |

Averages in Q2 and Q3 only include factors and months that have at least one crash in the window.

## 9. Findings and recommendation

- Driver inattention caused **2,608** injuries, **2.2×** failure to yield (1,199) and **4.1×** following too closely (632).
- Brooklyn and Queens hold **45.7%** of driver-inattention injuries (1,191 of 2,608).
- **Action:** run distracted-driving enforcement in Brooklyn and Queens, Mon–Fri 4–8 PM, stepping it up from October to December.
- **Limitation:** 31.5% of crashes have no borough and 24.8% no factor. Counts are injuries, not rates per traffic volume.

## 10. Power BI

The page uses only `dbo.vw_CrashReport` (Import mode). The KPI card is **Sum of `PersonsInjured`** and equals `SELECT SUM(PersonsInjured) FROM dbo.vw_CrashReport` = **160,216**. With the slicer on `BROOKLYN` the card equals 37,050, as in SQL. The slicer is cleared before saving.

## 11. Screenshots

See the `screenshots/` folder: SSIS data flow, Progress tab (rows loaded), Derived Column, Data Conversion, before/after example, final check (files 01 to 07 are real screenshots).

Files 08 and 09 (`..._AI_generated.jpeg`) are **AI-generated layout mockups** of the Power BI pages Home Overview and Factors Analysis. They are illustrations, not screenshots; the working report is `PowerBI/NYC_Crashes_Report.pbix`.

File 10 (`10_slicer_brooklyn_illustrative.jpeg`) is an illustrative image of the Home Overview page with the slicer on `BROOKLYN` (37K injured, 69K collisions; SQL: 37,050 and 69,054).
