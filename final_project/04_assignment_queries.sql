-- ============================================================================
-- Hotel Reservation Management System (DBMS ABL Assignment)
-- Stage 3: Ten Mandatory SQL Queries (Q1-Q10) & Bonus Availability Query
-- ============================================================================
-- Target Engine   : MySQL 8.x (ONLY_FULL_GROUP_BY compliant)
-- Target Database : hotel_reservation_system (01_schema.sql + 03_data.sql)
-- Note on Pricing : Historical reservation billing (Q2) uses the frozen rate
--                   booking_rooms.booked_price_per_night; catalog pricing (Q9)
--                   uses room_types.price_per_night.
-- ============================================================================

USE hotel_reservation_system;

-- ============================================================================
-- Q1. List available rooms of a given type sorted by room number.
-- ============================================================================
-- Concepts : SELECT, WHERE, INNER JOIN, ORDER BY
-- Logic    : Joins rooms with room_types on type_id, filters to rooms whose
--            current_status is 'available' for the target room type
--            ('Double Deluxe'), and sorts ascending by room_number.
-- Expected Output Structure:
--   Columns : room_id, room_number, type_name, price_per_night, capacity, floor, current_status
--   Rows    : Rooms 201 and 204 (202 is 'reserved', 203 is 'maintenance').
-- ----------------------------------------------------------------------------
SET @target_room_type = 'Double Deluxe';

SELECT
    r.room_id,
    r.room_number,
    rt.type_name,
    rt.price_per_night,
    r.capacity,
    r.floor,
    r.current_status
FROM rooms r
INNER JOIN room_types rt ON r.type_id = rt.type_id
WHERE rt.type_name = CONVERT(@target_room_type USING utf8mb4) COLLATE utf8mb4_unicode_ci
  AND r.current_status = 'available'
ORDER BY r.room_number ASC;


-- ============================================================================
-- Q2. Calculate the bill for each reservation.
-- ============================================================================
-- Concepts : DATEDIFF(), multiplication, INNER JOIN, SUM(), GROUP BY
-- Logic    : Applies DATEDIFF(b.check_out, b.check_in) * br.booked_price_per_night
--            to each room allocated in booking_rooms and aggregates per booking
--            so multi-room reservations sum every assigned room's charge.
--            Uses historical booked_price_per_night rather than current catalog rate.
-- Expected Output Structure:
--   Columns : booking_id, customer_name, status, check_in, check_out,
--             nights_stayed, assigned_rooms, total_room_bill
--   Rows    : All 13 bookings (e.g., Booking 1 -> 3 nights, 2 rooms -> 18600.00;
--             Booking 7 -> 2 nights, 3 rooms -> 30400.00; Booking 13 -> 54900.00).
-- ----------------------------------------------------------------------------
SELECT
    b.booking_id,
    c.full_name AS customer_name,
    b.status,
    b.check_in,
    b.check_out,
    DATEDIFF(b.check_out, b.check_in) AS nights_stayed,
    COUNT(br.room_id) AS assigned_rooms,
    SUM(DATEDIFF(b.check_out, b.check_in) * br.booked_price_per_night) AS total_room_bill
FROM bookings b
INNER JOIN customers c ON b.customer_id = c.customer_id
INNER JOIN booking_rooms br ON b.booking_id = br.booking_id
GROUP BY b.booking_id, c.full_name, b.status, b.check_in, b.check_out
ORDER BY b.booking_id ASC;


-- ============================================================================
-- Q3. Find the number of reservations per room type.
-- ============================================================================
-- Concepts : LEFT JOIN, GROUP BY, COUNT(DISTINCT ...)
-- Logic    : Links room_types -> rooms -> booking_rooms and counts DISTINCT
--            booking_id values per room type. Using DISTINCT prevents Booking 4
--            (which assigns two Single Standard rooms: 101 and 102) from being
--            counted twice under Single Standard.
-- Expected Output Structure:
--   Columns : type_id, room_type, total_reservations
--   Rows    : Single Standard (3), Double Deluxe (7), Executive Premium (4),
--             Presidential Suite (2).
-- ----------------------------------------------------------------------------
SELECT
    rt.type_id,
    rt.type_name AS room_type,
    COUNT(DISTINCT br.booking_id) AS total_reservations
FROM room_types rt
LEFT JOIN rooms r ON rt.type_id = r.type_id
LEFT JOIN booking_rooms br ON r.room_id = br.room_id
GROUP BY rt.type_id, rt.type_name
ORDER BY total_reservations DESC, rt.type_id ASC;


-- ============================================================================
-- Q4. Find customers with more than one reservation.
-- ============================================================================
-- Concepts : INNER JOIN, GROUP BY, COUNT(), HAVING
-- Logic    : Aggregates bookings per customer and filters groups with > 1 booking.
-- Expected Output Structure:
--   Columns : customer_id, full_name, contact_number, email, total_reservations
--   Rows    : Aarav Mehta (3), Priya Nair (3), Rohan Kulkarni (2), Sneha Iyer (2).
-- ----------------------------------------------------------------------------
SELECT
    c.customer_id,
    c.full_name,
    c.contact_number,
    c.email,
    COUNT(b.booking_id) AS total_reservations
FROM customers c
INNER JOIN bookings b ON c.customer_id = b.customer_id
GROUP BY c.customer_id, c.full_name, c.contact_number, c.email
HAVING COUNT(b.booking_id) > 1
ORDER BY total_reservations DESC, c.customer_id ASC;


-- ============================================================================
-- Q5. Display reservation details by combining customer, room and room type information.
-- ============================================================================
-- Concepts : Multi-table INNER JOIN
-- Logic    : Combines customers, bookings, booking_rooms, rooms, and room_types.
--            Multi-room bookings emit one row per assigned room.
-- Expected Output Structure:
--   Columns : booking_id, booking_date, booking_status, customer_id, customer_name,
--             room_number, room_type, price_category, booked_price_per_night,
--             check_in, check_out, nights
--   Rows    : 18 rows (one per booking_rooms allocation across the 13 bookings).
-- ----------------------------------------------------------------------------
SELECT
    b.booking_id,
    b.booking_date,
    b.status AS booking_status,
    c.customer_id,
    c.full_name AS customer_name,
    r.room_number,
    rt.type_name AS room_type,
    rt.price_category,
    br.booked_price_per_night,
    b.check_in,
    b.check_out,
    DATEDIFF(b.check_out, b.check_in) AS nights
FROM customers c
INNER JOIN bookings b ON c.customer_id = b.customer_id
INNER JOIN booking_rooms br ON b.booking_id = br.booking_id
INNER JOIN rooms r ON br.room_id = r.room_id
INNER JOIN room_types rt ON r.type_id = rt.type_id
ORDER BY b.booking_id ASC, r.room_number ASC;


-- ============================================================================
-- Q6. Find rooms that have never been booked.
-- ============================================================================
-- Concepts : LEFT JOIN, IS NULL
-- Logic    : Left-joins rooms to booking_rooms and keeps rooms with no matching
--            allocation row (br.booking_id IS NULL). Any historical allocation,
--            including cancelled bookings (e.g., Room 302 in Booking 6), counts
--            as previously booked and is therefore excluded.
-- Expected Output Structure:
--   Columns : room_id, room_number, room_type, price_per_night, floor, capacity, current_status
--   Rows    : Rooms 103 (Single Standard), 303 (Executive Premium, maintenance),
--             and 402 (Presidential Suite). Room 302 is NOT listed.
-- ----------------------------------------------------------------------------
SELECT
    r.room_id,
    r.room_number,
    rt.type_name AS room_type,
    rt.price_per_night,
    r.floor,
    r.capacity,
    r.current_status
FROM rooms r
INNER JOIN room_types rt ON r.type_id = rt.type_id
LEFT JOIN booking_rooms br ON r.room_id = br.room_id
WHERE br.booking_id IS NULL
ORDER BY r.room_number ASC;


-- ============================================================================
-- Q7. Find the customer with the highest total bill.
-- ============================================================================
-- Concepts : Subquery, SUM(), MAX(), GROUP BY, HAVING
-- Logic    : Sums invoices.total_amount per customer via bookings (1:0..1 with
--            invoices) and compares each customer's total in HAVING against a
--            derived-table subquery computing the maximum customer total.
--            Using equality (= MAX) returns all customers in the event of a tie.
-- Expected Output Structure:
--   Columns : customer_id, customer_name, invoiced_bookings, total_billed_amount
--   Rows    : Tie at 64100.00 -> Aarav Mehta (ID 1) and Priya Nair (ID 2).
-- ----------------------------------------------------------------------------
SELECT
    c.customer_id,
    c.full_name AS customer_name,
    COUNT(b.booking_id) AS invoiced_bookings,
    SUM(i.total_amount) AS total_billed_amount
FROM customers c
INNER JOIN bookings b ON c.customer_id = b.customer_id
INNER JOIN invoices i ON b.booking_id = i.booking_id
GROUP BY c.customer_id, c.full_name
HAVING SUM(i.total_amount) = (
    SELECT MAX(customer_totals.total_billed)
    FROM (
        SELECT SUM(i2.total_amount) AS total_billed
        FROM bookings b2
        INNER JOIN invoices i2 ON b2.booking_id = i2.booking_id
        GROUP BY b2.customer_id
    ) AS customer_totals
)
ORDER BY c.customer_id ASC;


-- ============================================================================
-- Q8. Display reservations for the current month.
-- ============================================================================
-- Concepts : CURRENT_DATE, YEAR(), MONTH()
-- Logic    : Filters bookings.booking_date dynamically using YEAR() and MONTH()
--            against CURRENT_DATE so it works automatically in any month/year.
--            (Sargable index-friendly equivalent:
--             b.booking_date >= TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01'))
--             AND b.booking_date < TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 1 MONTH)
-- Expected Output Structure:
--   Columns : booking_id, customer_name, employee_name, booking_date,
--             check_in, check_out, status
--   Rows    : Bookings created during the current calendar month
--             (Bookings 2, 3, 5, 8, 9, 12, 13 from 03_data.sql).
-- ----------------------------------------------------------------------------
SELECT
    b.booking_id,
    c.full_name AS customer_name,
    e.full_name AS handled_by,
    b.booking_date,
    b.check_in,
    b.check_out,
    b.status
FROM bookings b
INNER JOIN customers c ON b.customer_id = c.customer_id
INNER JOIN employees e ON b.employee_id = e.employee_id
WHERE YEAR(b.booking_date) = YEAR(CURRENT_DATE)
  AND MONTH(b.booking_date) = MONTH(CURRENT_DATE)
ORDER BY b.booking_date ASC, b.booking_id ASC;


-- ============================================================================
-- Q9. Find rooms whose price is above the average room price.
-- ============================================================================
-- Concepts : AVG(), scalar subquery, INNER JOIN
-- Logic    : Joins rooms with room_types and compares each room's applicable
--            catalog price (rt.price_per_night) against the average room price
--            across all rooms in inventory (5641.67 in 03_data.sql; catalog
--            room_types average is 6250.00—both yield the exact same 5 rooms).
-- Expected Output Structure:
--   Columns : room_id, room_number, room_type, price_category, price_per_night
--   Rows    : Rooms 301, 302, 303 (Executive Premium @ 6800.00) and
--             401, 402 (Presidential Suite @ 11500.00).
-- ----------------------------------------------------------------------------
SELECT
    r.room_id,
    r.room_number,
    rt.type_name AS room_type,
    rt.price_category,
    rt.price_per_night
FROM rooms r
INNER JOIN room_types rt ON r.type_id = rt.type_id
WHERE rt.price_per_night > (
    SELECT AVG(rt2.price_per_night)
    FROM rooms r2
    INNER JOIN room_types rt2 ON r2.type_id = rt2.type_id
)
ORDER BY rt.price_per_night DESC, r.room_number ASC;


-- ============================================================================
-- Q10. Create a customer billing view (vw_customer_bill).
-- ============================================================================
-- Concepts : CREATE OR REPLACE VIEW, independent derived-table aggregations,
--            LEFT JOIN, COALESCE()
-- Logic    : Aggregates bookings, invoices, and payments independently per
--            customer_id BEFORE joining to customers. This avoids Cartesian
--            row multiplication (e.g., multiple payments on one booking inflating
--            SUM(invoices.total_amount) or COUNT(bookings.booking_id)).
-- Expected Output Structure:
--   Columns : customer_id, customer_name, total_reservations,
--             total_bill, total_paid, outstanding_balance
--   Rows    : All 8 customers, including Customer 8 (Meera Krishnan) with 0s,
--             and Customers 1 & 2 each showing total_bill = 64100.00.
-- ----------------------------------------------------------------------------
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

SELECT
    customer_id,
    customer_name,
    total_reservations,
    total_bill,
    total_paid,
    outstanding_balance
FROM vw_customer_bill
ORDER BY outstanding_balance DESC, customer_id ASC;


-- ============================================================================
-- BONUS QUERY. Find rooms available between two given dates.
-- ============================================================================
-- Concepts : Date-overlap checking, NOT EXISTS, booking_rooms multi-room support
-- Overlap  : existing.check_in < @requested_check_out
--            AND existing.check_out > @requested_check_in
-- Logic    :
--   1. Excludes rooms currently under 'maintenance' (r.current_status <> 'maintenance').
--      Note: Rooms currently 'occupied' or 'reserved' on another date are NOT
--      blindly excluded because they may be free during the requested window.
--   2. Uses NOT EXISTS over booking_rooms JOIN bookings (aliased as `existing`)
--      to detect any non-cancelled reservation overlapping the target window.
--   3. Handles all 6 required cases for window 2028-02-15 14:00 to 2028-02-18 11:00:
--        - No reservations (103, 402)               -> INCLUDED
--        - Non-overlapping reservations (101, 102)  -> INCLUDED
--        - Same-day checkout turnover (201, B10)    -> INCLUDED (11:00 not > 14:00)
--        - Same-day check-in turnover (204, B12)    -> INCLUDED (14:00 not < 11:00)
--        - Cancelled booking in window (302, B6)    -> INCLUDED (status <> 'cancelled')
--        - Overlapping active bookings (202,301,401)-> EXCLUDED (B3, multi-room B13)
--        - Maintenance rooms (203, 303)             -> EXCLUDED
-- Expected Output Structure:
--   Columns : room_id, room_number, room_type, price_per_night, floor, capacity, current_status
--   Rows    : 7 available rooms -> 101, 102, 103, 201, 204, 302, 402.
-- ----------------------------------------------------------------------------
SET @requested_check_in  = '2028-02-15 14:00:00';
SET @requested_check_out = '2028-02-18 11:00:00';

SELECT
    r.room_id,
    r.room_number,
    rt.type_name AS room_type,
    rt.price_per_night,
    r.floor,
    r.capacity,
    r.current_status
FROM rooms r
INNER JOIN room_types rt ON r.type_id = rt.type_id
WHERE r.current_status <> 'maintenance'
  AND NOT EXISTS (
      SELECT 1
      FROM booking_rooms br
      INNER JOIN bookings existing ON br.booking_id = existing.booking_id
      WHERE br.room_id = r.room_id
        AND existing.status <> 'cancelled'
        AND existing.check_in < @requested_check_out
        AND existing.check_out > @requested_check_in
  )
ORDER BY r.room_number ASC;
