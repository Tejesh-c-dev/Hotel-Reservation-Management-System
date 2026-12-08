# Hotel Reservation Management System (DBMS Project)

> **Authoritative Implementation:** [`final_project/`](final_project/README.md) (`hotel_reservation_system` — 20 normalized InnoDB tables, 3 views, 7 stored procedures, 11 triggers, verified on MySQL `8.0.46`)  
> **Legacy Stage 1 Baseline:** Root SQL scripts (`schema.sql`, `data.sql`, `logic.sql`, `reporting_queries.sql`) and `hotel_management_sys_ER_stage1.png` are preserved unchanged as historical Stage 1 artifacts.

---

## Repository Structure

### Authoritative Final Deliverable (`final_project/`)

All finalized, integration-tested, and audit-verified SQL scripts, tests, and documentation live inside [`final_project/`](final_project/README.md):

| File / Folder | Purpose |
|---|---|
| [`final_project/01_schema.sql`](final_project/01_schema.sql) | 20-table normalized MySQL 8.x `InnoDB` DDL (`utf8mb4_unicode_ci`, 20 PKs, 20 FKs, 11 UNIQUEs, 17 CHECKs) |
| [`final_project/02_logic.sql`](final_project/02_logic.sql) | 3 views, 7 stored procedures, and 11 triggers (overnight validation, historical room & service rate snapshots, standardized lock order, lifecycle FSM, payment & seasonal guards, archival) |
| [`final_project/03_data.sql`](final_project/03_data.sql) | Idempotent seed script populating all 20 tables (`@skip_audit_triggers = 1` guard) |
| [`final_project/04_assignment_queries.sql`](final_project/04_assignment_queries.sql) | Mandatory DBMS queries `Q1`–`Q10` (`vw_customer_bill`) + Bonus date-overlap availability query |
| [`final_project/05_reporting_queries.sql`](final_project/05_reporting_queries.sql) | Operational and analytical Reports 1–11 (occupancy, billing audit, seasonal revenue, payment mix, services, staff, feedback, archives) |
| [`final_project/tests/run_mysql_regression.py`](final_project/tests/run_mysql_regression.py) | Repeatable automated MySQL `8.0.46` regression & concurrency suite (`55/55` checks passing) |
| [`final_project/docs/01_er_model_and_normalization.md`](final_project/docs/01_er_model_and_normalization.md) | Entity-to-table mapping, 20-entity ER model, relational schema, and 1NF–BCNF verification |
| [`final_project/docs/hotel_reservation_system_ER.png`](final_project/docs/hotel_reservation_system_ER.png) | Synchronized 20-table ER diagram (identical to root `hotel_management_sys_ER.png`) |
| [`final_project/FINAL_DBMS_ABL_REPORT.md`](final_project/FINAL_DBMS_ABL_REPORT.md) | Complete academic DBMS project report |
| [`final_project/MYSQL_INTEGRATION_TEST_REPORT.md`](final_project/MYSQL_INTEGRATION_TEST_REPORT.md) | MySQL `8.0.46` integration & final audit regression test report |
| [`final_project/README.md`](final_project/README.md) | Detailed setup, Docker/Workbench execution, query, and testing guide |

### Preserved Legacy Stage 1 Artifacts (Root Directory)

The following files in the repository root belong to the initial 16-table Stage 1 prototype and are preserved unchanged for historical comparison only (do **not** mix them with `final_project/`):

| Legacy File | Purpose |
|---|---|
| `schema.sql` | Original 16-table Stage 1 DDL |
| `data.sql` | Original Stage 1 seed script |
| `logic.sql` | Original Stage 1 triggers/view/procedure draft |
| `reporting_queries.sql` | Original Stage 1 reporting queries |
| [`hotel_management_sys_ER_stage1.png`](hotel_management_sys_ER_stage1.png) | Original Stage 1 (16-table) ER diagram preserved as historical documentation |

---

## Finalized 20-Table ER Diagram

![Synchronized 20-Table ER Diagram](hotel_management_sys_ER.png)

---

## Quick Start (MySQL 8.0 via Docker)

See [`final_project/README.md`](final_project/README.md) for full MySQL Workbench, Docker, query execution, and regression test instructions.

```powershell
# 1. Start an ephemeral MySQL 8.0 container
docker run -d --name hms-mysql8 -e MYSQL_ROOT_PASSWORD=testroot -p 3307:3306 mysql:8.0

# 2. Wait for mysqld readiness
docker exec hms-mysql8 mysqladmin ping -h 127.0.0.1 -uroot -ptestroot

# 3. Execute the 5 finalized scripts in strict dependency order
foreach ($f in @('01_schema.sql', '02_logic.sql', '03_data.sql', '04_assignment_queries.sql', '05_reporting_queries.sql')) {
    Get-Content ".\final_project\$f" -Raw | docker exec -i hms-mysql8 mysql -uroot -ptestroot --default-character-set=utf8mb4 --table
}

# 4. Run the full 55-check automated regression & concurrency suite
python .\final_project\tests\run_mysql_regression.py --docker-container hms-mysql8
```

---

## Technology Stack

- **RDBMS:** MySQL `8.0.46` (`InnoDB`, `utf8mb4`, `utf8mb4_unicode_ci`, `ONLY_FULL_GROUP_BY`, `STRICT_TRANS_TABLES`)
- **SQL Features:** `CHECK` constraints, `JSON_TABLE()`, `WITH RECURSIVE` CTEs, window functions (`SUM(...) OVER ()`), stored procedures, `BEFORE`/`AFTER` triggers, `FOR UPDATE` row-level locking
- **Test Runner:** Python 3 standard library (`final_project/tests/run_mysql_regression.py`)
