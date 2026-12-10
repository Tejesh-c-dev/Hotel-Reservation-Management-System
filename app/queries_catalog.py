"""Catalog of preserved SQL queries from final_project/04_assignment_queries.sql and 05_reporting_queries.sql."""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any, Callable, Dict, List, Optional, Tuple


@dataclass(frozen=True)
class QuerySpec:
    """Metadata and SQL definitions for a single assignment or reporting query."""

    id: str
    title: str
    category: str
    concepts: str
    description: str
    sql_display: str
    sql_statements: List[Dict[str, str]]
    params: List[Dict[str, Any]] = field(default_factory=list)

    def to_summary(self) -> Dict[str, Any]:
        """Return JSON-serializable query metadata without full execution internals."""
        return {
            "id": self.id,
            "title": self.title,
            "category": self.category,
            "concepts": self.concepts,
            "description": self.description,
            "params": self.params,
            "sql_display": self.sql_display,
        }


ASSIGNMENT_QUERIES: List[QuerySpec] = [
    QuerySpec(
        id="Q1",
        title="Q1. Available Rooms by Type",
        category="Assignment Query",
        concepts="SELECT, WHERE, INNER JOIN, ORDER BY",
        description="Lists rooms whose current_status is 'available' for the selected room type, sorted by room_number.",
        params=[
            {
                "name": "room_type",
                "label": "Room Type",
                "type": "room_type_select",
                "default": "Double Deluxe",
            }
        ],
        sql_display="""SET @target_room_type = 'Double Deluxe';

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
ORDER BY r.room_number ASC;""",
        sql_statements=[
            {
                "label": "Q1 Result",
                "sql": """SELECT
    r.room_id,
    r.room_number,
    rt.type_name,
    rt.price_per_night,
    r.capacity,
    r.floor,
    r.current_status
FROM rooms r
INNER JOIN room_types rt ON r.type_id = rt.type_id
WHERE rt.type_name = %s
  AND r.current_status = 'available'
ORDER BY r.room_number ASC""",
            }
        ],
    ),
    QuerySpec(
        id="Q2",
        title="Q2. Reservation Room Bill Calculation",
        category="Assignment Query",
        concepts="DATEDIFF(), SUM(), INNER JOIN, GROUP BY",
        description="Calculates total room bill per reservation using frozen historical booked_price_per_night snapshots across all assigned rooms.",
        sql_display="""SELECT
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
ORDER BY b.booking_id ASC;""",
        sql_statements=[
            {
                "label": "Q2 Result",
                "sql": """SELECT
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
ORDER BY b.booking_id ASC""",
            }
        ],
    ),
    QuerySpec(
        id="Q3",
        title="Q3. Reservations Per Room Type",
        category="Assignment Query",
        concepts="LEFT JOIN, GROUP BY, COUNT(DISTINCT ...)",
        description="Counts distinct bookings per room type so multi-room bookings of the same type are not double-counted.",
        sql_display="""SELECT
    rt.type_id,
    rt.type_name AS room_type,
    COUNT(DISTINCT br.booking_id) AS total_reservations
FROM room_types rt
LEFT JOIN rooms r ON rt.type_id = r.type_id
LEFT JOIN booking_rooms br ON r.room_id = br.room_id
GROUP BY rt.type_id, rt.type_name
ORDER BY total_reservations DESC, rt.type_id ASC;""",
        sql_statements=[
            {
                "label": "Q3 Result",
                "sql": """SELECT
    rt.type_id,
    rt.type_name AS room_type,
    COUNT(DISTINCT br.booking_id) AS total_reservations
FROM room_types rt
LEFT JOIN rooms r ON rt.type_id = r.type_id
LEFT JOIN booking_rooms br ON r.room_id = br.room_id
GROUP BY rt.type_id, rt.type_name
ORDER BY total_reservations DESC, rt.type_id ASC""",
            }
        ],
    ),
    QuerySpec(
        id="Q4",
        title="Q4. Repeat Customers (>1 Reservation)",
        category="Assignment Query",
        concepts="INNER JOIN, GROUP BY, COUNT(), HAVING",
        description="Finds customers with more than one reservation in the system.",
        sql_display="""SELECT
    c.customer_id,
    c.full_name,
    c.contact_number,
    c.email,
    COUNT(b.booking_id) AS total_reservations
FROM customers c
INNER JOIN bookings b ON c.customer_id = b.customer_id
GROUP BY c.customer_id, c.full_name, c.contact_number, c.email
HAVING COUNT(b.booking_id) > 1
ORDER BY total_reservations DESC, c.customer_id ASC;""",
        sql_statements=[
            {
                "label": "Q4 Result",
                "sql": """SELECT
    c.customer_id,
    c.full_name,
    c.contact_number,
    c.email,
    COUNT(b.booking_id) AS total_reservations
FROM customers c
INNER JOIN bookings b ON c.customer_id = b.customer_id
GROUP BY c.customer_id, c.full_name, c.contact_number, c.email
HAVING COUNT(b.booking_id) > 1
ORDER BY total_reservations DESC, c.customer_id ASC""",
            }
        ],
    ),
    QuerySpec(
        id="Q5",
        title="Q5. Full Reservation Details (5-Table Join)",
        category="Assignment Query",
        concepts="Multi-table INNER JOIN",
        description="Combines customers, bookings, booking_rooms, rooms, and room_types into one row per allocated room.",
        sql_display="""SELECT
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
ORDER BY b.booking_id ASC, r.room_number ASC;""",
        sql_statements=[
            {
                "label": "Q5 Result",
                "sql": """SELECT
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
ORDER BY b.booking_id ASC, r.room_number ASC""",
            }
        ],
    ),
    QuerySpec(
        id="Q6",
        title="Q6. Rooms Never Booked",
        category="Assignment Query",
        concepts="LEFT JOIN, IS NULL",
        description="Finds rooms with zero historical or active rows in booking_rooms (even cancelled stays count as previously booked).",
        sql_display="""SELECT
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
ORDER BY r.room_number ASC;""",
        sql_statements=[
            {
                "label": "Q6 Result",
                "sql": """SELECT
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
ORDER BY r.room_number ASC""",
            }
        ],
    ),
    QuerySpec(
        id="Q7",
        title="Q7. Customer With Highest Total Bill",
        category="Assignment Query",
        concepts="Subquery, SUM(), MAX(), GROUP BY, HAVING",
        description="Identifies the customer(s) tied for the highest total invoiced amount across all bookings.",
        sql_display="""SELECT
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
ORDER BY c.customer_id ASC;""",
        sql_statements=[
            {
                "label": "Q7 Result",
                "sql": """SELECT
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
ORDER BY c.customer_id ASC""",
            }
        ],
    ),
    QuerySpec(
        id="Q8",
        title="Q8. Current Month Reservations",
        category="Assignment Query",
        concepts="CURRENT_DATE, YEAR(), MONTH()",
        description="Lists reservations whose booking_date falls within the current calendar month and year.",
        sql_display="""SELECT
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
ORDER BY b.booking_date ASC, b.booking_id ASC;""",
        sql_statements=[
            {
                "label": "Q8 Result",
                "sql": """SELECT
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
ORDER BY b.booking_date ASC, b.booking_id ASC""",
            }
        ],
    ),
    QuerySpec(
        id="Q9",
        title="Q9. Rooms Above Average Price",
        category="Assignment Query",
        concepts="AVG(), Scalar Subquery, INNER JOIN",
        description="Returns rooms whose catalog nightly rate exceeds the average nightly price across all rooms in inventory.",
        sql_display="""SELECT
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
ORDER BY rt.price_per_night DESC, r.room_number ASC;""",
        sql_statements=[
            {
                "label": "Q9 Result",
                "sql": """SELECT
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
ORDER BY rt.price_per_night DESC, r.room_number ASC""",
            }
        ],
    ),
    QuerySpec(
        id="Q10",
        title="Q10. Customer Billing View (vw_customer_bill)",
        category="Assignment Query",
        concepts="CREATE OR REPLACE VIEW, Derived Tables, COALESCE()",
        description="Queries vw_customer_bill using independent per-customer aggregations to avoid Cartesian join inflation.",
        sql_display="""CREATE OR REPLACE VIEW vw_customer_bill AS
SELECT
    c.customer_id,
    c.full_name AS customer_name,
    COALESCE(bs.total_reservations, 0) AS total_reservations,
    COALESCE(inv.total_bill, 0.00) AS total_bill,
    COALESCE(pay.total_paid, 0.00) AS total_paid,
    COALESCE(inv.total_bill, 0.00) - COALESCE(pay.total_paid, 0.00) AS outstanding_balance
FROM customers c
LEFT JOIN (
    SELECT customer_id, COUNT(booking_id) AS total_reservations
    FROM bookings GROUP BY customer_id
) AS bs ON c.customer_id = bs.customer_id
LEFT JOIN (
    SELECT b.customer_id, SUM(i.total_amount) AS total_bill
    FROM bookings b INNER JOIN invoices i ON b.booking_id = i.booking_id
    GROUP BY b.customer_id
) AS inv ON c.customer_id = inv.customer_id
LEFT JOIN (
    SELECT b.customer_id, SUM(p.amount) AS total_paid
    FROM bookings b INNER JOIN payments p ON b.booking_id = p.booking_id
    GROUP BY b.customer_id
) AS pay ON c.customer_id = pay.customer_id;

SELECT customer_id, customer_name, total_reservations, total_bill, total_paid, outstanding_balance
FROM vw_customer_bill
ORDER BY outstanding_balance DESC, customer_id ASC;""",
        sql_statements=[
            {
                "label": "Q10 Result (vw_customer_bill)",
                "sql": """SELECT
    customer_id,
    customer_name,
    total_reservations,
    total_bill,
    total_paid,
    outstanding_balance
FROM vw_customer_bill
ORDER BY outstanding_balance DESC, customer_id ASC""",
            }
        ],
    ),
    QuerySpec(
        id="BONUS",
        title="Bonus. Available Rooms Between Two Dates",
        category="Bonus Query",
        concepts="Date-overlap predicate, NOT EXISTS, booking_rooms",
        description="Finds non-maintenance rooms with no overlapping non-cancelled bookings in [check_in, check_out), allowing same-day turnover.",
        params=[
            {
                "name": "check_in",
                "label": "Check-In",
                "type": "datetime",
                "default": "2028-02-15 14:00:00",
            },
            {
                "name": "check_out",
                "label": "Check-Out",
                "type": "datetime",
                "default": "2028-02-18 11:00:00",
            },
        ],
        sql_display="""SET @requested_check_in  = '2028-02-15 14:00:00';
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
ORDER BY r.room_number ASC;""",
        sql_statements=[
            {
                "label": "Bonus Availability Result",
                "sql": """SELECT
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
        AND existing.check_in < %s
        AND existing.check_out > %s
  )
ORDER BY r.room_number ASC""",
            }
        ],
    ),
]


REPORTING_QUERIES: List[QuerySpec] = [
    QuerySpec(
        id="R1",
        title="Report 1. Room Inventory & Live Status",
        category="Occupancy Report",
        concepts="CASE aggregation, NULLIF(), LEFT JOIN",
        description="Snapshot of room readiness (available, occupied, reserved, maintenance) and physical occupancy % per room type.",
        sql_display="""SELECT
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
ORDER BY rt.price_per_night ASC;""",
        sql_statements=[
            {
                "label": "Report 1 Result",
                "sql": """SELECT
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
ORDER BY rt.price_per_night ASC""",
            }
        ],
    ),
    QuerySpec(
        id="R2",
        title="Report 2. Monthly Room-Night Occupancy Rate",
        category="Occupancy Report",
        concepts="WITH RECURSIVE CTE, LEAST/GREATEST date splitting",
        description="Measures monthly room-night utilization per room type across exact calendar month boundaries, excluding cancelled bookings.",
        sql_display="""WITH RECURSIVE booking_months AS (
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
    SELECT type_id, COUNT(room_id) AS total_rooms
    FROM rooms
    GROUP BY type_id
)
SELECT
    DATE_FORMAT(bm.month_start, '%Y-%m') AS stay_month,
    rt.type_name AS room_type,
    COUNT(DISTINCT bm.booking_id) AS active_bookings,
    SUM(DATEDIFF(LEAST(bm.stay_end, DATE_ADD(bm.month_start, INTERVAL 1 MONTH)), GREATEST(bm.stay_start, bm.month_start))) AS room_nights_booked,
    rtc.total_rooms AS total_rooms_in_type,
    DAY(LAST_DAY(bm.month_start)) AS days_in_month,
    ROUND(
        100.0 * SUM(DATEDIFF(LEAST(bm.stay_end, DATE_ADD(bm.month_start, INTERVAL 1 MONTH)), GREATEST(bm.stay_start, bm.month_start)))
        / (rtc.total_rooms * DAY(LAST_DAY(bm.month_start))),
        2
    ) AS occupancy_rate_pct
FROM booking_months bm
INNER JOIN booking_rooms br ON bm.booking_id = br.booking_id
INNER JOIN rooms r ON br.room_id = r.room_id
INNER JOIN room_types rt ON r.type_id = rt.type_id
INNER JOIN room_type_counts rtc ON rt.type_id = rtc.type_id
GROUP BY bm.month_start, rt.type_name, rtc.total_rooms
ORDER BY stay_month ASC, rt.type_name ASC;""",
        sql_statements=[
            {
                "label": "Report 2 Result",
                "sql": """WITH RECURSIVE booking_months AS (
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
ORDER BY stay_month ASC, rt.type_name ASC""",
            }
        ],
    ),
    QuerySpec(
        id="R3",
        title="Report 3. Reserved Rooms Pending Check-In",
        category="Occupancy Report",
        concepts="5-table JOIN, status filter",
        description="Lists confirmed reservations ('booked') and their allocated rooms for reception check-in preparation.",
        sql_display="""SELECT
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
ORDER BY b.check_in ASC, r.room_number ASC;""",
        sql_statements=[
            {
                "label": "Report 3 Result",
                "sql": """SELECT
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
ORDER BY b.check_in ASC, r.room_number ASC""",
            }
        ],
    ),
    QuerySpec(
        id="R4",
        title="Report 4. Itemized Reservation Billing Audit",
        category="Billing & Financial Report",
        concepts="CTEs, Anti-fan-out Aggregation, COALESCE()",
        description="Reconciles room charges + service charges against invoiced_amount and total_paid per booking without join multiplication.",
        sql_display="""WITH room_charges AS (
    SELECT b.booking_id, SUM(DATEDIFF(b.check_out, b.check_in) * br.booked_price_per_night) AS room_total
    FROM bookings b INNER JOIN booking_rooms br ON b.booking_id = br.booking_id
    GROUP BY b.booking_id
),
service_charges AS (
    SELECT bs.booking_id, SUM(bs.quantity * bs.booked_price) AS service_total
    FROM booking_services bs GROUP BY bs.booking_id
),
payment_totals AS (
    SELECT p.booking_id, SUM(p.amount) AS paid_total
    FROM payments p GROUP BY p.booking_id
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
ORDER BY b.booking_id ASC;""",
        sql_statements=[
            {
                "label": "Report 4 Result",
                "sql": """WITH room_charges AS (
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
ORDER BY b.booking_id ASC""",
            }
        ],
    ),
    QuerySpec(
        id="R5",
        title="Report 5. Highest Outstanding Balances",
        category="Billing & Financial Report",
        concepts="Derived table, LEFT JOIN, Receivables filter",
        description="Lists unpaid or partially paid invoices sorted by balance due descending.",
        sql_display="""SELECT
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
    SELECT booking_id, SUM(amount) AS total_paid
    FROM payments GROUP BY booking_id
) AS pay ON b.booking_id = pay.booking_id
WHERE i.total_amount - COALESCE(pay.total_paid, 0.00) > 0
ORDER BY balance_due DESC, b.booking_id ASC;""",
        sql_statements=[
            {
                "label": "Report 5 Result",
                "sql": """SELECT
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
ORDER BY balance_due DESC, b.booking_id ASC""",
            }
        ],
    ),
    QuerySpec(
        id="R6",
        title="Report 6. Seasonal Revenue by Season & Room Type",
        category="Billing & Financial Report",
        concepts="Date-window overlap proration, LEAST/GREATEST",
        description="Evaluates room-stay revenue overlapping seasonal_pricing windows using historical booked_price_per_night.",
        sql_display="""SELECT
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
ORDER BY sp.season_name ASC, seasonal_room_revenue DESC;""",
        sql_statements=[
            {
                "label": "Report 6 Result",
                "sql": """SELECT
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
ORDER BY sp.season_name ASC, seasonal_room_revenue DESC""",
            }
        ],
    ),
    QuerySpec(
        id="R7",
        title="Report 7. Payment Method Collection Summary",
        category="Billing & Financial Report",
        concepts="Window Function SUM(...) OVER ()",
        description="Summarizes transaction volume, average ticket size, and percentage share across payment channels.",
        sql_display="""SELECT
    p.payment_method,
    COUNT(p.payment_id) AS transaction_count,
    SUM(p.amount) AS total_collected,
    ROUND(AVG(p.amount), 2) AS avg_transaction_amount,
    ROUND(100.0 * SUM(p.amount) / SUM(SUM(p.amount)) OVER (), 2) AS collection_share_pct
FROM payments p
GROUP BY p.payment_method
ORDER BY total_collected DESC;""",
        sql_statements=[
            {
                "label": "Report 7 Result",
                "sql": """SELECT
    p.payment_method,
    COUNT(p.payment_id) AS transaction_count,
    SUM(p.amount) AS total_collected,
    ROUND(AVG(p.amount), 2) AS avg_transaction_amount,
    ROUND(100.0 * SUM(p.amount) / SUM(SUM(p.amount)) OVER (), 2) AS collection_share_pct
FROM payments p
GROUP BY p.payment_method
ORDER BY total_collected DESC""",
            }
        ],
    ),
    QuerySpec(
        id="R8",
        title="Report 8. Add-On Service Usage & Revenue",
        category="Operations & Audit Report",
        concepts="Filtered derived table, LEFT JOIN, COUNT(DISTINCT)",
        description="Tracks quantity and revenue per ancillary service across non-cancelled bookings, preserving unused services at 0.",
        sql_display="""SELECT
    s.service_id,
    s.service_name,
    s.service_price AS unit_price,
    COUNT(DISTINCT active_bs.booking_id) AS bookings_using_service,
    COALESCE(SUM(active_bs.quantity), 0) AS total_quantity,
    COALESCE(SUM(active_bs.quantity * active_bs.booked_price), 0.00) AS total_service_revenue
FROM services s
LEFT JOIN (
    SELECT bs.booking_id, bs.service_id, bs.quantity, bs.booked_price
    FROM booking_services bs
    INNER JOIN bookings b ON bs.booking_id = b.booking_id
    WHERE b.status <> 'cancelled'
) AS active_bs ON s.service_id = active_bs.service_id
GROUP BY s.service_id, s.service_name, s.service_price
ORDER BY total_service_revenue DESC, s.service_id ASC;""",
        sql_statements=[
            {
                "label": "Report 8 Result",
                "sql": """SELECT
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
ORDER BY total_service_revenue DESC, s.service_id ASC""",
            }
        ],
    ),
    QuerySpec(
        id="R9",
        title="Report 9. Employee Handling & Activity Summary",
        category="Operations & Audit Report",
        concepts="Independent derived tables, CASE WHEN",
        description="Aggregates bookings handled, total logged operational actions, and check-ins performed per employee.",
        sql_display="""SELECT
    e.employee_id,
    e.full_name AS employee_name,
    e.role,
    e.shift,
    COALESCE(bh.bookings_handled, 0) AS bookings_handled,
    COALESCE(al.logged_actions, 0) AS logged_actions,
    COALESCE(al.checkins_performed, 0) AS checkins_performed
FROM employees e
LEFT JOIN (
    SELECT employee_id, COUNT(booking_id) AS bookings_handled
    FROM bookings GROUP BY employee_id
) AS bh ON e.employee_id = bh.employee_id
LEFT JOIN (
    SELECT employee_id, COUNT(log_id) AS logged_actions,
           SUM(CASE WHEN action_type = 'Check-In' THEN 1 ELSE 0 END) AS checkins_performed
    FROM employee_activity_logs GROUP BY employee_id
) AS al ON e.employee_id = al.employee_id
ORDER BY bookings_handled DESC, logged_actions DESC, e.employee_id ASC;""",
        sql_statements=[
            {
                "label": "Report 9 Result",
                "sql": """SELECT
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
ORDER BY bookings_handled DESC, logged_actions DESC, e.employee_id ASC""",
            }
        ],
    ),
    QuerySpec(
        id="R10",
        title="Report 10. Top-Rated Fully Settled Customers",
        category="Operations & Audit Report",
        concepts="Multiple CTEs, Zero-balance check, AVG(rating)",
        description="Ranks customers who submitted post-stay ratings and have zero outstanding invoice balance.",
        sql_display="""WITH cust_inv AS (
    SELECT b.customer_id, COUNT(b.booking_id) AS total_bookings, SUM(i.total_amount) AS total_billed
    FROM bookings b INNER JOIN invoices i ON b.booking_id = i.booking_id GROUP BY b.customer_id
),
cust_pay AS (
    SELECT b.customer_id, SUM(p.amount) AS total_paid
    FROM bookings b INNER JOIN payments p ON b.booking_id = p.booking_id GROUP BY b.customer_id
),
cust_fb AS (
    SELECT b.customer_id, ROUND(AVG(cf.rating), 2) AS avg_rating
    FROM bookings b INNER JOIN customer_feedback cf ON b.booking_id = cf.booking_id GROUP BY b.customer_id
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
ORDER BY cfb.avg_rating DESC, ci.total_billed DESC;""",
        sql_statements=[
            {
                "label": "Report 10 Result",
                "sql": """WITH cust_inv AS (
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
ORDER BY cfb.avg_rating DESC, ci.total_billed DESC""",
            }
        ],
    ),
    QuerySpec(
        id="R11",
        title="Report 11. Archived Bookings & Pricing History",
        category="Operations & Audit Report",
        concepts="Decoupled archives, GROUP_CONCAT(), Audit trail",
        description="Returns both Report 11A (decoupled booking_history + room snapshots) and Report 11B (room_pricing_history rate changes).",
        sql_display="""-- Result Set A: Archived Bookings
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
GROUP BY bh.history_id, bh.booking_id, bh.customer_name_snapshot, bh.check_in, bh.check_out, bh.total_billed_amount, bh.archived_at
ORDER BY bh.archived_at DESC;

-- Result Set B: Room Pricing Audit Trail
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
ORDER BY rph.changed_at DESC, rph.history_id ASC;""",
        sql_statements=[
            {
                "label": "Report 11A: Archived Bookings",
                "sql": """SELECT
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
ORDER BY bh.archived_at DESC""",
            },
            {
                "label": "Report 11B: Room Pricing Audit Trail",
                "sql": """SELECT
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
ORDER BY rph.changed_at DESC, rph.history_id ASC""",
            },
        ],
    ),
]


ASSIGNMENT_MAP: Dict[str, QuerySpec] = {q.id: q for q in ASSIGNMENT_QUERIES}
REPORT_MAP: Dict[str, QuerySpec] = {r.id: r for r in REPORTING_QUERIES}


def _normalize_dt(value: Optional[str], fallback: str) -> str:
    """Normalize HTML datetime-local ('YYYY-MM-DDTHH:MM') into MySQL DATETIME string."""
    raw = (value or fallback).strip()
    if "T" in raw:
        raw = raw.replace("T", " ")
    if len(raw) == 16:
        raw = f"{raw}:00"
    return raw


def resolve_query_params(
    spec: QuerySpec,
    room_type: Optional[str] = None,
    check_in: Optional[str] = None,
    check_out: Optional[str] = None,
) -> Tuple[Any, ...]:
    """Bind validated request parameters for parameterized queries."""
    if spec.id == "Q1":
        return (room_type or "Double Deluxe",)
    if spec.id == "BONUS":
        ci = _normalize_dt(check_in, "2028-02-15 14:00:00")
        co = _normalize_dt(check_out, "2028-02-18 11:00:00")
        return (co, ci)
    return ()
