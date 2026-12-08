-- ============================================================================
-- Hotel Reservation Management System (DBMS ABL Assignment)
-- Stage 3: Sample Data Population Script (MySQL 8.x)
-- ============================================================================
-- Target Database : hotel_reservation_system (defined in 01_schema.sql)
-- Coverage Checklist:
--   * All 20 normalized tables populated with consistent, realistic records
--   * Multiple customers with multiple reservations (Customers 1, 2, 3, 4)
--   * Customer with zero live bookings (Customer 8, archived in booking_history)
--   * 4 room types with prices both above and below the inventory & catalog avg
--   * Multi-room bookings (same-type multi-room & mixed-type multi-room)
--   * Rooms never booked (Rooms 103, 303, 402) + room with only cancelled booking (302)
--   * Rooms in maintenance status (Rooms 203, 303)
--   * Customers with different billing totals + top tie (Customers 1 & 2 @ 64,100.00)
--   * Dynamic current-month bookings (anchored to CURRENT_DATE) + past-month bookings
--   * Historical booked_price_per_night snapshots differing from current catalog prices
--   * Multiple partial payments on individual bookings (Bookings 1, 2, 13)
--   * Cancelled bookings (Bookings 6, 11)
--   * Deterministic 2028-02-15..2028-02-18 overlap, non-overlap & same-day turnover cases
-- ============================================================================

USE hotel_reservation_system;

-- Suppress audit-log triggers while loading pre-seeded historical records
SET @skip_audit_triggers = 1;

-- ----------------------------------------------------------------------------
-- Clean existing rows and reset AUTO_INCREMENT counters for idempotent re-runs
-- ----------------------------------------------------------------------------
SET FOREIGN_KEY_CHECKS = 0;

TRUNCATE TABLE booking_history_rooms;
TRUNCATE TABLE booking_history;
TRUNCATE TABLE room_pricing_history;
TRUNCATE TABLE seasonal_pricing;
TRUNCATE TABLE employee_activity_logs;
TRUNCATE TABLE room_status_logs;
TRUNCATE TABLE customer_feedback;
TRUNCATE TABLE booking_guests;
TRUNCATE TABLE payments;
TRUNCATE TABLE invoices;
TRUNCATE TABLE booking_services;
TRUNCATE TABLE booking_rooms;
TRUNCATE TABLE bookings;
TRUNCATE TABLE room_type_amenities;
TRUNCATE TABLE rooms;
TRUNCATE TABLE services;
TRUNCATE TABLE employees;
TRUNCATE TABLE amenities;
TRUNCATE TABLE room_types;
TRUNCATE TABLE customers;

SET FOREIGN_KEY_CHECKS = 1;

-- ============================================================================
-- 1. MASTER & LOOKUP TABLES
-- ============================================================================

-- 1.1 Customers (8 customers: 4 repeat guests, 3 single-booking, 1 archived-only)
INSERT INTO customers (customer_id, full_name, contact_number, email, id_proof_type, id_proof_number, registration_date) VALUES
(1, 'Aarav Mehta',     '9820112233', 'aarav.mehta@example.com',     'Aadhar',          '4123-5678-9012', TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 3 MONTH),
(2, 'Priya Nair',      '9845098765', 'priya.nair@example.com',      'Passport',        'P8912345',       TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 2 MONTH),
(3, 'Rohan Kulkarni',  '9765432109', 'rohan.kulkarni@example.com',  'Driving License', 'MH12-20210045',  TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 4 MONTH),
(4, 'Sneha Iyer',      '9900112244', 'sneha.iyer@example.com',      'PAN',             'ABCDE4321K',     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 1 MONTH),
(5, 'Vikram Joshi',    '9811223344', 'vikram.joshi@example.com',    'Aadhar',          '5234-6789-0123', TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 2 MONTH),
(6, 'Ananya Deshmukh', '9822334455', 'ananya.deshmukh@example.com', 'Passport',        'Z7654321',       TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 1 DAY),
(7, 'Kabir Sharma',    '9833445566', 'kabir.sharma@example.com',    'Driving License', 'DL04-20229988',  TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 2 DAY),
(8, 'Meera Krishnan',  '9844556677', 'meera.krishnan@example.com',  'PAN',             'FGHIJ9876L',     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 6 MONTH);

-- 1.2 Room Types
-- Catalog average = (2500 + 4200 + 6800 + 11500) / 4 = 6250.00
-- Inventory-weighted average across 12 rooms = 67700 / 12 = 5641.67
-- Both averages sit strictly between Double Deluxe (4200) and Executive Premium (6800).
INSERT INTO room_types (type_id, type_name, price_per_night, price_category, description) VALUES
(1, 'Single Standard',    2500.00,  'standard', 'Cozy single-occupancy room suited for solo business travelers.'),
(2, 'Double Deluxe',      4200.00,  'deluxe',   'Spacious double room with balcony and queen-size bedding.'),
(3, 'Executive Premium',  6800.00,  'premium',  'Executive corner room with dedicated workspace and lounge access.'),
(4, 'Presidential Suite', 11500.00, 'suite',    'Luxury multi-zone suite with jacuzzi, kitchenette, and panoramic view.');

-- 1.3 Amenities (1NF normalized lookup)
INSERT INTO amenities (amenity_id, amenity_name) VALUES
(1, 'Smart TV'),
(2, 'High-Speed Wi-Fi'),
(3, 'Air Conditioning'),
(4, 'Mini Fridge'),
(5, 'Private Balcony'),
(6, 'King-Size Bed'),
(7, 'Work Desk'),
(8, 'Jacuzzi'),
(9, 'Kitchenette');

-- 1.4 Room Type Amenities (M:N mapping)
INSERT INTO room_type_amenities (type_id, amenity_id) VALUES
(1, 1), (1, 2), (1, 3),
(2, 1), (2, 2), (2, 3), (2, 4), (2, 5),
(3, 1), (3, 2), (3, 3), (3, 4), (3, 5), (3, 6), (3, 7),
(4, 1), (4, 2), (4, 3), (4, 4), (4, 5), (4, 6), (4, 7), (4, 8), (4, 9);

-- 1.5 Rooms (12 rooms across 4 floors & 4 types)
-- Never booked: 103, 303, 402 | Maintenance: 203, 303 | Only cancelled booking: 302
INSERT INTO rooms (room_id, room_number, type_id, capacity, floor, current_status) VALUES
(1,  '101', 1, 1, 1, 'available'),
(2,  '102', 1, 1, 1, 'occupied'),
(3,  '103', 1, 1, 1, 'available'),
(4,  '201', 2, 2, 2, 'available'),
(5,  '202', 2, 2, 2, 'reserved'),
(6,  '203', 2, 2, 2, 'maintenance'),
(7,  '204', 2, 2, 2, 'available'),
(8,  '301', 3, 3, 3, 'occupied'),
(9,  '302', 3, 3, 3, 'available'),
(10, '303', 3, 3, 3, 'maintenance'),
(11, '401', 4, 4, 4, 'reserved'),
(12, '402', 4, 4, 4, 'available');

-- 1.6 Employees
INSERT INTO employees (employee_id, full_name, role, shift, contact_number, email) VALUES
(1, 'Rajeshwari Menon', 'Manager',      'Full Day',    '9810011223', 'rajeshwari.menon@hotelvistara.com'),
(2, 'Arjun Kapoor',     'Receptionist', 'Morning',     '9810022334', 'arjun.kapoor@hotelvistara.com'),
(3, 'Ramesh Yadav',     'Housekeeping', 'Morning',     '9810033445', 'ramesh.yadav@hotelvistara.com'),
(4, 'Neha Fernandes',   'Receptionist', 'Evening',     '9810044556', 'neha.fernandes@hotelvistara.com'),
(5, 'Suresh Patil',     'Maintenance',  'Full Day',    '9810055667', 'suresh.patil@hotelvistara.com'),
(6, 'Karan Malhotra',   'Security',     'Night',       '9810066778', 'karan.malhotra@hotelvistara.com');

-- 1.7 Services
INSERT INTO services (service_id, service_name, service_description, service_price) VALUES
(1, 'Breakfast Buffet', 'Continental & Indian hot breakfast buffet per guest', 600.00),
(2, 'Spa Therapy',      '60-minute full body relaxation spa session',         2500.00),
(3, 'Laundry Service',  'Express wash, steam press, and fold per bundle',      400.00),
(4, 'Airport Transfer', 'Private AC sedan pickup or drop-off to airport',     1200.00);

-- ============================================================================
-- 2. RESERVATION, ALLOCATION, BILLING & PAYMENT TABLES
-- ============================================================================
-- Note: Current-month bookings use TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01'))
-- with small day offsets (days 1..13) so Q8 always matches regardless of execution month.
-- Fixed 2028-02-10..2028-02-21 dates support deterministic Bonus Query testing.

INSERT INTO bookings (booking_id, customer_id, employee_id, check_in, check_out, booking_date, status) VALUES
-- Booking 1: Aarav Mehta (-2M, checked-out, 3 nights, multi-room mixed types, historical rates)
(1,  1, 2,
     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 2 MONTH + INTERVAL 5 DAY + INTERVAL 14 HOUR,
     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 2 MONTH + INTERVAL 8 DAY + INTERVAL 11 HOUR,
     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 2 MONTH + INTERVAL 1 DAY + INTERVAL 10 HOUR,
     'checked-out'),
-- Booking 2: Aarav Mehta (current month, checked-in, 4 nights)
(2,  1, 4,
     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 3 DAY + INTERVAL 14 HOUR,
     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 7 DAY + INTERVAL 11 HOUR,
     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 1 DAY + INTERVAL 9 HOUR,
     'checked-in'),
-- Booking 3: Aarav Mehta (current-month booking_date, future stay 2028-02-14..2028-02-17 -> overlaps test window)
(3,  1, 2,
     '2028-02-14 14:00:00',
     '2028-02-17 11:00:00',
     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 2 DAY + INTERVAL 11 HOUR,
     'booked'),
-- Booking 4: Priya Nair (-1M, checked-out, 3 nights, 2 rooms of SAME type Single Standard)
(4,  2, 2,
     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 1 MONTH + INTERVAL 10 DAY + INTERVAL 14 HOUR,
     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 1 MONTH + INTERVAL 13 DAY + INTERVAL 11 HOUR,
     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 1 MONTH + INTERVAL 2 DAY + INTERVAL 15 HOUR,
     'checked-out'),
-- Booking 5: Priya Nair (current month, booked, 3 nights, seasonal Suite rate 13500)
(5,  2, 4,
     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 10 DAY + INTERVAL 14 HOUR,
     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 13 DAY + INTERVAL 11 HOUR,
     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 2 DAY + INTERVAL 16 HOUR,
     'booked'),
-- Booking 6: Priya Nair (-1M booking_date, 2028-02-15..2028-02-18, CANCELLED -> room 302 remains available)
(6,  2, 2,
     '2028-02-15 14:00:00',
     '2028-02-18 11:00:00',
     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 1 MONTH + INTERVAL 18 DAY + INTERVAL 12 HOUR,
     'cancelled'),
-- Booking 7: Rohan Kulkarni (-3M, checked-out, 2 nights, 3 rooms including 203 pre-maintenance)
(7,  3, 4,
     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 3 MONTH + INTERVAL 12 DAY + INTERVAL 14 HOUR,
     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 3 MONTH + INTERVAL 14 DAY + INTERVAL 11 HOUR,
     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 3 MONTH + INTERVAL 5 DAY + INTERVAL 10 HOUR,
     'checked-out'),
-- Booking 8: Rohan Kulkarni (current month, checked-out, 2 nights)
(8,  3, 2,
     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 2 DAY + INTERVAL 14 HOUR,
     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 4 DAY + INTERVAL 11 HOUR,
     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 1 DAY + INTERVAL 14 HOUR,
     'checked-out'),
-- Booking 9: Sneha Iyer (current month, checked-in, 2 nights)
(9,  4, 4,
     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 4 DAY + INTERVAL 14 HOUR,
     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 6 DAY + INTERVAL 11 HOUR,
     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 3 DAY + INTERVAL 10 HOUR,
     'checked-in'),
-- Booking 10: Sneha Iyer (-1M booking_date, 2028-02-10..2028-02-15 -> same-day checkout turnover on 2028-02-15)
(10, 4, 2,
     '2028-02-10 14:00:00',
     '2028-02-15 11:00:00',
     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 1 MONTH + INTERVAL 20 DAY + INTERVAL 9 HOUR,
     'booked'),
-- Booking 11: Vikram Joshi (-1M, cancelled)
(11, 5, 2,
     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 1 MONTH + INTERVAL 15 DAY + INTERVAL 14 HOUR,
     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 1 MONTH + INTERVAL 18 DAY + INTERVAL 11 HOUR,
     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 1 MONTH + INTERVAL 5 DAY + INTERVAL 12 HOUR,
     'cancelled'),
-- Booking 12: Ananya Deshmukh (current-month booking_date, 2028-02-18..2028-02-21 -> same-day check-in turnover on 2028-02-18)
(12, 6, 4,
     '2028-02-18 14:00:00',
     '2028-02-21 11:00:00',
     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 4 DAY + INTERVAL 11 HOUR,
     'booked'),
-- Booking 13: Kabir Sharma (current-month booking_date, 2028-02-16..2028-02-19 -> multi-room overlapping test window)
(13, 7, 2,
     '2028-02-16 14:00:00',
     '2028-02-19 11:00:00',
     TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 5 DAY + INTERVAL 15 HOUR,
     'booked');

-- 2.2 Booking Room Allocations (M:N + historical nightly rate snapshot)
INSERT INTO booking_rooms (booking_id, room_id, booked_price_per_night) VALUES
-- Booking 1: 101 @ 2200 (pre-hike), 201 @ 4000 (pre-hike) -> 3 * (2200 + 4000) = 18600
(1,  1,  2200.00),
(1,  4,  4000.00),
-- Booking 2: 301 @ 6800 -> 4 * 6800 = 27200
(2,  8,  6800.00),
-- Booking 3: 202 @ 4200 -> 3 * 4200 = 12600
(3,  5,  4200.00),
-- Booking 4: 101 & 102 (2 Single Standard rooms in 1 booking) @ 2500 -> 3 * (2500 + 2500) = 15000
(4,  1,  2500.00),
(4,  2,  2500.00),
-- Booking 5: 401 @ 13500 (seasonal peak rate snapshot) -> 3 * 13500 = 40500
(5,  11, 13500.00),
-- Booking 6 (cancelled): 302 @ 6800
(6,  9,  6800.00),
-- Booking 7 (3 rooms): 201 @ 4200, 203 @ 4200, 301 @ 6800 -> 2 * (4200 + 4200 + 6800) = 30400
(7,  4,  4200.00),
(7,  6,  4200.00),
(7,  8,  6800.00),
-- Booking 8: 204 @ 4200 -> 2 * 4200 = 8400
(8,  7,  4200.00),
-- Booking 9: 102 @ 2500 -> 2 * 2500 = 5000
(9,  2,  2500.00),
-- Booking 10: 201 @ 4200 -> 5 * 4200 = 21000
(10, 4,  4200.00),
-- Booking 11 (cancelled): 202 @ 4200 -> 3 * 4200 = 12600
(11, 5,  4200.00),
-- Booking 12: 204 @ 4200 -> 3 * 4200 = 12600
(12, 7,  4200.00),
-- Booking 13 (multi-room): 301 @ 6800, 401 @ 11500 -> 3 * (6800 + 11500) = 54900
(13, 8,  6800.00),
(13, 11, 11500.00);

-- 2.3 Booking Services (composite PK: booking_id, service_id, service_date)
-- Bookings 1, 4, and 7 demonstrate requesting the same service (Breakfast Buffet)
-- multiple times under the same booking on different stay dates.
INSERT INTO booking_services (booking_id, service_id, service_date, quantity) VALUES
(1,  1, DATE(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 2 MONTH + INTERVAL 6 DAY, 1),  -- 1 * 600  = 600
(1,  1, DATE(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 2 MONTH + INTERVAL 7 DAY, 1),  -- 1 * 600  = 600 (same service, different date)
(1,  4, DATE(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 2 MONTH + INTERVAL 5 DAY, 1),  -- 1 * 1200 = 1200
(2,  2, DATE(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 4 DAY,                    1),  -- 1 * 2500 = 2500
(2,  3, DATE(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 5 DAY,                    2),  -- 2 * 400  = 800
(4,  1, DATE(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 1 MONTH + INTERVAL 11 DAY, 2), -- 2 * 600  = 1200
(4,  1, DATE(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 1 MONTH + INTERVAL 12 DAY, 2), -- 2 * 600  = 1200 (same service, different date)
(5,  2, DATE(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 11 DAY,                   2),  -- 2 * 2500 = 5000
(5,  4, DATE(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 10 DAY,                   1),  -- 1 * 1200 = 1200
(7,  1, DATE(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 3 MONTH + INTERVAL 13 DAY, 3), -- 3 * 600  = 1800
(7,  1, DATE(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 3 MONTH + INTERVAL 14 DAY, 3), -- 3 * 600  = 1800 (same service, different date)
(8,  3, DATE(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 3 DAY,                    1),  -- 1 * 400  = 400
(9,  1, DATE(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 5 DAY,                    2),  -- 2 * 600  = 1200
(12, 4, '2028-02-18',                                                                    1),  -- 1 * 1200 = 1200
(13, 2, '2028-02-17',                                                                    1);  -- 1 * 2500 = 2500

-- 2.4 Invoices (1 : 0..1 per booking; total_amount = room charges + service charges)
-- Booking 6 was cancelled early with no invoice; Booking 11 carries a 1000.00 cancellation fee.
INSERT INTO invoices (invoice_id, booking_id, invoice_date, total_amount) VALUES
(1,  1,  TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 2 MONTH + INTERVAL 8 DAY + INTERVAL 11 HOUR, 21000.00),
(2,  2,  TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 3 DAY + INTERVAL 15 HOUR,                    30500.00),
(3,  3,  TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 2 DAY + INTERVAL 12 HOUR,                    12600.00),
(4,  4,  TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 1 MONTH + INTERVAL 13 DAY + INTERVAL 11 HOUR, 17400.00),
(5,  5,  TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 2 DAY + INTERVAL 17 HOUR,                    46700.00),
(6,  7,  TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 3 MONTH + INTERVAL 14 DAY + INTERVAL 11 HOUR, 34000.00),
(7,  8,  TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 4 DAY + INTERVAL 11 HOUR,                    8800.00),
(8,  9,  TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 4 DAY + INTERVAL 15 HOUR,                    6200.00),
(9,  10, TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 1 MONTH + INTERVAL 20 DAY + INTERVAL 10 HOUR, 21000.00),
(10, 11, TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 1 MONTH + INTERVAL 6 DAY + INTERVAL 10 HOUR,  1000.00),
(11, 12, TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 4 DAY + INTERVAL 12 HOUR,                    13800.00),
(12, 13, TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 5 DAY + INTERVAL 16 HOUR,                    57400.00);

-- 2.5 Payments (includes multiple partial payments for Bookings 1, 2, and 13)
INSERT INTO payments (payment_id, booking_id, amount, payment_method, payment_date) VALUES
-- Booking 1: 3 payments totaling 21000.00 (paid in full)
(1,  1,  8000.00,  'UPI',         TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 2 MONTH + INTERVAL 1 DAY + INTERVAL 11 HOUR),
(2,  1,  7000.00,  'Credit Card', TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 2 MONTH + INTERVAL 5 DAY + INTERVAL 15 HOUR),
(3,  1,  6000.00,  'Netbanking',  TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 2 MONTH + INTERVAL 8 DAY + INTERVAL 11 HOUR),
-- Booking 2: 2 payments totaling 20500.00 (10000.00 balance due)
(4,  2,  15000.00, 'Debit Card',  TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 3 DAY + INTERVAL 15 HOUR),
(5,  2,  5500.00,  'UPI',         TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 4 DAY + INTERVAL 18 HOUR),
-- Booking 3: 5000.00 advance (7600.00 balance due)
(6,  3,  5000.00,  'UPI',         TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 2 DAY + INTERVAL 12 HOUR),
-- Booking 4: 17400.00 (paid in full)
(7,  4,  17400.00, 'Credit Card', TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 1 MONTH + INTERVAL 13 DAY + INTERVAL 11 HOUR),
-- Booking 5: 20000.00 advance (26700.00 balance due)
(8,  5,  20000.00, 'Netbanking',  TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 2 DAY + INTERVAL 17 HOUR),
-- Booking 7: 34000.00 (paid in full)
(9,  7,  34000.00, 'Credit Card', TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 3 MONTH + INTERVAL 14 DAY + INTERVAL 11 HOUR),
-- Booking 8: 8800.00 (paid in full)
(10, 8,  8800.00,  'Cash',        TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 4 DAY + INTERVAL 11 HOUR),
-- Booking 9: 3000.00 advance (3200.00 balance due)
(11, 9,  3000.00,  'UPI',         TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 4 DAY + INTERVAL 15 HOUR),
-- Booking 10: 10000.00 advance (11000.00 balance due)
(12, 10, 10000.00, 'Debit Card',  TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 1 MONTH + INTERVAL 20 DAY + INTERVAL 10 HOUR),
-- Booking 11: 1000.00 cancellation fee paid
(13, 11, 1000.00,  'Cash',        TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 1 MONTH + INTERVAL 6 DAY + INTERVAL 10 HOUR),
-- Booking 12: 13800.00 (paid in full)
(14, 12, 13800.00, 'UPI',         TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 4 DAY + INTERVAL 12 HOUR),
-- Booking 13: 2 payments totaling 35000.00 (22400.00 balance due)
(15, 13, 25000.00, 'Credit Card', TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 5 DAY + INTERVAL 16 HOUR),
(16, 13, 10000.00, 'UPI',         TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 6 DAY + INTERVAL 11 HOUR);

-- ============================================================================
-- 3. SUPPLEMENTARY & ARCHIVE TABLES
-- ============================================================================

-- 3.1 Booking Guests
INSERT INTO booking_guests (guest_id, booking_id, guest_name, guest_id_proof_type, guest_id_proof_number) VALUES
(1,  1,  'Neha Mehta',      'Aadhar',   '4123-5678-9099'),
(2,  1,  'Riya Mehta',      'Other',    'SCH-2026-019'),
(3,  2,  'Aarav Mehta',     'Aadhar',   '4123-5678-9012'),
(4,  4,  'Devika Nair',     'Passport', 'P8912349'),
(5,  4,  'Siddharth Nair',  'PAN',      'MNOPQ1122R'),
(6,  7,  'Pooja Kulkarni',  'Aadhar',   '6677-8899-0011'),
(7,  7,  'Aditya Kulkarni', 'Aadhar',   '6677-8899-0022'),
(8,  8,  'Rohan Kulkarni',  'Driving License', 'MH12-20210045'),
(9,  9,  'Sneha Iyer',      'PAN',      'ABCDE4321K'),
(10, 13, 'Tara Sharma',     'Passport', 'K1122334');

-- 3.2 Customer Feedback (1 : 0..1 per booking)
INSERT INTO customer_feedback (feedback_id, booking_id, rating, comments, feedback_date) VALUES
(1, 1, 5, 'Spotless rooms and smooth check-in for our family stay.',
    TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 2 MONTH + INTERVAL 9 DAY),
(2, 4, 4, 'Adjacent single rooms were convenient; breakfast buffet was fresh.',
    TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 1 MONTH + INTERVAL 14 DAY),
(3, 7, 5, 'Excellent hospitality across all three rooms for our group trip.',
    TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 3 MONTH + INTERVAL 15 DAY),
(4, 8, 4, 'Quick checkout and helpful front desk staff.',
    TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 4 DAY + INTERVAL 13 HOUR);

-- 3.3 Room Status Logs
INSERT INTO room_status_logs (log_id, room_id, previous_status, new_status, changed_at) VALUES
(1, 2,  'available', 'occupied',    TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 4 DAY + INTERVAL 14 HOUR),
(2, 5,  'available', 'reserved',    TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 2 DAY + INTERVAL 11 HOUR),
(3, 6,  'available', 'maintenance', TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 5 DAY + INTERVAL 9 HOUR),
(4, 8,  'reserved',  'occupied',    TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 3 DAY + INTERVAL 14 HOUR),
(5, 10, 'available', 'maintenance', TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 10 DAY + INTERVAL 10 HOUR),
(6, 11, 'available', 'reserved',    TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 2 DAY + INTERVAL 16 HOUR);

-- 3.4 Employee Activity Logs
INSERT INTO employee_activity_logs (log_id, employee_id, booking_id, action_type, action_details, action_time) VALUES
(1, 2, 1,    'Check-In',           'Checked in Aarav Mehta for rooms 101 and 201',
    TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 2 MONTH + INTERVAL 5 DAY + INTERVAL 14 HOUR),
(2, 2, 1,    'Check-Out',          'Completed final settlement and checkout for booking 1',
    TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 2 MONTH + INTERVAL 8 DAY + INTERVAL 11 HOUR),
(3, 4, 2,    'Check-In',           'Checked in Aarav Mehta to Executive Premium 301',
    TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 3 DAY + INTERVAL 14 HOUR),
(4, 2, 4,    'Room Assignment',    'Assigned adjacent rooms 101 and 102 for Priya Nair',
    TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 1 MONTH + INTERVAL 10 DAY + INTERVAL 13 HOUR),
(5, 5, NULL, 'Room Status Change', 'Marked room 203 under maintenance for HVAC servicing',
    TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 5 DAY + INTERVAL 9 HOUR),
(6, 5, NULL, 'Room Status Change', 'Marked room 303 under maintenance for plumbing inspection',
    TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 10 DAY + INTERVAL 10 HOUR),
(7, 3, 8,    'Cleaning',           'Post-checkout deep cleaning completed for room 204',
    TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 4 DAY + INTERVAL 12 HOUR),
(8, 4, 9,    'Check-In',           'Checked in Sneha Iyer to room 102',
    TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) + INTERVAL 4 DAY + INTERVAL 14 HOUR);

-- 3.5 Seasonal Pricing
-- Includes a current-year Winter Peak window covering current month (for seasonal revenue reporting)
INSERT INTO seasonal_pricing (season_id, season_name, type_id, start_date, end_date, season_price) VALUES
(1, 'Winter Festive Peak', 1, DATE_FORMAT(CURRENT_DATE, '%Y-%m-01'), DATE_FORMAT(LAST_DAY(CURRENT_DATE), '%Y-%m-%d'), 3000.00),
(2, 'Winter Festive Peak', 2, DATE_FORMAT(CURRENT_DATE, '%Y-%m-01'), DATE_FORMAT(LAST_DAY(CURRENT_DATE), '%Y-%m-%d'), 5200.00),
(3, 'Winter Festive Peak', 4, DATE_FORMAT(CURRENT_DATE, '%Y-%m-01'), DATE_FORMAT(LAST_DAY(CURRENT_DATE), '%Y-%m-%d'), 13500.00),
(4, 'Summer Holiday Peak', 2, '2026-05-01', '2026-06-30', 5500.00),
(5, 'Summer Holiday Peak', 3, '2026-05-01', '2026-06-30', 8200.00),
(6, 'Summer Holiday Peak', 4, '2026-05-01', '2026-06-30', 14000.00);

-- 3.6 Room Pricing History
INSERT INTO room_pricing_history (history_id, type_id, changed_by, old_price, new_price, changed_at) VALUES
(1, 1, 1, 2200.00,  2500.00,  TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 45 DAY),
(2, 2, 1, 4000.00,  4200.00,  TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 45 DAY),
(3, 3, 1, 6500.00,  6800.00,  TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 45 DAY),
(4, 4, 1, 10800.00, 11500.00, TIMESTAMP(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 45 DAY);

-- 3.7 Decoupled Archive Tables (booking_history + booking_history_rooms)
-- Preserves archived multi-room stays (including Customer 8 Meera Krishnan, who has 0 live bookings)
INSERT INTO booking_history (history_id, booking_id, customer_id, customer_name_snapshot, employee_id, check_in, check_out, status, total_billed_amount, archived_at) VALUES
(1, 1001, 8, 'Meera Krishnan', 2, '2025-11-10 14:00:00', '2025-11-13 11:00:00', 'checked-out', 18600.00, '2026-01-15 02:00:00'),
(2, 1002, 3, 'Rohan Kulkarni', 4, '2025-12-20 14:00:00', '2025-12-22 11:00:00', 'checked-out', 23000.00, '2026-02-01 02:00:00');

INSERT INTO booking_history_rooms (history_room_id, history_id, room_id, room_number_snapshot, type_name_snapshot, booked_price_per_night) VALUES
(1, 1, 1,  '101', 'Single Standard',    2200.00),
(2, 1, 4,  '201', 'Double Deluxe',      4000.00),
(3, 2, 11, '401', 'Presidential Suite', 11500.00);

-- Re-enable audit-log triggers for normal operational statements
SET @skip_audit_triggers = 0;
