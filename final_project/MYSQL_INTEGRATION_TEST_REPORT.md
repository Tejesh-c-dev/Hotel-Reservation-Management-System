# Stage 4: Live MySQL 8.x Integration Test Report

> **Target Engine:** MySQL `8.0.46` (Docker `mysql:8.0`, container `hms-mysql8-test`)  
> **Database:** `hotel_reservation_system` (`InnoDB`, `utf8mb4`, `utf8mb4_unicode_ci`)  
> **SQL Mode:** `ONLY_FULL_GROUP_BY,STRICT_TRANS_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION`  
> **Binary Logging:** `@@log_bin = 1`, `@@log_bin_trust_function_creators = 0`  
> **Repository Policy:** `final_project/` is the sole authoritative 20-table implementation. Original Stage 1 root SQL scripts (`schema.sql`, `data.sql`, `logic.sql`, `reporting_queries.sql`) and `hotel_management_sys_ER_stage1.png` are preserved unchanged as historical artifacts, while root `README.md` and `hotel_management_sys_ER.png` are synchronized with `final_project/`.

---

## 1. Executive Summary

Live MySQL 8.0 integration testing was executed against an ephemeral `mysql:8.0` (`8.0.46`) Docker container (`hms-mysql8-test`). Running the scripts on an actual MySQL 8.0 server uncovered **three MySQL 8.0-specific runtime defects** that static SQL inspection and SQLite parity checks could not detect:

1. **`02_logic.sql` (`sp_create_reservation`) — `ERROR 3569 (HY000)`:** `Table req appears in multiple locking clauses` when `FOR UPDATE` was applied across a join with `JSON_TABLE(...) AS req`. Fixed by scoping the row locks explicitly with `FOR UPDATE OF r` and `FOR UPDATE OF br, existing`.
2. **`02_logic.sql` (`trg_booking_rooms_bi_validate`, `trg_booking_rooms_bu_validate`, `trg_bookings_bu_validate_dates`) — `ERROR 1442 (HY000)`:** `Can't update table 'booking_rooms' in stored function/trigger because it is already used by statement which invoked this stored function/trigger` when `FOR UPDATE` was placed on the invoking table (`booking_rooms` / `bookings`) inside `BEFORE` triggers. Fixed by acquiring `FOR UPDATE` locks solely on the target `rooms` rows (in ascending `room_id` order) and performing non-locking conflict reads on `booking_rooms` / `bookings`.
3. **`04_assignment_queries.sql` (`Q1`) — `ERROR 1267 (HY000)`:** `Illegal mix of collations (utf8mb4_unicode_ci,IMPLICIT) and (utf8mb4_0900_ai_ci,IMPLICIT) for operation '='` because MySQL 8.0 default connections assign `utf8mb4_0900_ai_ci` to `@target_room_type` while `room_types.type_name` uses `utf8mb4_unicode_ci`. Fixed using `CONVERT(@target_room_type USING utf8mb4) COLLATE utf8mb4_unicode_ci`.

After applying those three fixes inside `final_project/02_logic.sql` and `final_project/04_assignment_queries.sql` and re-running from a clean database (`DROP DATABASE IF EXISTS hotel_reservation_system;`), **all 5 SQL scripts (`01` → `05`) executed with exit code `0`**, and **all 16 testing requirements (54 live checks total: 52 automated suite assertions + `sp_update_room_status` + full script pipeline verification) passed**.

---

## 2. Initial Integration Defects Found & Resolved (Before Final Pass)

| Defect ID | Script & Object | Initial SQL Execution Result | Root Cause | Resolution Applied | Post-Fix Status |
|---|---|---|---|---|---|
| `DEF-01` | `02_logic.sql` (`sp_create_reservation`) | `EXIT_CODE=1`: `ERROR 3569 (HY000) at line 296: Table req appears in multiple locking clauses.` | Unqualified `FOR UPDATE` attempted to lock virtual `JSON_TABLE(...) AS req` | Replaced with `FOR UPDATE OF r` and `FOR UPDATE OF br, existing` | **PASS** |
| `DEF-02` | `02_logic.sql` (`trg_booking_rooms_bi_validate`, `trg_booking_rooms_bu_validate`, `trg_bookings_bu_validate_dates`) | `EXIT_CODE=1` on `03_data.sql`: `ERROR 1442 (HY000) at line 219: Can't update table 'booking_rooms' in stored function/trigger...` | `FOR UPDATE` on invoking table inside `BEFORE` triggers | Kept `FOR UPDATE` / `FOR UPDATE OF r` cursor on `rooms` (ascending `room_id`); removed `FOR UPDATE` from invoking-table reads | **PASS** |
| `DEF-03` | `04_assignment_queries.sql` (`Q1`) | `EXIT_CODE=1`: `ERROR 1267 (HY000) at line 27: Illegal mix of collations (utf8mb4_unicode_ci,IMPLICIT) and (utf8mb4_0900_ai_ci,IMPLICIT) for operation '='` | Session user variable `@target_room_type` defaulted to `utf8mb4_0900_ai_ci` | Compared with `CONVERT(@target_room_type USING utf8mb4) COLLATE utf8mb4_unicode_ci` | **PASS** |

---

## 3. Requirements Coverage Matrix (All 16 Requirements)

| Req # | Requirement | Test Cases | Status |
|---|---|---|---|
| 1 | Execute all five SQL files in documented order | `TC-01.1` – `TC-01.5` | **PASS** |
| 2 | Verify all 20 tables are created (+ views, procedures, triggers) | `TC-02.1` – `TC-02.4` | **PASS** |
| 3 | Verify all sample records are inserted | `TC-03.1`, `TC-RESET` | **PASS** |
| 4 | Test all foreign keys and constraints | `TC-04.1` – `TC-04.15` | **PASS** |
| 5 | Verify `booking_services` composite primary key | `TC-05.1` – `TC-05.2` | **PASS** |
| 6 | Test automatic `booked_price_per_night` capture | `TC-06.1` – `TC-06.4` | **PASS** |
| 7 | Test valid and invalid reservations | `TC-07.1` – `TC-07.6` | **PASS** |
| 8 | Test overlapping room reservation rejection | `TC-08.1` – `TC-08.8` | **PASS** |
| 9 | Test non-overlapping reservation acceptance | `TC-09.1` – `TC-09.2` | **PASS** |
| 10 | Test concurrent reservation attempts for the same room | `TC-10.1` – `TC-10.3` | **PASS** |
| 11 | Test multi-room reservation rollback when one room is unavailable | `TC-11.1` – `TC-11.2` | **PASS** |
| 12 | Test booking archival (`sp_archive_booking`) | `TC-12.1` – `TC-12.5` | **PASS** |
| 13 | Test all 10 assignment queries and the bonus query | `TC-13.1` – `TC-13.11` | **PASS** |
| 14 | Verify `vw_customer_bill` against independently calculated billing totals | `TC-14.1` – `TC-14.2` | **PASS** |
| 15 | Test all occupancy and billing reports | `TC-15.1` – `TC-15.12` | **PASS** |
| 16 | Check that cancelled bookings are handled correctly | `TC-16.1` (+ `Q6`, `R2`, `R4`, `R6`, `R8`) | **PASS** |

---

## 4. Detailed Integration Test Results

### 4.1 Sequential 5-Script Execution, Schema Objects & Seed Data (Reqs 1–3)

| Test Case | Operation / SQL | SQL Execution Result | Expected Result | Actual Result | Status |
|---|---|---|---|---|---|
| `TC-01.1` | `mysql ... < /tmp/final_project/01_schema.sql` (after `DROP DATABASE IF EXISTS`) | `EXIT_CODE=0`, 0 errors | Clean execution creating database & 20 tables | `EXIT_CODE=0` | **PASS** |
| `TC-01.2` | `mysql ... < /tmp/final_project/02_logic.sql` | `EXIT_CODE=0`, 0 errors (even with `log_bin=1`, `log_bin_trust_function_creators=0` as `root`) | Clean creation of 3 views, 7 procedures, 6 triggers | `EXIT_CODE=0` | **PASS** |
| `TC-01.3` | `mysql ... < /tmp/final_project/03_data.sql` | `EXIT_CODE=0`, 0 errors | Clean seed population with `@skip_audit_triggers = 1` | `EXIT_CODE=0` | **PASS** |
| `TC-01.4` | `mysql ... < /tmp/final_project/04_assignment_queries.sql` | `EXIT_CODE=0`, 11 result sets | Clean execution of `Q1`–`Q10` and `BONUS QUERY` | `EXIT_CODE=0`, 11 result sets returned | **PASS** |
| `TC-01.5` | `mysql ... < /tmp/final_project/05_reporting_queries.sql` | `EXIT_CODE=0`, 12 result sets (Reports 1–10 + 11A/11B) | Clean execution of all reporting queries | `EXIT_CODE=0`, 12 result sets returned | **PASS** |
| `TC-02.1` | `SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='hotel_reservation_system' AND table_type='BASE TABLE'` | `20` | 20 `InnoDB` `utf8mb4_unicode_ci` base tables | 20 `InnoDB` `utf8mb4_unicode_ci` tables (`amenities`, `booking_guests`, `booking_history`, `booking_history_rooms`, `booking_rooms`, `booking_services`, `bookings`, `customer_feedback`, `customers`, `employee_activity_logs`, `employees`, `invoices`, `payments`, `room_pricing_history`, `room_status_logs`, `room_type_amenities`, `room_types`, `rooms`, `seasonal_pricing`, `services`) | **PASS** |
| `TC-02.2` | `SHOW FULL TABLES WHERE Table_type='VIEW'` | 3 rows | 3 views | `vw_booking_invoice_summary`, `vw_customer_bill`, `vw_room_occupancy_summary` | **PASS** |
| `TC-02.3` | `SELECT routine_name FROM information_schema.routines WHERE routine_schema='hotel_reservation_system'` | 7 rows | 7 stored procedures | `sp_allocate_booking_room`, `sp_archive_booking`, `sp_create_reservation`, `sp_get_available_rooms`, `sp_resolve_room_rate`, `sp_update_booking_status`, `sp_update_room_status` | **PASS** |
| `TC-02.4` | `SELECT trigger_name FROM information_schema.triggers WHERE trigger_schema='hotel_reservation_system'` | 6 rows | 6 triggers | `trg_bookings_au_status_sync`, `trg_bookings_bu_validate_dates`, `trg_booking_rooms_bi_validate`, `trg_booking_rooms_bu_validate`, `trg_rooms_au_status_log`, `trg_room_types_au_price_history` | **PASS** |
| `TC-03.1` | Row counts across all 20 tables | 20 counts returned | Exact seed counts without duplicate audit rows | `customers=8`, `room_types=4`, `amenities=9`, `room_type_amenities=24`, `rooms=12`, `employees=6`, `services=4`, `bookings=13`, `booking_rooms=18`, `booking_services=15`, `invoices=12`, `payments=16`, `booking_guests=10`, `customer_feedback=4`, `room_status_logs=6`, `employee_activity_logs=8`, `seasonal_pricing=6`, `room_pricing_history=4`, `booking_history=2`, `booking_history_rooms=3` | **PASS** |
| `TC-RESET` | Re-run `SOURCE /tmp/final_project/03_data.sql;` | `EXIT_CODE=0` | Idempotent truncate & reload with zero errors | `EXIT_CODE=0` | **PASS** |

---

### 4.2 Foreign Keys, Constraints & `booking_services` Composite PK (Reqs 4–5)

| Test Case | Operation / SQL | SQL Execution Result | Expected Result | Actual Result | Status |
|---|---|---|---|---|---|
| `TC-04.1` | `SELECT constraint_type, COUNT(*) FROM information_schema.table_constraints WHERE table_schema='hotel_reservation_system' GROUP BY constraint_type` | `CHECK: 16; FOREIGN KEY: 20; PRIMARY KEY: 20; UNIQUE: 11` | All PK/FK/UNIQUE/CHECK constraints registered | `CHECK=16`, `FOREIGN KEY=20`, `PRIMARY KEY=20`, `UNIQUE=11` | **PASS** |
| `TC-04.2` | Insert duplicate `customers.email` (`'aarav.mehta@example.com'`) | `rc=1`: `ERROR 1062 (23000): Duplicate entry 'aarav.mehta@example.com' for key 'customers.uq_customers_email'` | `UNIQUE` violation (`1062`) | Rejected with `ERROR 1062` on `uq_customers_email` | **PASS** |
| `TC-04.3` | Insert duplicate `(id_proof_type, id_proof_number)` (`'Aadhar', '4123-5678-9012'`) | `rc=1`: `ERROR 1062 (23000): Duplicate entry 'Aadhar-4123-5678-9012' for key 'customers.uq_customers_id_proof'` | Composite `UNIQUE` violation (`1062`) | Rejected with `ERROR 1062` on `uq_customers_id_proof` | **PASS** |
| `TC-04.4` | Insert second invoice for `booking_id = 1` | `rc=1`: `ERROR 1062 (23000): Duplicate entry '1' for key 'invoices.uq_invoices_booking'` | 1:0..1 `UNIQUE` enforcement | Rejected with `ERROR 1062` on `uq_invoices_booking` | **PASS** |
| `TC-04.5` | `INSERT INTO room_types ... VALUES ('Zero', 0.00, 'standard')` | `rc=1`: `ERROR 3819 (HY000): Check constraint 'chk_room_types_price' is violated.` | `CHECK (price_per_night > 0)` rejection | Rejected with `ERROR 3819` (`chk_room_types_price`) | **PASS** |
| `TC-04.6` | `INSERT INTO bookings ... VALUES (1, 2, '2028-09-05 14:00:00', '2028-09-05 14:00:00')` | `rc=1`: `ERROR 3819 (HY000): Check constraint 'chk_bookings_dates' is violated.` | `CHECK (check_out > check_in)` rejection | Rejected with `ERROR 3819` (`chk_bookings_dates`) | **PASS** |
| `TC-04.7` | `INSERT INTO booking_rooms (booking_id, room_id, booked_price_per_night) VALUES (1, 3, -50.00)` | `rc=1`: `ERROR 3819 (HY000): Check constraint 'chk_booking_rooms_price' is violated.` | `CHECK (booked_price_per_night > 0)` rejection | Rejected with `ERROR 3819` (`chk_booking_rooms_price`) | **PASS** |
| `TC-04.8` | `INSERT INTO customer_feedback (booking_id, rating) VALUES (2, 6)` | `rc=1`: `ERROR 3819 (HY000): Check constraint 'chk_customer_feedback_rating' is violated.` | `CHECK (rating BETWEEN 1 AND 5)` rejection | Rejected with `ERROR 3819` (`chk_customer_feedback_rating`) | **PASS** |
| `TC-04.9` | `INSERT INTO seasonal_pricing ... VALUES ('Bad', 1, '2028-06-10', '2028-06-05', 3000.00)` | `rc=1`: `ERROR 3819 (HY000): Check constraint 'chk_seasonal_pricing_dates' is violated.` | `CHECK (end_date >= start_date)` rejection | Rejected with `ERROR 3819` (`chk_seasonal_pricing_dates`) | **PASS** |
| `TC-04.10` | `INSERT INTO bookings (customer_id, employee_id, check_in, check_out) VALUES (999, 2, ...)` | `rc=1`: `ERROR 1452 (23000): Cannot add or update a child row: a foreign key constraint fails (... fk_bookings_customer)` | FK insert rejection (`1452`) | Rejected with `ERROR 1452` (`fk_bookings_customer`) | **PASS** |
| `TC-04.11` | `DELETE FROM customers WHERE customer_id = 1` | `rc=1`: `ERROR 1451 (23000): Cannot delete or update a parent row: a foreign key constraint fails (... fk_bookings_customer)` | `ON DELETE RESTRICT` blocks delete | Rejected with `ERROR 1451` (`fk_bookings_customer`) | **PASS** |
| `TC-04.12` | `DELETE FROM rooms WHERE room_id = 1` | `rc=1`: `ERROR 1451 (23000): ... fk_booking_rooms_room` | `ON DELETE RESTRICT` blocks delete | Rejected with `ERROR 1451` (`fk_booking_rooms_room`) | **PASS** |
| `TC-04.13` | `DELETE FROM bookings WHERE booking_id = 1` | `rc=1`: `ERROR 1451 (23000): ... fk_invoices_booking` | `ON DELETE RESTRICT` blocks delete | Rejected with `ERROR 1451` (`fk_invoices_booking`) | **PASS** |
| `TC-04.14` | Create disposable booking (`id=15`) + guest + log, then `DELETE FROM bookings WHERE booking_id = 15` | `rc=0`, output: `15  1  0  1  0  1` | `booking_guests` cascades (`1 -> 0`); `employee_activity_logs.booking_id` becomes `NULL` (`1` preserved) | Guest cascade-deleted; audit log retained with `booking_id IS NULL` | **PASS** |
| `TC-04.15` | In transaction: `UPDATE amenities SET amenity_id = 99 WHERE amenity_id = 9; SELECT COUNT(*) FROM room_type_amenities WHERE amenity_id = 99; ROLLBACK;` | `rc=0`, output: `1` | `ON UPDATE CASCADE` updates child junction row | `cascaded_rows=1` | **PASS** |
| `TC-05.1` | In transaction: insert `(booking_id=1, service_id=1, service_date=+8 DAY, qty=1)` and count `(1,1)` rows | `rc=0`, output: `3` | Same service allowed on a distinct `service_date` | `3` rows for `(booking_id=1, service_id=1)` across 3 dates | **PASS** |
| `TC-05.2` | Insert duplicate `(booking_id=1, service_id=1, service_date=+6 DAY, qty=2)` | `rc=1`: `ERROR 1062 (23000): Duplicate entry '1-1-2026-10-07' for key 'booking_services.PRIMARY'` | Composite PK rejects duplicate `(booking_id, service_id, service_date)` | Rejected with `ERROR 1062` on `booking_services.PRIMARY` | **PASS** |

---

### 4.3 Rate Capture, Reservations, Overlaps, Concurrency, Rollback & Archival (Reqs 6–12, 16)

| Test Case | Operation / SQL | SQL Execution Result | Expected Result | Actual Result | Status |
|---|---|---|---|---|---|
| `TC-06.1` | `CALL sp_create_reservation(8, 2, <curr_month+20d>, <curr_month+22d>, '[3]', @b_seas)` | `rc=0`, `booked_price_per_night = 3000.00` | Captures `Winter Festive Peak` seasonal rate (`3000.00`) over catalog (`2500.00`) | `3000.00` | **PASS** |
| `TC-06.2` | (a) `sp_create_reservation` on `2028-11-01..03` for room `3`; (b) direct `INSERT INTO booking_rooms (booking_id, room_id)` for room `12`; (c) direct `INSERT` with `booked_price_per_night = 2750.00` | `rc=0`, output: `2500.00  11500.00  2750.00` | Catalog fallback (`2500.00`), omitted-column sentinel (`11500.00`), explicit rate preserved (`2750.00`) | `2500.00`, `11500.00`, `2750.00` | **PASS** |
| `TC-06.3` | `SET @current_employee_id = 1; UPDATE room_types SET price_per_night = 2800.00 WHERE type_id = 1;` | `rc=0`, output: `1  2200.00  2500.00` | 1 row logged in `room_pricing_history`; Bookings 1 & 4 retain `2200.00` & `2500.00` | `history_rows=1`, Booking 1=`2200.00`, Booking 4=`2500.00` | **PASS** |
| `TC-06.4` | `UPDATE booking_rooms SET booked_price_per_night = 9999.00 WHERE booking_id = 1 AND room_id = 1` | `rc=1`: `ERROR 1644 (45000): Historical rate preserved: cannot modify booked_price_per_night on a checked-out or cancelled booking.` | `trg_booking_rooms_bu_validate` blocks edit | Rejected with `ERROR 1644 (45000)` | **PASS** |
| `TC-07.1` | `CALL sp_create_reservation(1, 2, '2028-09-10 14:00:00', '2028-09-10 11:00:00', '[3]', @bid)` | `rc=1`: `ERROR 1644 (45000): Invalid reservation dates: check_out must be strictly later than check_in.` | Reject invalid stay dates | Rejected with `ERROR 1644 (45000)` | **PASS** |
| `TC-07.2` | `CALL sp_create_reservation(1, 2, '2028-09-10 14:00:00', '2028-09-12 11:00:00', '[3, 3]', @bid)` | `rc=1`: `ERROR 1644 (45000): p_room_ids_json must contain distinct positive integer room_id values.` | Reject duplicate room IDs in JSON | Rejected with `ERROR 1644 (45000)` | **PASS** |
| `TC-07.3` | `CALL sp_create_reservation(999, 2, ...)` | `rc=1`: `ERROR 1644 (45000): Invalid customer_id: customer does not exist.` | Reject missing customer | Rejected with `ERROR 1644 (45000)` | **PASS** |
| `TC-07.4` | `CALL sp_create_reservation(1, 2, ..., '[999]', @bid)` | `rc=1`: `ERROR 1644 (45000): Reservation rejected: one or more requested room_id values do not exist.` | Reject missing room | Rejected with `ERROR 1644 (45000)` | **PASS** |
| `TC-07.5` | `CALL sp_create_reservation(1, 2, ..., '[6]', @bid)` | `rc=1`: `ERROR 1644 (45000): Reservation rejected: one or more requested rooms are under maintenance.` | Reject maintenance room (`203`) | Rejected with `ERROR 1644 (45000)` | **PASS** |
| `TC-07.6` | `CALL sp_create_reservation(8, 2, '2028-09-10 14:00:00', '2028-09-13 11:00:00', '[3, 12]', @b_val)` | `rc=0`, output: `1  2  1` | Booking created with 2 `booking_rooms` rows and 1 `'Room Assignment'` log | `@b_val IS NOT NULL`, 2 rooms, 1 audit log | **PASS** |
| `TC-08.1` | `CALL sp_create_reservation(8, 2, '2028-02-15 14:00:00', '2028-02-18 11:00:00', '[5]', @bid)` | `rc=1`: `ERROR 1644 (45000): Reservation conflict: one or more requested rooms are already booked for the selected dates.` | Reject partial overlap with Booking 3 (`2028-02-14..17`) | Rejected with `ERROR 1644 (45000)` | **PASS** |
| `TC-08.2` | `CALL sp_create_reservation(8, 2, '2028-02-15 10:00:00', '2028-02-16 10:00:00', '[5]', @bid)` | `rc=1`: `ERROR 1644 (45000): Reservation conflict...` | Reject enclosed overlap | Rejected with `ERROR 1644 (45000)` | **PASS** |
| `TC-08.3` | `CALL sp_allocate_booking_room(13, 5, NULL)` | `rc=1`: `ERROR 1644 (45000): Allocation conflict: room is already booked for overlapping dates.` | Booking 13 (`2028-02-16..19`) overlaps Booking 3 on room 5 | Rejected with `ERROR 1644 (45000)` | **PASS** |
| `TC-08.4` | `INSERT INTO booking_rooms (booking_id, room_id) VALUES (13, 5)` | `rc=1`: `ERROR 1644 (45000): Double-booking rejected: room is already booked for overlapping dates.` | `trg_booking_rooms_bi_validate` blocks direct insert | Rejected with `ERROR 1644 (45000)` | **PASS** |
| `TC-08.5` | `UPDATE booking_rooms SET room_id = 5 WHERE booking_id = 13 AND room_id = 8` | `rc=1`: `ERROR 1644 (45000): Double-booking rejected: updated room conflicts with an existing reservation.` | `trg_booking_rooms_bu_validate` blocks direct update | Rejected with `ERROR 1644 (45000)` | **PASS** |
| `TC-08.6` | Shift booking on room 3 from `2028-03-05..08` to `2028-03-02` overlapping `2028-03-01..04` | `rc=1`: `ERROR 1644 (45000): Double-booking rejected: updated stay dates or status conflict with another reservation.` | `trg_bookings_bu_validate_dates` blocks date shift | Rejected with `ERROR 1644 (45000)` | **PASS** |
| `TC-08.7` | `CALL sp_create_reservation(8, 2, '2028-02-15 14:00:00', '2028-02-18 11:00:00', '[9]', @b_302)` | `rc=0`, `id=22` | Cancelled Booking 6 does not block room 302 | Created booking `id=22` | **PASS** |
| `TC-08.8` | `UPDATE bookings SET status = 'booked' WHERE booking_id = 6` (while `id=22` active on room 302) | `rc=1`: `ERROR 1644 (45000): Double-booking rejected: updated stay dates or status conflict with another reservation.` | `trg_bookings_bu_validate_dates` blocks un-cancelling into conflict | Rejected with `ERROR 1644 (45000)` | **PASS** |
| `TC-09.1` | `sp_create_reservation` on room 4 (`201`, Booking 10 out `2028-02-15 11:00`) for `14:00..18T11:00` and `11:00..14:00` | `rc=0`, output: `1  1` | Same-day checkout turnover and exact boundary accepted | Both reservations accepted | **PASS** |
| `TC-09.2` | `sp_create_reservation` on room 7 (`204`, Booking 12 in `2028-02-18 14:00`) for `2028-02-15 14:00..2028-02-18 11:00` | `rc=0`, output: `1` | Same-day check-in turnover accepted | Reservation accepted | **PASS** |
| `TC-10.1` | Session 1 locks room 3 (`FOR UPDATE`), `DO SLEEP(2)`, inserts booking & commits; Session 2 calls `sp_create_reservation` 0.5s later | `S1: rc=0, dt=2.12s`; `S2: rc=1, dt=1.62s, err=ERROR 1644 (45000): Reservation conflict...` | Session 2 blocks on InnoDB lock then rejects on conflict | Session 2 waited `1.62s` and rejected cleanly | **PASS** |
| `TC-10.2` | 5 synchronized threads (`threading.Barrier(5)`) simultaneously reserve room 3 for `2028-07-01..04` | `wins=1, conflicts=4, db_rows=1, other_errs=[]` | Exactly 1 thread succeeds; 4 fail with conflict; 1 DB row | 1 win, 4 `Reservation conflict` errors, 1 row in DB | **PASS** |
| `TC-10.3` | 2 concurrent threads request `[3, 12]` and `[12, 3]` for `2028-07-10..13` | `wins=1, conflicts=1, deadlocks=0` | Ascending `ORDER BY r.room_id ASC FOR UPDATE OF r` prevents deadlock | 0 deadlocks, 1 win, 1 `Reservation conflict` | **PASS** |
| `TC-11.1` | `CALL sp_create_reservation(8, 2, '2028-02-14 14:00:00', '2028-02-17 11:00:00', '[3, 5]', @b_fail)` | `rc=1`: `ERROR 1644 (45000): Reservation conflict...`; counts after: `13  18  8  available` | Full rollback; neither booking nor room 3 persisted | `bookings=13`, `booking_rooms=18`, `employee_activity_logs=8`, room 3=`available` | **PASS** |
| `TC-11.2` | `CALL sp_create_reservation(8, 2, '2028-08-01 14:00:00', '2028-08-03 11:00:00', '[3, 6]', @b_fail2)` | `rc=1`: `ERROR 1644 (45000): Reservation rejected: one or more requested rooms are under maintenance.`; counts after: `13  18  8` | Full rollback when room 6 is in maintenance | `bookings=13`, `booking_rooms=18`, `employee_activity_logs=8` | **PASS** |
| `TC-12.1` | `CALL sp_archive_booking(5, FALSE)` (`status='booked'`) | `rc=1`: `ERROR 1644 (45000): Archive rejected: only checked-out or cancelled bookings can be archived.` | Reject active booking archival | Rejected with `ERROR 1644 (45000)` | **PASS** |
| `TC-12.2` | `CALL sp_archive_booking(1, FALSE)` | `rc=0`, output: `1  Aarav Mehta  21000.00  2  1` | Archive header (`21000.00`) + 2 room snapshots; live Booking 1 retained | Archived cleanly, live Booking 1 intact | **PASS** |
| `TC-12.3` | `CALL sp_archive_booking(1, FALSE)` (second call) | `rc=1`: `ERROR 1644 (45000): Archive rejected: booking_id already exists in booking_history.` | Reject duplicate archival | Rejected with `ERROR 1644 (45000)` | **PASS** |
| `TC-12.4` | `sp_archive_booking(@b_unp, TRUE)` on checked-out booking with unpaid `5000.00` invoice | `rc=1`: `ERROR 1644 (45000): Purge rejected: cannot delete live booking with an unpaid invoice balance.` | Reject live purge with unpaid balance & rollback archive | Rejected with `ERROR 1644 (45000)` | **PASS** |
| `TC-12.5` | `CALL sp_archive_booking(8, TRUE); CALL sp_archive_booking(6, TRUE);` | `rc=0`, live counts `(0,0,0,0)`, archive counts `(2,2)` | Live rows purged (`bookings`, `booking_rooms`, `invoices`, `payments` = 0); archive snapshots kept (`2` headers, `2` rooms) | Live purged, archive retained | **PASS** |
| `TC-16.1` | `CALL sp_update_booking_status(9, 'cancelled', 4)` | `rc=0`, output: `available  1  1  12` | Room 102 -> `available`; `room_status_logs` +1; `employee_activity_logs` +1; Report 8 Breakfast qty drops `14 -> 12` | All 4 assertions matched | **PASS** |

---

### 4.4 Assignment Queries, Billing View Reconciliation & Reports (Reqs 13–15)

| Test Case | Operation / Query | SQL Execution Result | Expected Result | Actual Result | Status |
|---|---|---|---|---|---|
| `TC-13.1` | `04_assignment_queries.sql` `Q1` (`Double Deluxe` available) | `rc=0`, 2 rows | Rooms `201`, `204` | `201` (`4200.00`), `204` (`4200.00`) | **PASS** |
| `TC-13.2` | `04_assignment_queries.sql` `Q2` (Reservation room bill via `booked_price_per_night`) | `rc=0`, 13 rows | Multi-room sums using historical rates | Booking 1=`18600.00`, Booking 7=`30400.00`, Booking 13=`54900.00`, all 13 exact | **PASS** |
| `TC-13.3` | `04_assignment_queries.sql` `Q3` (Reservations per room type) | `rc=0`, 4 rows | `COUNT(DISTINCT booking_id)` prevents double-counting Booking 4 | Double Deluxe (`7`), Executive Premium (`4`), Single Standard (`3`), Presidential Suite (`2`) | **PASS** |
| `TC-13.4` | `04_assignment_queries.sql` `Q4` (Customers with >1 reservation) | `rc=0`, 4 rows | 4 repeat customers | Aarav Mehta (`3`), Priya Nair (`3`), Rohan Kulkarni (`2`), Sneha Iyer (`2`) | **PASS** |
| `TC-13.5` | `04_assignment_queries.sql` `Q5` (5-table `INNER JOIN`) | `rc=0`, 18 rows | 18 room allocations across 13 bookings | 18 rows returned | **PASS** |
| `TC-13.6` | `04_assignment_queries.sql` `Q6` (Never-booked rooms) | `rc=0`, 3 rows | `103`, `303`, `402` (excludes `302` due to cancelled Booking 6) | `103`, `303`, `402` | **PASS** |
| `TC-13.7` | `04_assignment_queries.sql` `Q7` (Highest total bill customer) | `rc=0`, 2 rows | Tie at `64100.00` | Aarav Mehta (`64100.00`), Priya Nair (`64100.00`) | **PASS** |
| `TC-13.8` | `04_assignment_queries.sql` `Q8` (Current-month reservations) | `rc=0`, 7 rows | Bookings `2, 3, 5, 8, 9, 12, 13` | `2, 3, 5, 8, 9, 12, 13` | **PASS** |
| `TC-13.9` | `04_assignment_queries.sql` `Q9` (Above-average priced rooms) | `rc=0`, 5 rows | Rooms `301, 302, 303` (`6800.00`) & `401, 402` (`11500.00`) | 5 rows (`401, 402, 301, 302, 303`) | **PASS** |
| `TC-13.10` | `04_assignment_queries.sql` `Q10` (`vw_customer_bill`) | `rc=0`, 8 rows | All 8 customers, zero fan-out | Priya (`64100/37400/26700`), Kabir (`57400/35000/22400`), Aarav (`64100/46500/17600`), Sneha (`27200/13000/14200`), Rohan (`42800/42800/0`), Vikram (`1000/1000/0`), Ananya (`13800/13800/0`), Meera (`0/0/0`) | **PASS** |
| `TC-13.11` | `04_assignment_queries.sql` `BONUS QUERY` (`2028-02-15 14:00..2028-02-18 11:00`) | `rc=0`, 7 rows | `101, 102, 103, 201, 204, 302, 402` | `101, 102, 103, 201, 204, 302, 402` | **PASS** |
| `TC-14.1` | Independent reconciliation query comparing `vw_customer_bill` vs direct per-table subqueries | `rc=0`, output: `0` | `0` mismatched customers | `mismatched_customers=0` across all 8 customers | **PASS** |
| `TC-14.2` | `SELECT COUNT(*) FROM vw_booking_invoice_summary WHERE booking_status <> 'cancelled' AND calculated_subtotal <> invoiced_amount` | `rc=0`, output: `0` | `0` mismatches | `mismatched_bookings=0` across all 11 non-cancelled bookings | **PASS** |
| `TC-15.1` | `CALL sp_get_available_rooms('2028-02-15 14:00:00', '2028-02-18 11:00:00', NULL)` and `..., 2)` | `rc=0`, `7 + 2 = 9` rows | 7 rooms total + 2 `Double Deluxe` rooms (`201`, `204`) | 9 rows returned | **PASS** |
| `TC-15.2` | `05_reporting_queries.sql` Reports 1–3 (Occupancy) | `rc=0`, 3 result sets | R1: 4 room types; R2: 12 monthly utilization rows (excludes cancelled B6, B11); R3: 6 pending room rows | R1 (`33.33%, 0.00%, 33.33%, 0.00%`), R2 (12 rows across `2026-09..2028-02`), R3 (6 rows: B5, B10, B3, B13x2, B12) | **PASS** |
| `TC-15.3` | `05_reporting_queries.sql` Reports 4–7 (Billing & Financial) | `rc=0`, 4 result sets | R4: 13 rows matching `vw_booking_invoice_summary`; R5: 6 outstanding bookings; R6: 3 `Winter Festive Peak` rows; R7: 5 payment methods summing to `100.00%` | R4 exact; R5 (`B5: 26700`, `B13: 22400`, `B10: 11000`, `B2: 10000`, `B3: 7600`, `B9: 3200`); R6 (`40500, 8400, 5000`); R7 (`Credit Card 44.01%, UPI 23.91%, Netbanking 13.72%, Debit Card 13.19%, Cash 5.17%`) | **PASS** |
| `TC-15.4` | `05_reporting_queries.sql` Reports 8–11 (Services, Staff, Feedback, Archives) | `rc=0`, 5 result sets | R8: 4 services excluding cancelled stays; R9: 6 employees; R10: Rohan Kulkarni (`4.50`, `42800.00`); R11A: 2 archived bookings; R11B: 4 pricing history rows | R8 (`Spa 10000`, `Breakfast 8400`, `Airport 3600`, `Laundry 1200`); R9 (6 rows); R10 (`Rohan Kulkarni`); R11A (`1002`, `1001`); R11B (4 rows) | **PASS** |
| `TC-15.5` | `sp_update_room_status(3, 'maintenance', 5, 'AC filter replacement')` & revert to `'available'` | `rc=0` | Updates room `103`, logs `room_status_logs` & `employee_activity_logs` | Room `103` -> `maintenance` -> `available`, both audit tables updated | **PASS** |

---

## 5. Stage 6 Final Engineering Audit & Automated Regression Verification (`55/55 PASS`)

Following Stage 4 sign-off, a comprehensive engineering audit uncovered additional schema, transactional, and lifecycle defects which were fixed in `01_schema.sql`, `02_logic.sql`, and `05_reporting_queries.sql`, and verified via the repeatable automated suite [`tests/run_mysql_regression.py`](tests/run_mysql_regression.py) against MySQL `8.0.46` (container `hms-mysql8-verify`).

### 5.1 Additional Defect Found & Resolved During Audit Concurrency Testing

| Defect ID | Script & Object | Observed Failure | Root Cause | Resolution Applied | Result |
|---|---|---|---|---|---|
| `DEF-04` | `02_logic.sql` (`sp_create_reservation`) | `REG-E3` concurrent `[3, 12]` vs `[12, 3]` test hit `ERROR 1213 (40001): Deadlock found when trying to get lock` | `EXPLAIN FORMAT=TREE` showed MySQL 8.0 joined materialized `JSON_TABLE` (`req`) in input array order before executing `Sort: r.room_id`, locking `rooms` in `[12, 3]` order | Replaced joined cursor with a pre-sorted `JSON_TABLE` cursor (`ORDER BY jt.room_id ASC`) plus per-row PK lookup (`SELECT ... FROM rooms WHERE room_id = v_cur_room_id FOR UPDATE`) | **PASS** (`wins=1, conflicts=1, deadlocks=0`) |

### 5.2 Automated Regression Suite Execution (`python .\final_project\tests\run_mysql_regression.py --docker-container hms-mysql8-verify`)

**Result:** `55 / 55 checks passed, 0 failed in 44.26s` (`EXIT_CODE=0`).

| Group | Test IDs | Verified Coverage | Result |
|---|---|---|---|
| **Pipeline & Schema Objects** | `REG-01.0` – `REG-03.2` | Clean `DROP DATABASE` + 5-script execution (`01`→`05`); `20` tables, `3` views, `7` procedures, `11` triggers, `20` PKs, `20` FKs, `11` UNIQUEs, `17` CHECKs; exact 20-table seed counts; idempotent `03_data.sql` reload (`6`, `8`, `4` audit rows) | **10 / 10 PASS** |
| **Integrity & Cascading** | `REG-04.1` – `REG-04.6` | Duplicate `email` / `id_proof` (`1062`), FK `RESTRICT` (`1451`), `ON UPDATE CASCADE`, `booking_services` composite PK duplicate rejection, `booking_guests` `CASCADE` & `employee_activity_logs` `SET NULL` | **6 / 6 PASS** |
| **Overnight & Input Rules** | `REG-A0` – `REG-A7` | Reject non-integer `p_room_ids_json`, same-day `09:00–17:00` in `sp_create_reservation`, `sp_get_available_rooms`, `chk_bookings_dates`, `trg_bookings_bu_validate_dates`, and reversed dates; accept 1-night midnight-crossing (`23:00–01:00`, `2500.00`) and same-day turnover 3-night stay (`12600.00`) | **8 / 8 PASS** |
| **Service Price Snapshots** | `REG-D1` – `REG-D5` | Baseline Booking 1 (`2400.00`/`21000.00`); `services.service_price` hike (`600 -> 850`) leaves Booking 1 & `Report 8` (`8400.00`) unchanged while new inserts capture `850.00`; blocks `booked_price` edits on `checked-out` stays & inserts on `cancelled` stays | **5 / 5 PASS** |
| **Allocation & Lifecycle FSM** | `REG-C1` – `REG-C9` | Rejects `sp_allocate_booking_room` on `checked-out`, syncs `occupied` on `checked-in` allocation, blocks `checked-out -> booked` & `booked -> checked-out`, enforces `sp_update_room_status` active-occupancy guards, preserves `'reserved'` on future-stay cancellation, blocks double check-in on overdue room, verifies `reserved -> occupied -> available` lifecycle | **9 / 9 PASS** |
| **Payments, Archival & Seasons** | `REG-F1` – `REG-F6` | Rejects payment on uninvoiced `cancelled` stay, duplicate full payment, and partial overpayment; blocks purging uninvoiced `checked-out` stay with charges; archives/purges settled & cancelled stays; rejects overlapping `seasonal_pricing` windows | **6 / 6 PASS** |
| **Rollback & Concurrency** | `REG-E1` – `REG-E5` | Multi-room `[3, 5]` atomic rollback; 5-thread `Barrier` race (`1` win, `4` conflicts, `0` deadlocks); reversed `[3, 12]` vs `[12, 3]` (`1` win, `1` conflict, `0` deadlocks); concurrent `sp_update_booking_status` + `sp_allocate_booking_room` (`0` deadlocks); concurrent 2-thread payment race (`1` win, `1` blocked, `0` deadlocks) | **5 / 5 PASS** |
| **Views, Queries & Reports** | `REG-Q1` – `REG-R4` | `vw_customer_bill` (`0` mismatches), `vw_booking_invoice_summary` (`0` mismatches), `04_assignment_queries.sql` & `05_reporting_queries.sql` (`EXIT=0`), seasonal room rate (`3000.00`), `room_pricing_history` audit, un-cancel overlap block, `sp_get_available_rooms` exact 7 rooms | **6 / 6 PASS** |

---

## 6. Stage 4 Historical File Integrity Note & Final Verdict

- **Stage 1 Legacy SQL Preserved:** `schema.sql`, `data.sql`, `logic.sql`, `reporting_queries.sql`, and `hotel_management_sys_ER_stage1.png` remain byte-for-byte identical to the original baseline.
- **Synchronized Deliverables:** Root `README.md`, root `hotel_management_sys_ER.png`, and all artifacts inside `final_project/` are synchronized and verified on MySQL `8.0.46`.

**Final Verdict: PASS — Verified & Ready for Academic Demonstration / Viva.**
