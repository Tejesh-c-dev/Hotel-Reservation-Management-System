# Hotel Reservation Management System — Final DBMS ABL Project Report

> **Course Deliverable:** Database Management Systems (DBMS) — Activity-Based Learning (ABL) Final Report  
> **Target RDBMS:** MySQL 8.x (Verified Live on MySQL `8.0.46`, `InnoDB`, `utf8mb4`, `utf8mb4_unicode_ci`)  
> **Database Schema:** `hotel_reservation_system` (20 Normalized Tables, 3 Views, 7 Stored Procedures, 11 Triggers)  
> **Deliverables Location:** `final_project/` (sole authoritative implementation; Stage 1 root SQL scripts and `hotel_management_sys_ER_stage1.png` preserved separately as historical artifacts, while root `README.md` and `hotel_management_sys_ER.png` are synchronized with `final_project/`)

---

## 1. Introduction

Modern hospitality operations depend on reliable relational databases to coordinate room inventory, guest profiles, multi-room reservations, ancillary services, invoicing, partial payments, and operational audit trails. A Hotel Reservation Management System must ensure that no two active reservations occupy the same room during overlapping intervals, preserve historical room rates even when catalog tariffs change, isolate financial settlement calculations from multi-row join inflation, and maintain complete auditability across room status transitions and archived stays.

This project designs, normalizes, implements, and integration-tests a production-oriented **Hotel Reservation Management System (`hotel_reservation_system`)** in **MySQL 8.x** (`InnoDB`, `utf8mb4`). Building upon the baseline 16-table concept in the Stage 1 prototype, the refined system inside `final_project/` expands and normalizes the schema to **20 tables**, implements concurrency-safe stored procedures and defense-in-depth triggers in `02_logic.sql`, loads deterministic and dynamic seed data in `03_data.sql`, answers all mandatory and bonus DBMS assignment queries in `04_assignment_queries.sql`, provides 11 operational and analytical reports in `05_reporting_queries.sql`, and passes **55 automated regression & concurrency checks** (`tests/run_mysql_regression.py`) against a live MySQL `8.0.46` server following final engineering audit closure.

---

## 2. Problem Statement

Hospitality reservation schemas commonly suffer from six structural and operational flaws when left unnormalized or unprotected by transactional logic:

1. **Single-Room-Per-Booking Bottleneck:** Modeling `room_id` directly inside `bookings` prevents a single reservation from accommodating multiple rooms (e.g., family or group bookings) without duplicating customer, payment, and invoice headers.
2. **1NF & 3NF Violations:** Storing comma-separated `amenities` inside `room_types`, duplicating `price_category` on `rooms`, or keeping redundant derived columns (`no_of_rooms`, `total_bookings`) causes update anomalies and data drift.
3. **Retroactive Billing Corruption:** Calculating reservation bills from current `room_types.price_per_night` retroactively alters historical invoices whenever standard room rates change.
4. **Booking Service Key Restriction:** Defining `UNIQUE (booking_id, service_id)` prevents a guest from ordering the same add-on service (such as `Breakfast Buffet`) on multiple days of a multi-night stay.
5. **Double-Booking & Race Conditions:** Without InnoDB row-level locking (`FOR UPDATE`) and trigger-enforced overlap validation (`existing.check_in < requested_check_out AND existing.check_out > requested_check_in`), concurrent reservation attempts or direct DML writes can double-book rooms.
6. **Cartesian Join Fan-Out in Billing:** Joining `bookings`, `invoices`, and `payments` directly in a single query multiplies `invoices.total_amount` by the number of payment rows, inflating customer billing totals.

---

## 3. Project Objectives

1. Design a **20-table relational database** normalized through **1NF, 2NF, 3NF, and BCNF** with clear separation between core operational tables, 1NF normalization lookup/junction tables, and supplementary/audit/archive tables.
2. Enforce strict relational, domain, and uniqueness integrity using **20 foreign keys**, **20 primary keys**, **11 unique constraints**, and **17 check constraints** in MySQL 8.x (`InnoDB`).
3. Implement **automatic historical rate & service price snapshots** (`booking_rooms.booked_price_per_night` supporting `seasonal_pricing`, and `booking_services.booked_price` freezing `services.service_price`) with immutability on completed/cancelled bookings.
4. Provide **concurrency-safe, deadlock-free multi-room reservations** (`sp_create_reservation`), room allocation (`sp_allocate_booking_room`), status transitions (`sp_update_booking_status`, `sp_update_room_status`), and decoupled archival (`sp_archive_booking`).
5. Implement **fan-out-safe views** (`vw_customer_bill`, `vw_booking_invoice_summary`, `vw_room_occupancy_summary`), all **10 mandatory assignment queries + Bonus availability query**, and **11 occupancy, billing, and operational reports**.
6. Validate every SQL script, constraint, trigger, stored procedure, concurrent race condition, and report against a **live MySQL 8.0.46 server**.

---

## 4. Functional Requirements

| ID | Requirement Area | Implemented Capability |
|---|---|---|
| `FR-01` | Guest & Staff Management | Store unique guest identity proofs (`id_proof_type`, `id_proof_number`), emails, and employee roles/shifts (`employees`). |
| `FR-02` | Normalized Room Catalog | Categorize rooms by `room_types`, normalize amenities via `amenities` and `room_type_amenities`, and track room floor/capacity/status. |
| `FR-03` | Multi-Room Reservations | Support 1-to-many room allocations per booking via `booking_rooms` with atomic transaction rollback if any room is unavailable. |
| `FR-04` | Historical & Seasonal Rate Snapshot | Auto-resolve nightly rates from `seasonal_pricing` (by `type_id` and `DATE(check_in)`) or `room_types.price_per_night` into `booking_rooms.booked_price_per_night`, and service unit prices into `booking_services.booked_price`. |
| `FR-05` | Overnight Stay & Overlap Prevention | Enforce minimum 1-night stay (`DATEDIFF(check_out, check_in) >= 1`) and reject overlapping non-cancelled stays across stored procedures and direct DML triggers while permitting same-day turnover. |
| `FR-06` | Multi-Date Service Billing | Allow repeat add-on services per booking across distinct dates using composite PK `(booking_id, service_id, service_date)`. |
| `FR-07` | Invoicing & Partial Payments | Enforce `1 : 0..1` booking-to-invoice cardinality and support multiple partial payments per booking across 5 payment methods. |
| `FR-08` | Audit Logging & Room Sync | Automatically sync `rooms.current_status` on check-in/check-out/cancellation and log changes to `room_status_logs`, `employee_activity_logs`, and `room_pricing_history`. |
| `FR-09` | Decoupled Booking Archival | Archive `checked-out` or `cancelled` bookings (header + multi-room rate snapshots) into `booking_history` and `booking_history_rooms`, with optional settlement-checked live purge. |
| `FR-10` | Analytical & Assignment Reporting | Support `Q1`–`Q10`, date-window availability (`BONUS QUERY` / `sp_get_available_rooms`), and 11 occupancy, financial, service, staff, feedback, and archive reports. |

---

## 5. Database Specification

| Parameter | Specification |
|---|---|
| **RDBMS Engine** | MySQL `8.0.46` (Community Server) |
| **Storage Engine** | `InnoDB` (ACID transactions, row-level locking, FK enforcement) |
| **Database Name** | `hotel_reservation_system` |
| **Character Set / Collation** | `utf8mb4` / `utf8mb4_unicode_ci` |
| **SQL Mode** | `ONLY_FULL_GROUP_BY,STRICT_TRANS_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION` |
| **Binary Logging Tested** | `@@log_bin = 1`, `@@log_bin_trust_function_creators = 0` |
| **Schema Objects** | `20` Base Tables, `3` Views, `7` Stored Procedures, `11` Triggers |
| **Constraint Totals** | `20` Primary Keys, `20` Foreign Keys, `11` Unique Keys, `17` Check Constraints |

---

## 6. All 20 Database Tables

The schema organizes all 20 tables into three functional layers, following `lowercase_snake_case_plural` naming for countable entities and preserving mass-noun exceptions (`customer_feedback`, `seasonal_pricing`, `room_pricing_history`, `booking_history`):

| # | Table Name | Layer | Purpose |
|---|---|---|---|
| 1 | `customers` | Core | Registered customers, contact details, unique email & ID proof |
| 2 | `room_types` | Core | Room categories, current standard `price_per_night`, `price_category` |
| 3 | `rooms` | Core | Physical room inventory (`room_number`, `floor`, `capacity`, `current_status`) |
| 4 | `employees` | Core | Hotel staff profiles (`role`, `shift`, contact details) |
| 5 | `bookings` | Core | Reservation headers (`customer_id`, `employee_id`, `check_in`, `check_out`, `status`) |
| 6 | `booking_rooms` | Core | M:N booking-to-room allocations + frozen `booked_price_per_night` snapshot |
| 7 | `services` | Core | Catalog of hotel add-on services and unit prices |
| 8 | `booking_services` | Core | Multi-date service consumption per booking `(booking_id, service_id, service_date)` + frozen `booked_price` snapshot |
| 9 | `invoices` | Core | One-to-zero-or-one consolidated billing header per booking |
| 10 | `payments` | Core | Individual full or partial payments per booking and method |
| 11 | `amenities` | 1NF Normalization | Lookup table of atomic room amenities (`Smart TV`, `Jacuzzi`, etc.) |
| 12 | `room_type_amenities` | 1NF Normalization | M:N junction linking `room_types` to `amenities` |
| 13 | `booking_guests` | Supplementary | Accompanying guest roster and ID proofs per booking |
| 14 | `customer_feedback` | Supplementary | Post-stay rating (`1`–`5`) and comments (`1 : 0..1` per booking) |
| 15 | `room_status_logs` | Supplementary (Audit) | Historical transitions of `rooms.current_status` |
| 16 | `employee_activity_logs` | Supplementary (Audit) | Staff operational actions (`Check-In`, `Check-Out`, `Room Assignment`, etc.) |
| 17 | `seasonal_pricing` | Supplementary | Date-window seasonal nightly rate overrides per `room_types` |
| 18 | `room_pricing_history` | Supplementary (Audit) | Historical audit trail of `room_types.price_per_night` updates |
| 19 | `booking_history` | Supplementary (Archive) | Decoupled archive header preserving settled/cancelled booking metadata |
| 20 | `booking_history_rooms` | Supplementary (Archive) | Decoupled archive child rows preserving multi-room + nightly rate snapshots |

---

## 7. Core Entities and Attributes

1. **`CUSTOMER` (`customers`):** `customer_id` (PK), `full_name`, `contact_number`, `email` (UQ), `id_proof_type` (`ENUM`), `id_proof_number`, `registration_date`.
2. **`ROOM_TYPE` (`room_types`):** `type_id` (PK), `type_name` (UQ), `price_per_night` (`> 0`), `price_category` (`ENUM`), `description`.
3. **`ROOM` (`rooms`):** `room_id` (PK), `room_number` (UQ), `type_id` (FK), `capacity` (`> 0`), `floor` (`>= 0`), `current_status` (`available`, `occupied`, `maintenance`, `reserved`).
4. **`EMPLOYEE` (`employees`):** `employee_id` (PK), `full_name`, `role` (`ENUM`), `shift` (`ENUM`), `contact_number`, `email` (UQ).
5. **`BOOKING` (`bookings`):** `booking_id` (PK), `customer_id` (FK), `employee_id` (FK), `check_in`, `check_out` (`> check_in` and `DATEDIFF >= 1`), `booking_date`, `status` (`booked`, `checked-in`, `checked-out`, `cancelled`).
6. **`BOOKING_ROOM` (`booking_rooms`):** `booking_id` (PK, FK), `room_id` (PK, FK), `booked_price_per_night` (`> 0`, `DEFAULT 0.00` trigger sentinel).
7. **`SERVICE` (`services`):** `service_id` (PK), `service_name` (UQ), `service_description`, `service_price` (`>= 0`).
8. **`BOOKING_SERVICE` (`booking_services`):** `booking_id` (PK, FK), `service_id` (PK, FK), `service_date` (PK), `quantity` (`> 0`), `booked_price` (`>= 0`, `DEFAULT -0.01` trigger sentinel).
9. **`INVOICE` (`invoices`):** `invoice_id` (PK), `booking_id` (FK, UQ), `invoice_date`, `total_amount` (`>= 0`).
10. **`PAYMENT` (`payments`):** `payment_id` (PK), `booking_id` (FK), `amount` (`> 0`), `payment_method` (`Cash`, `Debit Card`, `Credit Card`, `UPI`, `Netbanking`), `payment_date`.

---

## 8. ER Diagram and Relationship Cardinalities

Visual ER Diagram (all 20 tables, synchronized with `01_schema.sql`): ![Synchronized 20-Table ER Diagram](docs/hotel_reservation_system_ER.png)

### 8.1 Core vs. Normalization vs. Supplementary Entity Boundary

```mermaid
flowchart LR
    subgraph CORE["Core Operational Entities (10)"]
        direction TB
        C_CUST["CUSTOMER (customers)"]
        C_RT["ROOM_TYPE (room_types)"]
        C_RM["ROOM (rooms)"]
        C_EMP["EMPLOYEE (employees)"]
        C_BK["BOOKING (bookings)"]
        C_BR["BOOKING_ROOM (booking_rooms)"]
        C_SVC["SERVICE (services)"]
        C_BS["BOOKING_SERVICE (booking_services)"]
        C_INV["INVOICE (invoices)"]
        C_PAY["PAYMENT (payments)"]
    end

    subgraph NORM["1NF Normalization Entities (2)"]
        direction TB
        N_AM["AMENITY (amenities)"]
        N_RTA["ROOM_TYPE_AMENITY (room_type_amenities)"]
    end

    subgraph SUPP["Supplementary, Audit & Archive Entities (8)"]
        direction TB
        S_BG["BOOKING_GUEST (booking_guests)"]
        S_CF["CUSTOMER_FEEDBACK (customer_feedback)"]
        S_RSL["ROOM_STATUS_LOG (room_status_logs)"]
        S_EAL["EMPLOYEE_ACTIVITY_LOG (employee_activity_logs)"]
        S_SP["SEASONAL_PRICING (seasonal_pricing)"]
        S_RPH["ROOM_PRICING_HISTORY (room_pricing_history)"]
        S_BH["BOOKING_HISTORY (booking_history - decoupled)"]
        S_BHR["BOOKING_HISTORY_ROOM (booking_history_rooms - decoupled)"]
    end

    C_RT --> N_RTA
    N_AM --> N_RTA
    C_BK --> S_BG
    C_BK --> S_CF
    C_RM --> S_RSL
    C_EMP --> S_EAL
    C_BK -. "optional ref" .-> S_EAL
    C_RT --> S_SP
    C_RT --> S_RPH
    C_EMP -. "optional ref" .-> S_RPH
    C_BK -. "sp_archive_booking" .-> S_BH
    S_BH --> S_BHR
```

### 8.2 Complete 20-Entity ER Diagram

```mermaid
erDiagram
    CUSTOMER ||--o{ BOOKING : "places"
    EMPLOYEE ||--o{ BOOKING : "handles"
    BOOKING ||--|{ BOOKING_ROOM : "reserves"
    ROOM ||--o{ BOOKING_ROOM : "assigned_in"
    ROOM_TYPE ||--o{ ROOM : "categorizes"
    ROOM_TYPE ||--o{ ROOM_TYPE_AMENITY : "includes"
    AMENITY ||--o{ ROOM_TYPE_AMENITY : "offered_in"
    BOOKING ||--o{ BOOKING_SERVICE : "requests"
    SERVICE ||--o{ BOOKING_SERVICE : "billed_in"
    BOOKING ||--o| INVOICE : "generates"
    BOOKING ||--o{ PAYMENT : "receives"

    BOOKING ||--o{ BOOKING_GUEST : "accommodates"
    BOOKING ||--o| CUSTOMER_FEEDBACK : "reviewed_by"
    ROOM ||--o{ ROOM_STATUS_LOG : "tracks_status"
    EMPLOYEE ||--o{ EMPLOYEE_ACTIVITY_LOG : "performs"
    BOOKING |o--o{ EMPLOYEE_ACTIVITY_LOG : "referenced_in"
    ROOM_TYPE ||--o{ SEASONAL_PRICING : "has_season_rate"
    ROOM_TYPE ||--o{ ROOM_PRICING_HISTORY : "logs_price_change"
    EMPLOYEE |o--o{ ROOM_PRICING_HISTORY : "updated_by"
    BOOKING_HISTORY ||--|{ BOOKING_HISTORY_ROOM : "archives_rooms"

    CUSTOMER {
        INT customer_id PK
        VARCHAR full_name
        VARCHAR contact_number
        VARCHAR email UK
        ENUM id_proof_type
        VARCHAR id_proof_number
        DATETIME registration_date
    }
    ROOM_TYPE {
        INT type_id PK
        VARCHAR type_name UK
        DECIMAL price_per_night
        ENUM price_category
        TEXT description
    }
    AMENITY {
        INT amenity_id PK
        VARCHAR amenity_name UK
    }
    ROOM_TYPE_AMENITY {
        INT type_id PK,FK
        INT amenity_id PK,FK
    }
    ROOM {
        INT room_id PK
        VARCHAR room_number UK
        INT type_id FK
        INT capacity
        INT floor
        ENUM current_status
    }
    EMPLOYEE {
        INT employee_id PK
        VARCHAR full_name
        ENUM role
        ENUM shift
        VARCHAR contact_number
        VARCHAR email UK
    }
    BOOKING {
        INT booking_id PK
        INT customer_id FK
        INT employee_id FK
        DATETIME check_in
        DATETIME check_out
        DATETIME booking_date
        ENUM status
    }
    BOOKING_ROOM {
        INT booking_id PK,FK
        INT room_id PK,FK
        DECIMAL booked_price_per_night
    }
    SERVICE {
        INT service_id PK
        VARCHAR service_name UK
        TEXT service_description
        DECIMAL service_price
    }
    BOOKING_SERVICE {
        INT booking_id PK,FK
        INT service_id PK,FK
        DATE service_date PK
        INT quantity
        DECIMAL booked_price
    }
    INVOICE {
        INT invoice_id PK
        INT booking_id FK,UK
        DATETIME invoice_date
        DECIMAL total_amount
    }
    PAYMENT {
        INT payment_id PK
        INT booking_id FK
        DECIMAL amount
        ENUM payment_method
        DATETIME payment_date
    }
    BOOKING_GUEST {
        INT guest_id PK
        INT booking_id FK
        VARCHAR guest_name
        ENUM guest_id_proof_type
        VARCHAR guest_id_proof_number
    }
    CUSTOMER_FEEDBACK {
        INT feedback_id PK
        INT booking_id FK,UK
        INT rating
        TEXT comments
        DATETIME feedback_date
    }
    ROOM_STATUS_LOG {
        INT log_id PK
        INT room_id FK
        ENUM previous_status
        ENUM new_status
        DATETIME changed_at
    }
    EMPLOYEE_ACTIVITY_LOG {
        INT log_id PK
        INT employee_id FK
        INT booking_id FK
        ENUM action_type
        TEXT action_details
        DATETIME action_time
    }
    SEASONAL_PRICING {
        INT season_id PK
        VARCHAR season_name
        INT type_id FK
        DATE start_date
        DATE end_date
        DECIMAL season_price
    }
    ROOM_PRICING_HISTORY {
        INT history_id PK
        INT type_id FK
        INT changed_by FK
        DECIMAL old_price
        DECIMAL new_price
        DATETIME changed_at
    }
    BOOKING_HISTORY {
        INT history_id PK
        INT booking_id UK
        INT customer_id
        VARCHAR customer_name_snapshot
        INT employee_id
        DATETIME check_in
        DATETIME check_out
        ENUM status
        DECIMAL total_billed_amount
        DATETIME archived_at
    }
    BOOKING_HISTORY_ROOM {
        INT history_room_id PK
        INT history_id FK
        INT room_id
        VARCHAR room_number_snapshot
        VARCHAR type_name_snapshot
        DECIMAL booked_price_per_night
    }
```

### 8.3 Relationship Cardinalities

- `CUSTOMER` **1 : N** `BOOKING` (one customer can place many bookings)
- `EMPLOYEE` **1 : N** `BOOKING` (one employee handles many bookings)
- `BOOKING` **M : N** `ROOM` resolved via `BOOKING_ROOM` (`1 : N` from `BOOKING`, `1 : N` from `ROOM`)
- `ROOM_TYPE` **1 : N** `ROOM` (each room belongs to exactly one room type)
- `ROOM_TYPE` **M : N** `AMENITY` resolved via `ROOM_TYPE_AMENITY`
- `BOOKING` **M : N (temporal)** `SERVICE` resolved via `BOOKING_SERVICE` (composite PK with `service_date`)
- `BOOKING` **1 : 0..1** `INVOICE` (at most one invoice per booking via `UNIQUE(booking_id)`)
- `BOOKING` **1 : N** `PAYMENT` (zero, one, or multiple partial payments per booking)
- `BOOKING` **1 : N** `BOOKING_GUEST` and **1 : 0..1** `CUSTOMER_FEEDBACK`
- `ROOM` **1 : N** `ROOM_STATUS_LOG`
- `EMPLOYEE` **1 : N** `EMPLOYEE_ACTIVITY_LOG` and `BOOKING` **0..1 : N** `EMPLOYEE_ACTIVITY_LOG`
- `ROOM_TYPE` **1 : N** `SEASONAL_PRICING` and **1 : N** `ROOM_PRICING_HISTORY` (`EMPLOYEE` **0..1 : N** `ROOM_PRICING_HISTORY`)
- `BOOKING_HISTORY` **1 : N** `BOOKING_HISTORY_ROOM` (decoupled archive boundary)

---

## 9. Participation Constraints

| Relationship | Parent Participation | Child Participation | Enforcement in Schema / Logic |
|---|---|---|---|
| `CUSTOMER` — `BOOKING` | Partial (`0..N`, e.g., archived-only Customer 8) | Total (`1..1`, `customer_id NOT NULL`) | `fk_bookings_customer` (`ON DELETE RESTRICT`) |
| `EMPLOYEE` — `BOOKING` | Partial (`0..N`, non-reception roles) | Total (`1..1`, `employee_id NOT NULL`) | `fk_bookings_employee` (`ON DELETE RESTRICT`) |
| `ROOM_TYPE` — `ROOM` | Partial (`0..N`) | Total (`1..1`, `type_id NOT NULL`) | `fk_rooms_room_type` (`ON DELETE RESTRICT`) |
| `BOOKING` — `BOOKING_ROOM` | Total in business workflow (`sp_create_reservation` inserts >=1 room) | Total (`1..1`, `booking_id NOT NULL`) | `PRIMARY KEY (booking_id, room_id)`, `fk_booking_rooms_booking` (`CASCADE`) |
| `ROOM` — `BOOKING_ROOM` | Partial (`0..N`, rooms `103`, `303`, `402` never booked) | Total (`1..1`, `room_id NOT NULL`) | `fk_booking_rooms_room` (`ON DELETE RESTRICT`) |
| `BOOKING` — `INVOICE` | Partial (`0..1`, early cancellation Booking 6 has no invoice) | Total (`1..1`, `booking_id NOT NULL UNIQUE`) | `uq_invoices_booking` + `fk_invoices_booking` (`RESTRICT`) |
| `BOOKING` — `PAYMENT` | Partial (`0..N`, Booking 6 has 0 payments) | Total (`1..1`, `booking_id NOT NULL`) | `fk_payments_booking` (`ON DELETE RESTRICT`) |
| `BOOKING` — `CUSTOMER_FEEDBACK` | Partial (`0..1`) | Total (`1..1`, `booking_id NOT NULL UNIQUE`) | `uq_customer_feedback_booking` + `fk_customer_feedback_booking` (`CASCADE`) |
| `BOOKING` — `EMPLOYEE_ACTIVITY_LOG` | Partial (`0..N`) | Partial (`0..1`, `booking_id NULL` for maintenance logs or purged bookings) | `fk_emp_activity_logs_booking` (`ON DELETE SET NULL`) |
| `EMPLOYEE` — `ROOM_PRICING_HISTORY` | Partial (`0..N`) | Partial (`0..1`, `changed_by NULL`) | `fk_room_pricing_history_emp` (`ON DELETE SET NULL`) |
| `BOOKING_HISTORY` — `BOOKING_HISTORY_ROOM` | Total when archived via `sp_archive_booking` (for stays with rooms) | Total (`1..1`, `history_id NOT NULL`) | `fk_booking_history_rooms_header` (`ON DELETE CASCADE`) |

---

## 10. Relational Schema

Primary keys are in **bold**; foreign keys carry `*`; unique keys carry `[UQ]`:

1. `customers` (**`customer_id`**, `full_name`, `contact_number`, `email` [UQ], `id_proof_type`, `id_proof_number`, `registration_date`) — `uq_customers_id_proof (id_proof_type, id_proof_number)`
2. `room_types` (**`type_id`**, `type_name` [UQ], `price_per_night`, `price_category`, `description`)
3. `amenities` (**`amenity_id`**, `amenity_name` [UQ])
4. `room_type_amenities` (**`type_id`***, **`amenity_id`***)
5. `rooms` (**`room_id`**, `room_number` [UQ], `type_id`*, `capacity`, `floor`, `current_status`)
6. `employees` (**`employee_id`**, `full_name`, `role`, `shift`, `contact_number`, `email` [UQ])
7. `services` (**`service_id`**, `service_name` [UQ], `service_description`, `service_price`)
8. `bookings` (**`booking_id`**, `customer_id`*, `employee_id`*, `check_in`, `check_out`, `booking_date`, `status`)
9. `booking_rooms` (**`booking_id`***, **`room_id`***, `booked_price_per_night`)
10. `booking_services` (**`booking_id`***, **`service_id`***, **`service_date`**, `quantity`, `booked_price`)
11. `invoices` (**`invoice_id`**, `booking_id`* [UQ], `invoice_date`, `total_amount`)
12. `payments` (**`payment_id`**, `booking_id`*, `amount`, `payment_method`, `payment_date`)
13. `booking_guests` (**`guest_id`**, `booking_id`*, `guest_name`, `guest_id_proof_type`, `guest_id_proof_number`)
14. `customer_feedback` (**`feedback_id`**, `booking_id`* [UQ], `rating`, `comments`, `feedback_date`)
15. `room_status_logs` (**`log_id`**, `room_id`*, `previous_status`, `new_status`, `changed_at`)
16. `employee_activity_logs` (**`log_id`**, `employee_id`*, `booking_id`*, `action_type`, `action_details`, `action_time`)
17. `seasonal_pricing` (**`season_id`**, `season_name`, `type_id`*, `start_date`, `end_date`, `season_price`)
18. `room_pricing_history` (**`history_id`**, `type_id`*, `changed_by`*, `old_price`, `new_price`, `changed_at`)
19. `booking_history` (**`history_id`**, `booking_id` [UQ], `customer_id`, `customer_name_snapshot`, `employee_id`, `check_in`, `check_out`, `status`, `total_billed_amount`, `archived_at`)
20. `booking_history_rooms` (**`history_room_id`**, `history_id`*, `room_id`, `room_number_snapshot`, `type_name_snapshot`, `booked_price_per_night`) — `uq_booking_history_rooms_pair (history_id, room_id)`

---

## 11. Primary Keys and Foreign Keys

All **20 Primary Keys** and **20 Foreign Keys** implemented in [01_schema.sql](01_schema.sql) use `ON UPDATE CASCADE` and deliberate `ON DELETE` policies (`RESTRICT`, `CASCADE`, or `SET NULL`):

| Foreign Key Constraint | Child Table (`Column`) | Parent Table (`Column`) | `ON DELETE` | `ON UPDATE` |
|---|---|---|---|---|
| `fk_rta_room_type` | `room_type_amenities(type_id)` | `room_types(type_id)` | `CASCADE` | `CASCADE` |
| `fk_rta_amenity` | `room_type_amenities(amenity_id)` | `amenities(amenity_id)` | `RESTRICT` | `CASCADE` |
| `fk_rooms_room_type` | `rooms(type_id)` | `room_types(type_id)` | `RESTRICT` | `CASCADE` |
| `fk_bookings_customer` | `bookings(customer_id)` | `customers(customer_id)` | `RESTRICT` | `CASCADE` |
| `fk_bookings_employee` | `bookings(employee_id)` | `employees(employee_id)` | `RESTRICT` | `CASCADE` |
| `fk_booking_rooms_booking` | `booking_rooms(booking_id)` | `bookings(booking_id)` | `CASCADE` | `CASCADE` |
| `fk_booking_rooms_room` | `booking_rooms(room_id)` | `rooms(room_id)` | `RESTRICT` | `CASCADE` |
| `fk_booking_services_booking` | `booking_services(booking_id)` | `bookings(booking_id)` | `CASCADE` | `CASCADE` |
| `fk_booking_services_service` | `booking_services(service_id)` | `services(service_id)` | `RESTRICT` | `CASCADE` |
| `fk_invoices_booking` | `invoices(booking_id)` | `bookings(booking_id)` | `RESTRICT` | `CASCADE` |
| `fk_payments_booking` | `payments(booking_id)` | `bookings(booking_id)` | `RESTRICT` | `CASCADE` |
| `fk_booking_guests_booking` | `booking_guests(booking_id)` | `bookings(booking_id)` | `CASCADE` | `CASCADE` |
| `fk_customer_feedback_booking` | `customer_feedback(booking_id)` | `bookings(booking_id)` | `CASCADE` | `CASCADE` |
| `fk_room_status_logs_room` | `room_status_logs(room_id)` | `rooms(room_id)` | `CASCADE` | `CASCADE` |
| `fk_emp_activity_logs_employee` | `employee_activity_logs(employee_id)` | `employees(employee_id)` | `RESTRICT` | `CASCADE` |
| `fk_emp_activity_logs_booking` | `employee_activity_logs(booking_id)` | `bookings(booking_id)` | `SET NULL` | `CASCADE` |
| `fk_seasonal_pricing_room_type` | `seasonal_pricing(type_id)` | `room_types(type_id)` | `CASCADE` | `CASCADE` |
| `fk_room_pricing_history_type` | `room_pricing_history(type_id)` | `room_types(type_id)` | `CASCADE` | `CASCADE` |
| `fk_room_pricing_history_emp` | `room_pricing_history(changed_by)` | `employees(employee_id)` | `SET NULL` | `CASCADE` |
| `fk_booking_history_rooms_header` | `booking_history_rooms(history_id)` | `booking_history(history_id)` | `CASCADE` | `CASCADE` |

---

## 12. Normalization (1NF, 2NF and 3NF)

1. **First Normal Form (1NF — Atomic Attributes & No Repeating Groups):**
   - Eliminated multi-valued comma-separated `amenities` text in `room_types` by decomposing into `amenities` and `room_type_amenities`.
   - Eliminated single-room reservation limitation by decomposing `bookings` -> `booking_rooms` (and archive `booking_history` -> `booking_history_rooms`).
   - All columns across all 20 tables hold scalar, atomic values.

2. **Second Normal Form (2NF — No Partial Dependencies on Composite Keys):**
   - Three tables have composite primary keys:
     - `room_type_amenities(type_id, amenity_id)`: all-key relation (no non-key attributes).
     - `booking_rooms(booking_id, room_id, booked_price_per_night)`: `booked_price_per_night` depends functionally on the full `(booking_id, room_id)` allocation (because a booking can reserve rooms of different types or rates).
     - `booking_services(booking_id, service_id, service_date, quantity, booked_price)`: `quantity` and `booked_price` depend on the full composite key `(booking_id, service_id, service_date)`, allowing repeat requests of the same service across different stay dates.

3. **Third Normal Form (3NF — No Transitive Dependencies) & BCNF:**
   - Moved `price_category` out of `rooms` into `room_types`, eliminating the transitive dependency `room_id -> type_id -> price_category`.
   - Removed derived/aggregate columns `no_of_rooms` and `total_bookings` from `room_types` (computed dynamically via queries/views).
   - Frozen point-in-time values (`booking_rooms.booked_price_per_night`, `booking_services.booked_price`, `invoices.total_amount`, and archive snapshots in `booking_history` / `booking_history_rooms`) represent immutable historical facts rather than transitive dependencies on mutable catalog attributes.
   - All 20 tables also satisfy **BCNF**, as every non-trivial functional dependency determinant is a superkey (`PRIMARY KEY` or enforced `UNIQUE` key).

---

## 13. SQL Implementation

The implementation is cleanly modularized into five ordered scripts inside `final_project/`:

1. **[01_schema.sql](01_schema.sql):** Creates `hotel_reservation_system` (`utf8mb4_unicode_ci`), drops existing tables in reverse FK dependency order, and defines all 20 `InnoDB` tables with `PRIMARY KEY`, `FOREIGN KEY`, `UNIQUE`, `CHECK`, `ENUM`, and secondary performance indexes (`idx_bookings_dates_status`, `idx_rooms_type_status_num`, `idx_booking_rooms_room`, `idx_booking_services_service_date`, etc.).
2. **[02_logic.sql](02_logic.sql):** Defines 3 views, 7 stored procedures, and 11 triggers, along with deployment privilege notes (`CURRENT_USER` default `DEFINER` and `log_bin_trust_function_creators` / `Error 1418` avoidance via stored procedure rate resolution).
3. **[03_data.sql](03_data.sql):** Idempotently truncates all 20 tables (`FOREIGN_KEY_CHECKS = 0/1`) and seeds `8` customers, `4` room types, `9` amenities (`24` links), `12` rooms, `6` employees, `4` services, `13` bookings, `18` `booking_rooms`, `15` `booking_services`, `12` invoices, `16` payments, `10` guests, `4` feedback rows, `6` room status logs, `8` employee logs, `6` seasonal pricing rows, `4` pricing history rows, `2` archive headers, and `3` archive room rows under `SET @skip_audit_triggers = 1;`.
4. **[04_assignment_queries.sql](04_assignment_queries.sql):** Implements `Q1`–`Q10` and the `BONUS QUERY` (`ONLY_FULL_GROUP_BY` compliant).
5. **[05_reporting_queries.sql](05_reporting_queries.sql):** Implements Reports 1–11 across occupancy, billing, seasonal revenue, payment channels, services, staff, guest satisfaction, and archives.

---

## 14. Triggers and Stored Procedures

### 14.1 Stored Procedures (`02_logic.sql`)

| Procedure | Signature | Behavior & Concurrency / Safety Mechanism |
|---|---|---|
| `sp_resolve_room_rate` | `(IN p_room_id, IN p_check_in, OUT p_rate)` | `READS SQL DATA`; looks up `seasonal_pricing` matching `type_id` and `DATE(p_check_in)` first, falling back to `room_types.price_per_night`. Implemented as a procedure (not function) to avoid `Error 1418` when `log_bin = ON`. |
| `sp_get_available_rooms` | `(IN p_check_in, IN p_check_out, IN p_type_id)` | Validates minimum 1-night overnight window (`DATEDIFF(p_check_out, p_check_in) >= 1`) and returns rooms excluding `'maintenance'` and overlapping non-cancelled bookings. |
| `sp_create_reservation` | `(IN p_customer_id, IN p_employee_id, IN p_check_in, IN p_check_out, IN p_room_ids_json, OUT p_booking_id)` | Validates minimum 1-night stay, JSON array of distinct positive integer `room_id` values (`JSON_TYPE = 'INTEGER'`), customer, and employee; opens an InnoDB transaction with `EXIT HANDLER FOR SQLEXCEPTION`; iterates a pre-sorted `JSON_TABLE` cursor (`ORDER BY room_id ASC`) and point-locks each `rooms` row via PK (`FOR UPDATE`) to prevent optimizer join-order lock inversion; rejects missing/`'maintenance'` rooms; checks overlaps (`FOR UPDATE OF br, existing`); inserts `bookings` & `booking_rooms` (sentinel `0.00`), marks imminent `'available'` rooms `'reserved'`, and logs `'Room Assignment'`. |
| `sp_allocate_booking_room` | `(IN p_booking_id, IN p_room_id, IN p_override_price)` | Uses standardized `rooms -> bookings` lock order (`FOR UPDATE`); rejects `'checked-out'`/`'cancelled'` bookings, `'maintenance'` rooms, already-occupied rooms on `'checked-in'` stays, negative overrides, and date overlaps; inserts into `booking_rooms`; synchronizes `rooms.current_status` (`'occupied'` or `'reserved'`); and logs `'Room Assignment'`. |
| `sp_update_booking_status` | `(IN p_booking_id, IN p_new_status, IN p_employee_id)` | Validates employee and non-NULL status; locks assigned `rooms` in ascending `room_id` order (`FOR UPDATE OF r`) BEFORE locking `bookings` (`FOR UPDATE`) to match the standardized `rooms -> bookings` lock order; sets `@current_employee_id`; updates `bookings.status` (validated & synced by triggers); and resets `@current_employee_id`. |
| `sp_update_room_status` | `(IN p_room_id, IN p_new_status, IN p_employee_id, IN p_reason)` | Locks room row (`FOR UPDATE`), blocks clearing `'occupied'` while a `'checked-in'` booking is active or marking a vacant room `'occupied'`, updates `rooms.current_status` (audited by `trg_rooms_au_status_log`), and logs `'Room Status Change'` in `employee_activity_logs`. |
| `sp_archive_booking` | `(IN p_booking_id, IN p_purge_live)` | Validates `'checked-out'` or `'cancelled'` status and no duplicate in `booking_history`; copies header (computing fallback service charges from `booking_services.booked_price`) and multi-room rate snapshots into `booking_history` & `booking_history_rooms`; if `p_purge_live = TRUE`, rejects uninvoiced checked-out stays with non-zero charges or unpaid balances (`invoiced > paid`) before deleting `payments`, `invoices`, and `bookings`. |

### 14.2 Triggers (`02_logic.sql`)

| Trigger | Table & Timing | Behavior |
|---|---|---|
| `trg_booking_rooms_bi_validate` | `BEFORE INSERT ON booking_rooms` | Locks target `rooms` row (`FOR UPDATE`), rejects `'maintenance'` rooms on active bookings, rejects overlapping non-cancelled bookings (`SIGNAL SQLSTATE '45000'`), and auto-resolves `booked_price_per_night` via `sp_resolve_room_rate` when sentinel `0.00` is passed while preserving explicit positive rates. |
| `trg_booking_rooms_bu_validate` | `BEFORE UPDATE ON booking_rooms` | Locks target `rooms` row (`FOR UPDATE`), re-validates maintenance, active occupied conflicts, and overlaps if `booking_id` or `room_id` changes, and blocks `booked_price_per_night` changes on `'checked-out'` or `'cancelled'` bookings unless `@allow_historical_adjustment = 1`. |
| `trg_bookings_bu_validate_dates` | `BEFORE UPDATE ON bookings` | Enforces minimum 1-night stay (`DATEDIFF(NEW.check_out, NEW.check_in) >= 1`), enforces booking lifecycle FSM (`checked-out` immutable; must check-in before check-out), locks assigned `rooms` in ascending order (`FOR UPDATE OF r`), rejects check-in with 0 rooms or onto `'maintenance'` / already `'checked-in'` rooms, and rejects date overlaps. |
| `trg_bookings_au_status_sync` | `AFTER UPDATE ON bookings` | When `COALESCE(@skip_audit_triggers, 0) = 0` and `OLD.status <> NEW.status`, updates assigned non-maintenance rooms to `'occupied'` (on `'checked-in'`), `'reserved'` (on imminent `'booked'`), or recomputes `'occupied'` / imminent `'reserved'` / `'available'` (on `'checked-out'`/`'cancelled'`) without wiping concurrent imminent reservations, and logs to `employee_activity_logs`. |
| `trg_rooms_au_status_log` | `AFTER UPDATE ON rooms` | Logs `(room_id, previous_status, new_status, changed_at)` into `room_status_logs` when `current_status` changes (honoring `@skip_audit_triggers = 1`). |
| `trg_room_types_au_price_history` | `AFTER UPDATE ON room_types` | Logs `(type_id, changed_by, old_price, new_price, changed_at)` into `room_pricing_history` without modifying existing `booking_rooms.booked_price_per_night` snapshots. |
| `trg_booking_services_bi_validate` | `BEFORE INSERT ON booking_services` | Rejects adding services onto `'cancelled'` bookings and auto-captures `services.service_price` into `booked_price` when sentinel `-0.01` is passed while preserving explicit `>= 0` rates. |
| `trg_booking_services_bu_validate` | `BEFORE UPDATE ON booking_services` | Protects `booked_price`, `quantity`, and `service_id` on `'checked-out'` or `'cancelled'` bookings unless `@allow_historical_adjustment = 1`. |
| `trg_payments_bi_validate` | `BEFORE INSERT ON payments` | Locks `bookings` (`FOR UPDATE`), blocks payments on uninvoiced `'cancelled'` bookings, and rejects payments exceeding `invoices.total_amount - already_paid`. |
| `trg_seasonal_pricing_bi_validate` | `BEFORE INSERT ON seasonal_pricing` | Rejects overlapping seasonal date windows for the same `type_id`. |
| `trg_seasonal_pricing_bu_validate` | `BEFORE UPDATE ON seasonal_pricing` | Rejects updated seasonal date windows overlapping another season for the same `type_id`. |

---

## 15. All 10 Assignment Queries with Explanations (`04_assignment_queries.sql`)

| Query | Problem & SQL Concepts | Logic & Verified MySQL `8.0.46` Output |
|---|---|---|
| **Q1** | List available rooms of a given type sorted by room number (`SELECT`, `WHERE`, `INNER JOIN`, `ORDER BY`) | Joins `rooms` and `room_types`, matches `@target_room_type = 'Double Deluxe'` using `CONVERT(@target_room_type USING utf8mb4) COLLATE utf8mb4_unicode_ci`, filters `current_status = 'available'`, sorts by `room_number ASC`. Returns `2` rows: rooms `201` and `204` (`4200.00`). |
| **Q2** | Calculate the bill for each reservation (`DATEDIFF()`, `INNER JOIN`, `SUM()`, `GROUP BY`) | Sums `DATEDIFF(b.check_out, b.check_in) * br.booked_price_per_night` per `booking_id` across all rooms assigned in `booking_rooms`. Returns `13` rows (e.g., Booking 1 = `18600.00`, Booking 7 = `30400.00`, Booking 13 = `54900.00`). |
| **Q3** | Find the number of reservations per room type (`LEFT JOIN`, `GROUP BY`, `COUNT(DISTINCT ...)`) | Joins `room_types -> rooms -> booking_rooms` and counts `DISTINCT br.booking_id` so multi-room bookings of the same type (Booking 4) are not double-counted. Returns `Double Deluxe (7)`, `Executive Premium (4)`, `Single Standard (3)`, `Presidential Suite (2)`. |
| **Q4** | Find customers with more than one reservation (`INNER JOIN`, `GROUP BY`, `HAVING COUNT(*) > 1`) | Aggregates bookings per customer and keeps `COUNT(b.booking_id) > 1`. Returns `4` customers: `Aarav Mehta (3)`, `Priya Nair (3)`, `Rohan Kulkarni (2)`, `Sneha Iyer (2)`. |
| **Q5** | Display reservation details combining customer, room, and room type (5-table `INNER JOIN`) | Joins `customers`, `bookings`, `booking_rooms`, `rooms`, and `room_types`. Emits `18` rows (one per room allocation across the 13 bookings). |
| **Q6** | Find rooms that have never been booked (`LEFT JOIN`, `IS NULL`) | Left-joins `rooms` to `booking_rooms` and filters `br.booking_id IS NULL`. Returns `3` rooms (`103`, `303`, `402`); excludes room `302` because it appears in cancelled Booking 6. |
| **Q7** | Find the customer with the highest total bill (Subquery, `SUM()`, `MAX()`, `HAVING`) | Aggregates `invoices.total_amount` per customer and filters `HAVING SUM(i.total_amount) = (SELECT MAX(...))` to preserve ties. Returns `2` tied customers at `64100.00`: `Aarav Mehta` and `Priya Nair`. |
| **Q8** | Display reservations for the current month (`CURRENT_DATE`, `YEAR()`, `MONTH()`) | Matches `YEAR(b.booking_date) = YEAR(CURRENT_DATE) AND MONTH(b.booking_date) = MONTH(CURRENT_DATE)`. Returns `7` bookings (`2, 3, 5, 8, 9, 12, 13`). |
| **Q9** | Find rooms whose price is above the average room price (`AVG()`, scalar subquery) | Compares `rt.price_per_night` against inventory average `AVG(rt2.price_per_night)` (`5641.67`). Returns `5` rooms: `401`, `402` (`11500.00`) and `301`, `302`, `303` (`6800.00`). |
| **Q10** | Create a customer billing view (`vw_customer_bill`) | Aggregates bookings, invoices, and payments in independent derived tables before joining to `customers` (detailed in Section 17). |

---

## 16. Bonus Date-Overlap Availability Query

The **Bonus Query** in `04_assignment_queries.sql` (and parameterized procedure `sp_get_available_rooms`) determines room availability for any requested stay window `[@requested_check_in, @requested_check_out)` using the half-open interval overlap predicate:

```sql
existing.check_in < @requested_check_out
AND existing.check_out > @requested_check_in
```

- Excludes rooms currently under `'maintenance'` (`r.current_status <> 'maintenance'`).
- Uses `NOT EXISTS` over `booking_rooms JOIN bookings` filtering `existing.status <> 'cancelled'`.
- For the deterministic test window `2028-02-15 14:00:00` to `2028-02-18 11:00:00`, it returns **7 available rooms** (`101`, `102`, `103`, `201`, `204`, `302`, `402`), correctly handling:
  - Never-booked rooms (`103`, `402`) -> included
  - Non-overlapping rooms (`101`, `102`) -> included
  - Same-day checkout turnover (`201`, Booking 10 out `11:00`) -> included
  - Same-day check-in turnover (`204`, Booking 12 in `14:00`) -> included
  - Cancelled stay in window (`302`, Booking 6) -> included
  - Active overlapping stays (`202` on B3; `301`, `401` on B13) -> excluded
  - Maintenance rooms (`203`, `303`) -> excluded

---

## 17. Customer Billing View (`vw_customer_bill`)

Defined identically in [02_logic.sql](02_logic.sql) and [04_assignment_queries.sql](04_assignment_queries.sql), `vw_customer_bill` avoids Cartesian row multiplication across multi-payment bookings (Bookings `1`, `2`, `13`) by pre-aggregating `bookings`, `invoices`, and `payments` independently per `customer_id`:

| `customer_id` | `customer_name` | `total_reservations` | `total_bill` | `total_paid` | `outstanding_balance` |
|---:|---|---:|---:|---:|---:|
| 2 | Priya Nair | 3 | 64,100.00 | 37,400.00 | 26,700.00 |
| 7 | Kabir Sharma | 1 | 57,400.00 | 35,000.00 | 22,400.00 |
| 1 | Aarav Mehta | 3 | 64,100.00 | 46,500.00 | 17,600.00 |
| 4 | Sneha Iyer | 2 | 27,200.00 | 13,000.00 | 14,200.00 |
| 3 | Rohan Kulkarni | 2 | 42,800.00 | 42,800.00 | 0.00 |
| 5 | Vikram Joshi | 1 | 1,000.00 | 1,000.00 | 0.00 |
| 6 | Ananya Deshmukh | 1 | 13,800.00 | 13,800.00 | 0.00 |
| 8 | Meera Krishnan | 0 | 0.00 | 0.00 | 0.00 |

---

## 18. Occupancy Reports (`05_reporting_queries.sql` & `vw_room_occupancy_summary`)

1. **Report 1 — Current Room Inventory & Live Status Breakdown:** Aggregates live `rooms.current_status` counts (`available`, `occupied`, `reserved`, `maintenance`) and `live_occupancy_pct` per room type (`Single Standard`: `33.33%`, `Double Deluxe`: `0.00%`, `Executive Premium`: `33.33%`, `Presidential Suite`: `0.00%`). Matches `vw_room_occupancy_summary`.
2. **Report 2 — Monthly Room-Night Occupancy Rate (Recursive CTE):** Splits cross-month non-cancelled stays via `WITH RECURSIVE booking_months`, multiplies by room allocations in `booking_rooms`, and divides by `total_rooms * DAY(LAST_DAY(month_start))`. Returned `12` rows across `2026-09` through `2028-02` (excluding cancelled Bookings 6 and 11).
3. **Report 3 — Reserved Rooms Pending Check-In:** Lists all `'booked'` reservations with customer contacts, assigned rooms, nights, and handling staff (`6` room allocation rows across Bookings `5`, `10`, `3`, `13` [2 rooms], and `12`).

---

## 19. Billing Reports (`05_reporting_queries.sql` & `vw_booking_invoice_summary`)

1. **Report 4 — Itemized Reservation Billing Audit:** Independently aggregates room charges (`booking_rooms.booked_price_per_night`), service charges (`booking_services.booked_price`), and payments (`payments`) via CTEs and compares against `invoices.total_amount`. All `11` non-cancelled bookings matched `calculated_subtotal == invoiced_amount` (`0` discrepancies).
2. **Report 5 — Highest Outstanding Balances:** Lists the `6` unpaid/partially paid bookings (`B5: 26,700.00`, `B13: 22,400.00`, `B10: 11,000.00`, `B2: 10,000.00`, `B3: 7,600.00`, `B9: 3,200.00`).
3. **Report 6 — Seasonal Accommodation Revenue:** Prorates overlapping nights across `seasonal_pricing` windows (`Winter Festive Peak`: `Presidential Suite 40,500.00`, `Double Deluxe 8,400.00`, `Single Standard 5,000.00`).
4. **Report 7 — Payment Method Collection Summary:** Uses window function `SUM(SUM(p.amount)) OVER ()` across `16` payments totaling `189,500.00` (`Credit Card 44.01%`, `UPI 23.91%`, `Netbanking 13.72%`, `Debit Card 13.19%`, `Cash 5.17%`).
5. **Supplementary Operational Reports (Reports 8–11):**
   - **Report 8 (Add-On Service Revenue):** Excludes cancelled bookings in a pre-filtered derived table and sums `active_bs.quantity * active_bs.booked_price` (`Spa Therapy 10,000.00`, `Breakfast Buffet 8,400.00`, `Airport Transfer 3,600.00`, `Laundry Service 1,200.00`).
   - **Report 9 (Employee Workload & Activity Summary):** Independently joins `bookings` and `employee_activity_logs` across all 6 staff members.
   - **Report 10 (Top-Rated Fully Settled Customers):** Identifies `Rohan Kulkarni` (`2` bookings, `avg_rating = 4.50`, `42,800.00` billed = `42,800.00` paid).
   - **Report 11 (Archived Bookings & Room Pricing Audit Trail):** Returns archived stays (`1002`, `1001`) with `GROUP_CONCAT` room rate snapshots and all `4` `room_pricing_history` adjustments.

---

## 20. Integration Testing Results (MySQL `8.0.46`)

All tests were executed directly against a live **MySQL `8.0.46`** container (`hms-mysql8-test`). No SQLite simulation results are counted as MySQL execution. Full command outputs and assertions are recorded in [MYSQL_INTEGRATION_TEST_REPORT.md](MYSQL_INTEGRATION_TEST_REPORT.md).

### 20.1 Debugging & Error-Resolution Record

| Error Code | Object / File | Failure Observed During Initial Live Run | Fix Applied | Final Re-Test |
|---|---|---|---|---|
| `ERROR 3569 (HY000)` | `02_logic.sql` (`sp_create_reservation`) | `Table req appears in multiple locking clauses.` | Replaced unqualified `FOR UPDATE` on `JSON_TABLE` joins with `FOR UPDATE OF r` and `FOR UPDATE OF br, existing` | **PASS** (`EXIT_CODE=0`) |
| `ERROR 1442 (HY000)` | `02_logic.sql` (`trg_booking_rooms_bi_validate`, `trg_booking_rooms_bu_validate`, `trg_bookings_bu_validate_dates`) | `Can't update table 'booking_rooms' in stored function/trigger because it is already used by statement which invoked this stored function/trigger.` | Locked target `rooms` rows (`FOR UPDATE` / ascending `FOR UPDATE OF r` cursor) and removed `FOR UPDATE` from invoking-table reads | **PASS** (`EXIT_CODE=0`) |
| `ERROR 1267 (HY000)` | `04_assignment_queries.sql` (`Q1`) | `Illegal mix of collations (utf8mb4_unicode_ci,IMPLICIT) and (utf8mb4_0900_ai_ci,IMPLICIT) for operation '='` | Compared using `CONVERT(@target_room_type USING utf8mb4) COLLATE utf8mb4_unicode_ci` | **PASS** (`EXIT_CODE=0`) |
| `ERROR 1213 (40001)` | `02_logic.sql` (`sp_create_reservation`) | Final audit concurrency test (`[3,12]` vs `[12,3]`) revealed optimizer drove `JSON_TABLE` before `Sort`, locking `rooms` in input order | Pre-sorted `JSON_TABLE` `room_id`s in a cursor and point-locked each `rooms` row via PK (`FOR UPDATE`) | **PASS** (`0` deadlocks) |

### 20.2 Live Execution Summary (Stage 4 + Final Engineering Audit)

- **All 5 Scripts (`01` → `05`) in Clean DB:** `EXIT_CODE=0` on every script (`20` tables, `3` views, `7` procedures, `11` triggers, `17` check constraints).
- **Stage 4 Integration Suite:** Documented `54 / 54 PASS` across all 16 initial requirements.
- **Final Audit Regression & Concurrency Suite ([run_mysql_regression.py](tests/run_mysql_regression.py)):** **55 / 55 PASS, 0 FAIL** on live MySQL `8.0.46`, verifying:
  - Schema/Seed/Constraints (`CHECK 17`, `FK 20`, `PK 20`, `UNIQUE 11`, `RESTRICT`/`CASCADE`/`SET NULL`/`ON UPDATE CASCADE`), `booking_services` composite PK, and idempotent `03_data.sql` reload.
  - Minimum 1-night overnight validation (`chk_bookings_dates`, `sp_create_reservation`, `sp_get_available_rooms`, `trg_bookings_bu_validate_dates`) rejecting same-day `09:00–17:00` stays while accepting 1-night midnight-crossing and same-day turnover stays.
  - Historical room (`booked_price_per_night`) and service (`booked_price`) snapshot capture and immutability across catalog price hikes (`Report 4`, `Report 8`, and `vw_booking_invoice_summary` unaffected).
  - Booking lifecycle FSM (`booked -> checked-in -> checked-out`), double check-in prevention, `sp_allocate_booking_room` / `sp_update_room_status` synchronization, and preservation of imminent `'reserved'` status when cancelling future bookings.
  - Payment overpayment / uninvoiced-cancelled-booking guards, seasonal overlap prevention, and settlement-checked archival (`sp_archive_booking`).
  - **Concurrency:** `5`-thread reservation race (`1` win, `4` conflicts, `0` deadlocks), reversed `[3, 12]` vs `[12, 3]` multi-room lock order (`1` win, `1` conflict, `0` deadlocks), concurrent `sp_update_booking_status` + `sp_allocate_booking_room` (`0` deadlocks), and concurrent 2-thread payment race (`1` win, `1` blocked, `0` deadlocks).

---

## 21. Advantages

1. **Strong Relational & Domain Integrity:** Enforces 20 FKs, 11 unique keys, and 17 MySQL 8.x `CHECK` constraints (including minimum 1-night overnight bounds) at the storage layer.
2. **Historical Room & Service Rate Immutability:** Preserves `booking_rooms.booked_price_per_night` and `booking_services.booked_price` snapshots and logs room status, staff actions, and tariff hikes automatically without polluting seed loads (`@skip_audit_triggers = 1`).
3. **Standardized Concurrency & Lock Ordering:** Pre-sorted `room_id` PK point-locking in `sp_create_reservation` and standardized `rooms (ASC room_id) -> bookings` lock order across `sp_allocate_booking_room` and `sp_update_booking_status` minimize lock-order inversion deadlocks and prevent double-bookings and overpayments.
4. **Decoupled Long-Term Archival:** `booking_history` and `booking_history_rooms` retain full multi-room and billing snapshots even after live records are purged.
5. **Fan-Out-Free Financial Views & Reports:** Independent derived-table/CTE aggregations prevent multi-payment and multi-service Cartesian billing errors.

---

## 22. Limitations

1. **SQL-Layer Invoice Generation:** `invoices` rows are maintained by application logic or administrative SQL rather than auto-generated on every `booking_rooms` / `booking_services` insert (allowing flexible pre-billing or cancellation-fee adjustments, though cancelling a pre-invoiced booking requires updating or voiding its invoice explicitly).
2. **Deadlock Retry Responsibility:** Standardized `rooms -> bookings` lock ordering minimizes lock-inversion deadlocks across stored procedures, but deadlocks cannot be declared impossible in InnoDB (for example, under raw multi-table DML outside procedures or gap-lock contention). Application clients should retry transient `ER_LOCK_DEADLOCK` (`1213`) errors.
3. **Multi-Statement Direct Writes:** While triggers block invalid direct `INSERT`/`UPDATE` statements, atomic rollback across *multiple separate* room allocations requires calling `sp_create_reservation` because MySQL triggers cannot control transactions.
4. **Seasonal Rate Date Selection:** `sp_resolve_room_rate` resolves the nightly rate based on `DATE(check_in)`; stays spanning across a seasonal boundary apply the check-in date's effective rate for the stay rather than per-night rate splitting.
5. **Archive Detail Granularity:** `booking_history` preserves `total_billed_amount` (combining room and service charges) and `booking_history_rooms` preserves per-room snapshots, whereas itemized `booking_services` lines are purged if `sp_archive_booking(..., TRUE)` is executed.

---

## 23. Conclusion

The Hotel Reservation Management System (`hotel_reservation_system`) fulfills all academic and operational objectives for the DBMS ABL assignment. Through iterative refinement from the baseline repository to a normalized 20-table MySQL 8.x schema, procedural concurrency control, decoupled archival, and comprehensive analytical reporting—validated directly against a live MySQL `8.0.46` server—the system provides a clean, reliable, and thoroughly documented relational database solution.
