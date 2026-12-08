#!/usr/bin/env python3
"""
Automated MySQL 8.x Regression & Concurrency Test Suite
Hotel Reservation Management System (final_project/)

Runs against a live MySQL 8.0.x server (either via `docker exec` into a running
container or via a local `mysql` CLI client) using only Python 3 standard library.
"""

from __future__ import annotations

import argparse
import os
import subprocess
import sys
import threading
import time
from dataclasses import dataclass
from pathlib import Path
from typing import List, Optional, Tuple


PROJECT_DIR = Path(__file__).resolve().parent.parent
SCRIPTS = [
    "01_schema.sql",
    "02_logic.sql",
    "03_data.sql",
    "04_assignment_queries.sql",
    "05_reporting_queries.sql",
]


@dataclass
class CheckResult:
    test_id: str
    name: str
    passed: bool
    detail: str


class MySQLRunner:
    def __init__(
        self,
        docker_container: Optional[str],
        host: str,
        port: int,
        user: str,
        password: str,
    ) -> None:
        self.docker_container = docker_container
        self.host = host
        self.port = port
        self.user = user
        self.password = password

    def _base_cmd(self, batch: bool = True) -> List[str]:
        mysql_args = [
            "mysql",
            f"-u{self.user}",
            f"-p{self.password}",
            "--default-character-set=utf8mb4",
        ]
        if batch:
            mysql_args.extend(["--batch", "--raw", "--skip-column-names"])
        if self.docker_container:
            return ["docker", "exec", "-i", self.docker_container] + mysql_args
        return mysql_args + ["-h", self.host, "-P", str(self.port)]

    def exec_sql(self, sql: str, database: Optional[str] = "hotel_reservation_system") -> Tuple[int, str, str]:
        cmd = self._base_cmd(batch=True)
        if database:
            cmd.append(database)
        proc = subprocess.run(
            cmd,
            input=sql,
            text=True,
            capture_output=True,
            encoding="utf-8",
            errors="replace",
        )
        return proc.returncode, proc.stdout.strip(), proc.stderr.strip()

    def exec_file(self, path: Path) -> Tuple[int, str, str]:
        content = path.read_text(encoding="utf-8")
        return self.exec_sql(content, database=None)


def reset_database(runner: MySQLRunner) -> None:
    rc, _, err = runner.exec_sql("DROP DATABASE IF EXISTS hotel_reservation_system;", database=None)
    if rc != 0:
        raise RuntimeError(f"Failed to drop database: {err}")
    for script in SCRIPTS[:3]:
        rc, _, err = runner.exec_file(PROJECT_DIR / script)
        if rc != 0:
            raise RuntimeError(f"Failed executing {script}: {err}")


def reload_seed(runner: MySQLRunner) -> None:
    rc, _, err = runner.exec_file(PROJECT_DIR / "03_data.sql")
    if rc != 0:
        raise RuntimeError(f"Failed reloading 03_data.sql: {err}")


def run_suite(runner: MySQLRunner) -> List[CheckResult]:
    results: List[CheckResult] = []

    def record(test_id: str, name: str, cond: bool, detail: str) -> None:
        results.append(CheckResult(test_id, name, cond, detail))
        status = "PASS" if cond else "FAIL"
        print(f"[{status}] {test_id}: {name} -> {detail}")

    # ------------------------------------------------------------------
    # 1. Clean 5-Script Execution & Schema/Seed Verification
    # ------------------------------------------------------------------
    rc, _, err = runner.exec_sql("DROP DATABASE IF EXISTS hotel_reservation_system;", database=None)
    record("REG-01.0", "Drop clean test database", rc == 0, err or "OK")

    for idx, script in enumerate(SCRIPTS, start=1):
        rc, _, err = runner.exec_file(PROJECT_DIR / script)
        record(f"REG-01.{idx}", f"Execute {script}", rc == 0, err or "EXIT=0")

    rc, out, err = runner.exec_sql(
        """
        SELECT
            (SELECT COUNT(*) FROM information_schema.tables
             WHERE table_schema='hotel_reservation_system' AND table_type='BASE TABLE'),
            (SELECT COUNT(*) FROM information_schema.tables
             WHERE table_schema='hotel_reservation_system' AND table_type='VIEW'),
            (SELECT COUNT(*) FROM information_schema.routines
             WHERE routine_schema='hotel_reservation_system' AND routine_type='PROCEDURE'),
            (SELECT COUNT(*) FROM information_schema.triggers
             WHERE trigger_schema='hotel_reservation_system'),
            (SELECT COUNT(*) FROM information_schema.table_constraints
             WHERE table_schema='hotel_reservation_system' AND constraint_type='PRIMARY KEY'),
            (SELECT COUNT(*) FROM information_schema.table_constraints
             WHERE table_schema='hotel_reservation_system' AND constraint_type='FOREIGN KEY'),
            (SELECT COUNT(*) FROM information_schema.table_constraints
             WHERE table_schema='hotel_reservation_system' AND constraint_type='UNIQUE'),
            (SELECT COUNT(*) FROM information_schema.table_constraints
             WHERE table_schema='hotel_reservation_system' AND constraint_type='CHECK');
        """
    )
    expected_objs = "20\t3\t7\t11\t20\t20\t11\t17"
    record("REG-02.1", "Verify object & constraint counts", rc == 0 and out == expected_objs, f"got={out}")

    rc, out, _ = runner.exec_sql(
        """
        SELECT CONCAT_WS(',',
            (SELECT COUNT(*) FROM customers),
            (SELECT COUNT(*) FROM room_types),
            (SELECT COUNT(*) FROM amenities),
            (SELECT COUNT(*) FROM room_type_amenities),
            (SELECT COUNT(*) FROM rooms),
            (SELECT COUNT(*) FROM employees),
            (SELECT COUNT(*) FROM services),
            (SELECT COUNT(*) FROM bookings),
            (SELECT COUNT(*) FROM booking_rooms),
            (SELECT COUNT(*) FROM booking_services),
            (SELECT COUNT(*) FROM invoices),
            (SELECT COUNT(*) FROM payments),
            (SELECT COUNT(*) FROM booking_guests),
            (SELECT COUNT(*) FROM customer_feedback),
            (SELECT COUNT(*) FROM room_status_logs),
            (SELECT COUNT(*) FROM employee_activity_logs),
            (SELECT COUNT(*) FROM seasonal_pricing),
            (SELECT COUNT(*) FROM room_pricing_history),
            (SELECT COUNT(*) FROM booking_history),
            (SELECT COUNT(*) FROM booking_history_rooms)
        );
        """
    )
    expected_rows = "8,4,9,24,12,6,4,13,18,15,12,16,10,4,6,8,6,4,2,3"
    record("REG-03.1", "Verify all 20 seed table row counts", rc == 0 and out == expected_rows, f"got={out}")

    reload_seed(runner)
    rc, out, _ = runner.exec_sql(
        "SELECT COUNT(*), (SELECT COUNT(*) FROM employee_activity_logs), (SELECT COUNT(*) FROM room_pricing_history) FROM room_status_logs;"
    )
    record("REG-03.2", "Idempotent 03_data.sql reload without audit duplication", rc == 0 and out == "6\t8\t4", f"got={out}")

    # ------------------------------------------------------------------
    # 2. Core Constraints & Referential Integrity
    # ------------------------------------------------------------------
    rc, _, err = runner.exec_sql(
        "INSERT INTO customers (full_name, contact_number, email, id_proof_type, id_proof_number) VALUES ('Dup', '9999999999', 'aarav.mehta@example.com', 'PAN', 'ZZZZZ9999Z');"
    )
    record("REG-04.1", "Reject duplicate customers.email (1062)", rc != 0 and "1062" in err, err)

    rc, _, err = runner.exec_sql(
        "INSERT INTO customers (full_name, contact_number, email, id_proof_type, id_proof_number) VALUES ('DupID', '9999999999', 'unique@example.com', 'Aadhar', '4123-5678-9012');"
    )
    record("REG-04.2", "Reject duplicate (id_proof_type, id_proof_number)", rc != 0 and "1062" in err, err)

    rc, _, err = runner.exec_sql("DELETE FROM customers WHERE customer_id = 1;")
    record("REG-04.3", "FK RESTRICT blocks deleting customer with bookings", rc != 0 and "1451" in err, err)

    rc, out, _ = runner.exec_sql(
        """
        START TRANSACTION;
        UPDATE amenities SET amenity_id = 99 WHERE amenity_id = 9;
        SELECT COUNT(*) FROM room_type_amenities WHERE amenity_id = 99;
        ROLLBACK;
        """
    )
    record("REG-04.4", "FK ON UPDATE CASCADE propagates amenity_id", rc == 0 and out == "1", f"cascaded={out}")

    rc, _, err = runner.exec_sql(
        "INSERT INTO booking_services (booking_id, service_id, service_date, quantity) VALUES (1, 1, DATE(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')) - INTERVAL 2 MONTH + INTERVAL 6 DAY, 1);"
    )
    record("REG-04.5", "booking_services composite PK rejects duplicate date", rc != 0 and "1062" in err, err)

    rc, out, err = runner.exec_sql(
        """
        CALL sp_create_reservation(8, 2, '2028-12-01 14:00:00', '2028-12-03 11:00:00', '[3]', @bd);
        INSERT INTO booking_guests (booking_id, guest_name) VALUES (@bd, 'Temp Guest');
        INSERT INTO employee_activity_logs (employee_id, booking_id, action_type, action_details) VALUES (2, @bd, 'Other', 'Temp log');
        SET @log_id = LAST_INSERT_ID();
        DELETE FROM bookings WHERE booking_id = @bd;
        SELECT
            (SELECT COUNT(*) FROM booking_guests WHERE booking_id = @bd),
            (SELECT COUNT(*) FROM employee_activity_logs WHERE log_id = @log_id AND booking_id IS NULL);
        """
    )
    record("REG-04.6", "FK CASCADE deletes booking_guests and SET NULL keeps activity log", rc == 0 and out == "0\t1", out or err)

    # ------------------------------------------------------------------
    # 3. Issue A: Minimum Overnight Stay & Input Validation
    # ------------------------------------------------------------------
    rc, _, err = runner.exec_sql(
        "CALL sp_create_reservation(8, 2, '2028-09-15 14:00:00', '2028-09-17 11:00:00', '[3, \"abc\"]', @b);"
    )
    record("REG-A0", "Reject non-integer elements in p_room_ids_json", rc != 0 and "distinct positive integer" in err, err)
    rc, _, err = runner.exec_sql(
        "CALL sp_create_reservation(8, 2, '2028-09-15 09:00:00', '2028-09-15 17:00:00', '[3]', @b);"
    )
    record("REG-A1", "Reject same-day 9AM-5PM reservation via sp_create_reservation", rc != 0 and "minimum stay is 1 overnight night" in err, err)

    rc, _, err = runner.exec_sql(
        "CALL sp_get_available_rooms('2028-09-15 11:00:00', '2028-09-15 14:00:00', NULL);"
    )
    record("REG-A2", "Reject same-day window in sp_get_available_rooms", rc != 0 and "minimum stay is 1 overnight night" in err, err)

    rc, _, err = runner.exec_sql(
        "INSERT INTO bookings (customer_id, employee_id, check_in, check_out, status) VALUES (8, 2, '2028-09-15 09:00:00', '2028-09-15 17:00:00', 'booked');"
    )
    record("REG-A3", "Reject same-day direct INSERT via chk_bookings_dates", rc != 0 and "chk_bookings_dates" in err, err)

    rc, _, err = runner.exec_sql(
        "UPDATE bookings SET check_out = '2028-02-14 22:00:00' WHERE booking_id = 3;"
    )
    record("REG-A4", "Reject same-day UPDATE via trg_bookings_bu_validate_dates", rc != 0 and "minimum stay is 1 overnight night" in err, err)

    rc, _, err = runner.exec_sql(
        "CALL sp_create_reservation(8, 2, '2028-09-15 14:00:00', '2028-09-15 11:00:00', '[3]', @b);"
    )
    record("REG-A5", "Reject reversed check_out < check_in", rc != 0 and "1644" in err, err)

    rc, out, err = runner.exec_sql(
        """
        CALL sp_create_reservation(8, 2, '2028-09-15 23:00:00', '2028-09-16 01:00:00', '[3]', @b_1n);
        SELECT nights, room_charges FROM vw_booking_invoice_summary WHERE booking_id = @b_1n;
        """
    )
    record("REG-A6", "Accept 1-night overnight stay crossing midnight", rc == 0 and out == "1\t2500.00", out or err)

    rc, out, err = runner.exec_sql(
        """
        CALL sp_create_reservation(8, 2, '2028-02-15 14:00:00', '2028-02-18 11:00:00', '[4]', @b_turn);
        SELECT nights, room_charges FROM vw_booking_invoice_summary WHERE booking_id = @b_turn;
        """
    )
    record("REG-A7", "Accept same-day checkout turnover overnight stay (room 201)", rc == 0 and out == "3\t12600.00", out or err)

    # ------------------------------------------------------------------
    # 4. Issue D: Historical Service Pricing Snapshot
    # ------------------------------------------------------------------
    reload_seed(runner)
    rc, out, err = runner.exec_sql(
        """
        SELECT service_charges, calculated_subtotal, invoiced_amount
        FROM vw_booking_invoice_summary WHERE booking_id = 1;
        """
    )
    record("REG-D1", "Baseline Booking 1 service_charges=2400, subtotal=21000", rc == 0 and out == "2400.00\t21000.00\t21000.00", out or err)

    rc, out, err = runner.exec_sql(
        """
        UPDATE services SET service_price = 850.00 WHERE service_id = 1;
        SELECT
            (SELECT service_charges FROM vw_booking_invoice_summary WHERE booking_id = 1),
            (SELECT calculated_subtotal FROM vw_booking_invoice_summary WHERE booking_id = 1),
            (SELECT COALESCE(SUM(bs.quantity * bs.booked_price), 0.00)
             FROM booking_services bs JOIN bookings b ON bs.booking_id = b.booking_id
             WHERE bs.service_id = 1 AND b.status <> 'cancelled');
        """
    )
    record("REG-D2", "Catalog service_price hike leaves historical invoices & Report 8 unchanged", rc == 0 and out == "2400.00\t21000.00\t8400.00", out or err)

    rc, out, err = runner.exec_sql(
        """
        CALL sp_create_reservation(8, 2, '2028-09-20 14:00:00', '2028-09-22 11:00:00', '[3]', @b_svc);
        INSERT INTO booking_services (booking_id, service_id, service_date, quantity)
        VALUES (@b_svc, 1, '2028-09-21', 2);
        SELECT booked_price FROM booking_services WHERE booking_id = @b_svc AND service_id = 1;
        """
    )
    record("REG-D3", "New service insert captures updated 850.00 catalog rate", rc == 0 and out == "850.00", out or err)

    rc, _, err = runner.exec_sql(
        "UPDATE booking_services SET booked_price = 999.00 WHERE booking_id = 1 AND service_id = 4;"
    )
    record("REG-D4", "Block retroactive booked_price edit on checked-out booking", rc != 0 and "Historical service snapshot preserved" in err, err)

    rc, _, err = runner.exec_sql(
        "INSERT INTO booking_services (booking_id, service_id, service_date, quantity) VALUES (6, 1, '2028-02-16', 1);"
    )
    record("REG-D5", "Reject inserting service onto cancelled booking", rc != 0 and "cannot add services to a cancelled booking" in err, err)

    # ------------------------------------------------------------------
    # 5. Issue C: Room Allocation, Status Sync & Booking State Machine
    # ------------------------------------------------------------------
    reload_seed(runner)
    rc, _, err = runner.exec_sql("CALL sp_allocate_booking_room(1, 3, NULL);")
    record("REG-C1", "sp_allocate_booking_room rejects checked-out booking", rc != 0 and "checked-out or cancelled" in err, err)

    rc, out, err = runner.exec_sql(
        """
        CALL sp_allocate_booking_room(9, 3, NULL);
        SELECT current_status FROM rooms WHERE room_id = 3;
        """
    )
    record("REG-C2", "sp_allocate_booking_room syncs room to occupied for checked-in stay", rc == 0 and out == "occupied", out or err)

    rc, _, err = runner.exec_sql("CALL sp_update_booking_status(1, 'booked', 2);")
    record("REG-C3", "Reject invalid transition checked-out -> booked", rc != 0 and "checked-out bookings cannot revert" in err, err)

    rc, _, err = runner.exec_sql("CALL sp_update_booking_status(3, 'checked-out', 2);")
    record("REG-C4", "Reject invalid transition booked -> checked-out", rc != 0 and "must be checked-in before checked-out" in err, err)

    rc, _, err = runner.exec_sql("CALL sp_update_room_status(8, 'available', 5, 'test');")
    record("REG-C5", "sp_update_room_status blocks clearing occupied room with active stay", rc != 0 and "occupied by an active checked-in booking" in err, err)

    rc, _, err = runner.exec_sql("CALL sp_update_room_status(12, 'occupied', 5, 'test');")
    record("REG-C6", "sp_update_room_status blocks marking vacant room as occupied", rc != 0 and "no active checked-in booking" in err, err)

    reload_seed(runner)
    rc, out, err = runner.exec_sql(
        """
        CALL sp_create_reservation(8, 2, CONCAT(CURRENT_DATE, ' 14:00:00'), CONCAT(DATE_ADD(CURRENT_DATE, INTERVAL 2 DAY), ' 11:00:00'), '[3]', @b_today);
        CALL sp_create_reservation(8, 2, '2028-10-01 14:00:00', '2028-10-03 11:00:00', '[3]', @b_future);
        CALL sp_update_booking_status(@b_future, 'cancelled', 2);
        SELECT current_status FROM rooms WHERE room_id = 3;
        """
    )
    record("REG-C7", "Cancelling future booking preserves reserved status for imminent booking", rc == 0 and out == "reserved", out or err)

    rc, _, err = runner.exec_sql(
        """
        CALL sp_update_booking_status((SELECT MAX(booking_id)-1 FROM bookings), 'checked-in', 2);
        """
    )
    # Use explicit session vars in one call for C8
    reload_seed(runner)
    rc, _, err = runner.exec_sql(
        """
        CALL sp_create_reservation(8, 2, CONCAT(CURRENT_DATE, ' 14:00:00'), CONCAT(DATE_ADD(CURRENT_DATE, INTERVAL 2 DAY), ' 11:00:00'), '[3]', @b1);
        CALL sp_update_booking_status(@b1, 'checked-in', 2);
        CALL sp_create_reservation(1, 2, CONCAT(DATE_ADD(CURRENT_DATE, INTERVAL 2 DAY), ' 14:00:00'), CONCAT(DATE_ADD(CURRENT_DATE, INTERVAL 4 DAY), ' 11:00:00'), '[3]', @b2);
        CALL sp_update_booking_status(@b2, 'checked-in', 2);
        """
    )
    record("REG-C8", "Reject double check-in while previous stay on room is still checked-in", rc != 0 and "still occupied by another checked-in booking" in err, err)

    reload_seed(runner)
    rc, out, err = runner.exec_sql(
        """
        CALL sp_create_reservation(8, 2, CONCAT(CURRENT_DATE, ' 14:00:00'), CONCAT(DATE_ADD(CURRENT_DATE, INTERVAL 2 DAY), ' 11:00:00'), '[3]', @b_life);
        SELECT current_status INTO @s1 FROM rooms WHERE room_id = 3;
        CALL sp_update_booking_status(@b_life, 'checked-in', 2);
        SELECT current_status INTO @s2 FROM rooms WHERE room_id = 3;
        CALL sp_update_booking_status(@b_life, 'checked-out', 2);
        SELECT current_status INTO @s3 FROM rooms WHERE room_id = 3;
        SELECT CONCAT_WS(',', @s1, @s2, @s3);
        """
    )
    record("REG-C9", "Full lifecycle sync booked->checked-in->checked-out", rc == 0 and out == "reserved,occupied,available", out or err)

    # ------------------------------------------------------------------
    # 6. Medium Fixes: Payments, Archival & Seasonal Overlap Guards
    # ------------------------------------------------------------------
    reload_seed(runner)
    rc, _, err = runner.exec_sql("INSERT INTO payments (booking_id, amount, payment_method) VALUES (6, 500.00, 'UPI');")
    record("REG-F1", "Reject payment on uninvoiced cancelled booking", rc != 0 and "cancelled booking without a cancellation invoice" in err, err)

    rc, _, err = runner.exec_sql("INSERT INTO payments (booking_id, amount, payment_method) VALUES (12, 13800.00, 'UPI');")
    record("REG-F2", "Reject duplicate/overpayment on fully paid Booking 12", rc != 0 and "exceeds remaining invoice balance" in err, err)

    rc, _, err = runner.exec_sql("INSERT INTO payments (booking_id, amount, payment_method) VALUES (3, 7600.01, 'UPI');")
    record("REG-F3", "Reject partial overpayment exceeding remaining balance", rc != 0 and "exceeds remaining invoice balance" in err, err)

    rc, out, err = runner.exec_sql(
        """
        CALL sp_create_reservation(8, 2, '2028-11-05 14:00:00', '2028-11-07 11:00:00', '[3]', @b_uninv);
        CALL sp_update_booking_status(@b_uninv, 'checked-in', 2);
        CALL sp_update_booking_status(@b_uninv, 'checked-out', 2);
        CALL sp_archive_booking(@b_uninv, TRUE);
        """
    )
    record("REG-F4", "Reject purging uninvoiced checked-out booking with charges", rc != 0 and "uninvoiced checked-out booking" in err, err)

    rc, out, err = runner.exec_sql(
        """
        CALL sp_archive_booking(8, TRUE);
        CALL sp_archive_booking(6, TRUE);
        SELECT
            (SELECT COUNT(*) FROM bookings WHERE booking_id IN (8, 6)),
            (SELECT COUNT(*) FROM booking_history WHERE booking_id IN (8, 6)),
            (SELECT COUNT(*) FROM booking_history_rooms bhr JOIN booking_history bh ON bhr.history_id=bh.history_id WHERE bh.booking_id IN (8, 6));
        """
    )
    record("REG-F5", "Archive & purge settled Booking 8 and cancelled Booking 6", rc == 0 and out == "0\t2\t2", out or err)

    rc, _, err = runner.exec_sql(
        "INSERT INTO seasonal_pricing (season_name, type_id, start_date, end_date, season_price) VALUES ('Overlap', 2, '2026-06-15', '2026-07-15', 5900.00);"
    )
    record("REG-F6", "Reject overlapping seasonal_pricing window for same type_id", rc != 0 and "overlaps an existing season" in err, err)

    # ------------------------------------------------------------------
    # 7. Multi-Room Rollback & Concurrency / Deadlock Tests (Issue E)
    # ------------------------------------------------------------------
    reload_seed(runner)
    rc, _, err = runner.exec_sql(
        "CALL sp_create_reservation(8, 2, '2028-02-14 14:00:00', '2028-02-17 11:00:00', '[3, 5]', @b_rb);"
    )
    rc2, counts_after, _ = runner.exec_sql(
        "SELECT CONCAT_WS(',', (SELECT COUNT(*) FROM bookings), (SELECT COUNT(*) FROM booking_rooms), (SELECT COUNT(*) FROM employee_activity_logs), (SELECT current_status FROM rooms WHERE room_id=3));"
    )
    record("REG-E1", "Multi-room atomic rollback when one room conflicts", rc != 0 and rc2 == 0 and counts_after == "13,18,8,available", f"counts={counts_after}")

    # 5-thread concurrent reservation race on room 3
    barrier = threading.Barrier(5)
    race_outcomes: List[Tuple[int, str]] = []
    race_lock = threading.Lock()

    def worker_single_room() -> None:
        barrier.wait()
        w_rc, _, w_err = runner.exec_sql(
            "CALL sp_create_reservation(8, 2, '2028-07-01 14:00:00', '2028-07-04 11:00:00', '[3]', @bid);"
        )
        with race_lock:
            race_outcomes.append((w_rc, w_err))

    threads = [threading.Thread(target=worker_single_room) for _ in range(5)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()

    wins = sum(1 for r, _ in race_outcomes if r == 0)
    conflicts = sum(1 for r, e in race_outcomes if r != 0 and "Reservation conflict" in e)
    deadlocks = sum(1 for r, e in race_outcomes if r != 0 and ("1213" in e or "Deadlock" in e))
    rc_cnt, db_cnt, _ = runner.exec_sql(
        "SELECT COUNT(*) FROM bookings b JOIN booking_rooms br ON b.booking_id=br.booking_id WHERE br.room_id=3 AND b.check_in='2028-07-01 14:00:00';"
    )
    record("REG-E2", "5-thread concurrent room-3 reservation race", wins == 1 and conflicts == 4 and deadlocks == 0 and db_cnt == "1", f"wins={wins}, conflicts={conflicts}, deadlocks={deadlocks}, db_rows={db_cnt}")

    # Reversed multi-room order [3, 12] vs [12, 3]
    barrier2 = threading.Barrier(2)
    rev_outcomes: List[Tuple[int, str]] = []

    def worker_multi(json_rooms: str) -> None:
        barrier2.wait()
        w_rc, _, w_err = runner.exec_sql(
            f"CALL sp_create_reservation(8, 2, '2028-07-10 14:00:00', '2028-07-13 11:00:00', '{json_rooms}', @bid);"
        )
        with race_lock:
            rev_outcomes.append((w_rc, w_err))

    t1 = threading.Thread(target=worker_multi, args=("[3, 12]",))
    t2 = threading.Thread(target=worker_multi, args=("[12, 3]",))
    t1.start()
    t2.start()
    t1.join()
    t2.join()

    rwins = sum(1 for r, _ in rev_outcomes if r == 0)
    rconflicts = sum(1 for r, e in rev_outcomes if r != 0 and "Reservation conflict" in e)
    rdeadlocks = sum(1 for r, e in rev_outcomes if r != 0 and ("1213" in e or "Deadlock" in e))
    record("REG-E3", "Reversed multi-room lock order [3,12] vs [12,3] zero deadlocks", rwins == 1 and rconflicts == 1 and rdeadlocks == 0, f"wins={rwins}, conflicts={rconflicts}, deadlocks={rdeadlocks}")

    # Concurrent sp_update_booking_status + sp_allocate_booking_room on same booking/room
    reload_seed(runner)
    rc_setup, b_conc_id, _ = runner.exec_sql(
        "CALL sp_create_reservation(8, 2, CONCAT(CURRENT_DATE, ' 14:00:00'), CONCAT(DATE_ADD(CURRENT_DATE, INTERVAL 2 DAY), ' 11:00:00'), '[3]', @bc); SELECT @bc;"
    )
    if rc_setup != 0 or not b_conc_id:
        record("REG-E4", "Setup concurrent status+allocate test", False, b_conc_id)
    else:
        barrier3 = threading.Barrier(2)
        lock_outcomes: List[Tuple[str, int, str]] = []

        def worker_status() -> None:
            barrier3.wait()
            w_rc, _, w_err = runner.exec_sql(f"CALL sp_update_booking_status({b_conc_id}, 'checked-in', 2);")
            with race_lock:
                lock_outcomes.append(("status", w_rc, w_err))

        def worker_alloc() -> None:
            barrier3.wait()
            w_rc, _, w_err = runner.exec_sql(f"CALL sp_allocate_booking_room({b_conc_id}, 12, NULL);")
            with race_lock:
                lock_outcomes.append(("alloc", w_rc, w_err))

        ts = threading.Thread(target=worker_status)
        ta = threading.Thread(target=worker_alloc)
        ts.start()
        ta.start()
        ts.join()
        ta.join()
        ldeadlocks = sum(1 for _, r, e in lock_outcomes if r != 0 and ("1213" in e or "Deadlock" in e))
        lerrs = [(op, e) for op, r, e in lock_outcomes if r != 0]
        record("REG-E4", "Concurrent sp_update_booking_status + sp_allocate_booking_room zero deadlocks", ldeadlocks == 0 and len(lerrs) == 0, f"deadlocks={ldeadlocks}, errors={lerrs}")

    # Concurrent overpayment race on Booking 3 (12600 invoice, 5000 paid -> 7600 remaining)
    reload_seed(runner)
    barrier4 = threading.Barrier(2)
    pay_outcomes: List[Tuple[int, str]] = []

    def worker_pay() -> None:
        barrier4.wait()
        w_rc, _, w_err = runner.exec_sql("INSERT INTO payments (booking_id, amount, payment_method) VALUES (3, 7600.00, 'UPI');")
        with race_lock:
            pay_outcomes.append((w_rc, w_err))

    tp1 = threading.Thread(target=worker_pay)
    tp2 = threading.Thread(target=worker_pay)
    tp1.start()
    tp2.start()
    tp1.join()
    tp2.join()
    pwins = sum(1 for r, _ in pay_outcomes if r == 0)
    pblocked = sum(1 for r, e in pay_outcomes if r != 0 and "exceeds remaining invoice balance" in e)
    pdeadlocks = sum(1 for r, e in pay_outcomes if r != 0 and ("1213" in e or "Deadlock" in e))
    record("REG-E5", "Concurrent 2-thread full-balance payment race", pwins == 1 and pblocked == 1 and pdeadlocks == 0, f"wins={pwins}, blocked={pblocked}, deadlocks={pdeadlocks}")

    # ------------------------------------------------------------------
    # 8. Views, Assignment Queries & Reports Verification
    # ------------------------------------------------------------------
    reload_seed(runner)
    rc, out, _ = runner.exec_sql(
        """
        SELECT COUNT(*) FROM (
            SELECT c.customer_id
            FROM customers c
            LEFT JOIN vw_customer_bill v ON c.customer_id = v.customer_id
            LEFT JOIN (SELECT customer_id, COUNT(*) AS cnt FROM bookings GROUP BY customer_id) b ON c.customer_id = b.customer_id
            LEFT JOIN (SELECT bk.customer_id, SUM(i.total_amount) AS tot FROM bookings bk JOIN invoices i ON bk.booking_id=i.booking_id GROUP BY bk.customer_id) inv ON c.customer_id = inv.customer_id
            LEFT JOIN (SELECT bk.customer_id, SUM(p.amount) AS tot FROM bookings bk JOIN payments p ON bk.booking_id=p.booking_id GROUP BY bk.customer_id) pay ON c.customer_id = pay.customer_id
            WHERE v.total_reservations <> COALESCE(b.cnt, 0)
               OR v.total_bill <> COALESCE(inv.tot, 0.00)
               OR v.total_paid <> COALESCE(pay.tot, 0.00)
        ) diff;
        """
    )
    record("REG-Q1", "vw_customer_bill reconciliation (0 mismatches)", rc == 0 and out == "0", f"mismatches={out}")

    rc, out, _ = runner.exec_sql(
        "SELECT COUNT(*) FROM vw_booking_invoice_summary WHERE booking_status <> 'cancelled' AND calculated_subtotal <> invoiced_amount;"
    )
    record("REG-Q2", "vw_booking_invoice_summary parity (0 mismatches)", rc == 0 and out == "0", f"mismatches={out}")

    rc4, _, err4 = runner.exec_file(PROJECT_DIR / "04_assignment_queries.sql")
    rc5, _, err5 = runner.exec_file(PROJECT_DIR / "05_reporting_queries.sql")
    record("REG-Q3", "Final 04_assignment_queries.sql & 05_reporting_queries.sql pass", rc4 == 0 and rc5 == 0, f"rc4={rc4} {err4}; rc5={rc5} {err5}")

    rc, out, err = runner.exec_sql(
        """
        CALL sp_create_reservation(8, 2, CONCAT(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01'), ' 14:00:00'), CONCAT(DATE_FORMAT(CURRENT_DATE, '%Y-%m-01') + INTERVAL 2 DAY, ' 11:00:00'), '[3]', @bs);
        SELECT booked_price_per_night FROM booking_rooms WHERE booking_id = @bs AND room_id = 3;
        """
    )
    record("REG-R1", "Seasonal room rate (3000.00) captured over catalog (2500.00)", rc == 0 and out == "3000.00", out or err)

    rc, out, err = runner.exec_sql(
        """
        SET @current_employee_id = 1;
        UPDATE room_types SET price_per_night = 2800.00 WHERE type_id = 1;
        SELECT
            (SELECT COUNT(*) FROM room_pricing_history WHERE type_id = 1 AND old_price = 2500.00 AND new_price = 2800.00),
            (SELECT booked_price_per_night FROM booking_rooms WHERE booking_id = 1 AND room_id = 1),
            (SELECT booked_price_per_night FROM booking_rooms WHERE booking_id = 4 AND room_id = 1);
        """
    )
    record("REG-R2", "room_types rate hike logs history without altering historical room snapshots", rc == 0 and out == "1\t2200.00\t2500.00", out or err)

    reload_seed(runner)
    # Booking 6 is on room 9 (2028-02-15..18); create conflicting booking on room 9 first then test un-cancel
    rc, _, err = runner.exec_sql(
        """
        CALL sp_create_reservation(8, 2, '2028-02-15 14:00:00', '2028-02-18 11:00:00', '[9]', @b_302);
        UPDATE bookings SET status = 'booked' WHERE booking_id = 6;
        """
    )
    record("REG-R3", "Block un-cancelling Booking 6 into active room-302 overlap", rc != 0 and "Double-booking rejected" in err, err)

    reload_seed(runner)
    rc, out, err = runner.exec_sql("CALL sp_get_available_rooms('2028-02-15 14:00:00', '2028-02-18 11:00:00', NULL);")
    avail_nums = [line.split("\t")[1] for line in out.splitlines() if line.strip()]
    record("REG-R4", "sp_get_available_rooms returns exact 7 rooms for 2028-02-15..18", rc == 0 and avail_nums == ["101", "102", "103", "201", "204", "302", "402"], f"rooms={avail_nums}")

    return results


def main() -> int:
    parser = argparse.ArgumentParser(description="Run MySQL 8.x regression suite for Hotel Reservation Management System.")
    parser.add_argument("--docker-container", default=None, help="Name of running MySQL 8.x Docker container")
    parser.add_argument("--host", default="127.0.0.1", help="MySQL host (when not using --docker-container)")
    parser.add_argument("--port", type=int, default=3306, help="MySQL port (when not using --docker-container)")
    parser.add_argument("--user", default="root", help="MySQL user")
    parser.add_argument("--password", default="testroot", help="MySQL password")
    args = parser.parse_args()

    runner = MySQLRunner(
        docker_container=args.docker_container,
        host=args.host,
        port=args.port,
        user=args.user,
        password=args.password,
    )

    t0 = time.time()
    results = run_suite(runner)
    elapsed = time.time() - t0

    passed = sum(1 for r in results if r.passed)
    failed = sum(1 for r in results if not r.passed)
    print(f"\nSUMMARY: {passed}/{len(results)} checks passed, {failed} failed in {elapsed:.2f}s")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
