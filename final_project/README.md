# Hotel Reservation Management System (Final Project)

> **Target Engine:** MySQL 8.x (Verified on MySQL `8.0.46`, `InnoDB`, `utf8mb4`, `utf8mb4_unicode_ci`, `ONLY_FULL_GROUP_BY` enabled)  
> **Database Name:** `hotel_reservation_system`  
> **Repository Policy:** `final_project/` is the sole authoritative 20-table implementation. Original root Stage 1 SQL scripts (`schema.sql`, `data.sql`, `logic.sql`, `reporting_queries.sql`) and `hotel_management_sys_ER_stage1.png` are preserved unchanged as historical artifacts, while the root `README.md` and `hotel_management_sys_ER.png` are synchronized with `final_project/`.

---

## 1. Deliverables Directory Structure (`final_project/`)

| File / Folder | Purpose | Status |
|---|---|---|
| `01_schema.sql` | 20-table normalized DDL (`InnoDB`, `utf8mb4_unicode_ci`, 20 PKs, 20 FKs, 11 UNIQUEs, 17 CHECKs) | Verified on MySQL `8.0.46` |
| `02_logic.sql` | 3 views, 7 stored procedures, 11 triggers (overnight rule, room/service rate snapshots, overlap & lifecycle validation, standardized lock order, payment & seasonal guards, archival) | Verified on MySQL `8.0.46` |
| `03_data.sql` | Idempotent seed data across all 20 tables (`@skip_audit_triggers = 1` guard) | Verified on MySQL `8.0.46` |
| `04_assignment_queries.sql` | Mandatory DBMS queries `Q1`–`Q10` (`vw_customer_bill`) + Bonus date-overlap availability query | Verified on MySQL `8.0.46` |
| `05_reporting_queries.sql` | Operational & analytical Reports 1–11 (occupancy, billing using `booked_price` snapshots, seasonal revenue, services, staff, feedback, archives) | Verified on MySQL `8.0.46` |
| `tests/run_mysql_regression.py` | Repeatable automated MySQL `8.0.46` regression & concurrency suite (`55/55` checks passing) | Verified on MySQL `8.0.46` |
| `docs/01_er_model_and_normalization.md` | ER diagrams, entity-to-table mapping, relational schema, 1NF–BCNF verification | Complete |
| `docs/hotel_reservation_system_ER.png` | Synchronized 20-table ER diagram PNG (matches root `hotel_management_sys_ER.png`) | Complete |
| `FINAL_DBMS_ABL_REPORT.md` | Complete 23-section academic DBMS ABL project report | Complete |
| `MYSQL_INTEGRATION_TEST_REPORT.md` | Live MySQL `8.0.46` integration & final audit regression test report (`54/54` Stage 4 + `55/55` Stage 6 checks) | Complete |
| `STAGE3_FINAL_REVIEW.md` | Pre-integration Stage 3 verification review (historical checkpoint) | Complete |
| `README.md` | Setup, execution, query, and testing instructions | Complete |

---

## 2. MySQL 8.x Requirements & Privileges

- **Server Version:** MySQL `8.0.x` or `8.4.x` (uses `JSON_TABLE()`, `WITH RECURSIVE` CTEs, window functions `SUM(...) OVER ()`, enforced `CHECK` constraints, and `FOR UPDATE OF <table_alias>` row locking).
- **Engine & Charset:** `InnoDB` storage engine; database charset `utf8mb4` with collation `utf8mb4_unicode_ci`.
- **SQL Mode:** Compatible with MySQL 8.x default strict mode (`ONLY_FULL_GROUP_BY`, `STRICT_TRANS_TABLES`, `NO_ZERO_IN_DATE`, `NO_ZERO_DATE`, `ERROR_FOR_DIVISION_BY_ZERO`, `NO_ENGINE_SUBSTITUTION`).
- **Required Privileges:**
  - Deployment of `01_schema.sql` & `02_logic.sql`: `CREATE`, `DROP`, `INDEX`, `REFERENCES`, `CREATE VIEW`, `SHOW VIEW`, `CREATE ROUTINE`, `ALTER ROUTINE`, and `TRIGGER` on `hotel_reservation_system.*`.
  - Binary logging note: All routines and triggers omit explicit `DEFINER` clauses (defaulting to `CURRENT_USER`). On MySQL 8.x with `log_bin = ON` and `log_bin_trust_function_creators = OFF` (default), `CREATE TRIGGER` requires `SUPER` (or an administrator running `SET GLOBAL log_bin_trust_function_creators = 1;`). Rate resolution uses a stored procedure (`sp_resolve_room_rate`) rather than a stored function to avoid `Error 1418`.
  - Application accounts: `EXECUTE` on stored procedures, `SELECT` on views, and DML as needed (route reservations through `sp_create_reservation` and `sp_allocate_booking_room`).

---

## 3. Correct Five-Script Execution Order

Execute the SQL scripts in strict dependency order:

1. `01_schema.sql` — Creates `hotel_reservation_system` and all 20 normalized tables.
2. `02_logic.sql` — Creates 3 views, 7 stored procedures, and 11 triggers.
3. `03_data.sql` — Truncates tables idempotently (`SET FOREIGN_KEY_CHECKS = 0/1`) and loads sample records with `SET @skip_audit_triggers = 1;` so pre-seeded audit rows are not duplicated.
4. `04_assignment_queries.sql` — Executes `Q1`–`Q10` (redefining `vw_customer_bill`) and the Bonus availability query.
5. `05_reporting_queries.sql` — Executes Reports 1–11 (12 result sets).

---

## 4. Docker Execution Instructions (MySQL 8.0)

Run an ephemeral MySQL `8.0` container from the repository root (`Hotel-Management-System-main/`):

### PowerShell (Windows)

```powershell
# 1. Start a temporary MySQL 8.0 container
docker run -d --name hms-mysql8 -e MYSQL_ROOT_PASSWORD=testroot -p 3307:3306 mysql:8.0

# 2. Wait until mysqld is ready
docker exec hms-mysql8 mysqladmin ping -h 127.0.0.1 -uroot -ptestroot

# 3. Copy SQL scripts into the container
docker cp .\final_project hms-mysql8:/tmp/final_project

# 4. Execute all 5 scripts in strict order
foreach ($f in @('01_schema.sql', '02_logic.sql', '03_data.sql', '04_assignment_queries.sql', '05_reporting_queries.sql')) {
    Write-Host "=== Running $f ==="
    docker exec -i hms-mysql8 sh -c "mysql -uroot -ptestroot --default-character-set=utf8mb4 --table < /tmp/final_project/$f"
}

# 5. (Optional) Remove temporary container when finished
docker rm -f hms-mysql8
```

### Bash (Linux / macOS / WSL)

```bash
docker run -d --name hms-mysql8 -e MYSQL_ROOT_PASSWORD=testroot -p 3307:3306 mysql:8.0
until docker exec hms-mysql8 mysqladmin ping -h 127.0.0.1 -uroot -ptestroot --silent; do sleep 2; done
docker cp ./final_project hms-mysql8:/tmp/final_project
for f in 01_schema.sql 02_logic.sql 03_data.sql 04_assignment_queries.sql 05_reporting_queries.sql; do
  echo "=== Running $f ==="
  docker exec -i hms-mysql8 mysql -uroot -ptestroot --default-character-set=utf8mb4 --table < "final_project/$f"
done
```

---

## 5. MySQL Workbench Instructions

1. Connect to your MySQL 8.x instance (e.g., `127.0.0.1:3306`, or `127.0.0.1:3307` if targeting the Docker container above).
2. Open and execute each script in order via **File -> Open SQL Script...** and **Execute (Lightning Bolt icon)**:
   1. `final_project/01_schema.sql`
   2. `final_project/02_logic.sql` *(uses `DELIMITER $$`; run the entire script via Lightning Bolt, not line-by-line)*
   3. `final_project/03_data.sql`
   4. `final_project/04_assignment_queries.sql`
   5. `final_project/05_reporting_queries.sql`
3. Refresh the **Schemas** pane to inspect `hotel_reservation_system` -> **Tables (20)**, **Views (3)**, **Stored Procedures (7)**, and **Triggers (11)** across `bookings`, `booking_rooms`, `booking_services`, `payments`, `rooms`, `room_types`, and `seasonal_pricing`.
4. Note on collations: `04_assignment_queries.sql` (`Q1`) explicitly converts `@target_room_type` to `utf8mb4_unicode_ci` so it runs without `Error 1267` even when Workbench connects with MySQL 8.0's default `utf8mb4_0900_ai_ci` session collation.

---

## 6. Sample-Data Description (`03_data.sql`)

`03_data.sql` populates all 20 tables with deterministic, cross-referenced sample records:
- **Master Data:** `8` customers (4 repeat guests, 3 single-booking guests, and `Customer 8` Meera Krishnan with 0 live bookings and 1 archived stay), `4` room types (`Single Standard` ₹2,500, `Double Deluxe` ₹4,200, `Executive Premium` ₹6,800, `Presidential Suite` ₹11,500), `9` amenities (`24` mappings in `room_type_amenities`), `12` rooms across 4 floors (`2` in `maintenance`: `203`, `303`; `3` never booked: `103`, `303`, `402`; `1` with only a cancelled booking: `302`), `6` employees, and `4` add-on services.
- **Bookings & Billing:** `13` live bookings (`18` rows in `booking_rooms`, `15` rows in `booking_services` demonstrating multi-date repeat services on Bookings `1`, `4`, and `7`, `12` invoices, `16` payments with partial payments on Bookings `1`, `2`, and `13`), including:
  - Dynamic `CURRENT_DATE`-anchored current-month bookings (`2, 3, 5, 8, 9, 12, 13`) so `Q8` and seasonal reporting always match regardless of execution month.
  - Historical pre-hike snapshots (`Booking 1` at `2200.00` and `4000.00`) and seasonal peak snapshots (`Booking 5` at `13500.00`).
  - Deterministic `2028-02-10`..`2028-02-21` test windows covering overlaps, non-overlaps, same-day checkout/check-in turnovers (`201`, `204`), and cancelled stays (`Booking 6`, `Booking 11`).
- **Supplementary & Archives:** `10` rows in `booking_guests`, `4` rows in `customer_feedback`, `6` rows in `room_status_logs`, `8` rows in `employee_activity_logs`, `6` rows in `seasonal_pricing`, `4` rows in `room_pricing_history`, `2` headers in `booking_history` (`1001`, `1002`), and `3` rows in `booking_history_rooms`.

---

## 7. Query Execution Instructions

- **Mandatory Assignment Queries (`04_assignment_queries.sql`):**
  - `Q1`: Available rooms of a target type (`SET @target_room_type = 'Double Deluxe';`) sorted by `room_number`.
  - `Q2`–`Q9`: Multi-room `DATEDIFF` billing, distinct bookings per room type, repeat customers, 5-table `INNER JOIN`, never-booked rooms, highest-billed customer tie, current-month bookings, and above-average priced rooms.
  - `Q10`: `vw_customer_bill` (fan-out-safe per-customer billing summary).
  - `BONUS QUERY`: Date-range room availability (`@requested_check_in = '2028-02-15 14:00:00'`, `@requested_check_out = '2028-02-18 11:00:00'`).
- **Operational & Analytical Reports (`05_reporting_queries.sql`):**
  - **Occupancy (Reports 1–3):** Live inventory breakdown (`vw_room_occupancy_summary` parity), recursive cross-month room-night occupancy rate, and reserved arrivals pending check-in.
  - **Billing (Reports 4–7):** Itemized reservation billing audit, outstanding invoice balances, overlap-prorated seasonal room revenue, and payment method collection share (`SUM(...) OVER ()`).
  - **Operations & Audit (Reports 8–11):** Non-cancelled add-on service revenue, employee workload & activity log summary, top-rated fully settled customers, and archived bookings + room pricing history.
- **Interactive Stored Procedures (`02_logic.sql`):**
  ```sql
  -- Check room availability for a date window (NULL = all room types)
  CALL sp_get_available_rooms('2028-02-15 14:00:00', '2028-02-18 11:00:00', NULL);

  -- Create a concurrency-safe multi-room reservation
  CALL sp_create_reservation(8, 2, '2028-09-10 14:00:00', '2028-09-13 11:00:00', '[3, 12]', @new_booking_id);
  SELECT @new_booking_id;

  -- Check in, then check out a booking (must check in before check out)
  CALL sp_update_booking_status(@new_booking_id, 'checked-in', 2);
  CALL sp_update_booking_status(@new_booking_id, 'checked-out', 2);

  -- Archive a checked-out or cancelled booking (FALSE = keep live rows, TRUE = purge settled live rows)
  CALL sp_archive_booking(@new_booking_id, FALSE);
  ```

---

## 8. Integration Testing Instructions & Verification

To verify the database end-to-end against MySQL 8.x:

1. Run all 5 SQL scripts in strict order (`01` → `05`) against a clean MySQL 8.x server and confirm exit code `0` for every file.
2. Verify object counts via `information_schema`: `20` `BASE TABLE` objects, `3` `VIEW` objects, `7` `PROCEDURE` routines, and `11` `TRIGGER` objects.
3. Run the automated regression & concurrency suite against the running container:
   ```powershell
   python .\final_project\tests\run_mysql_regression.py --docker-container hms-mysql8
   ```
   *(Or against a local MySQL instance with `--host 127.0.0.1 --port 3306 --user root --password <pw>`.)*
4. Key behaviors verified by the 55-check regression suite:
   - Idempotent `03_data.sql` reload without duplicate audit rows (`room_status_logs = 6`, `employee_activity_logs = 8`, `room_pricing_history = 4`).
   - `UNIQUE`, `CHECK` (`17`), and `FOREIGN KEY` (`20`: `RESTRICT`, `CASCADE`, `SET NULL`, `ON UPDATE CASCADE`) enforcement.
   - Minimum 1-night overnight validation (`DATEDIFF(check_out, check_in) >= 1`) across `chk_bookings_dates`, `sp_create_reservation`, `sp_get_available_rooms`, and `trg_bookings_bu_validate_dates`.
   - `booking_services` composite PK `(booking_id, service_id, service_date)` and `booked_price` snapshot immutability when `services.service_price` changes.
   - `booking_rooms.booked_price_per_night` resolution (seasonal vs. catalog) and historical snapshot immutability on `checked-out` / `cancelled` bookings.
   - Booking lifecycle FSM (`booked -> checked-in -> checked-out`), double-check-in prevention, `sp_allocate_booking_room` / `sp_update_room_status` sync, and preservation of imminent `'reserved'` status when cancelling future bookings.
   - Standardized `rooms (ASC room_id) -> bookings` lock ordering via sorted-ID cursor (`0` deadlocks on reversed `[3, 12]` vs `[12, 3]` and concurrent status/allocation races).
   - Payment overpayment / cancelled-booking guards (`trg_payments_bi_validate`), seasonal overlap guards, and settlement-checked archival (`sp_archive_booking`).
   - `vw_customer_bill` and `vw_booking_invoice_summary` reconciliation (`0` mismatches).
5. See [MYSQL_INTEGRATION_TEST_REPORT.md](MYSQL_INTEGRATION_TEST_REPORT.md) for the complete Stage 4 (`54/54`) and Stage 6 (`55/55`) MySQL `8.0.46` test logs.
