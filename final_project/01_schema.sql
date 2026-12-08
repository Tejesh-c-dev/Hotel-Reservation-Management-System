-- ============================================================================
-- Hotel Reservation Management System (DBMS ABL Assignment)
-- Stage 2: MySQL 8.x Normalized Schema Definition (20 Tables)
-- ============================================================================
-- Naming Convention:
--   - ER Entities (docs) : UPPERCASE_SINGULAR
--   - SQL Tables         : lowercase_snake_case_plural for countable entities
--   - Mass-noun exceptions (preserved from original repository):
--       customer_feedback, seasonal_pricing, room_pricing_history, booking_history
-- Target Engine          : MySQL 8.x (InnoDB, utf8mb4)
-- ============================================================================

CREATE DATABASE IF NOT EXISTS hotel_reservation_system
    CHARACTER SET utf8mb4
    COLLATE utf8mb4_unicode_ci;

USE hotel_reservation_system;

-- ----------------------------------------------------------------------------
-- Drop tables in reverse foreign-key dependency order for clean re-runs
-- ----------------------------------------------------------------------------
DROP TABLE IF EXISTS booking_history_rooms;
DROP TABLE IF EXISTS booking_history;
DROP TABLE IF EXISTS room_pricing_history;
DROP TABLE IF EXISTS seasonal_pricing;
DROP TABLE IF EXISTS employee_activity_logs;
DROP TABLE IF EXISTS room_status_logs;
DROP TABLE IF EXISTS customer_feedback;
DROP TABLE IF EXISTS booking_guests;
DROP TABLE IF EXISTS payments;
DROP TABLE IF EXISTS invoices;
DROP TABLE IF EXISTS booking_services;
DROP TABLE IF EXISTS booking_rooms;
DROP TABLE IF EXISTS bookings;
DROP TABLE IF EXISTS room_type_amenities;
DROP TABLE IF EXISTS rooms;
DROP TABLE IF EXISTS services;
DROP TABLE IF EXISTS employees;
DROP TABLE IF EXISTS amenities;
DROP TABLE IF EXISTS room_types;
DROP TABLE IF EXISTS customers;

-- ============================================================================
-- 1. CORE ENTITIES & AMENITY NORMALIZATION TABLES
-- ============================================================================

-- 1.1 CUSTOMER -> customers
CREATE TABLE customers (
    customer_id        INT AUTO_INCREMENT PRIMARY KEY,
    full_name          VARCHAR(100) NOT NULL,
    contact_number     VARCHAR(15) NOT NULL,
    email              VARCHAR(100) NULL,
    id_proof_type      ENUM('Aadhar', 'Passport', 'Driving License', 'PAN', 'Other') NOT NULL,
    id_proof_number    VARCHAR(50) NOT NULL,
    registration_date  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT uq_customers_email UNIQUE (email),
    CONSTRAINT uq_customers_id_proof UNIQUE (id_proof_type, id_proof_number),
    INDEX idx_customers_name (full_name)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 1.2 ROOM_TYPE -> room_types
CREATE TABLE room_types (
    type_id          INT AUTO_INCREMENT PRIMARY KEY,
    type_name        VARCHAR(50) NOT NULL,
    price_per_night  DECIMAL(10,2) NOT NULL,
    price_category   ENUM('standard', 'premium', 'deluxe', 'suite') NOT NULL,
    description      TEXT NULL,

    CONSTRAINT uq_room_types_name UNIQUE (type_name),
    CONSTRAINT chk_room_types_price CHECK (price_per_night > 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 1.3 AMENITY -> amenities (1NF normalization lookup)
CREATE TABLE amenities (
    amenity_id    INT AUTO_INCREMENT PRIMARY KEY,
    amenity_name  VARCHAR(80) NOT NULL,

    CONSTRAINT uq_amenities_name UNIQUE (amenity_name)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 1.4 ROOM_TYPE_AMENITY -> room_type_amenities (M:N junction)
CREATE TABLE room_type_amenities (
    type_id     INT NOT NULL,
    amenity_id  INT NOT NULL,

    PRIMARY KEY (type_id, amenity_id),
    CONSTRAINT fk_rta_room_type
        FOREIGN KEY (type_id) REFERENCES room_types(type_id)
        ON DELETE CASCADE ON UPDATE CASCADE,
    CONSTRAINT fk_rta_amenity
        FOREIGN KEY (amenity_id) REFERENCES amenities(amenity_id)
        ON DELETE RESTRICT ON UPDATE CASCADE,
    INDEX idx_rta_amenity (amenity_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 1.5 ROOM -> rooms
CREATE TABLE rooms (
    room_id         INT AUTO_INCREMENT PRIMARY KEY,
    room_number     VARCHAR(10) NOT NULL,
    type_id         INT NOT NULL,
    capacity        INT NOT NULL,
    floor           INT NOT NULL,
    current_status  ENUM('available', 'occupied', 'maintenance', 'reserved') NOT NULL DEFAULT 'available',

    CONSTRAINT uq_rooms_number UNIQUE (room_number),
    CONSTRAINT chk_rooms_capacity CHECK (capacity > 0),
    CONSTRAINT chk_rooms_floor CHECK (floor >= 0),
    CONSTRAINT fk_rooms_room_type
        FOREIGN KEY (type_id) REFERENCES room_types(type_id)
        ON DELETE RESTRICT ON UPDATE CASCADE,
    INDEX idx_rooms_type_status_num (type_id, current_status, room_number)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 1.6 EMPLOYEE -> employees (replaces original 'staff')
CREATE TABLE employees (
    employee_id     INT AUTO_INCREMENT PRIMARY KEY,
    full_name       VARCHAR(100) NOT NULL,
    role            ENUM('Receptionist', 'Manager', 'Housekeeping', 'Kitchen', 'Maintenance', 'Security', 'Other') NOT NULL,
    shift           ENUM('Morning', 'Evening', 'Night', 'Full Day', 'Fluctuating') NOT NULL,
    contact_number  VARCHAR(15) NOT NULL,
    email           VARCHAR(100) NULL,

    CONSTRAINT uq_employees_email UNIQUE (email),
    INDEX idx_employees_role (role)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 1.7 SERVICE -> services
CREATE TABLE services (
    service_id           INT AUTO_INCREMENT PRIMARY KEY,
    service_name         VARCHAR(100) NOT NULL,
    service_description  TEXT NULL,
    service_price        DECIMAL(10,2) NOT NULL,

    CONSTRAINT uq_services_name UNIQUE (service_name),
    CONSTRAINT chk_services_price CHECK (service_price >= 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 1.8 BOOKING -> bookings
CREATE TABLE bookings (
    booking_id    INT AUTO_INCREMENT PRIMARY KEY,
    customer_id   INT NOT NULL,
    employee_id   INT NOT NULL,
    check_in      DATETIME NOT NULL,
    check_out     DATETIME NOT NULL,
    booking_date  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    status        ENUM('booked', 'checked-in', 'checked-out', 'cancelled') NOT NULL DEFAULT 'booked',

    CONSTRAINT chk_bookings_dates CHECK (check_out > check_in AND DATEDIFF(check_out, check_in) >= 1),
    CONSTRAINT fk_bookings_customer
        FOREIGN KEY (customer_id) REFERENCES customers(customer_id)
        ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_bookings_employee
        FOREIGN KEY (employee_id) REFERENCES employees(employee_id)
        ON DELETE RESTRICT ON UPDATE CASCADE,
    INDEX idx_bookings_customer_checkin (customer_id, check_in),
    INDEX idx_bookings_dates_status (check_in, check_out, status),
    INDEX idx_bookings_employee (employee_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 1.9 BOOKING_ROOM -> booking_rooms (M:N junction + historical rate snapshot)
-- DEFAULT 0.00 acts solely as a sentinel for the BEFORE INSERT trigger in 02_logic.sql
-- to auto-capture seasonal/catalog rates when omitted; CHECK (> 0) prevents 0.00 storage.
CREATE TABLE booking_rooms (
    booking_id              INT NOT NULL,
    room_id                 INT NOT NULL,
    booked_price_per_night  DECIMAL(10,2) NOT NULL DEFAULT 0.00,

    PRIMARY KEY (booking_id, room_id),
    CONSTRAINT chk_booking_rooms_price CHECK (booked_price_per_night > 0),
    CONSTRAINT fk_booking_rooms_booking
        FOREIGN KEY (booking_id) REFERENCES bookings(booking_id)
        ON DELETE CASCADE ON UPDATE CASCADE,
    CONSTRAINT fk_booking_rooms_room
        FOREIGN KEY (room_id) REFERENCES rooms(room_id)
        ON DELETE RESTRICT ON UPDATE CASCADE,
    INDEX idx_booking_rooms_room (room_id, booking_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 1.10 BOOKING_SERVICE -> booking_services
-- Composite PK (booking_id, service_id, service_date) allows the same service
-- to be requested multiple times under the same booking on different dates.
-- DEFAULT -0.01 acts solely as a sentinel for the BEFORE INSERT trigger in 02_logic.sql
-- to auto-capture `services.service_price` when omitted; CHECK (>= 0) prevents negative storage.
CREATE TABLE booking_services (
    booking_id    INT NOT NULL,
    service_id    INT NOT NULL,
    service_date  DATE NOT NULL,
    quantity      INT NOT NULL DEFAULT 1,
    booked_price  DECIMAL(10,2) NOT NULL DEFAULT -0.01,

    PRIMARY KEY (booking_id, service_id, service_date),
    CONSTRAINT chk_booking_services_qty CHECK (quantity > 0),
    CONSTRAINT chk_booking_services_price CHECK (booked_price >= 0),
    CONSTRAINT fk_booking_services_booking
        FOREIGN KEY (booking_id) REFERENCES bookings(booking_id)
        ON DELETE CASCADE ON UPDATE CASCADE,
    CONSTRAINT fk_booking_services_service
        FOREIGN KEY (service_id) REFERENCES services(service_id)
        ON DELETE RESTRICT ON UPDATE CASCADE,
    INDEX idx_booking_services_service_date (service_id, service_date)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 1.11 INVOICE -> invoices
CREATE TABLE invoices (
    invoice_id    INT AUTO_INCREMENT PRIMARY KEY,
    booking_id    INT NOT NULL,
    invoice_date  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    total_amount  DECIMAL(10,2) NOT NULL,

    CONSTRAINT uq_invoices_booking UNIQUE (booking_id),
    CONSTRAINT chk_invoices_total CHECK (total_amount >= 0),
    CONSTRAINT fk_invoices_booking
        FOREIGN KEY (booking_id) REFERENCES bookings(booking_id)
        ON DELETE RESTRICT ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 1.12 PAYMENT -> payments
CREATE TABLE payments (
    payment_id      INT AUTO_INCREMENT PRIMARY KEY,
    booking_id      INT NOT NULL,
    amount          DECIMAL(10,2) NOT NULL,
    payment_method  ENUM('Cash', 'Debit Card', 'Credit Card', 'UPI', 'Netbanking') NOT NULL,
    payment_date    DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT chk_payments_amount CHECK (amount > 0),
    CONSTRAINT fk_payments_booking
        FOREIGN KEY (booking_id) REFERENCES bookings(booking_id)
        ON DELETE RESTRICT ON UPDATE CASCADE,
    INDEX idx_payments_booking_date (booking_id, payment_date)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ============================================================================
-- 2. SUPPLEMENTARY & ARCHIVE TABLES
-- ============================================================================

-- 2.1 BOOKING_GUEST -> booking_guests
CREATE TABLE booking_guests (
    guest_id               INT AUTO_INCREMENT PRIMARY KEY,
    booking_id             INT NOT NULL,
    guest_name             VARCHAR(100) NOT NULL,
    guest_id_proof_type    ENUM('Aadhar', 'Passport', 'Driving License', 'PAN', 'Other') NULL,
    guest_id_proof_number  VARCHAR(50) NULL,

    CONSTRAINT fk_booking_guests_booking
        FOREIGN KEY (booking_id) REFERENCES bookings(booking_id)
        ON DELETE CASCADE ON UPDATE CASCADE,
    INDEX idx_booking_guests_booking (booking_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 2.2 CUSTOMER_FEEDBACK -> customer_feedback (mass-noun exception)
CREATE TABLE customer_feedback (
    feedback_id    INT AUTO_INCREMENT PRIMARY KEY,
    booking_id     INT NOT NULL,
    rating         INT NOT NULL,
    comments       TEXT NULL,
    feedback_date  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT uq_customer_feedback_booking UNIQUE (booking_id),
    CONSTRAINT chk_customer_feedback_rating CHECK (rating BETWEEN 1 AND 5),
    CONSTRAINT fk_customer_feedback_booking
        FOREIGN KEY (booking_id) REFERENCES bookings(booking_id)
        ON DELETE CASCADE ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 2.3 ROOM_STATUS_LOG -> room_status_logs
CREATE TABLE room_status_logs (
    log_id           INT AUTO_INCREMENT PRIMARY KEY,
    room_id          INT NOT NULL,
    previous_status  ENUM('available', 'occupied', 'maintenance', 'reserved') NULL,
    new_status       ENUM('available', 'occupied', 'maintenance', 'reserved') NOT NULL,
    changed_at       DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT fk_room_status_logs_room
        FOREIGN KEY (room_id) REFERENCES rooms(room_id)
        ON DELETE CASCADE ON UPDATE CASCADE,
    INDEX idx_room_status_logs_room_time (room_id, changed_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 2.4 EMPLOYEE_ACTIVITY_LOG -> employee_activity_logs (replaces staff_activity_log)
CREATE TABLE employee_activity_logs (
    log_id          INT AUTO_INCREMENT PRIMARY KEY,
    employee_id     INT NOT NULL,
    booking_id      INT NULL,
    action_type     ENUM('Check-In', 'Check-Out', 'Room Assignment', 'Room Status Change', 'Cleaning', 'Other') NOT NULL,
    action_details  TEXT NULL,
    action_time     DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT fk_emp_activity_logs_employee
        FOREIGN KEY (employee_id) REFERENCES employees(employee_id)
        ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_emp_activity_logs_booking
        FOREIGN KEY (booking_id) REFERENCES bookings(booking_id)
        ON DELETE SET NULL ON UPDATE CASCADE,
    INDEX idx_emp_activity_logs_emp_time (employee_id, action_time),
    INDEX idx_emp_activity_logs_booking (booking_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 2.5 SEASONAL_PRICING -> seasonal_pricing (mass-noun exception)
CREATE TABLE seasonal_pricing (
    season_id     INT AUTO_INCREMENT PRIMARY KEY,
    season_name   VARCHAR(50) NOT NULL,
    type_id       INT NOT NULL,
    start_date    DATE NOT NULL,
    end_date      DATE NOT NULL,
    season_price  DECIMAL(10,2) NOT NULL,

    CONSTRAINT chk_seasonal_pricing_dates CHECK (end_date >= start_date),
    CONSTRAINT chk_seasonal_pricing_price CHECK (season_price > 0),
    CONSTRAINT fk_seasonal_pricing_room_type
        FOREIGN KEY (type_id) REFERENCES room_types(type_id)
        ON DELETE CASCADE ON UPDATE CASCADE,
    INDEX idx_seasonal_pricing_type_dates (type_id, start_date, end_date)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 2.6 ROOM_PRICING_HISTORY -> room_pricing_history (mass-noun exception)
CREATE TABLE room_pricing_history (
    history_id  INT AUTO_INCREMENT PRIMARY KEY,
    type_id     INT NOT NULL,
    changed_by  INT NULL,
    old_price   DECIMAL(10,2) NOT NULL,
    new_price   DECIMAL(10,2) NOT NULL,
    changed_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT chk_room_pricing_history_prices CHECK (old_price > 0 AND new_price > 0),
    CONSTRAINT fk_room_pricing_history_type
        FOREIGN KEY (type_id) REFERENCES room_types(type_id)
        ON DELETE CASCADE ON UPDATE CASCADE,
    CONSTRAINT fk_room_pricing_history_emp
        FOREIGN KEY (changed_by) REFERENCES employees(employee_id)
        ON DELETE SET NULL ON UPDATE CASCADE,
    INDEX idx_room_pricing_history_type_time (type_id, changed_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 2.7 BOOKING_HISTORY -> booking_history (decoupled archive header, mass-noun exception)
-- Intentionally omits hard foreign keys to live operational tables so historical
-- records remain intact if live bookings/customers/employees are archived or purged.
CREATE TABLE booking_history (
    history_id              INT AUTO_INCREMENT PRIMARY KEY,
    booking_id              INT NOT NULL,
    customer_id             INT NOT NULL,
    customer_name_snapshot  VARCHAR(100) NOT NULL,
    employee_id             INT NULL,
    check_in                DATETIME NOT NULL,
    check_out               DATETIME NOT NULL,
    status                  ENUM('booked', 'checked-in', 'checked-out', 'cancelled') NOT NULL,
    total_billed_amount     DECIMAL(10,2) NULL,
    archived_at             DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT uq_booking_history_booking UNIQUE (booking_id),
    CONSTRAINT chk_booking_history_dates CHECK (check_out > check_in AND DATEDIFF(check_out, check_in) >= 1),
    CONSTRAINT chk_booking_history_total CHECK (total_billed_amount IS NULL OR total_billed_amount >= 0),
    INDEX idx_booking_history_customer (customer_id),
    INDEX idx_booking_history_archived_at (archived_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 2.8 BOOKING_HISTORY_ROOM -> booking_history_rooms (decoupled archive room allocations)
-- Preserves archived multi-room assignments and nightly rate snapshots.
CREATE TABLE booking_history_rooms (
    history_room_id         INT AUTO_INCREMENT PRIMARY KEY,
    history_id              INT NOT NULL,
    room_id                 INT NOT NULL,
    room_number_snapshot    VARCHAR(10) NOT NULL,
    type_name_snapshot      VARCHAR(50) NOT NULL,
    booked_price_per_night  DECIMAL(10,2) NOT NULL,

    CONSTRAINT uq_booking_history_rooms_pair UNIQUE (history_id, room_id),
    CONSTRAINT chk_booking_history_rooms_price CHECK (booked_price_per_night > 0),
    CONSTRAINT fk_booking_history_rooms_header
        FOREIGN KEY (history_id) REFERENCES booking_history(history_id)
        ON DELETE CASCADE ON UPDATE CASCADE,
    INDEX idx_booking_history_rooms_room (room_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
