-- ============================================================================
-- Hotel Reservation Management System (DBMS ABL Assignment)
-- Stage 3: Occupancy, Billing & Operational Reporting Queries (MySQL 8.x)
-- ============================================================================
-- Target Engine   : MySQL 8.x (ONLY_FULL_GROUP_BY compliant, uses CTEs/Window Fns)
-- Target Database : hotel_reservation_system (standalone after 01_schema.sql + 03_data.sql)
-- Coverage        :
--   * Part 1: Occupancy Reports (Reports 1-3)
--   * Part 2: Billing & Financial Reports (Reports 4-7)
--   * Part 3: Service, Staff, Guest Satisfaction & Archive Reports (Reports 8-11)
-- ============================================================================

USE hotel_reservation_system;

-- ============================================================================
-- PART 1: OCCUPANCY REPORTS
-- ============================================================================

-- ----------------------------------------------------------------------------
-- Report 1: Current Room Inventory & Live Status Breakdown by Room Type
-- Purpose : Gives front-office managers an instant snapshot of room readiness
--           and physical occupancy percentage per room category.
-- Expected Output Structure:
--   Columns : type_id, room_type, price_per_night, total_rooms, available_rooms,
--             occupied_rooms, reserved_rooms, maintenance_rooms, live_occupancy_pct
-- ----------------------------------------------------------------------------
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
GROUP BY rt.type_id, rt.type_name, rt.price_per_night
ORDER BY rt.price_per_night ASC;


-- ----------------------------------------------------------------------------
-- Report 2: Monthly Room-Night Occupancy Rate by Room Type
-- Purpose : Measures true room-night utilization per calendar month by
--           splitting cross-month stays across exact [month_start, next_month)
--           boundaries via a recursive CTE, multiplying by room allocations in
--           booking_rooms (multi-room safe), and dividing by available monthly
--           room-nights (inventory * days in month). Excludes cancelled bookings.
-- Expected Output Structure:
--   Columns : stay_month, room_type, active_bookings, room_nights_booked,
--             total_rooms_in_type, days_in_month, occupancy_rate_pct
-- ----------------------------------------------------------------------------
WITH RECURSIVE booking_months AS (
    SELECT
        b.booking_id,
        DATE(b.check_in) AS stay_start,
        DATE(b.check_out) AS stay_end,
        CAST(DATE_FORMAT(b.check_in, '%Y-%m-01') AS DATE) AS month_start
    FROM bookings b
    WHERE b.status IN ('booked', 'checked-in', 'checked-out')
    UNION ALL
    SELECT
        bm.booking_id,
        bm.stay_start,
        bm.stay_end,
        DATE_ADD(bm.month_start, INTERVAL 1 MONTH) AS month_start
    FROM booking_months bm
    WHERE DATE_ADD(bm.month_start, INTERVAL 1 MONTH) < bm.stay_end
),
room_type_counts AS (
    SELECT
        type_id,
        COUNT(room_id) AS total_rooms
    FROM rooms
    GROUP BY type_id
)
SELECT
    DATE_FORMAT(bm.month_start, '%Y-%m') AS stay_month,
    rt.type_name AS room_type,
    COUNT(DISTINCT bm.booking_id) AS active_bookings,
    SUM(
        DATEDIFF(
            LEAST(bm.stay_end, DATE_ADD(bm.month_start, INTERVAL 1 MONTH)),
            GREATEST(bm.stay_start, bm.month_start)
        )
    ) AS room_nights_booked,
    rtc.total_rooms AS total_rooms_in_type,
    DAY(LAST_DAY(bm.month_start)) AS days_in_month,
    ROUND(
        100.0 * SUM(
            DATEDIFF(
                LEAST(bm.stay_end, DATE_ADD(bm.month_start, INTERVAL 1 MONTH)),
                GREATEST(bm.stay_start, bm.month_start)
            )
        ) / (rtc.total_rooms * DAY(LAST_DAY(bm.month_start))),
        2
    ) AS occupancy_rate_pct
FROM booking_months bm
INNER JOIN booking_rooms br ON bm.booking_id = br.booking_id
INNER JOIN rooms r ON br.room_id = r.room_id
INNER JOIN room_types rt ON r.type_id = rt.type_id
INNER JOIN room_type_counts rtc ON rt.type_id = rtc.type_id
GROUP BY bm.month_start, rt.type_name, rtc.total_rooms
ORDER BY stay_month ASC, rt.type_name ASC;


-- ----------------------------------------------------------------------------
-- Report 3: Reserved Rooms Pending Check-In
-- Purpose : Lists confirmed reservations ('booked') with their assigned rooms
--           so reception can prepare arrivals and room readiness.
-- Expected Output Structure:
--   Columns : booking_id, customer_name, contact_number, room_number, room_type,
--             check_in, check_out, nights, handled_by
-- ----------------------------------------------------------------------------
SELECT
    b.booking_id,
    c.full_name AS customer_name,
    c.contact_number,
    r.room_number,
    rt.type_name AS room_type,
    b.check_in,
    b.check_out,
    DATEDIFF(b.check_out, b.check_in) AS nights,
    e.full_name AS handled_by
FROM bookings b
INNER JOIN customers c ON b.customer_id = c.customer_id
INNER JOIN employees e ON b.employee_id = e.employee_id
INNER JOIN booking_rooms br ON b.booking_id = br.booking_id
INNER JOIN rooms r ON br.room_id = r.room_id
INNER JOIN room_types rt ON r.type_id = rt.type_id
WHERE b.status = 'booked'
ORDER BY b.check_in ASC, r.room_number ASC;


-- ============================================================================
-- PART 2: BILLING & FINANCIAL REPORTS
-- ============================================================================

-- ----------------------------------------------------------------------------
-- Report 4: Itemized Reservation Billing Audit (Rooms + Services vs Invoices & Payments)
-- Purpose : Independently aggregates room charges, service charges, and payments
--           per booking_id before joining so multi-room / multi-service /
--           multi-payment bookings never suffer Cartesian row multiplication.
-- Expected Output Structure:
--   Columns : booking_id, customer_name, status, nights, room_charges,
--             service_charges, calculated_subtotal, invoiced_amount,
--             total_paid, balance_due
-- ----------------------------------------------------------------------------
WITH room_charges AS (
    SELECT
        b.booking_id,
        SUM(DATEDIFF(b.check_out, b.check_in) * br.booked_price_per_night) AS room_total
    FROM bookings b
    INNER JOIN booking_rooms br ON b.booking_id = br.booking_id
    GROUP BY b.booking_id
),
service_charges AS (
    SELECT
        bs.booking_id,
        SUM(bs.quantity * bs.booked_price) AS service_total
    FROM booking_services bs
    GROUP BY bs.booking_id
),
payment_totals AS (
    SELECT
        p.booking_id,
        SUM(p.amount) AS paid_total
    FROM payments p
    GROUP BY p.booking_id
)
SELECT
    b.booking_id,
    c.full_name AS customer_name,
    b.status,
    DATEDIFF(b.check_out, b.check_in) AS nights,
    COALESCE(rc.room_total, 0.00) AS room_charges,
    COALESCE(sc.service_total, 0.00) AS service_charges,
    COALESCE(rc.room_total, 0.00) + COALESCE(sc.service_total, 0.00) AS calculated_subtotal,
    COALESCE(i.total_amount, 0.00) AS invoiced_amount,
    COALESCE(pt.paid_total, 0.00) AS total_paid,
    COALESCE(i.total_amount, 0.00) - COALESCE(pt.paid_total, 0.00) AS balance_due
FROM bookings b
INNER JOIN customers c ON b.customer_id = c.customer_id
LEFT JOIN room_charges rc ON b.booking_id = rc.booking_id
LEFT JOIN service_charges sc ON b.booking_id = sc.booking_id
LEFT JOIN invoices i ON b.booking_id = i.booking_id
LEFT JOIN payment_totals pt ON b.booking_id = pt.booking_id
ORDER BY b.booking_id ASC;


-- ----------------------------------------------------------------------------
-- Report 5: Bookings with Highest Outstanding Balances
-- Purpose : Highlights unpaid or partially paid invoices for receivables follow-up.
-- Expected Output Structure:
--   Columns : booking_id, customer_name, contact_number, booking_status,
--             invoiced_amount, total_paid, balance_due
--   Rows    : Bookings 5 (26700.00), 13 (22400.00), 10 (11000.00), 2 (10000.00),
--             3 (7600.00), 9 (3200.00).
-- ----------------------------------------------------------------------------
SELECT
    b.booking_id,
    c.full_name AS customer_name,
    c.contact_number,
    b.status AS booking_status,
    i.total_amount AS invoiced_amount,
    COALESCE(pay.total_paid, 0.00) AS total_paid,
    i.total_amount - COALESCE(pay.total_paid, 0.00) AS balance_due
FROM bookings b
INNER JOIN customers c ON b.customer_id = c.customer_id
INNER JOIN invoices i ON b.booking_id = i.booking_id
LEFT JOIN (
    SELECT
        booking_id,
        SUM(amount) AS total_paid
    FROM payments
    GROUP BY booking_id
) AS pay ON b.booking_id = pay.booking_id
WHERE i.total_amount - COALESCE(pay.total_paid, 0.00) > 0
ORDER BY balance_due DESC, b.booking_id ASC;


-- ----------------------------------------------------------------------------
-- Report 6: Seasonal Accommodation Revenue by Season & Room Type
-- Purpose : Evaluates room-stay revenue overlapping defined seasonal_pricing
--           windows [start_date, end_date + 1 day) using overlap-prorated
--           nights * historical booked_price_per_night per room allocation.
--           Excludes cancelled bookings.
-- Expected Output Structure:
--   Columns : season_name, room_type, seasonal_catalog_rate,
--             room_allocations, seasonal_room_revenue
-- ----------------------------------------------------------------------------
SELECT
    sp.season_name,
    rt.type_name AS room_type,
    sp.season_price AS seasonal_catalog_rate,
    COUNT(br.room_id) AS room_allocations,
    SUM(
        DATEDIFF(
            LEAST(DATE(b.check_out), DATE_ADD(sp.end_date, INTERVAL 1 DAY)),
            GREATEST(DATE(b.check_in), sp.start_date)
        ) * br.booked_price_per_night
    ) AS seasonal_room_revenue
FROM seasonal_pricing sp
INNER JOIN room_types rt ON sp.type_id = rt.type_id
INNER JOIN rooms r ON rt.type_id = r.type_id
INNER JOIN booking_rooms br ON r.room_id = br.room_id
INNER JOIN bookings b ON br.booking_id = b.booking_id
WHERE b.status <> 'cancelled'
  AND DATE(b.check_in) < DATE_ADD(sp.end_date, INTERVAL 1 DAY)
  AND DATE(b.check_out) > sp.start_date
GROUP BY sp.season_id, sp.season_name, rt.type_name, sp.season_price
ORDER BY sp.season_name ASC, seasonal_room_revenue DESC;


-- ----------------------------------------------------------------------------
-- Report 7: Payment Method Collection Summary (Window Function Share %)
-- Purpose : Summarizes cashflow volume and percentage share across payment channels.
-- Expected Output Structure:
--   Columns : payment_method, transaction_count, total_collected,
--             avg_transaction_amount, collection_share_pct
-- ----------------------------------------------------------------------------
SELECT
    p.payment_method,
    COUNT(p.payment_id) AS transaction_count,
    SUM(p.amount) AS total_collected,
    ROUND(AVG(p.amount), 2) AS avg_transaction_amount,
    ROUND(100.0 * SUM(p.amount) / SUM(SUM(p.amount)) OVER (), 2) AS collection_share_pct
FROM payments p
GROUP BY p.payment_method
ORDER BY total_collected DESC;


-- ============================================================================
-- PART 3: SERVICE, STAFF, GUEST SATISFACTION & ARCHIVE REPORTS
-- ============================================================================

-- ----------------------------------------------------------------------------
-- Report 8: Add-On Service Usage & Revenue Breakdown
-- Purpose : Identifies top-performing ancillary services across non-cancelled stays.
--           Filters out cancelled bookings inside the derived table BEFORE
--           LEFT JOINing from services so unused services still show 0 while
--           cancelled bookings never leak into quantity or revenue sums.
--           Uses COUNT(DISTINCT active_bs.booking_id) and SUM(active_bs.quantity)
--           so multi-date requests of the same service under one booking
--           aggregate accurately without double-counting the booking.
-- Expected Output Structure:
--   Columns : service_id, service_name, unit_price, bookings_using_service,
--             total_quantity, total_service_revenue
-- ----------------------------------------------------------------------------
SELECT
    s.service_id,
    s.service_name,
    s.service_price AS unit_price,
    COUNT(DISTINCT active_bs.booking_id) AS bookings_using_service,
    COALESCE(SUM(active_bs.quantity), 0) AS total_quantity,
    COALESCE(SUM(active_bs.quantity * active_bs.booked_price), 0.00) AS total_service_revenue
FROM services s
LEFT JOIN (
    SELECT
        bs.booking_id,
        bs.service_id,
        bs.quantity,
        bs.booked_price
    FROM booking_services bs
    INNER JOIN bookings b ON bs.booking_id = b.booking_id
    WHERE b.status <> 'cancelled'
) AS active_bs ON s.service_id = active_bs.service_id
GROUP BY s.service_id, s.service_name, s.service_price
ORDER BY total_service_revenue DESC, s.service_id ASC;


-- ----------------------------------------------------------------------------
-- Report 9: Employee Reservation Handling & Operational Activity Log Summary
-- Purpose : Aggregates bookings handled and logged operational actions
--           independently per employee without cross-product inflation.
-- Expected Output Structure:
--   Columns : employee_id, employee_name, role, shift,
--             bookings_handled, logged_actions, checkins_performed
-- ----------------------------------------------------------------------------
SELECT
    e.employee_id,
    e.full_name AS employee_name,
    e.role,
    e.shift,
    COALESCE(bh.bookings_handled, 0) AS bookings_handled,
    COALESCE(al.logged_actions, 0) AS logged_actions,
    COALESCE(al.checkins_performed, 0) AS checkins_performed
FROM employees e
LEFT JOIN (
    SELECT
        employee_id,
        COUNT(booking_id) AS bookings_handled
    FROM bookings
    GROUP BY employee_id
) AS bh ON e.employee_id = bh.employee_id
LEFT JOIN (
    SELECT
        employee_id,
        COUNT(log_id) AS logged_actions,
        SUM(CASE WHEN action_type = 'Check-In' THEN 1 ELSE 0 END) AS checkins_performed
    FROM employee_activity_logs
    GROUP BY employee_id
) AS al ON e.employee_id = al.employee_id
ORDER BY bookings_handled DESC, logged_actions DESC, e.employee_id ASC;


-- ----------------------------------------------------------------------------
-- Report 10: Top-Rated Fully Settled Customers
-- Purpose : Ranks customers who have zero outstanding invoice balance and
--           submitted post-stay ratings. Uses independent billing subqueries.
-- Expected Output Structure:
--   Columns : customer_id, customer_name, total_bookings, avg_rating,
--             total_billed, total_paid
--   Rows    : Rohan Kulkarni (fully settled: 42800.00 billed = 42800.00 paid, avg_rating 4.50).
-- ----------------------------------------------------------------------------
WITH cust_inv AS (
    SELECT
        b.customer_id,
        COUNT(b.booking_id) AS total_bookings,
        SUM(i.total_amount) AS total_billed
    FROM bookings b
    INNER JOIN invoices i ON b.booking_id = i.booking_id
    GROUP BY b.customer_id
),
cust_pay AS (
    SELECT
        b.customer_id,
        SUM(p.amount) AS total_paid
    FROM bookings b
    INNER JOIN payments p ON b.booking_id = p.booking_id
    GROUP BY b.customer_id
),
cust_fb AS (
    SELECT
        b.customer_id,
        ROUND(AVG(cf.rating), 2) AS avg_rating
    FROM bookings b
    INNER JOIN customer_feedback cf ON b.booking_id = cf.booking_id
    GROUP BY b.customer_id
)
SELECT
    c.customer_id,
    c.full_name AS customer_name,
    ci.total_bookings,
    cfb.avg_rating,
    ci.total_billed,
    COALESCE(cp.total_paid, 0.00) AS total_paid
FROM customers c
INNER JOIN cust_inv ci ON c.customer_id = ci.customer_id
INNER JOIN cust_fb cfb ON c.customer_id = cfb.customer_id
LEFT JOIN cust_pay cp ON c.customer_id = cp.customer_id
WHERE ci.total_billed - COALESCE(cp.total_paid, 0.00) = 0.00
ORDER BY cfb.avg_rating DESC, ci.total_billed DESC;


-- ----------------------------------------------------------------------------
-- Report 11: Archived Bookings & Room Pricing Audit Trail
-- Purpose : Demonstrates querying the decoupled archive tables (booking_history,
--           booking_history_rooms) and rate change log (room_pricing_history).
-- Expected Output Structure:
--   Result Set A : Archived booking summaries with archived room snapshots.
--   Result Set B : Room type rate-change history with percentage increase.
-- ----------------------------------------------------------------------------
SELECT
    bh.history_id,
    bh.booking_id AS archived_booking_id,
    bh.customer_name_snapshot,
    bh.check_in,
    bh.check_out,
    DATEDIFF(bh.check_out, bh.check_in) AS nights,
    GROUP_CONCAT(
        CONCAT(bhr.room_number_snapshot, ' (', bhr.type_name_snapshot, ' @ ', bhr.booked_price_per_night, ')')
        ORDER BY bhr.room_number_snapshot ASC
        SEPARATOR ', '
    ) AS archived_rooms,
    bh.total_billed_amount,
    bh.archived_at
FROM booking_history bh
INNER JOIN booking_history_rooms bhr ON bh.history_id = bhr.history_id
GROUP BY
    bh.history_id,
    bh.booking_id,
    bh.customer_name_snapshot,
    bh.check_in,
    bh.check_out,
    bh.total_billed_amount,
    bh.archived_at
ORDER BY bh.archived_at DESC;

SELECT
    rph.history_id,
    rt.type_name AS room_type,
    e.full_name AS changed_by_employee,
    rph.old_price,
    rph.new_price,
    ROUND(((rph.new_price - rph.old_price) / rph.old_price) * 100, 2) AS pct_change,
    rph.changed_at
FROM room_pricing_history rph
INNER JOIN room_types rt ON rph.type_id = rt.type_id
LEFT JOIN employees e ON rph.changed_by = e.employee_id
ORDER BY rph.changed_at DESC, rph.history_id ASC;
