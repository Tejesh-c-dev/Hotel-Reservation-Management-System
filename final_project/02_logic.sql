-- ============================================================================
-- Hotel Reservation Management System (DBMS ABL Assignment)
-- Stage 3: Stored Procedures, Triggers, Views & Concurrency-Safe Logic
-- ============================================================================
-- Target Engine   : MySQL 8.x (InnoDB, utf8mb4, ONLY_FULL_GROUP_BY enabled)
-- Target Database : hotel_reservation_system (requires 01_schema.sql first)
-- Execution Order : 01_schema.sql -> 02_logic.sql -> 03_data.sql ->
--                   04_assignment_queries.sql -> 05_reporting_queries.sql
--
-- ============================================================================
-- REQUIRED DATABASE PERMISSIONS & OPERATIONAL RESTRICTIONS (MySQL 8.x)
-- ============================================================================
-- 1. Deployment Privileges:
--    * Running 02_logic.sql requires CREATE VIEW, SHOW VIEW, CREATE ROUTINE,
--      ALTER ROUTINE, and TRIGGER privileges on `hotel_reservation_system.*`.
--    * All objects omit explicit DEFINER clauses so MySQL defaults to
--      DEFINER = CURRENT_USER (avoids SUPER / SET_USER_ID errors on managed
--      cloud instances such as AWS RDS or Cloud SQL).
--    * Binary Logging Restriction (log_bin = ON, default in MySQL 8.0):
--      When `log_bin_trust_function_creators = OFF` (default), MySQL 8.0
--      requires the SUPER privilege (or BINLOG_ADMIN in 8.0.14+ only when
--      log_bin_trust_function_creators = ON) to execute CREATE TRIGGER, and
--      rejects non-DETERMINISTIC stored functions that read tables (Error 1418).
--      To avoid Error 1418, rate resolution is implemented as a stored
--      procedure (`sp_resolve_room_rate`) rather than a stored function. If
--      deploying triggers without SUPER, an administrator must first enable:
--        SET GLOBAL log_bin_trust_function_creators = 1;
--
-- 2. Application Runtime Privileges:
--    * Application accounts need EXECUTE on stored procedures, SELECT on views,
--      and DML privileges as required. For strongest integrity, revoke direct
--      INSERT/UPDATE on `booking_rooms` from application roles and route all
--      allocations through `sp_create_reservation` / `sp_allocate_booking_room`,
--      and route booking lifecycle changes through `sp_update_booking_status`.
--
-- 3. MySQL Trigger & Transaction Restrictions (Defense-in-Depth Design):
--    * MySQL triggers CANNOT execute START TRANSACTION, COMMIT, ROLLBACK, or
--      SAVEPOINT, and CANNOT modify the table that invoked them (Error 1442)
--      or return result sets (Error 1415).
--    * Therefore:
--        (a) Multi-room atomic reservations MUST use `sp_create_reservation`,
--            which opens an InnoDB transaction, locks all requested `rooms`
--            rows in ascending `room_id` order (`FOR UPDATE OF r`) BEFORE
--            locking `booking_rooms`/`bookings`, validates every room and the
--            minimum 1-night overnight rule, and rolls back if ANY room fails.
--        (b) `sp_allocate_booking_room` and `sp_update_booking_status` follow
--            the same standardized `rooms (ASC room_id) -> bookings` lock order
--            to minimize lock-order inversion deadlocks. Application clients
--            should still implement standard retry handling for transient
--            InnoDB `ER_LOCK_DEADLOCK` (1213) under concurrent raw DML.
--        (c) Direct `INSERT` / `UPDATE` on `booking_rooms`, `booking_services`,
--            `bookings`, `payments`, and `seasonal_pricing` are guarded by
--            `BEFORE` triggers (`trg_*_bi_*`, `trg_*_bu_*`) raising
--            `SIGNAL SQLSTATE '45000'` on invariant violations.
--        (d) Under `AUTOCOMMIT = 1`, a single-statement multi-row direct
--            INSERT that fails on one row rolls back atomically; however,
--            separate direct INSERT statements cannot be rolled back by a
--            trigger once earlier statements have committed.
--
-- 4. Seed-Data Loading Guard:
--    * Set `SET @skip_audit_triggers = 1;` before loading pre-seeded audit/seed
--      rows in `03_data.sql` and `SET @skip_audit_triggers = 0;` afterward so
--      seed operations never emit duplicate audit log entries.
-- ============================================================================

USE hotel_reservation_system;

-- ----------------------------------------------------------------------------
-- Clean drop for idempotent re-runs
-- ----------------------------------------------------------------------------
DROP VIEW IF EXISTS vw_room_occupancy_summary;
DROP VIEW IF EXISTS vw_booking_invoice_summary;
DROP VIEW IF EXISTS vw_customer_bill;

DROP TRIGGER IF EXISTS trg_seasonal_pricing_bu_validate;
DROP TRIGGER IF EXISTS trg_seasonal_pricing_bi_validate;
DROP TRIGGER IF EXISTS trg_payments_bi_validate;
DROP TRIGGER IF EXISTS trg_booking_services_bu_validate;
DROP TRIGGER IF EXISTS trg_booking_services_bi_validate;
DROP TRIGGER IF EXISTS trg_room_types_au_price_history;
DROP TRIGGER IF EXISTS trg_rooms_au_status_log;
DROP TRIGGER IF EXISTS trg_bookings_au_status_sync;
DROP TRIGGER IF EXISTS trg_bookings_bu_validate_dates;
DROP TRIGGER IF EXISTS trg_booking_rooms_bu_validate;
DROP TRIGGER IF EXISTS trg_booking_rooms_bi_validate;

DROP PROCEDURE IF EXISTS sp_archive_booking;
DROP PROCEDURE IF EXISTS sp_update_room_status;
DROP PROCEDURE IF EXISTS sp_update_booking_status;
DROP PROCEDURE IF EXISTS sp_allocate_booking_room;
DROP PROCEDURE IF EXISTS sp_create_reservation;
DROP PROCEDURE IF EXISTS sp_get_available_rooms;
DROP PROCEDURE IF EXISTS sp_resolve_room_rate;


-- ============================================================================
-- 1. VIEWS (BILLING & OCCUPANCY SUPPORT)
-- ============================================================================

-- 1.1 Customer Billing View (Req #8)
-- Aggregates bookings, invoices, and payments independently per customer_id
-- BEFORE joining to customers, eliminating Cartesian join fan-out.
CREATE OR REPLACE VIEW vw_customer_bill AS
SELECT
    c.customer_id,
    c.full_name AS customer_name,
    COALESCE(bs.total_reservations, 0) AS total_reservations,
    COALESCE(inv.total_bill, 0.00) AS total_bill,
    COALESCE(pay.total_paid, 0.00) AS total_paid,
    COALESCE(inv.total_bill, 0.00) - COALESCE(pay.total_paid, 0.00) AS outstanding_balance
FROM customers c
LEFT JOIN (
    SELECT
        customer_id,
        COUNT(booking_id) AS total_reservations
    FROM bookings
    GROUP BY customer_id
) AS bs ON c.customer_id = bs.customer_id
LEFT JOIN (
    SELECT
        b.customer_id,
        SUM(i.total_amount) AS total_bill
    FROM bookings b
    INNER JOIN invoices i ON b.booking_id = i.booking_id
    GROUP BY b.customer_id
) AS inv ON c.customer_id = inv.customer_id
LEFT JOIN (
    SELECT
        b.customer_id,
        SUM(p.amount) AS total_paid
    FROM bookings b
    INNER JOIN payments p ON b.booking_id = p.booking_id
    GROUP BY b.customer_id
) AS pay ON c.customer_id = pay.customer_id;

-- 1.2 Per-Booking Invoice & Settlement Summary View (Req #8 support)
-- Replaces legacy `view_invoices_paid` with fan-out-safe multi-room &
-- multi-service aggregation using frozen `booked_price_per_night` snapshots.
CREATE OR REPLACE VIEW vw_booking_invoice_summary AS
SELECT
    b.booking_id,
    b.customer_id,
    c.full_name AS customer_name,
    b.status AS booking_status,
    DATEDIFF(b.check_out, b.check_in) AS nights,
    COALESCE(rc.room_charges, 0.00) AS room_charges,
    COALESCE(sc.service_charges, 0.00) AS service_charges,
    COALESCE(rc.room_charges, 0.00) + COALESCE(sc.service_charges, 0.00) AS calculated_subtotal,
    COALESCE(i.total_amount, 0.00) AS invoiced_amount,
    COALESCE(pt.paid_amount, 0.00) AS paid_amount,
    COALESCE(i.total_amount, 0.00) - COALESCE(pt.paid_amount, 0.00) AS balance_due
FROM bookings b
INNER JOIN customers c ON b.customer_id = c.customer_id
LEFT JOIN (
    SELECT
        br.booking_id,
        SUM(DATEDIFF(b2.check_out, b2.check_in) * br.booked_price_per_night) AS room_charges
    FROM booking_rooms br
    INNER JOIN bookings b2 ON br.booking_id = b2.booking_id
    GROUP BY br.booking_id
) AS rc ON b.booking_id = rc.booking_id
LEFT JOIN (
    SELECT
        bs.booking_id,
        SUM(bs.quantity * bs.booked_price) AS service_charges
    FROM booking_services bs
    GROUP BY bs.booking_id
) AS sc ON b.booking_id = sc.booking_id
LEFT JOIN invoices i ON b.booking_id = i.booking_id
LEFT JOIN (
    SELECT
        p.booking_id,
        SUM(p.amount) AS paid_amount
    FROM payments p
    GROUP BY p.booking_id
) AS pt ON b.booking_id = pt.booking_id;

-- 1.3 Live Room Occupancy Summary View (Req #9)
CREATE OR REPLACE VIEW vw_room_occupancy_summary AS
SELECT
    rt.type_id,
    rt.type_name AS room_type,
    rt.price_per_night,
    COUNT(r.room_id) AS total_rooms,
    SUM(CASE WHEN r.current_status = 'available'   THEN 1 ELSE 0 END) AS available_rooms,
    SUM(CASE WHEN r.current_status = 'occupied'    THEN 1 ELSE 0 END) AS occupied_rooms,
    SUM(CASE WHEN r.current_status = 'reserved'    THEN 1 ELSE 0 END) AS reserved_rooms,
    SUM(CASE WHEN r.current_status = 'maintenance' THEN 1 ELSE 0 END) AS maintenance_rooms,
    ROUND(
        100.0 * SUM(CASE WHEN r.current_status = 'occupied' THEN 1 ELSE 0 END)
        / NULLIF(COUNT(r.room_id), 0),
        2
    ) AS live_occupancy_pct
FROM room_types rt
LEFT JOIN rooms r ON rt.type_id = r.type_id
GROUP BY rt.type_id, rt.type_name, rt.price_per_night;


-- ============================================================================
-- 2. STORED PROCEDURES
-- ============================================================================

DELIMITER $$

-- ----------------------------------------------------------------------------
-- 2.1 sp_resolve_room_rate (Req #1 & #2 helper)
-- Resolves the applicable nightly rate for a room on a booking's check-in date:
-- checks `seasonal_pricing` first (matching room's type_id & DATE(check_in)),
-- falling back to `room_types.price_per_night`.
-- Read-only & no result set -> safe to call from BEFORE INSERT/UPDATE triggers.
-- ----------------------------------------------------------------------------
CREATE PROCEDURE sp_resolve_room_rate(
    IN  p_room_id   INT,
    IN  p_check_in  DATETIME,
    OUT p_rate      DECIMAL(10,2)
)
READS SQL DATA
BEGIN
    DECLARE v_not_found TINYINT DEFAULT 0;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_not_found = 1;

    SET p_rate = NULL;

    SELECT COALESCE(
        (
            SELECT sp.season_price
            FROM seasonal_pricing sp
            WHERE sp.type_id = r.type_id
              AND DATE(p_check_in) BETWEEN sp.start_date AND sp.end_date
            ORDER BY sp.season_id DESC
            LIMIT 1
        ),
        rt.price_per_night
    )
    INTO p_rate
    FROM rooms r
    INNER JOIN room_types rt ON r.type_id = rt.type_id
    WHERE r.room_id = p_room_id;

    IF v_not_found = 1 OR p_rate IS NULL THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Cannot resolve room rate: target room_id does not exist.';
    END IF;
END$$


-- ----------------------------------------------------------------------------
-- 2.2 sp_get_available_rooms (Req #10)
-- Date-based room availability procedure. Excludes rooms in 'maintenance'
-- and any room allocated to a non-cancelled booking overlapping [p_check_in, p_check_out).
-- Pass p_type_id = NULL for all room types, or a specific type_id to filter.
-- ----------------------------------------------------------------------------
CREATE PROCEDURE sp_get_available_rooms(
    IN p_check_in   DATETIME,
    IN p_check_out  DATETIME,
    IN p_type_id    INT
)
READS SQL DATA
BEGIN
    IF p_check_in IS NULL
       OR p_check_out IS NULL
       OR p_check_out <= p_check_in
       OR DATEDIFF(p_check_out, p_check_in) < 1 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Invalid availability window: minimum stay is 1 overnight night (check_out date must be after check_in date).';
    END IF;

    SELECT
        r.room_id,
        r.room_number,
        rt.type_id,
        rt.type_name AS room_type,
        rt.price_per_night,
        r.floor,
        r.capacity,
        r.current_status
    FROM rooms r
    INNER JOIN room_types rt ON r.type_id = rt.type_id
    WHERE r.current_status <> 'maintenance'
      AND (p_type_id IS NULL OR r.type_id = p_type_id)
      AND NOT EXISTS (
          SELECT 1
          FROM booking_rooms br
          INNER JOIN bookings existing ON br.booking_id = existing.booking_id
          WHERE br.room_id = r.room_id
            AND existing.status <> 'cancelled'
            AND existing.check_in < p_check_out
            AND existing.check_out > p_check_in
      )
    ORDER BY r.room_number ASC;
END$$


-- ----------------------------------------------------------------------------
-- 2.3 sp_create_reservation (Req #1, #3, #4, #5, #6)
-- Concurrency-safe multi-room reservation creation in a single InnoDB txn:
--   1. Validates inputs and JSON array of distinct positive room_id values.
--   2. Locks ALL requested `rooms` rows in ascending `room_id` order via
--      `SELECT ... FOR UPDATE` BEFORE checking existing reservations.
--   3. Rejects missing rooms or rooms in 'maintenance'.
--   4. Validates ALL requested rooms against overlapping non-cancelled bookings
--      (`FOR UPDATE`); rolls back the entire transaction if ANY room conflicts.
--   5. Inserts `bookings`, inserts `booking_rooms` (auto-capturing seasonal or
--      catalog `booked_price_per_night`), updates imminent 'available' rooms to
--      'reserved' (audited by `trg_rooms_au_status_log`), and records a
--      'Room Assignment' entry in `employee_activity_logs`.
-- ----------------------------------------------------------------------------
CREATE PROCEDURE sp_create_reservation(
    IN  p_customer_id    INT,
    IN  p_employee_id    INT,
    IN  p_check_in       DATETIME,
    IN  p_check_out      DATETIME,
    IN  p_room_ids_json  JSON,
    OUT p_booking_id     INT
)
MODIFIES SQL DATA
BEGIN
    DECLARE v_requested_count  INT DEFAULT 0;
    DECLARE v_distinct_count   INT DEFAULT 0;
    DECLARE v_locked_count     INT DEFAULT 0;
    DECLARE v_maint_count      INT DEFAULT 0;
    DECLARE v_conflict_count   INT DEFAULT 0;
    DECLARE v_exists_count     INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    SET p_booking_id = NULL;

    -- Input & date-range validation (minimum 1 overnight stay)
    IF p_check_in IS NULL
       OR p_check_out IS NULL
       OR p_check_out <= p_check_in
       OR DATEDIFF(p_check_out, p_check_in) < 1 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Invalid reservation dates: minimum stay is 1 overnight night (check_out date must be after check_in date).';
    END IF;

    IF p_room_ids_json IS NULL
       OR NOT JSON_VALID(p_room_ids_json)
       OR JSON_TYPE(p_room_ids_json) <> 'ARRAY'
       OR JSON_LENGTH(p_room_ids_json) = 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'p_room_ids_json must be a non-empty JSON array of room_id integers.';
    END IF;

    SET v_requested_count = JSON_LENGTH(p_room_ids_json);

    SELECT COUNT(DISTINCT jt.room_id)
    INTO v_distinct_count
    FROM JSON_TABLE(
        p_room_ids_json,
        '$[*]' COLUMNS (
            room_id INT PATH '$',
            raw_val JSON PATH '$'
        )
    ) AS jt
    WHERE JSON_TYPE(jt.raw_val) = 'INTEGER'
      AND jt.room_id IS NOT NULL
      AND jt.room_id > 0;

    IF v_distinct_count <> v_requested_count THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'p_room_ids_json must contain distinct positive integer room_id values.';
    END IF;

    SELECT COUNT(*) INTO v_exists_count
    FROM customers
    WHERE customer_id = p_customer_id;

    IF v_exists_count = 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Invalid customer_id: customer does not exist.';
    END IF;

    SELECT COUNT(*) INTO v_exists_count
    FROM employees
    WHERE employee_id = p_employee_id;

    IF v_exists_count = 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Invalid employee_id: employee does not exist.';
    END IF;

    START TRANSACTION;

    -- Step 1: Acquire InnoDB exclusive locks on all requested room rows in
    -- guaranteed ascending room_id order BEFORE checking existing bookings.
    -- Sorting the JSON_TABLE IDs first and point-locking `rooms` by PK prevents
    -- the MySQL optimizer from joining JSON_TABLE in input array order before sort.
    BEGIN
        DECLARE v_done TINYINT DEFAULT 0;
        DECLARE v_row_missing TINYINT DEFAULT 0;
        DECLARE v_cur_room_id INT;
        DECLARE v_cur_status ENUM('available', 'occupied', 'maintenance', 'reserved');
        DECLARE cur_sorted_req CURSOR FOR
            SELECT DISTINCT jt.room_id
            FROM JSON_TABLE(
                p_room_ids_json,
                '$[*]' COLUMNS (room_id INT PATH '$')
            ) AS jt
            ORDER BY jt.room_id ASC;
        DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;

        OPEN cur_sorted_req;
        lock_rooms_loop: LOOP
            SET v_done = 0;
            FETCH cur_sorted_req INTO v_cur_room_id;
            IF v_done = 1 THEN
                LEAVE lock_rooms_loop;
            END IF;

            SET v_row_missing = 0;
            BEGIN
                DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_row_missing = 1;
                SELECT r.current_status
                INTO v_cur_status
                FROM rooms r
                WHERE r.room_id = v_cur_room_id
                FOR UPDATE;
            END;

            IF v_row_missing = 0 THEN
                SET v_locked_count = v_locked_count + 1;
                IF v_cur_status = 'maintenance' THEN
                    SET v_maint_count = v_maint_count + 1;
                END IF;
            END IF;
        END LOOP;
        CLOSE cur_sorted_req;
    END;

    IF v_locked_count <> v_requested_count THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Reservation rejected: one or more requested room_id values do not exist.';
    END IF;

    IF v_maint_count > 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Reservation rejected: one or more requested rooms are under maintenance.';
    END IF;

    -- Step 2: Check ALL requested rooms for overlapping non-cancelled bookings.
    SELECT COUNT(*)
    INTO v_conflict_count
    FROM booking_rooms br
    INNER JOIN bookings existing ON br.booking_id = existing.booking_id
    INNER JOIN JSON_TABLE(
        p_room_ids_json,
        '$[*]' COLUMNS (room_id INT PATH '$')
    ) AS req ON br.room_id = req.room_id
    WHERE existing.status <> 'cancelled'
      AND existing.check_in < p_check_out
      AND existing.check_out > p_check_in
    FOR UPDATE OF br, existing;

    IF v_conflict_count > 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Reservation conflict: one or more requested rooms are already booked for the selected dates.';
    END IF;

    -- Step 3: Insert booking header and room allocations (0.00 sentinel lets
    -- trg_booking_rooms_bi_validate capture each room's applicable rate).
    INSERT INTO bookings (customer_id, employee_id, check_in, check_out, status)
    VALUES (p_customer_id, p_employee_id, p_check_in, p_check_out, 'booked');

    SET p_booking_id = LAST_INSERT_ID();

    INSERT INTO booking_rooms (booking_id, room_id, booked_price_per_night)
    SELECT p_booking_id, req.room_id, 0.00
    FROM JSON_TABLE(
        p_room_ids_json,
        '$[*]' COLUMNS (room_id INT PATH '$')
    ) AS req
    ORDER BY req.room_id ASC;

    -- Step 4: Mark physically vacant rooms as 'reserved' for immediate/next-day arrivals.
    -- Updating `rooms` fires `trg_rooms_au_status_log` automatically.
    IF DATE(p_check_in) <= DATE_ADD(CURRENT_DATE, INTERVAL 1 DAY) THEN
        UPDATE rooms r
        INNER JOIN JSON_TABLE(
            p_room_ids_json,
            '$[*]' COLUMNS (room_id INT PATH '$')
        ) AS req ON r.room_id = req.room_id
        SET r.current_status = 'reserved'
        WHERE r.current_status = 'available';
    END IF;

    -- Step 5: Record employee activity audit entry
    INSERT INTO employee_activity_logs (employee_id, booking_id, action_type, action_details, action_time)
    VALUES (
        p_employee_id,
        p_booking_id,
        'Room Assignment',
        CONCAT(
            'Created reservation #', p_booking_id,
            ' for rooms ', CAST(p_room_ids_json AS CHAR),
            ' (', DATE_FORMAT(p_check_in, '%Y-%m-%d %H:%i'),
            ' to ', DATE_FORMAT(p_check_out, '%Y-%m-%d %H:%i'), ')'
        ),
        NOW()
    );

    COMMIT;
END$$


-- ----------------------------------------------------------------------------
-- 2.4 sp_allocate_booking_room (Req #1, #3, #4)
-- Transactionally adds a single room to an existing active ('booked' or
-- 'checked-in') booking using standardized `rooms -> bookings` lock order.
-- Synchronizes `rooms.current_status` and logs the assignment.
-- Pass p_override_price = NULL (or 0.00) for automatic rate capture.
-- ----------------------------------------------------------------------------
CREATE PROCEDURE sp_allocate_booking_room(
    IN p_booking_id      INT,
    IN p_room_id         INT,
    IN p_override_price  DECIMAL(10,2)
)
MODIFIES SQL DATA
BEGIN
    DECLARE v_room_status          ENUM('available', 'occupied', 'maintenance', 'reserved');
    DECLARE v_booking_status       ENUM('booked', 'checked-in', 'checked-out', 'cancelled');
    DECLARE v_booking_employee_id  INT;
    DECLARE v_check_in             DATETIME;
    DECLARE v_check_out            DATETIME;
    DECLARE v_conflict_count       INT DEFAULT 0;
    DECLARE v_occupied_count       INT DEFAULT 0;
    DECLARE v_not_found            TINYINT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_not_found = 1;

    IF p_override_price IS NOT NULL AND p_override_price < 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Invalid override price: booked_price_per_night cannot be negative.';
    END IF;

    START TRANSACTION;

    -- Standardized lock order: lock target room row BEFORE locking booking row
    SET v_not_found = 0;
    SELECT r.current_status
    INTO v_room_status
    FROM rooms r
    WHERE r.room_id = p_room_id
    FOR UPDATE;

    IF v_not_found = 1 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Invalid room_id: target room does not exist.';
    END IF;

    SET v_not_found = 0;
    SELECT b.status, b.employee_id, b.check_in, b.check_out
    INTO v_booking_status, v_booking_employee_id, v_check_in, v_check_out
    FROM bookings b
    WHERE b.booking_id = p_booking_id
    FOR UPDATE;

    IF v_not_found = 1 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Invalid booking_id: target booking does not exist.';
    END IF;

    IF v_booking_status IN ('checked-out', 'cancelled') THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Cannot allocate rooms to a checked-out or cancelled booking.';
    END IF;

    IF v_room_status = 'maintenance' THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Cannot allocate a room currently under maintenance.';
    END IF;

    IF v_booking_status = 'checked-in' THEN
        SELECT COUNT(*)
        INTO v_occupied_count
        FROM booking_rooms br
        INNER JOIN bookings b2 ON br.booking_id = b2.booking_id
        WHERE br.room_id = p_room_id
          AND b2.booking_id <> p_booking_id
          AND b2.status = 'checked-in'
        FOR UPDATE OF br, b2;

        IF v_occupied_count > 0 THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Allocation rejected: target room is currently occupied by another checked-in booking.';
        END IF;
    END IF;

    SELECT COUNT(*)
    INTO v_conflict_count
    FROM booking_rooms br
    INNER JOIN bookings existing ON br.booking_id = existing.booking_id
    WHERE br.room_id = p_room_id
      AND existing.status <> 'cancelled'
      AND existing.check_in < v_check_out
      AND existing.check_out > v_check_in
    FOR UPDATE OF br, existing;

    IF v_conflict_count > 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Allocation conflict: room is already booked for overlapping dates.';
    END IF;

    INSERT INTO booking_rooms (booking_id, room_id, booked_price_per_night)
    VALUES (p_booking_id, p_room_id, COALESCE(p_override_price, 0.00));

    -- Synchronize room operational status with booking lifecycle
    IF v_booking_status = 'checked-in' AND v_room_status <> 'occupied' THEN
        UPDATE rooms
        SET current_status = 'occupied'
        WHERE room_id = p_room_id;
    ELSEIF v_booking_status = 'booked'
       AND DATE(v_check_in) <= DATE_ADD(CURRENT_DATE, INTERVAL 1 DAY)
       AND v_room_status = 'available' THEN
        UPDATE rooms
        SET current_status = 'reserved'
        WHERE room_id = p_room_id;
    END IF;

    INSERT INTO employee_activity_logs (employee_id, booking_id, action_type, action_details, action_time)
    VALUES (
        COALESCE(@current_employee_id, v_booking_employee_id),
        p_booking_id,
        'Room Assignment',
        CONCAT('Allocated room_id #', p_room_id, ' to booking #', p_booking_id),
        NOW()
    );

    COMMIT;
END$$


-- ----------------------------------------------------------------------------
-- 2.5 sp_update_booking_status (Req #5 & #6)
-- Transactionally transitions a booking status ('booked', 'checked-in',
-- 'checked-out', 'cancelled'), attributing the action to p_employee_id.
-- Acquires locks in standardized `rooms (ASC room_id) -> bookings` order
-- BEFORE updating `bookings` to avoid lock-order inversion deadlocks.
-- ----------------------------------------------------------------------------
CREATE PROCEDURE sp_update_booking_status(
    IN p_booking_id   INT,
    IN p_new_status   ENUM('booked', 'checked-in', 'checked-out', 'cancelled'),
    IN p_employee_id  INT
)
MODIFIES SQL DATA
BEGIN
    DECLARE v_emp_count      INT DEFAULT 0;
    DECLARE v_booking_count  INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        SET @current_employee_id = NULL;
        ROLLBACK;
        RESIGNAL;
    END;

    IF p_new_status IS NULL THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Invalid status: target booking status cannot be NULL.';
    END IF;

    IF p_employee_id IS NOT NULL THEN
        SELECT COUNT(*) INTO v_emp_count
        FROM employees
        WHERE employee_id = p_employee_id;

        IF v_emp_count = 0 THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Invalid employee_id: employee does not exist.';
        END IF;
    END IF;

    START TRANSACTION;

    -- Standardized lock order: lock assigned rooms in ascending room_id order
    -- BEFORE locking the booking header row.
    BEGIN
        DECLARE v_done TINYINT DEFAULT 0;
        DECLARE v_cur_room_id INT;
        DECLARE cur_lock_booking_rooms CURSOR FOR
            SELECT r.room_id
            FROM booking_rooms br
            INNER JOIN rooms r ON br.room_id = r.room_id
            WHERE br.booking_id = p_booking_id
            ORDER BY r.room_id ASC
            FOR UPDATE OF r;
        DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;

        OPEN cur_lock_booking_rooms;
        lock_br_loop: LOOP
            FETCH cur_lock_booking_rooms INTO v_cur_room_id;
            IF v_done = 1 THEN
                LEAVE lock_br_loop;
            END IF;
        END LOOP;
        CLOSE cur_lock_booking_rooms;
    END;

    SELECT COUNT(*)
    INTO v_booking_count
    FROM bookings
    WHERE booking_id = p_booking_id
    FOR UPDATE;

    IF v_booking_count = 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Invalid booking_id: target booking does not exist.';
    END IF;

    SET @current_employee_id = p_employee_id;

    UPDATE bookings
    SET status = p_new_status
    WHERE booking_id = p_booking_id;

    SET @current_employee_id = NULL;

    COMMIT;
END$$


-- ----------------------------------------------------------------------------
-- 2.6 sp_update_room_status (Req #5 & #6)
-- Updates a room's operational status (e.g., to/from 'maintenance'),
-- enforcing consistency with active 'checked-in' bookings, relying on
-- `trg_rooms_au_status_log` for `room_status_logs`, and explicitly recording
-- `employee_activity_logs` when `p_employee_id` is provided.
-- ----------------------------------------------------------------------------
CREATE PROCEDURE sp_update_room_status(
    IN p_room_id      INT,
    IN p_new_status   ENUM('available', 'occupied', 'maintenance', 'reserved'),
    IN p_employee_id  INT,
    IN p_reason       TEXT
)
MODIFIES SQL DATA
BEGIN
    DECLARE v_old_status        ENUM('available', 'occupied', 'maintenance', 'reserved');
    DECLARE v_room_number       VARCHAR(10);
    DECLARE v_checked_in_count  INT DEFAULT 0;
    DECLARE v_not_found         TINYINT DEFAULT 0;
    DECLARE v_emp_count         INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_not_found = 1;

    IF p_new_status IS NULL THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Invalid room status: new status cannot be NULL.';
    END IF;

    IF p_employee_id IS NOT NULL THEN
        SELECT COUNT(*) INTO v_emp_count
        FROM employees
        WHERE employee_id = p_employee_id;

        IF v_emp_count = 0 THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Invalid employee_id: employee does not exist.';
        END IF;
    END IF;

    START TRANSACTION;

    SET v_not_found = 0;
    SELECT r.current_status, r.room_number
    INTO v_old_status, v_room_number
    FROM rooms r
    WHERE r.room_id = p_room_id
    FOR UPDATE;

    IF v_not_found = 1 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Invalid room_id: target room does not exist.';
    END IF;

    SELECT COUNT(*)
    INTO v_checked_in_count
    FROM booking_rooms br
    INNER JOIN bookings b ON br.booking_id = b.booking_id
    WHERE br.room_id = p_room_id
      AND b.status = 'checked-in';

    IF v_checked_in_count > 0 AND p_new_status <> 'occupied' THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Cannot change room status: room is currently occupied by an active checked-in booking.';
    END IF;

    IF v_checked_in_count = 0 AND p_new_status = 'occupied' THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Cannot mark room as occupied: no active checked-in booking is assigned to this room.';
    END IF;

    IF v_old_status <> p_new_status THEN
        UPDATE rooms
        SET current_status = p_new_status
        WHERE room_id = p_room_id;

        IF p_employee_id IS NOT NULL THEN
            INSERT INTO employee_activity_logs (employee_id, booking_id, action_type, action_details, action_time)
            VALUES (
                p_employee_id,
                NULL,
                'Room Status Change',
                CONCAT(
                    'Changed room ', v_room_number, ' status from ', v_old_status, ' to ', p_new_status,
                    IF(p_reason IS NULL OR p_reason = '', '', CONCAT(' (', p_reason, ')'))
                ),
                NOW()
            );
        END IF;
    END IF;

    COMMIT;
END$$


-- ----------------------------------------------------------------------------
-- 2.7 sp_archive_booking (Req #7)
-- Archives a completed ('checked-out') or 'cancelled' booking into the decoupled
-- `booking_history` and `booking_history_rooms` tables, preserving customer,
-- room, and nightly rate snapshots.
-- Set `p_purge_live = TRUE` to remove the archived live records after verifying
-- that any invoiced balance is fully settled.
-- ----------------------------------------------------------------------------
CREATE PROCEDURE sp_archive_booking(
    IN p_booking_id  INT,
    IN p_purge_live  BOOLEAN
)
MODIFIES SQL DATA
BEGIN
    DECLARE v_customer_id     INT;
    DECLARE v_customer_name   VARCHAR(100);
    DECLARE v_employee_id     INT;
    DECLARE v_check_in        DATETIME;
    DECLARE v_check_out       DATETIME;
    DECLARE v_status          ENUM('booked', 'checked-in', 'checked-out', 'cancelled');
    DECLARE v_invoiced_amt    DECIMAL(10,2);
    DECLARE v_paid_amt        DECIMAL(10,2);
    DECLARE v_computed_amt    DECIMAL(10,2);
    DECLARE v_total_billed    DECIMAL(10,2);
    DECLARE v_history_id      INT;
    DECLARE v_already_exists  INT DEFAULT 0;
    DECLARE v_not_found       TINYINT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_not_found = 1;

    START TRANSACTION;

    SET v_not_found = 0;
    SELECT
        b.customer_id,
        c.full_name,
        b.employee_id,
        b.check_in,
        b.check_out,
        b.status
    INTO
        v_customer_id,
        v_customer_name,
        v_employee_id,
        v_check_in,
        v_check_out,
        v_status
    FROM bookings b
    INNER JOIN customers c ON b.customer_id = c.customer_id
    WHERE b.booking_id = p_booking_id
    FOR UPDATE;

    IF v_not_found = 1 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Archive failed: target booking_id does not exist.';
    END IF;

    IF v_status NOT IN ('checked-out', 'cancelled') THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Archive rejected: only checked-out or cancelled bookings can be archived.';
    END IF;

    SELECT COUNT(*)
    INTO v_already_exists
    FROM booking_history
    WHERE booking_id = p_booking_id;

    IF v_already_exists > 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Archive rejected: booking_id already exists in booking_history.';
    END IF;

    SELECT i.total_amount
    INTO v_invoiced_amt
    FROM invoices i
    WHERE i.booking_id = p_booking_id;

    -- Reset v_not_found if no invoice exists (e.g., early cancellation)
    SET v_not_found = 0;

    SELECT COALESCE(SUM(p.amount), 0.00)
    INTO v_paid_amt
    FROM payments p
    WHERE p.booking_id = p_booking_id;

    SELECT
        COALESCE(
            (SELECT SUM(DATEDIFF(v_check_out, v_check_in) * br.booked_price_per_night)
             FROM booking_rooms br
             WHERE br.booking_id = p_booking_id),
            0.00
        ) +
        COALESCE(
            (SELECT SUM(bs.quantity * bs.booked_price)
             FROM booking_services bs
             WHERE bs.booking_id = p_booking_id),
            0.00
        )
    INTO v_computed_amt;

    SET v_total_billed = CASE
        WHEN v_invoiced_amt IS NOT NULL THEN v_invoiced_amt
        WHEN v_status = 'checked-out' THEN v_computed_amt
        ELSE NULL
    END;

    INSERT INTO booking_history (
        booking_id,
        customer_id,
        customer_name_snapshot,
        employee_id,
        check_in,
        check_out,
        status,
        total_billed_amount,
        archived_at
    )
    VALUES (
        p_booking_id,
        v_customer_id,
        v_customer_name,
        v_employee_id,
        v_check_in,
        v_check_out,
        v_status,
        v_total_billed,
        NOW()
    );

    SET v_history_id = LAST_INSERT_ID();

    INSERT INTO booking_history_rooms (
        history_id,
        room_id,
        room_number_snapshot,
        type_name_snapshot,
        booked_price_per_night
    )
    SELECT
        v_history_id,
        br.room_id,
        r.room_number,
        rt.type_name,
        br.booked_price_per_night
    FROM booking_rooms br
    INNER JOIN rooms r ON br.room_id = r.room_id
    INNER JOIN room_types rt ON r.type_id = rt.type_id
    WHERE br.booking_id = p_booking_id
    ORDER BY br.room_id ASC;

    IF COALESCE(p_purge_live, FALSE) = TRUE THEN
        IF v_status = 'checked-out' AND v_invoiced_amt IS NULL AND v_computed_amt > 0.00 THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Purge rejected: cannot delete uninvoiced checked-out booking with non-zero charges.';
        END IF;

        IF COALESCE(v_invoiced_amt, 0.00) > COALESCE(v_paid_amt, 0.00) THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Purge rejected: cannot delete live booking with an unpaid invoice balance.';
        END IF;

        -- Remove RESTRICT-protected financial ledger rows first, then booking
        -- (CASCADE removes booking_rooms, booking_services, booking_guests, customer_feedback).
        DELETE FROM payments WHERE booking_id = p_booking_id;
        DELETE FROM invoices WHERE booking_id = p_booking_id;
        DELETE FROM bookings WHERE booking_id = p_booking_id;
    END IF;

    COMMIT;
END$$


-- ============================================================================
-- 3. TRIGGERS (DIRECT-WRITE VALIDATION, RATE CAPTURE & AUDIT LOGGING)
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 3.1 trg_booking_rooms_bi_validate (Req #1, #2, #3)
-- Guards direct INSERT into `booking_rooms`:
--   * Locks the target `rooms` row (`FOR UPDATE`) to serialize concurrent writes.
--   * Rejects 'maintenance' rooms for active ('booked', 'checked-in') stays.
--   * Rejects overlapping non-cancelled bookings via `SIGNAL SQLSTATE '45000'`.
--   * Auto-populates `booked_price_per_night` when omitted (default 0.00), while
--     preserving explicitly supplied historical rates (> 0).
-- ----------------------------------------------------------------------------
CREATE TRIGGER trg_booking_rooms_bi_validate
BEFORE INSERT ON booking_rooms
FOR EACH ROW
BEGIN
    DECLARE v_room_status     ENUM('available', 'occupied', 'maintenance', 'reserved');
    DECLARE v_check_in        DATETIME;
    DECLARE v_check_out       DATETIME;
    DECLARE v_booking_status  ENUM('booked', 'checked-in', 'checked-out', 'cancelled');
    DECLARE v_conflict_count  INT DEFAULT 0;
    DECLARE v_resolved_rate   DECIMAL(10,2);
    DECLARE v_not_found       TINYINT DEFAULT 0;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_not_found = 1;

    SET v_not_found = 0;
    SELECT r.current_status
    INTO v_room_status
    FROM rooms r
    WHERE r.room_id = NEW.room_id
    FOR UPDATE;

    IF v_not_found = 1 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Invalid room_id: target room does not exist.';
    END IF;

    SET v_not_found = 0;
    SELECT b.check_in, b.check_out, b.status
    INTO v_check_in, v_check_out, v_booking_status
    FROM bookings b
    WHERE b.booking_id = NEW.booking_id;

    IF v_not_found = 1 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Invalid booking_id: target booking does not exist.';
    END IF;

    IF v_booking_status IN ('booked', 'checked-in') AND v_room_status = 'maintenance' THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Allocation rejected: target room is currently under maintenance.';
    END IF;

    IF v_booking_status <> 'cancelled' THEN
        SELECT COUNT(*)
        INTO v_conflict_count
        FROM booking_rooms br
        INNER JOIN bookings existing ON br.booking_id = existing.booking_id
        WHERE br.room_id = NEW.room_id
          AND br.booking_id <> NEW.booking_id
          AND existing.status <> 'cancelled'
          AND existing.check_in < v_check_out
          AND existing.check_out > v_check_in;

        IF v_conflict_count > 0 THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Double-booking rejected: room is already booked for overlapping dates.';
        END IF;
    END IF;

    -- Auto-capture applicable rate only when sentinel 0.00 is used (or column omitted).
    -- Explicit positive values (historical seed snapshots or negotiated rates) are preserved.
    IF NEW.booked_price_per_night = 0.00 THEN
        CALL sp_resolve_room_rate(NEW.room_id, v_check_in, v_resolved_rate);
        SET NEW.booked_price_per_night = v_resolved_rate;
    END IF;
END$$


-- ----------------------------------------------------------------------------
-- 3.2 trg_booking_rooms_bu_validate (Req #2, #3)
-- Guards direct UPDATE on `booking_rooms`:
--   * Re-validates maintenance & date overlaps if booking_id or room_id changes.
--   * Protects historical `booked_price_per_night` on checked-out/cancelled stays.
-- ----------------------------------------------------------------------------
CREATE TRIGGER trg_booking_rooms_bu_validate
BEFORE UPDATE ON booking_rooms
FOR EACH ROW
BEGIN
    DECLARE v_room_status     ENUM('available', 'occupied', 'maintenance', 'reserved');
    DECLARE v_check_in        DATETIME;
    DECLARE v_check_out       DATETIME;
    DECLARE v_booking_status  ENUM('booked', 'checked-in', 'checked-out', 'cancelled');
    DECLARE v_conflict_count  INT DEFAULT 0;
    DECLARE v_resolved_rate   DECIMAL(10,2);
    DECLARE v_not_found       TINYINT DEFAULT 0;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_not_found = 1;

    SET v_not_found = 0;
    SELECT r.current_status
    INTO v_room_status
    FROM rooms r
    WHERE r.room_id = NEW.room_id
    FOR UPDATE;

    IF v_not_found = 1 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Invalid room_id: target room does not exist.';
    END IF;

    SET v_not_found = 0;
    SELECT b.check_in, b.check_out, b.status
    INTO v_check_in, v_check_out, v_booking_status
    FROM bookings b
    WHERE b.booking_id = NEW.booking_id;

    IF v_not_found = 1 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Invalid booking_id: target booking does not exist.';
    END IF;

    IF NEW.booking_id <> OLD.booking_id OR NEW.room_id <> OLD.room_id THEN
        IF v_booking_status IN ('booked', 'checked-in') AND v_room_status = 'maintenance' THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Update rejected: target room is currently under maintenance.';
        END IF;

        IF v_booking_status = 'checked-in' THEN
            SELECT COUNT(*)
            INTO v_conflict_count
            FROM booking_rooms br
            INNER JOIN bookings existing ON br.booking_id = existing.booking_id
            WHERE br.room_id = NEW.room_id
              AND br.booking_id <> NEW.booking_id
              AND existing.status = 'checked-in';

            IF v_conflict_count > 0 THEN
                SIGNAL SQLSTATE '45000'
                    SET MESSAGE_TEXT = 'Update rejected: target room is currently occupied by another checked-in booking.';
            END IF;
        END IF;

        IF v_booking_status <> 'cancelled' THEN
            SELECT COUNT(*)
            INTO v_conflict_count
            FROM booking_rooms br
            INNER JOIN bookings existing ON br.booking_id = existing.booking_id
            WHERE br.room_id = NEW.room_id
              AND NOT (br.booking_id = OLD.booking_id AND br.room_id = OLD.room_id)
              AND existing.status <> 'cancelled'
              AND existing.check_in < v_check_out
              AND existing.check_out > v_check_in;

            IF v_conflict_count > 0 THEN
                SIGNAL SQLSTATE '45000'
                    SET MESSAGE_TEXT = 'Double-booking rejected: updated room conflicts with an existing reservation.';
            END IF;
        END IF;
    END IF;

    IF NEW.booked_price_per_night <> OLD.booked_price_per_night
       AND v_booking_status IN ('checked-out', 'cancelled')
       AND COALESCE(@allow_historical_adjustment, 0) = 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Historical rate preserved: cannot modify booked_price_per_night on a checked-out or cancelled booking.';
    END IF;

    IF NEW.booked_price_per_night = 0.00 THEN
        CALL sp_resolve_room_rate(NEW.room_id, v_check_in, v_resolved_rate);
        SET NEW.booked_price_per_night = v_resolved_rate;
    END IF;
END$$


-- ----------------------------------------------------------------------------
-- 3.3 trg_bookings_bu_validate_dates (Req #3 & #5)
-- Prevents direct UPDATE on `bookings` from:
--   * violating the minimum 1-night overnight rule,
--   * performing invalid booking lifecycle transitions,
--   * checking in without rooms, on maintenance rooms, or over an already
--     checked-in room, or
--   * introducing room date-overlap double-bookings.
-- ----------------------------------------------------------------------------
CREATE TRIGGER trg_bookings_bu_validate_dates
BEFORE UPDATE ON bookings
FOR EACH ROW
BEGIN
    DECLARE v_assigned_count      INT DEFAULT 0;
    DECLARE v_maint_count         INT DEFAULT 0;
    DECLARE v_occupied_conflict   INT DEFAULT 0;
    DECLARE v_conflict_count      INT DEFAULT 0;

    IF NEW.check_out <= NEW.check_in OR DATEDIFF(NEW.check_out, NEW.check_in) < 1 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Invalid dates: minimum stay is 1 overnight night (check_out date must be after check_in date).';
    END IF;

    IF COALESCE(@skip_audit_triggers, 0) = 0 AND NEW.status <> OLD.status THEN
        IF OLD.status = 'checked-out' AND COALESCE(@allow_historical_adjustment, 0) = 0 THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Invalid status transition: checked-out bookings cannot revert to another status.';
        END IF;

        IF OLD.status IN ('booked', 'cancelled') AND NEW.status = 'checked-out' THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Invalid status transition: booking must be checked-in before checked-out.';
        END IF;
    END IF;

    IF NEW.status <> 'cancelled'
       AND (NEW.check_in <> OLD.check_in OR NEW.check_out <> OLD.check_out OR NEW.status <> OLD.status) THEN

        -- Lock assigned rooms in ascending room_id order BEFORE checking overlaps
        -- (avoids Error 1442 from FOR UPDATE on the invoking `bookings` table).
        BEGIN
            DECLARE v_done TINYINT DEFAULT 0;
            DECLARE v_cur_room_id INT;
            DECLARE v_cur_status ENUM('available', 'occupied', 'maintenance', 'reserved');
            DECLARE cur_lock_assigned CURSOR FOR
                SELECT r.room_id, r.current_status
                FROM booking_rooms br
                INNER JOIN rooms r ON br.room_id = r.room_id
                WHERE br.booking_id = NEW.booking_id
                ORDER BY r.room_id ASC
                FOR UPDATE OF r;
            DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;

            OPEN cur_lock_assigned;
            lock_assigned_loop: LOOP
                FETCH cur_lock_assigned INTO v_cur_room_id, v_cur_status;
                IF v_done = 1 THEN
                    LEAVE lock_assigned_loop;
                END IF;
                SET v_assigned_count = v_assigned_count + 1;
                IF v_cur_status = 'maintenance' THEN
                    SET v_maint_count = v_maint_count + 1;
                END IF;
            END LOOP;
            CLOSE cur_lock_assigned;
        END;

        IF NEW.status = 'checked-in' AND v_assigned_count = 0 THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Check-in rejected: booking has no rooms allocated.';
        END IF;

        IF NEW.status IN ('booked', 'checked-in') AND v_maint_count > 0 THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Update rejected: one or more assigned rooms are under maintenance.';
        END IF;

        IF NEW.status = 'checked-in' THEN
            SELECT COUNT(*)
            INTO v_occupied_conflict
            FROM booking_rooms br_self
            INNER JOIN booking_rooms br_other ON br_self.room_id = br_other.room_id
            INNER JOIN bookings existing ON br_other.booking_id = existing.booking_id
            WHERE br_self.booking_id = NEW.booking_id
              AND existing.booking_id <> NEW.booking_id
              AND existing.status = 'checked-in';

            IF v_occupied_conflict > 0 THEN
                SIGNAL SQLSTATE '45000'
                    SET MESSAGE_TEXT = 'Check-in rejected: one or more assigned rooms are still occupied by another checked-in booking.';
            END IF;
        END IF;

        IF NEW.check_in <> OLD.check_in OR NEW.check_out <> OLD.check_out OR OLD.status = 'cancelled' THEN
            SELECT COUNT(*)
            INTO v_conflict_count
            FROM booking_rooms br_self
            INNER JOIN booking_rooms br_other ON br_self.room_id = br_other.room_id
            INNER JOIN bookings existing ON br_other.booking_id = existing.booking_id
            WHERE br_self.booking_id = NEW.booking_id
              AND existing.booking_id <> NEW.booking_id
              AND existing.status <> 'cancelled'
              AND existing.check_in < NEW.check_out
              AND existing.check_out > NEW.check_in;

            IF v_conflict_count > 0 THEN
                SIGNAL SQLSTATE '45000'
                    SET MESSAGE_TEXT = 'Double-booking rejected: updated stay dates or status conflict with another reservation.';
            END IF;
        END IF;
    END IF;
END$$


-- ----------------------------------------------------------------------------
-- 3.4 trg_bookings_au_status_sync (Req #5 & #6)
-- Synchronizes room status & employee activity logs when `bookings.status`
-- changes, preserving 'maintenance', other 'checked-in' stays, and imminent
-- 'booked' reservations. Honors `@skip_audit_triggers = 1` during seed loads.
-- ----------------------------------------------------------------------------
CREATE TRIGGER trg_bookings_au_status_sync
AFTER UPDATE ON bookings
FOR EACH ROW
BEGIN
    DECLARE v_actor_employee_id  INT;
    DECLARE v_action_type        ENUM('Check-In', 'Check-Out', 'Room Assignment', 'Room Status Change', 'Cleaning', 'Other');

    IF COALESCE(@skip_audit_triggers, 0) = 0 AND OLD.status <> NEW.status THEN
        -- Update assigned rooms via booking_rooms (preserving 'maintenance' rooms)
        IF NEW.status = 'checked-in' THEN
            UPDATE rooms r
            INNER JOIN booking_rooms br ON r.room_id = br.room_id
            SET r.current_status = 'occupied'
            WHERE br.booking_id = NEW.booking_id
              AND r.current_status <> 'maintenance';
        ELSEIF NEW.status = 'booked' THEN
            IF DATE(NEW.check_in) <= DATE_ADD(CURRENT_DATE, INTERVAL 1 DAY) THEN
                UPDATE rooms r
                INNER JOIN booking_rooms br ON r.room_id = br.room_id
                SET r.current_status = 'reserved'
                WHERE br.booking_id = NEW.booking_id
                  AND r.current_status = 'available';
            END IF;
        ELSEIF NEW.status IN ('checked-out', 'cancelled') THEN
            UPDATE rooms r
            INNER JOIN booking_rooms br ON r.room_id = br.room_id
            SET r.current_status = CASE
                WHEN EXISTS (
                    SELECT 1
                    FROM booking_rooms br2
                    INNER JOIN bookings b2 ON br2.booking_id = b2.booking_id
                    WHERE br2.room_id = r.room_id
                      AND b2.booking_id <> NEW.booking_id
                      AND b2.status = 'checked-in'
                ) THEN 'occupied'
                WHEN EXISTS (
                    SELECT 1
                    FROM booking_rooms br3
                    INNER JOIN bookings b3 ON br3.booking_id = b3.booking_id
                    WHERE br3.room_id = r.room_id
                      AND b3.booking_id <> NEW.booking_id
                      AND b3.status = 'booked'
                      AND DATE(b3.check_in) <= DATE_ADD(CURRENT_DATE, INTERVAL 1 DAY)
                ) THEN 'reserved'
                ELSE 'available'
            END
            WHERE br.booking_id = NEW.booking_id
              AND r.current_status <> 'maintenance';
        END IF;

        SET v_actor_employee_id = COALESCE(@current_employee_id, NEW.employee_id);
        SET v_action_type = CASE NEW.status
            WHEN 'checked-in'  THEN 'Check-In'
            WHEN 'checked-out' THEN 'Check-Out'
            ELSE 'Other'
        END;

        INSERT INTO employee_activity_logs (employee_id, booking_id, action_type, action_details, action_time)
        VALUES (
            v_actor_employee_id,
            NEW.booking_id,
            v_action_type,
            CONCAT('Booking #', NEW.booking_id, ' status changed from ', OLD.status, ' to ', NEW.status),
            NOW()
        );
    END IF;
END$$


-- ----------------------------------------------------------------------------
-- 3.5 trg_rooms_au_status_log (Req #5)
-- Logs every room `current_status` transition in `room_status_logs`.
-- Fires only on AFTER UPDATE (never on initial seed INSERTs) and honors
-- `@skip_audit_triggers = 1`.
-- ----------------------------------------------------------------------------
CREATE TRIGGER trg_rooms_au_status_log
AFTER UPDATE ON rooms
FOR EACH ROW
BEGIN
    IF COALESCE(@skip_audit_triggers, 0) = 0 AND OLD.current_status <> NEW.current_status THEN
        INSERT INTO room_status_logs (room_id, previous_status, new_status, changed_at)
        VALUES (NEW.room_id, OLD.current_status, NEW.current_status, NOW());
    END IF;
END$$


-- ----------------------------------------------------------------------------
-- 3.6 trg_room_types_au_price_history (Req #2)
-- Records catalog price updates in `room_pricing_history` without touching
-- existing `booking_rooms.booked_price_per_night` snapshots.
-- ----------------------------------------------------------------------------
CREATE TRIGGER trg_room_types_au_price_history
AFTER UPDATE ON room_types
FOR EACH ROW
BEGIN
    IF COALESCE(@skip_audit_triggers, 0) = 0 AND OLD.price_per_night <> NEW.price_per_night THEN
        INSERT INTO room_pricing_history (type_id, changed_by, old_price, new_price, changed_at)
        VALUES (NEW.type_id, @current_employee_id, OLD.price_per_night, NEW.price_per_night, NOW());
    END IF;
END$$


-- ----------------------------------------------------------------------------
-- 3.7 trg_booking_services_bi_validate (Historical Service Pricing & Guard)
-- Blocks adding services onto cancelled bookings and captures the catalog
-- `services.service_price` snapshot into `booked_price` when omitted (-0.01).
-- ----------------------------------------------------------------------------
CREATE TRIGGER trg_booking_services_bi_validate
BEFORE INSERT ON booking_services
FOR EACH ROW
BEGIN
    DECLARE v_booking_status  ENUM('booked', 'checked-in', 'checked-out', 'cancelled');
    DECLARE v_catalog_price   DECIMAL(10,2);
    DECLARE v_not_found       TINYINT DEFAULT 0;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_not_found = 1;

    SET v_not_found = 0;
    SELECT b.status
    INTO v_booking_status
    FROM bookings b
    WHERE b.booking_id = NEW.booking_id;

    IF v_not_found = 1 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Invalid booking_id: target booking does not exist.';
    END IF;

    IF v_booking_status = 'cancelled' THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Service rejected: cannot add services to a cancelled booking.';
    END IF;

    SET v_not_found = 0;
    SELECT s.service_price
    INTO v_catalog_price
    FROM services s
    WHERE s.service_id = NEW.service_id;

    IF v_not_found = 1 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Invalid service_id: target service does not exist.';
    END IF;

    IF NEW.booked_price = -0.01 THEN
        SET NEW.booked_price = v_catalog_price;
    END IF;
END$$


-- ----------------------------------------------------------------------------
-- 3.8 trg_booking_services_bu_validate (Historical Service Snapshot Lock)
-- Protects `booking_services` rows on checked-out/cancelled stays from
-- retroactive rate or quantity mutation unless `@allow_historical_adjustment = 1`.
-- ----------------------------------------------------------------------------
CREATE TRIGGER trg_booking_services_bu_validate
BEFORE UPDATE ON booking_services
FOR EACH ROW
BEGIN
    DECLARE v_booking_status  ENUM('booked', 'checked-in', 'checked-out', 'cancelled');
    DECLARE v_catalog_price   DECIMAL(10,2);
    DECLARE v_not_found       TINYINT DEFAULT 0;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_not_found = 1;

    SET v_not_found = 0;
    SELECT b.status
    INTO v_booking_status
    FROM bookings b
    WHERE b.booking_id = NEW.booking_id;

    IF v_not_found = 1 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Invalid booking_id: target booking does not exist.';
    END IF;

    IF (NEW.booked_price <> OLD.booked_price OR NEW.quantity <> OLD.quantity OR NEW.service_id <> OLD.service_id)
       AND v_booking_status IN ('checked-out', 'cancelled')
       AND COALESCE(@allow_historical_adjustment, 0) = 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Historical service snapshot preserved: cannot modify services on a checked-out or cancelled booking.';
    END IF;

    IF NEW.booked_price = -0.01 THEN
        SET v_not_found = 0;
        SELECT s.service_price
        INTO v_catalog_price
        FROM services s
        WHERE s.service_id = NEW.service_id;

        IF v_not_found = 1 THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Invalid service_id: target service does not exist.';
        END IF;

        SET NEW.booked_price = v_catalog_price;
    END IF;
END$$


-- ----------------------------------------------------------------------------
-- 3.9 trg_payments_bi_validate (Payment & Overpayment Guard)
-- Serializes payments per booking (`FOR UPDATE` on `bookings`), blocks
-- payments on uninvoiced cancelled bookings, and rejects overpayments above
-- `invoices.total_amount`.
-- ----------------------------------------------------------------------------
CREATE TRIGGER trg_payments_bi_validate
BEFORE INSERT ON payments
FOR EACH ROW
BEGIN
    DECLARE v_booking_status  ENUM('booked', 'checked-in', 'checked-out', 'cancelled');
    DECLARE v_invoice_total   DECIMAL(10,2) DEFAULT NULL;
    DECLARE v_already_paid    DECIMAL(10,2) DEFAULT 0.00;
    DECLARE v_not_found       TINYINT DEFAULT 0;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_not_found = 1;

    SET v_not_found = 0;
    SELECT b.status
    INTO v_booking_status
    FROM bookings b
    WHERE b.booking_id = NEW.booking_id
    FOR UPDATE;

    IF v_not_found = 1 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Invalid booking_id: target booking does not exist.';
    END IF;

    SET v_not_found = 0;
    SELECT i.total_amount
    INTO v_invoice_total
    FROM invoices i
    WHERE i.booking_id = NEW.booking_id;

    SET v_not_found = 0;

    IF v_booking_status = 'cancelled' AND v_invoice_total IS NULL THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Payment rejected: cannot record payment for a cancelled booking without a cancellation invoice.';
    END IF;

    IF v_invoice_total IS NOT NULL THEN
        SELECT COALESCE(SUM(p.amount), 0.00)
        INTO v_already_paid
        FROM payments p
        WHERE p.booking_id = NEW.booking_id;

        IF (v_already_paid + NEW.amount) > v_invoice_total THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Payment rejected: payment exceeds remaining invoice balance.';
        END IF;
    END IF;
END$$


-- ----------------------------------------------------------------------------
-- 3.10 trg_seasonal_pricing_bi_validate (No Overlapping Season Windows)
-- Prevents overlapping seasonal pricing windows for the same room type.
-- ----------------------------------------------------------------------------
CREATE TRIGGER trg_seasonal_pricing_bi_validate
BEFORE INSERT ON seasonal_pricing
FOR EACH ROW
BEGIN
    DECLARE v_overlap_count INT DEFAULT 0;

    SELECT COUNT(*)
    INTO v_overlap_count
    FROM seasonal_pricing sp
    WHERE sp.type_id = NEW.type_id
      AND sp.start_date <= NEW.end_date
      AND sp.end_date >= NEW.start_date;

    IF v_overlap_count > 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Seasonal pricing rejected: date window overlaps an existing season for this room type.';
    END IF;
END$$


-- ----------------------------------------------------------------------------
-- 3.11 trg_seasonal_pricing_bu_validate (No Overlapping Season Windows on Update)
-- Prevents overlapping seasonal pricing windows on update.
-- ----------------------------------------------------------------------------
CREATE TRIGGER trg_seasonal_pricing_bu_validate
BEFORE UPDATE ON seasonal_pricing
FOR EACH ROW
BEGIN
    DECLARE v_overlap_count INT DEFAULT 0;

    SELECT COUNT(*)
    INTO v_overlap_count
    FROM seasonal_pricing sp
    WHERE sp.type_id = NEW.type_id
      AND sp.season_id <> OLD.season_id
      AND sp.start_date <= NEW.end_date
      AND sp.end_date >= NEW.start_date;

    IF v_overlap_count > 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Seasonal pricing rejected: updated date window overlaps an existing season for this room type.';
    END IF;
END$$

DELIMITER ;
