# Stage 3 Final Verification Review (`final_project/`)

> **Review Scope:** Post-correction pre-integration verification pass across `01_schema.sql`, `02_logic.sql`, `03_data.sql`, `04_assignment_queries.sql`, `05_reporting_queries.sql`, `README.md`, and `docs/01_er_model_and_normalization.md` inside `final_project/`.  
> **Target Engine:** MySQL 8.x (`InnoDB`, `utf8mb4`, `ONLY_FULL_GROUP_BY`)  
> **Live MySQL Execution Status:** **NOT TESTED** — no MySQL 8.x CLI/server is installed and the local Docker daemon is not running; therefore, no live MySQL 8.x execution was performed. Static SQL inspection and an in-memory Python `sqlite3` relational check (schema/seed/query/view parity only) were run after the final edits.

---

## Summary Scorecard

| # | Verification Item | Status | Summary |
|---|---|---|---|
| 1 | `booking_services` composite PK `(booking_id, service_id, service_date)` without `UNIQUE(booking_id, service_id)` | **PASS** | Fixed in `01_schema.sql`, `03_data.sql` (multi-date repeat service rows on Bookings 1, 4, 7), and `docs/01_er_model_and_normalization.md`. Verified in SQLite that repeat services on distinct dates succeed while duplicate `(booking_id, service_id, service_date)` fails. |
| 2 | README execution order (`01` → `02` → `03` → `04` → `05`) & duplicate-log guard | **PASS** | `README.md` documents the exact 5-script order; `02_logic.sql` audit triggers run only on `AFTER UPDATE` and honor `@skip_audit_triggers = 1` toggled in `03_data.sql`. |
| 3 | `02_logic.sql` implementation completeness & permissions/restrictions docs | **PASS** | Created `final_project/02_logic.sql` with 3 views, 7 procedures, 6 triggers, MySQL trigger/transaction restriction analysis, and privilege/binlog requirements. |
| 4 | Historical `booked_price_per_night` capture & preservation | **PARTIAL** | Implemented `DEFAULT 0.00` sentinel + `CHECK (> 0)` in `01_schema.sql`, `sp_resolve_room_rate` + `trg_booking_rooms_bi_validate` + `trg_booking_rooms_bu_validate` + `trg_room_types_au_price_history` in `02_logic.sql`, and verified historical rates in `03_data.sql` via SQLite. Live MySQL trigger execution is **NOT TESTED**. |
| 5 | Overlap rejection, non-overlap acceptance & multi-room rollback | **PARTIAL** | Implemented `sp_create_reservation` (ascending `rooms ... FOR UPDATE` locking + single-transaction rollback), `sp_allocate_booking_room`, and direct-write `BEFORE` triggers (`trg_booking_rooms_bi_validate`, `trg_booking_rooms_bu_validate`, `trg_bookings_bu_validate_dates`). Date-overlap predicate verified via SQLite `BONUS QUERY`; live MySQL stored procedure, trigger `SIGNAL`, and `FOR UPDATE` concurrency execution are **NOT TESTED**. |
| 6 | Booking archives (`booking_history` & `booking_history_rooms`) | **PARTIAL** | Implemented `sp_archive_booking` in `02_logic.sql` (header + multi-room/rate snapshot copy + optional settlement-checked live purge). Decoupled schema, seeded archives, and `Report 11` verified in SQLite; live MySQL `sp_archive_booking` execution is **NOT TESTED**. |
| 7 | Billing view (`vw_customer_bill`) aggregation without join fan-out | **PASS** | Defined identically in `02_logic.sql` and `04_assignment_queries.sql` (`Q10`) using independent derived tables per customer. Executed in SQLite across all 8 customers with exact results and zero fan-out. |
| 8 | Mandatory `Q1`–`Q10` and `BONUS QUERY` (`04_assignment_queries.sql`) | **PASS** | Re-checked all 11 queries statically and via SQLite relational verification after schema/seed updates; all expected outputs match. |
| 9 | Reporting queries (`05_reporting_queries.sql`) & occupancy view (`vw_room_occupancy_summary`) | **PASS** | Re-verified Reports 1–11 (including Report 4 billing parity and Report 8 service aggregation over multi-date `booking_services` rows) statically and in SQLite. |
| 10 | End-to-end live MySQL 8.x integration execution | **NOT TESTED** | No running MySQL 8.x instance in the environment; full 5-script execution and concurrent session testing remain pending for the MySQL integration stage. |

---

## Detailed Verification Findings

### 1. `booking_services` Composite Primary Key — **PASS**
- **Changes Applied:**
  - `final_project/01_schema.sql`: Removed `booking_service_id AUTO_INCREMENT PRIMARY KEY` and `CONSTRAINT uq_booking_services_pair UNIQUE (booking_id, service_id)`; added `service_date DATE NOT NULL` and `PRIMARY KEY (booking_id, service_id, service_date)` with `INDEX idx_booking_services_service_date (service_id, service_date)`.
  - `final_project/03_data.sql`: Updated `booking_services` inserts to supply `service_date` and split `Breakfast Buffet` (`service_id = 1`) across multiple dates on Bookings 1, 4, and 7 while keeping per-booking invoice totals unchanged.
  - `final_project/docs/01_er_model_and_normalization.md`: Updated entity mapping, Mermaid ER diagram, relational summary, and 2NF verification.
  - `final_project/05_reporting_queries.sql`: Verified Reports 4 and 8 aggregate multi-date service rows accurately (`COUNT(DISTINCT active_bs.booking_id)` and `SUM(active_bs.quantity)`).
- **SQLite Relational Check Result:**
  - `PRAGMA table_info(booking_services)` confirmed columns `['booking_id', 'service_id', 'service_date', 'quantity']` and PK `['booking_id', 'service_id', 'service_date']`.
  - Booking 1 stored two distinct rows for `service_id = 1` on consecutive stay dates (`qty = 1` each), and inserting a duplicate `(booking_id, service_id, service_date)` failed with `UNIQUE constraint failed`.

### 2. README Execution Order & Trigger Duplicate-Log Prevention — **PASS**
- `final_project/README.md` documents the exact 5-step execution sequence:
  `01_schema.sql` → `02_logic.sql` → `03_data.sql` → `04_assignment_queries.sql` → `05_reporting_queries.sql`.
- `final_project/03_data.sql` wraps seed loading with `SET @skip_audit_triggers = 1;` at the top and `SET @skip_audit_triggers = 0;` at the bottom.
- `final_project/02_logic.sql` audit triggers (`trg_bookings_au_status_sync`, `trg_rooms_au_status_log`, `trg_room_types_au_price_history`) execute **only on `AFTER UPDATE`** when values change and check `COALESCE(@skip_audit_triggers, 0) = 0`.

### 3. `02_logic.sql` Implementation, Concurrency & Trigger Analysis — **PASS** (Static) / **PARTIAL** (Runtime)
Implemented objects in `final_project/02_logic.sql`:
- **Views:** `vw_customer_bill`, `vw_booking_invoice_summary`, `vw_room_occupancy_summary`.
- **Procedures:** `sp_resolve_room_rate`, `sp_get_available_rooms`, `sp_create_reservation`, `sp_allocate_booking_room`, `sp_update_booking_status`, `sp_update_room_status`, `sp_archive_booking`.
- **Triggers:** `trg_booking_rooms_bi_validate`, `trg_booking_rooms_bu_validate`, `trg_bookings_bu_validate_dates`, `trg_bookings_au_status_sync`, `trg_rooms_au_status_log`, `trg_room_types_au_price_history`.

#### Historical Price Capture & Preservation — **PARTIAL**
- `01_schema.sql` sets `booking_rooms.booked_price_per_night DECIMAL(10,2) NOT NULL DEFAULT 0.00` with `CONSTRAINT chk_booking_rooms_price CHECK (booked_price_per_night > 0)`.
- `trg_booking_rooms_bi_validate` calls `sp_resolve_room_rate(NEW.room_id, v_check_in, v_resolved_rate)` (checking `seasonal_pricing` for `DATE(check_in)` first, then `room_types.price_per_night`) whenever `NEW.booked_price_per_night = 0.00`, while preserving any explicit positive historical snapshot (`> 0`).
- `trg_booking_rooms_bu_validate` blocks modifying `booked_price_per_night` on `'checked-out'` or `'cancelled'` bookings (unless `@allow_historical_adjustment = 1`).
- `trg_room_types_au_price_history` records catalog rate updates in `room_pricing_history` without modifying `booking_rooms`.
- *Gap:* Live MySQL trigger execution has not been run yet (**NOT TESTED**).

#### Overlap Rejection, Non-Overlap Acceptance & Multi-Room Rollback — **PARTIAL**
- `sp_create_reservation(p_customer_id, p_employee_id, p_check_in, p_check_out, p_room_ids_json, OUT p_booking_id)`:
  1. Validates dates and JSON array of distinct positive `room_id` values.
  2. Opens `START TRANSACTION` with `EXIT HANDLER FOR SQLEXCEPTION` (`ROLLBACK; RESIGNAL;`).
  3. Locks all requested `rooms` rows in deterministic `ORDER BY r.room_id ASC FOR UPDATE` order via cursor **before** querying existing reservations (preventing deadlocks).
  4. Rejects missing or `'maintenance'` rooms, then checks all requested rooms against non-cancelled overlapping bookings (`existing.check_in < p_check_out AND existing.check_out > p_check_in FOR UPDATE`).
  5. Rolls back the entire transaction if any requested room conflicts.
- Direct-write defense-in-depth:
  - `trg_booking_rooms_bi_validate` and `trg_booking_rooms_bu_validate` lock the target `rooms` row (`FOR UPDATE`), reject `'maintenance'` rooms on active stays, and raise `SIGNAL SQLSTATE '45000'` on date overlaps.
  - `trg_bookings_bu_validate_dates` blocks direct `UPDATE bookings` date shifts or un-cancellations that would create room overlaps.
  - Documented MySQL restrictions inside `02_logic.sql`: triggers cannot run `START TRANSACTION` / `COMMIT` / `ROLLBACK` (so multi-room atomicity across separate statements requires `sp_create_reservation`), cannot return result sets or modify the invoking table (Error 1442), and `CREATE FUNCTION` with SQL reads is avoided to prevent Error 1418 under binary logging (`log_bin_trust_function_creators = OFF` requires `SUPER` for `CREATE TRIGGER` or setting `log_bin_trust_function_creators = 1`).
- *Gap:* Live MySQL transaction rollback and multi-session `FOR UPDATE` concurrency behavior are **NOT TESTED**.

#### Booking Archives — **PARTIAL**
- `sp_archive_booking(p_booking_id, p_purge_live)` validates that the booking is `'checked-out'` or `'cancelled'`, copies header metadata into `booking_history` and all room + rate snapshots into `booking_history_rooms`, and (only when `p_purge_live = TRUE` and `invoiced <= paid`) deletes `payments`, `invoices`, and `bookings` in `RESTRICT`-safe order.
- Static inspection and SQLite `Report 11` check over seeded archives passed; live MySQL execution of `sp_archive_booking` is **NOT TESTED**.

### 4. Billing View (`vw_customer_bill`), `Q1`–`Q10` + `BONUS QUERY`, and Reporting Queries — **PASS**
Executed static checks and an in-memory SQLite relational check after final edits:
- **`vw_customer_bill` (anti-fan-out):** Verified all 8 customers (`Aarav Mehta`: 3 bookings, `64100.0` billed, `46500.0` paid, `17600.0` due; `Priya Nair`: 3 bookings, `64100.0` billed, `37400.0` paid, `26700.0` due; `Meera Krishnan`: `0, 0.0, 0.0, 0.0`) — zero inflation from multi-payment bookings (1, 2, 13) or multi-room bookings (1, 4, 7, 13).
- **`Q1`–`Q9` & `BONUS QUERY`:**
  - `Q1` (`Double Deluxe` available): `201`, `204`.
  - `Q2` (sample multi-room bills): Booking 1 = `18600.0`, Booking 7 = `30400.0`, Booking 13 = `54900.0`.
  - `Q3` (distinct bookings per room type): Double Deluxe (7), Executive Premium (4), Single Standard (3), Presidential Suite (2).
  - `Q4` (repeat customers): Aarav Mehta (3), Priya Nair (3), Rohan Kulkarni (2), Sneha Iyer (2).
  - `Q5` (5-table join): 18 allocation rows.
  - `Q6` (never-booked rooms): `103`, `303`, `402` (`302` excluded due to cancelled Booking 6).
  - `Q7` (top billed tie): Aarav Mehta & Priya Nair (`64100.0` each).
  - `Q8` (current-month bookings): Bookings `2, 3, 5, 8, 9, 12, 13`.
  - `Q9` (above-average rooms): `301`, `302`, `303`, `401`, `402`.
  - `BONUS QUERY` (`2028-02-15 14:00:00` to `2028-02-18 11:00:00`): `101`, `102`, `103`, `201`, `204`, `302`, `402`.
- **`05_reporting_queries.sql`:**
  - `Report 4`: `calculated_subtotal == invoiced_amount` across all non-cancelled bookings after splitting `booking_services` by date.
  - `Report 8`: `Breakfast Buffet` (4 bookings, qty 14, `8400.00`), `Spa Therapy` (3 bookings, qty 4, `10000.00`), `Laundry Service` (2 bookings, qty 3, `1200.00`), `Airport Transfer` (3 bookings, qty 3, `3600.00`).
  - `Report 1` / `vw_room_occupancy_summary`, `Report 10` (`Rohan Kulkarni`, avg rating `4.50`, `42800.00` settled), and `Report 11` (archived Bookings `1001` and `1002`) all matched expectations.

### 5. Original Root Repository Files — **PASS**
Verified via file timestamps/sizes that all 6 original root files (`schema.sql`, `data.sql`, `logic.sql`, `reporting_queries.sql`, `README.md`, `hotel_management_sys_ER.png`) remain untouched; all changes reside inside `final_project/`.

---

## Next Gate: Live MySQL 8.x Integration Testing (**NOT TESTED**)
All Stage 3 pre-integration `FAIL` items have been resolved. Once a MySQL 8.x instance is available:
1. Run `01_schema.sql` → `02_logic.sql` → `03_data.sql` → `04_assignment_queries.sql` → `05_reporting_queries.sql` in order (ensuring `SUPER` or `log_bin_trust_function_creators = 1` if `log_bin = ON`).
2. Execute live tests for `sp_create_reservation` (non-overlapping acceptance, overlapping rejection, multi-room rollback when 1 room conflicts, concurrent `FOR UPDATE` locking), direct `INSERT`/`UPDATE` trigger rejection, automatic `booked_price_per_night` resolution and historical rate preservation on `room_types` price change, `sp_update_booking_status` audit logging, and `sp_archive_booking`.
