"""End-to-end API integration tests against live MySQL 8.x (hms-mysql8)."""

from __future__ import annotations

import pytest
from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)


@pytest.fixture(autouse=True, scope="module")
def ensure_clean_seed():
    """Ensure clean seeded state before and after the API test suite."""
    resp = client.post("/api/admin/reset-seed")
    assert resp.status_code == 200, resp.text
    yield
    client.post("/api/admin/reset-seed")


def test_health_reports_preserved_schema_objects():
    resp = client.get("/api/health")
    assert resp.status_code == 200
    db = resp.json()["database"]
    assert db["active_database"] == "hotel_reservation_system"
    assert db["table_count"] == 20
    assert db["view_count"] == 3
    assert db["procedure_count"] == 7
    assert db["trigger_count"] == 11


def test_meta_and_bookings_loaded():
    meta = client.get("/api/meta")
    assert meta.status_code == 200
    data = meta.json()
    assert len(data["customers"]) == 8
    assert len(data["rooms"]) == 12
    assert len(data["room_types"]) == 4
    assert len(data["employees"]) == 6
    assert len(data["services"]) == 4

    bookings = client.get("/api/bookings")
    assert bookings.status_code == 200
    assert bookings.json()["row_count"] == 13


def test_all_assignment_queries_and_bonus():
    # Q1 default Double Deluxe -> 201, 204
    q1 = client.get("/api/queries/Q1").json()
    assert [r["room_number"] for r in q1["results"][0]["rows"]] == ["201", "204"]

    # Q1 parameterized Presidential Suite -> 402 (401 is reserved)
    q1_suite = client.get("/api/queries/Q1", params={"room_type": "Presidential Suite"}).json()
    assert [r["room_number"] for r in q1_suite["results"][0]["rows"]] == ["402"]

    # Q2 -> 13 bookings
    q2 = client.get("/api/queries/Q2").json()
    assert q2["results"][0]["row_count"] == 13

    # Q3 -> 4 room types
    q3 = client.get("/api/queries/Q3").json()
    assert q3["results"][0]["row_count"] == 4

    # Q4 -> 4 repeat customers
    q4 = client.get("/api/queries/Q4").json()
    assert q4["results"][0]["row_count"] == 4

    # Q5 -> 18 allocation rows
    q5 = client.get("/api/queries/Q5").json()
    assert q5["results"][0]["row_count"] == 18

    # Q6 -> never booked rooms 103, 303, 402
    q6 = client.get("/api/queries/Q6").json()
    assert [r["room_number"] for r in q6["results"][0]["rows"]] == ["103", "303", "402"]

    # Q7 -> tied top customers 1 & 2 at 64100.0
    q7 = client.get("/api/queries/Q7").json()
    assert [r["customer_id"] for r in q7["results"][0]["rows"]] == [1, 2]
    assert q7["results"][0]["rows"][0]["total_billed_amount"] == 64100.0

    # Q8 -> current month reservations (7 bookings)
    q8 = client.get("/api/queries/Q8").json()
    assert q8["results"][0]["row_count"] == 7

    # Q9 -> above average rooms (5 rooms: 301, 302, 303, 401, 402)
    q9 = client.get("/api/queries/Q9").json()
    assert q9["results"][0]["row_count"] == 5

    # Q10 -> vw_customer_bill across all 8 customers
    q10 = client.get("/api/queries/Q10").json()
    assert q10["results"][0]["row_count"] == 8

    # BONUS -> 2028-02-15 14:00 to 2028-02-18 11:00 -> 7 rooms
    bonus = client.get("/api/queries/BONUS").json()
    assert [r["room_number"] for r in bonus["results"][0]["rows"]] == [
        "101", "102", "103", "201", "204", "302", "402"
    ]


def test_all_reporting_queries():
    for report_id in [f"R{i}" for i in range(1, 12)]:
        resp = client.get(f"/api/reports/{report_id}")
        assert resp.status_code == 200, f"{report_id} failed: {resp.text}"
        payload = resp.json()
        assert len(payload["results"]) >= 1
        if report_id == "R11":
            assert len(payload["results"]) == 2
            assert payload["results"][0]["row_count"] == 2
            assert payload["results"][1]["row_count"] == 4


def test_live_procedures_and_triggers_lifecycle():
    # 1. Availability check stored procedure
    avail = client.get(
        "/api/availability",
        params={"check_in": "2028-02-15 14:00:00", "check_out": "2028-02-18 11:00:00"},
    )
    assert avail.status_code == 200
    assert avail.json()["row_count"] == 7

    # 2. Reject maintenance room (room_id=6 is Room 203 in maintenance)
    bad_maint = client.post(
        "/api/reservations",
        json={
            "customer_id": 1,
            "employee_id": 2,
            "check_in": "2028-06-01 14:00:00",
            "check_out": "2028-06-03 11:00:00",
            "room_ids": [6],
        },
    )
    assert bad_maint.status_code == 400
    assert "maintenance" in bad_maint.json()["detail"]["message"].lower()

    # 3. Create valid multi-room reservation (rooms 103 [id=3] and 402 [id=12])
    created = client.post(
        "/api/reservations",
        json={
            "customer_id": 8,
            "employee_id": 2,
            "check_in": "2028-07-10 14:00:00",
            "check_out": "2028-07-12 11:00:00",
            "room_ids": [3, 12],
        },
    )
    assert created.status_code == 200, created.text
    bid = created.json()["booking_id"]
    assert bid is not None

    # 4. Reject overlapping booking on room 3
    overlap = client.post(
        "/api/reservations",
        json={
            "customer_id": 1,
            "employee_id": 2,
            "check_in": "2028-07-11 14:00:00",
            "check_out": "2028-07-13 11:00:00",
            "room_ids": [3],
        },
    )
    assert overlap.status_code == 400
    assert "conflict" in overlap.json()["detail"]["message"].lower()

    # 5. Add service, sync invoice, test overpayment guard, settle, check-in -> check-out -> archive
    svc = client.post(
        f"/api/bookings/{bid}/services",
        json={"service_id": 1, "service_date": "2028-07-11", "quantity": 2},
    )
    assert svc.status_code == 200

    inv = client.post(f"/api/bookings/{bid}/invoice")
    assert inv.status_code == 200
    total_due = inv.json()["total_amount"]
    assert total_due > 0

    overpay = client.post(
        f"/api/bookings/{bid}/payments",
        json={"amount": total_due + 500, "payment_method": "UPI"},
    )
    assert overpay.status_code == 400
    assert "exceeds" in overpay.json()["detail"]["message"].lower()

    pay = client.post(
        f"/api/bookings/{bid}/payments",
        json={"amount": total_due, "payment_method": "UPI"},
    )
    assert pay.status_code == 200

    # Invalid transition booked -> checked-out must be rejected by trigger
    bad_transition = client.patch(
        f"/api/bookings/{bid}/status",
        json={"new_status": "checked-out", "employee_id": 2},
    )
    assert bad_transition.status_code == 400

    assert client.patch(
        f"/api/bookings/{bid}/status",
        json={"new_status": "checked-in", "employee_id": 2},
    ).status_code == 200
    assert client.patch(
        f"/api/bookings/{bid}/status",
        json={"new_status": "checked-out", "employee_id": 2},
    ).status_code == 200

    arch = client.post(f"/api/bookings/{bid}/archive", json={"purge_live": True})
    assert arch.status_code == 200

    # Verify audit logs endpoint works
    logs = client.get("/api/audit-logs")
    assert logs.status_code == 200
    assert len(logs.json()["employee_activity_logs"]["rows"]) > 0


def test_room_allocation_status_and_error_guards():
    # 1. Invalid availability window (same-day 9AM-5PM violates overnight rule)
    same_day = client.get(
        "/api/availability",
        params={"check_in": "2028-09-10 09:00:00", "check_out": "2028-09-10 17:00:00"},
    )
    assert same_day.status_code == 400
    assert "overnight" in same_day.json()["detail"]["message"].lower()

    # 2. Unknown query/report/booking returns 404
    assert client.get("/api/queries/Q99").status_code == 404
    assert client.get("/api/reports/R99").status_code == 404
    assert client.post("/api/bookings/999999/invoice").status_code == 404

    # 3. Create single-room reservation on room 103 (id=3) then allocate extra room 402 (id=12)
    created = client.post(
        "/api/reservations",
        json={
            "customer_id": 8,
            "employee_id": 2,
            "check_in": "2028-08-10 14:00:00",
            "check_out": "2028-08-12 11:00:00",
            "room_ids": [3],
        },
    )
    assert created.status_code == 200, created.text
    bid = created.json()["booking_id"]

    alloc_ok = client.post(f"/api/bookings/{bid}/allocate-room", json={"room_id": 12})
    assert alloc_ok.status_code == 200, alloc_ok.text

    # Reject allocating maintenance room 203 (id=6)
    alloc_maint = client.post(f"/api/bookings/{bid}/allocate-room", json={"room_id": 6})
    assert alloc_maint.status_code == 400
    assert "maintenance" in alloc_maint.json()["detail"]["message"].lower()

    # Cancel booking via sp_update_booking_status
    cancel_resp = client.patch(
        f"/api/bookings/{bid}/status",
        json={"new_status": "cancelled", "employee_id": 2},
    )
    assert cancel_resp.status_code == 200

    # 4. sp_update_room_status: block clearing occupied room with active stay (Room 102, id=2)
    bad_room_clear = client.patch(
        "/api/rooms/2/status",
        json={"new_status": "available", "employee_id": 2, "reason": "Test guard"},
    )
    assert bad_room_clear.status_code == 400
    assert "occupied" in bad_room_clear.json()["detail"]["message"].lower()

    # Valid status toggle on unoccupied available room 103 (id=3) -> maintenance -> available
    assert client.patch(
        "/api/rooms/3/status",
        json={"new_status": "maintenance", "employee_id": 2, "reason": "AC check"},
    ).status_code == 200
    assert client.patch(
        "/api/rooms/3/status",
        json={"new_status": "available", "employee_id": 2, "reason": "AC ready"},
    ).status_code == 200
