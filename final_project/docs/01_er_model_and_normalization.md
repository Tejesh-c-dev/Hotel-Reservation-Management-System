# Stage 1 (Refined): ER Model, Relational Schema & Normalization Documentation

> **Project:** Hotel Reservation Management System (DBMS ABL Assignment)  
> **Target DBMS:** MySQL 8.x (`InnoDB`, `utf8mb4`)  
> **Repository Policy:** `final_project/` is the sole authoritative 20-table implementation. Root legacy Stage 1 SQL files (`schema.sql`, `data.sql`, `logic.sql`, `reporting_queries.sql`) and `hotel_management_sys_ER_stage1.png` are preserved unchanged as historical documentation, while the root ER diagram `hotel_management_sys_ER.png` and `final_project/docs/hotel_reservation_system_ER.png` reflect this finalized 20-table schema.

---

## 1. Naming Convention & Entity-to-Table Mapping (20 Tables Total)

### Approved Naming Policy
- **ER Diagram & Academic Documentation:** `UPPERCASE_SINGULAR` entity names (e.g., `CUSTOMER`, `BOOKING`, `BOOKING_ROOM`, `AMENITY`, `BOOKING_HISTORY_ROOM`).
- **MySQL 8.x DDL/DML:** `lowercase_snake_case_plural` table names for all countable entities (`customers`, `room_types`, `rooms`, `employees`, `bookings`, `booking_rooms`, `services`, `booking_services`, `invoices`, `payments`, `amenities`, `room_type_amenities`, `booking_guests`, `room_status_logs`, `employee_activity_logs`, `booking_history_rooms`).
- **Mass-Noun Supplementary Naming Exceptions:** Uncountable/mass-noun supplementary tables retain their uninflected English names (`customer_feedback`, `seasonal_pricing`, `room_pricing_history`, `booking_history`) to preserve clarity and compatibility with the original repository.

### Master Entity & Table Mapping

| # | Group | ER Entity (`UPPERCASE_SINGULAR`) | MySQL Table (`snake_case`) | Original Repo Table | Key Refinements Applied |
|---|---|---|---|---|---|
| 1 | Core | `CUSTOMER` | `customers` | `customers` | `full_name`; `UNIQUE (email)`; `UNIQUE (id_proof_type, id_proof_number)` |
| 2 | Core | `ROOM_TYPE` | `room_types` | `room_types` | Surrogate PK `type_id`; `base_price` -> `price_per_night` (current standard rate); absorbed `price_category`; removed `amenities`, `no_of_rooms`, `total_bookings` |
| 3 | Core | `ROOM` | `rooms` | `rooms` | FK `type_id` replaces `room_type_name`; `price_category` moved to `room_types` |
| 4 | Core | `EMPLOYEE` | `employees` | `staff` | Renamed from `staff` (`employee_id`, `full_name`, `UNIQUE (email)`) |
| 5 | Core | `BOOKING` | `bookings` | `bookings` | Removed `room_id`; added `employee_id` FK, `booking_date`, `CHECK (check_out > check_in AND DATEDIFF(check_out, check_in) >= 1)` |
| 6 | Core | `BOOKING_ROOM` | `booking_rooms` | *(New)* | Composite PK `(booking_id, room_id)` + `booked_price_per_night` historical rate snapshot |
| 7 | Core | `SERVICE` | `services` | `services` | Added `CHECK (service_price >= 0)` |
| 8 | Core | `BOOKING_SERVICE` | `booking_services` | `booking_services` | Composite PK `(booking_id, service_id, service_date)` + `booked_price` historical price snapshot; `CHECK (quantity > 0)` & `CHECK (booked_price >= 0)` |
| 9 | Core | `INVOICE` | `invoices` | `invoices` | Enforced `1 : 0..1` via `UNIQUE (booking_id)` & `CHECK (total_amount >= 0)` |
| 10 | Core | `PAYMENT` | `payments` | `payments` | Standardized `amount` (`CHECK (amount > 0)`) across all scripts |
| 11 | Normalization | `AMENITY` | `amenities` | *(New)* | `amenity_id` PK, `amenity_name` UNIQUE |
| 12 | Normalization | `ROOM_TYPE_AMENITY` | `room_type_amenities` | *(New)* | Composite PK/FK `(type_id, amenity_id)` resolving M:N `ROOM_TYPE` <-> `AMENITY` |
| 13 | Supplementary | `BOOKING_GUEST` | `booking_guests` | `booking_guests` | Preserved (`ON DELETE CASCADE` on `booking_id`) |
| 14 | Supplementary | `CUSTOMER_FEEDBACK` | `customer_feedback` | `customer_feedback` | Mass-noun exception; `UNIQUE (booking_id)` (`1 : 0..1`), `CHECK (rating BETWEEN 1 AND 5)` |
| 15 | Supplementary | `ROOM_STATUS_LOG` | `room_status_logs` | `room_status_log` | Pluralized; tracks room status transitions |
| 16 | Supplementary | `EMPLOYEE_ACTIVITY_LOG` | `employee_activity_logs` | `staff_activity_log` | Pluralized & renamed to reference `employees(employee_id)`; nullable `booking_id` |
| 17 | Supplementary | `SEASONAL_PRICING` | `seasonal_pricing` | `seasonal_pricing` | Mass-noun exception; FK `type_id`; `CHECK (end_date >= start_date)` & `CHECK (season_price > 0)` |
| 18 | Supplementary | `ROOM_PRICING_HISTORY` | `room_pricing_history` | `room_pricing_history` | Mass-noun exception; FK `type_id`; optional `changed_by` FK to `employees` |
| 19 | Supplementary | `BOOKING_HISTORY` | `booking_history` | `booking_history` | Mass-noun exception; decoupled archive header (no hard FKs to live tables) |
| 20 | Supplementary | `BOOKING_HISTORY_ROOM` | `booking_history_rooms` | *(New)* | Decoupled archive child table preserving room allocations and `booked_price_per_night` snapshots for archived multi-room bookings |

---

## 2. Entity-Relationship (ER) Diagrams

Visual ER Diagram (20 Tables, synchronized with `01_schema.sql`): ![Synchronized 20-Table ER Diagram](hotel_reservation_system_ER.png)

### 2.0 Core vs. Normalization vs. Supplementary Entity Classification (20 Entities)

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

### 2.1 Core & Amenity Normalization ER Model (12 Entities)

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

    CUSTOMER {
        INT customer_id PK
        VARCHAR full_name
        VARCHAR contact_number
        VARCHAR email UK
        ENUM id_proof_type
        VARCHAR id_proof_number
        DATETIME registration_date
    }
    EMPLOYEE {
        INT employee_id PK
        VARCHAR full_name
        ENUM role
        ENUM shift
        VARCHAR contact_number
        VARCHAR email UK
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
```

### 2.2 Complete 20-Entity ER Model (Including Supplementary & Archive Entities)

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

---

## 3. Archive Scope & Historical Pricing Design Decisions

### 3.1 Historical Nightly Rate & Service Price Snapshots (`booking_rooms.booked_price_per_night`, `booking_services.booked_price`)
- `room_types.price_per_night` represents the **current standard catalog rate** for a room type, and `services.service_price` represents the **current catalog price** for an add-on service.
- `booking_rooms.booked_price_per_night` captures the **effective nightly rate snapshot at booking time** (whether standard or seasonal), and `booking_services.booked_price` captures the **effective service unit price at order time**.
- **Billing Integrity:** Reservation billing calculations (`DATEDIFF(check_out, check_in) * booked_price_per_night` and `quantity * booked_price`) use the frozen snapshots so subsequent updates to `room_types.price_per_night` or `services.service_price` never retroactively alter existing or historical invoices or reports.
- **Query 9 Separation:** Query 9 (*"Find rooms whose price is above the average room price"*) evaluates the current catalog pricing via `room_types.price_per_night`.

### 3.2 Complete Archive Design (`booking_history` + `booking_history_rooms`)
- **Archive Scope:** The archive subsystem preserves the **complete booking header AND full multi-room allocation + nightly rate snapshot history** — not just header metadata.
- **Decoupling Strategy:** Neither `booking_history` nor `booking_history_rooms` defines hard foreign keys to live operational tables (`bookings`, `customers`, `employees`, `rooms`, `room_types`). Instead, `booking_history_rooms.history_id` references `booking_history(history_id)` (`ON DELETE CASCADE`) inside the archive boundary. Purging live records cannot fail due to archive constraints or delete historical audit data.

---

## 4. Relational Schema Summary (All 20 Tables)

1. `customers` (**`customer_id`**, `full_name`, `contact_number`, `email` [UQ], `id_proof_type`, `id_proof_number`, `registration_date`) — `UNIQUE(id_proof_type, id_proof_number)`
2. `room_types` (**`type_id`**, `type_name` [UQ], `price_per_night`, `price_category`, `description`)
3. `amenities` (**`amenity_id`**, `amenity_name` [UQ])
4. `room_type_amenities` (**`type_id`***, **`amenity_id`***)
5. `rooms` (**`room_id`**, `room_number` [UQ], `type_id`*, `capacity`, `floor`, `current_status`)
6. `employees` (**`employee_id`**, `full_name`, `role`, `shift`, `contact_number`, `email` [UQ])
7. `bookings` (**`booking_id`**, `customer_id`*, `employee_id`*, `check_in`, `check_out`, `booking_date`, `status`)
8. `booking_rooms` (**`booking_id`***, **`room_id`***, `booked_price_per_night`)
9. `services` (**`service_id`**, `service_name` [UQ], `service_description`, `service_price`)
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
20. `booking_history_rooms` (**`history_room_id`**, `history_id`*, `room_id`, `room_number_snapshot`, `type_name_snapshot`, `booked_price_per_night`) — `UNIQUE(history_id, room_id)`

---

## 5. Normalization Verification (1NF -> BCNF)

- **1NF:** Comma-separated `room_types.amenities` decomposed into `amenities` + `room_type_amenities`; multi-room bookings decomposed via `booking_rooms` (and archived via `booking_history_rooms`). Every attribute is scalar and atomic.
- **2NF:** The composite-PK tables are `room_type_amenities(type_id, amenity_id)` (no non-key attributes), `booking_rooms(booking_id, room_id, booked_price_per_night)` (where `booked_price_per_night` depends on the full `(booking_id, room_id)` pair), and `booking_services(booking_id, service_id, service_date, quantity, booked_price)` (where `quantity` and `booked_price` depend on the full `(booking_id, service_id, service_date)` triple)—zero partial dependencies on any proper subset of a composite key.
- **3NF:** `price_category` moved from `rooms` to `room_types` (eliminating `room_id -> type_id -> price_category`); derived aggregates `no_of_rooms` and `total_bookings` removed from `room_types`. Historical snapshots (`booking_rooms.booked_price_per_night`, `booking_services.booked_price`, `invoices.total_amount`, and archive snapshots in `booking_history` / `booking_history_rooms`) represent point-in-time frozen values rather than live transitive dependencies.
- **BCNF:** Every determinant in all 20 tables is either the primary key or an enforced `UNIQUE` candidate key.
