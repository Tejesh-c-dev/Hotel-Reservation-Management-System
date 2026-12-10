# Verification & Validation Report — Hotel Reservation Management System

**Date:** 2026-12-10  
**Target Stack:** MySQL `8.0.46` (`hms-mysql8` on `127.0.0.1:3307`) • FastAPI (`uvicorn` on `127.0.0.1:8000`) • Vanilla HTML/CSS/ES6 JS (`app/static/`)  
**Overall Result:** **PASS** (All MySQL regression, API integration, and live Chrome E2E browser checks passed; 4 UI issues discovered during browser testing were fixed and re-verified, and clean `03_data.sql` seed state was restored.)

---

## 1. Scope & Baseline Verification

Verification was executed against the full-stack application implementation plan and the preserved DBMS deliverable in `final_project/`:
- **Database Preservation (`git diff --stat`):** Zero modifications to any tracked files in `final_project/` (`01_schema.sql`, `02_logic.sql`, `03_data.sql`, `04_assignment_queries.sql`, `05_reporting_queries.sql`, `tests/run_mysql_regression.py`) or preserved Stage 1 root SQL scripts.
- **Note on Workspace PDF:** `DBMS-ABL-1-ABL-2-2026-27.pdf` in the repository root is `0` bytes, so verification targeted the agreed full-stack implementation plan and `final_project/` MySQL specification.

---

## 2. Automated Database & Backend Verification

### 2.1 MySQL 8.0.46 Regression & Concurrency Suite
- **Command:** `python .\final_project\tests\run_mysql_regression.py --docker-container hms-mysql8`
- **Result:** **55/55 checks passed, 0 failed** (`44.14s`)
- **Key Validations Covered:**
  - Clean 5-script deployment (`01_schema.sql` → `05_reporting_queries.sql`) producing `20` base tables, `3` views, `7` stored procedures, `11` triggers, `20` PKs, `20` FKs, `11` UNIQUEs, and `17` CHECK constraints.
  - Idempotent `03_data.sql` reload without duplicate audit log rows (`room_status_logs = 6`, `employee_activity_logs = 8`, `room_pricing_history = 4`).
  - Constraint & overnight rules (`chk_bookings_dates`, `sp_create_reservation`, `sp_get_available_rooms`, `trg_bookings_bu_validate_dates`).
  - Historical rate snapshot immutability (`booked_price_per_night`, `booking_services.booked_price`), seasonal rate resolution (`sp_resolve_room_rate`), and lifecycle FSM (`booked → checked-in → checked-out`).
  - Payment overpayment / cancelled-booking guards (`trg_payments_bi_validate`), seasonal window overlap guards, and settlement-checked archival (`sp_archive_booking`).
  - Concurrency & deadlock prevention (`0` deadlocks across multi-thread room races, reversed `[3, 12]` vs `[12, 3]` lock ordering, concurrent status/allocation, and concurrent payment races).
  - View parity (`vw_customer_bill` and `vw_booking_invoice_summary`, `0` mismatches).

### 2.2 SQL Catalog Execution Parity (`app/queries_catalog.py`)
- Executed all **11 Assignment/Bonus queries (`Q1`–`Q10`, `BONUS`)** and all **11 Reporting queries (`R1`–`R11`, 12 result sets including `R11A` and `R11B`)** directly against live MySQL `8.0.46`:
  - `Q1` (`Double Deluxe`): `2` rows (`201`, `204`); `Q2`: `13` rows; `Q3`: `4` rows; `Q4`: `4` rows; `Q5`: `18` rows; `Q6`: `3` rows (`103`, `303`, `402`); `Q7`: `2` rows (tied customers `1` & `2` at `64100.0`); `Q8`: `7` rows; `Q9`: `5` rows; `Q10`: `8` rows; `BONUS`: `7` rows.
  - `R1` (`4` rows), `R2` (`12` rows), `R3` (`6` rows), `R4` (`13` rows), `R5` (`6` rows), `R6` (`3` rows), `R7` (`5` rows), `R8` (`4` rows), `R9` (`6` rows), `R10` (`1` row), `R11A` (`2` rows), `R11B` (`4` rows).

### 2.3 FastAPI Integration Suite (`app/tests/test_api.py`)
- **Command:** `python -m pytest app/tests/test_api.py -v`
- **Result:** **6/6 tests passed** (`7.76s`) after all fixes:
  1. `test_health_reports_preserved_schema_objects` — Verifies MySQL `8.0.46`, `20` tables, `3` views, `7` procedures, `11` triggers.
  2. `test_meta_and_bookings_loaded` — Verifies `8` customers, `12` rooms, `4` room types, `6` employees, `4` services, `13` bookings.
  3. `test_all_assignment_queries_and_bonus` — Verifies `Q1`–`Q10` (including parameterized `Q1`) and `BONUS`.
  4. `test_all_reporting_queries` — Verifies `R1`–`R11` (including dual `R11A`/`R11B` result sets).
  5. `test_live_procedures_and_triggers_lifecycle` — Verifies `sp_get_available_rooms`, maintenance rejection (`HTTP 400`), multi-room `sp_create_reservation`, overlap conflict rejection (`HTTP 400`), `booking_services`, invoice sync, overpayment rejection (`HTTP 400`), exact payment, invalid transition guard (`booked -> checked-out`), `checked-in -> checked-out`, `sp_archive_booking` purge, and `/api/audit-logs`.
  6. `test_room_allocation_status_and_error_guards` *(added during validation)* — Verifies same-day availability rejection (`HTTP 400`), `404` responses on unknown `Q99`/`R99`/booking ID, `sp_allocate_booking_room` success + maintenance rejection, `cancelled` booking transition, and `sp_update_room_status` active-stay protection + valid status toggling.

---

## 3. Live Browser End-to-End Verification (`http://127.0.0.1:8000`)

Executed in Google Chrome via Chrome DevTools MCP across desktop (`1440×900`) and mobile (`390×844`) viewports:

| Area | Checks Verified | Status |
|---|---|---|
| **Tab 1: Overview & Rooms** | DB telemetry pill (`MySQL 8.0.46 • 20 tables • 3 views • 7 procs • 11 triggers`), 4 KPI cards (`12 Rooms`, `13` bookings, `₹2,70,400.00` billed, `₹80,900.00` outstanding), 12 room cards, status/floor filters, occupancy visual bars, `vw_room_occupancy_summary` table | **PASS** (after fix) |
| **Tab 2: Assignment Queries** | `Q1` default (`201`, `204`) & live parameter switch (`Presidential Suite` → `402`), `Q7`, `Q10`, `BONUS` (`7` rooms), collapsible SQL source + Copy button | **PASS** |
| **Tab 3: Reports (`R1`–`R11`)** | `R1`, `R2` (recursive CTE), `R4` (billing audit), and `R11` dual tables (`11A` + `11B`) + SQL source | **PASS** |
| **Tab 4: Live Operations** | `sp_get_available_rooms`, maintenance rejection banner (`Room 203`), multi-room reservation creation (`#15`, Rooms `103` & `402`), overlap rejection banner, Manage modal (`booking_services`, invoice sync, overpayment rejection on `999999`, exact payment `₹29,200.00`), `Check-In` → `Check-Out`, `Archive & Purge`, `Bookings Ledger` layout | **PASS** (after fix) |
| **Audit Logs, Theme & Mobile** | 3 Audit Log tabs (`Employee Activity Logs`, `Room Status Logs`, `Room Pricing History`), Light/Dark theme toggle, `390×844` mobile sidebar drawer & responsive cards | **PASS** |
| **Console, Network & DevTools** | 0 JS errors, 0 unexpected 4xx/5xx responses (no `/favicon.ico` 404), 0 DevTools accessibility issues | **PASS** (after fix) |

---

## 4. Issues Discovered & Resolved During Validation

1. **Blank Room Type Labels on Overview Visual Bars (`app/static/app.js`):**
   - *Cause:* `renderOccupancyVisuals` referenced `row.type_name`, while `vw_room_occupancy_summary` returns `room_type`.
   - *Fix:* Updated to `row.room_type ?? row.type_name` in both card headers and `aria-label` attributes; verified all 4 room type labels render in Chrome.
2. **Desktop Table Horizontal Clipping at `1440×900` (`app/static/styles.css`):**
   - *Cause:* `white-space: nowrap` on `th`/`td` and `flex-wrap: nowrap` on `.action-group` caused `vw_room_occupancy_summary` (`live_occupancy_pct`) and `Bookings Ledger` (`Manage` button on 3-button `booked` rows) to clip on the right edge at `1440×900`.
   - *Fix:* Allowed wrapping in `th`/`td` (preserving `nowrap` on `.num` cells) and set `.action-group` to `flex-wrap: wrap` with compact `#bookings-table` button sizing; re-verified zero right-edge clipping in Chrome.
3. **Missing Favicon `404` (`app/static/index.html`):**
   - *Cause:* Browser requested `/favicon.ico` and received `404 Not Found`.
   - *Fix:* Added an inline SVG `<link rel="icon">` in `app/static/index.html`; re-verified 14/14 network requests return `200`.
4. **DevTools Form Field Warnings (`app/static/index.html`, `app/static/app.js`):**
   - *Cause:* Dynamically rendered `.room-status-select`, room checkboxes, and modal form inputs lacked `id` and/or `name` attributes (`168` DevTools warnings).
   - *Fix:* Added unique `id` and `name` attributes across dynamic and static form controls; re-verified `0` DevTools issues.
5. **API Test Coverage Gap (`app/tests/test_api.py`):**
   - *Fix:* Added `test_room_allocation_status_and_error_guards` covering `sp_allocate_booking_room`, `sp_update_room_status`, `cancelled` transition, same-day availability guard, and `404` handling.

---

## 5. Post-Verification State

- **Clean Seed Restored:** Verified `GET /api/health` and `GET /api/meta` after final test run (`8` customers, `12` rooms, `4` room types, `6` employees, `4` services, `13` bookings, `₹270,400.00` billed, `₹189,500.00` collected, `₹80,900.00` outstanding).
- **Live Services Running:** `hms-mysql8` (`127.0.0.1:3307`) and FastAPI `uvicorn` (`http://127.0.0.1:8000`) are active and ready for demonstration.
