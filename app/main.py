"""FastAPI backend for the Hotel Reservation Management System."""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any, Dict, List, Literal, Optional

import pymysql
from fastapi import FastAPI, HTTPException, Query
from fastapi.responses import FileResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel, Field

from app.config import settings
from app.db import (
    get_connection,
    run_select,
    run_statement,
    run_stored_proc_select,
    serialize_row,
    translate_mysql_error,
)
from app.init_db import reset_seed_data
from app.queries_catalog import (
    ASSIGNMENT_MAP,
    ASSIGNMENT_QUERIES,
    REPORT_MAP,
    REPORTING_QUERIES,
    QuerySpec,
    resolve_query_params,
)

STATIC_DIR = Path(__file__).resolve().parent / "static"

app = FastAPI(
    title="Hotel Reservation Management System API",
    description="Lightweight REST layer over the preserved MySQL 8.x hotel_reservation_system database.",
    version="1.0.0",
)
app.mount("/static", StaticFiles(directory=str(STATIC_DIR)), name="static")


# ---------------------------------------------------------------------------
# Request Schemas
# ---------------------------------------------------------------------------


class CreateReservationRequest(BaseModel):
    customer_id: int = Field(..., gt=0)
    employee_id: int = Field(..., gt=0)
    check_in: str
    check_out: str
    room_ids: List[int] = Field(..., min_length=1)


class AllocateRoomRequest(BaseModel):
    room_id: int = Field(..., gt=0)
    override_price: Optional[float] = Field(default=None, ge=0)


class UpdateBookingStatusRequest(BaseModel):
    new_status: Literal["booked", "checked-in", "checked-out", "cancelled"]
    employee_id: Optional[int] = Field(default=None, gt=0)


class UpdateRoomStatusRequest(BaseModel):
    new_status: Literal["available", "occupied", "maintenance", "reserved"]
    employee_id: Optional[int] = Field(default=None, gt=0)
    reason: Optional[str] = ""


class AddServiceRequest(BaseModel):
    service_id: int = Field(..., gt=0)
    service_date: str
    quantity: int = Field(default=1, gt=0)


class RecordPaymentRequest(BaseModel):
    amount: float = Field(..., gt=0)
    payment_method: Literal["Cash", "Debit Card", "Credit Card", "UPI", "Netbanking"]


class ArchiveBookingRequest(BaseModel):
    purge_live: bool = False


def _norm_dt(raw: str) -> str:
    """Convert HTML datetime-local or ISO string to MySQL 'YYYY-MM-DD HH:MM:SS'."""
    val = raw.strip().replace("T", " ")
    if len(val) == 16:
        val = f"{val}:00"
    return val


def _execute_spec(
    spec: QuerySpec,
    room_type: Optional[str] = None,
    check_in: Optional[str] = None,
    check_out: Optional[str] = None,
) -> Dict[str, Any]:
    params = resolve_query_params(spec, room_type=room_type, check_in=check_in, check_out=check_out)
    results = []
    for stmt in spec.sql_statements:
        res = run_select(stmt["sql"], params=params)
        results.append(
            {
                "label": stmt["label"],
                "columns": res["columns"],
                "rows": res["rows"],
                "row_count": res["row_count"],
                "elapsed_ms": res["elapsed_ms"],
            }
        )
    return {
        **spec.to_summary(),
        "results": results,
    }


# ---------------------------------------------------------------------------
# UI Entrypoint & System Health
# ---------------------------------------------------------------------------


@app.get("/", include_in_schema=False)
def serve_index() -> FileResponse:
    return FileResponse(STATIC_DIR / "index.html")


@app.get("/api/health")
def health_check() -> Dict[str, Any]:
    counts = run_select(
        """
        SELECT
            VERSION() AS mysql_version,
            DATABASE() AS active_database,
            (SELECT COUNT(*) FROM information_schema.tables
             WHERE table_schema = DATABASE() AND table_type = 'BASE TABLE') AS table_count,
            (SELECT COUNT(*) FROM information_schema.tables
             WHERE table_schema = DATABASE() AND table_type = 'VIEW') AS view_count,
            (SELECT COUNT(*) FROM information_schema.routines
             WHERE routine_schema = DATABASE() AND routine_type = 'PROCEDURE') AS procedure_count,
            (SELECT COUNT(*) FROM information_schema.triggers
             WHERE trigger_schema = DATABASE()) AS trigger_count
        """
    )
    return {
        "status": "ok",
        "database": counts["rows"][0] if counts["rows"] else {},
    }


@app.get("/api/meta")
def get_metadata() -> Dict[str, Any]:
    """Return master lookup lists and dashboard KPI summary."""
    customers = run_select(
        "SELECT customer_id, full_name, contact_number, email, id_proof_type FROM customers ORDER BY customer_id"
    )["rows"]
    employees = run_select(
        "SELECT employee_id, full_name, role, shift FROM employees ORDER BY employee_id"
    )["rows"]
    room_types = run_select(
        "SELECT type_id, type_name, price_per_night, price_category, description FROM room_types ORDER BY type_id"
    )["rows"]
    rooms = run_select(
        """
        SELECT r.room_id, r.room_number, r.type_id, rt.type_name, rt.price_per_night,
               r.capacity, r.floor, r.current_status
        FROM rooms r
        INNER JOIN room_types rt ON r.type_id = rt.type_id
        ORDER BY r.room_number ASC
        """
    )["rows"]
    services = run_select(
        "SELECT service_id, service_name, service_description, service_price FROM services ORDER BY service_id"
    )["rows"]
    occupancy_summary = run_select(
        "SELECT * FROM vw_room_occupancy_summary ORDER BY price_per_night ASC"
    )["rows"]
    billing_totals = run_select(
        """
        SELECT
            SUM(total_reservations) AS total_bookings,
            COALESCE(SUM(total_bill), 0) AS total_billed,
            COALESCE(SUM(total_paid), 0) AS total_collected,
            COALESCE(SUM(outstanding_balance), 0) AS total_outstanding
        FROM vw_customer_bill
        """
    )["rows"][0]

    return {
        "customers": customers,
        "employees": employees,
        "room_types": room_types,
        "rooms": rooms,
        "services": services,
        "occupancy_summary": occupancy_summary,
        "billing_totals": billing_totals,
    }


# ---------------------------------------------------------------------------
# Assignment Queries (Q1-Q10 + BONUS) & Reporting Queries (R1-R11)
# ---------------------------------------------------------------------------


@app.get("/api/queries")
def list_assignment_queries() -> List[Dict[str, Any]]:
    return [q.to_summary() for q in ASSIGNMENT_QUERIES]


@app.get("/api/queries/{query_id}")
def execute_assignment_query(
    query_id: str,
    room_type: Optional[str] = Query(default=None),
    check_in: Optional[str] = Query(default=None),
    check_out: Optional[str] = Query(default=None),
) -> Dict[str, Any]:
    spec = ASSIGNMENT_MAP.get(query_id.upper())
    if not spec:
        raise HTTPException(status_code=404, detail=f"Unknown query ID: {query_id}")
    return _execute_spec(spec, room_type=room_type, check_in=check_in, check_out=check_out)


@app.get("/api/reports")
def list_reporting_queries() -> List[Dict[str, Any]]:
    return [r.to_summary() for r in REPORTING_QUERIES]


@app.get("/api/reports/{report_id}")
def execute_reporting_query(report_id: str) -> Dict[str, Any]:
    spec = REPORT_MAP.get(report_id.upper())
    if not spec:
        raise HTTPException(status_code=404, detail=f"Unknown report ID: {report_id}")
    return _execute_spec(spec)


# ---------------------------------------------------------------------------
# Live Operations (Stored Procedures, Views, Triggers)
# ---------------------------------------------------------------------------


@app.get("/api/availability")
def check_availability(
    check_in: str = Query(...),
    check_out: str = Query(...),
    type_id: Optional[int] = Query(default=None),
) -> Dict[str, Any]:
    return run_stored_proc_select(
        "sp_get_available_rooms",
        (_norm_dt(check_in), _norm_dt(check_out), type_id),
    )


@app.get("/api/bookings")
def list_bookings() -> Dict[str, Any]:
    return run_select(
        """
        SELECT
            v.booking_id,
            v.customer_id,
            v.customer_name,
            e.full_name AS handled_by,
            b.check_in,
            b.check_out,
            b.booking_date,
            v.booking_status,
            v.nights,
            COALESCE(rm.room_numbers, 'None') AS assigned_rooms,
            v.room_charges,
            v.service_charges,
            v.calculated_subtotal,
            v.invoiced_amount,
            v.paid_amount,
            v.balance_due,
            CASE WHEN i.invoice_id IS NULL THEN 0 ELSE 1 END AS has_invoice,
            CASE WHEN bh.history_id IS NULL THEN 0 ELSE 1 END AS is_archived
        FROM vw_booking_invoice_summary v
        INNER JOIN bookings b ON v.booking_id = b.booking_id
        INNER JOIN employees e ON b.employee_id = e.employee_id
        LEFT JOIN invoices i ON v.booking_id = i.booking_id
        LEFT JOIN booking_history bh ON v.booking_id = bh.booking_id
        LEFT JOIN (
            SELECT
                br.booking_id,
                GROUP_CONCAT(
                    CONCAT(r.room_number, ' (₹', FORMAT(br.booked_price_per_night, 0), ')')
                    ORDER BY r.room_number ASC
                    SEPARATOR ', '
                ) AS room_numbers
            FROM booking_rooms br
            INNER JOIN rooms r ON br.room_id = r.room_id
            GROUP BY br.booking_id
        ) AS rm ON v.booking_id = rm.booking_id
        ORDER BY v.booking_id DESC
        """
    )


@app.post("/api/reservations")
def create_reservation(payload: CreateReservationRequest) -> Dict[str, Any]:
    room_ids_json = json.dumps(payload.room_ids)
    try:
        with get_connection() as conn:
            with conn.cursor() as cur:
                cur.execute(
                    "CALL sp_create_reservation(%s, %s, %s, %s, %s, @new_booking_id)",
                    (
                        payload.customer_id,
                        payload.employee_id,
                        _norm_dt(payload.check_in),
                        _norm_dt(payload.check_out),
                        room_ids_json,
                    ),
                )
                while cur.nextset():
                    pass
                cur.execute("SELECT @new_booking_id AS booking_id")
                row = cur.fetchone()
                booking_id = int(row["booking_id"]) if row and row["booking_id"] is not None else None
    except pymysql.err.MySQLError as exc:
        raise translate_mysql_error(exc) from exc

    details = run_select(
        "SELECT * FROM vw_booking_invoice_summary WHERE booking_id = %s",
        (booking_id,),
    )["rows"]
    return {
        "message": f"Created reservation #{booking_id} via sp_create_reservation.",
        "booking_id": booking_id,
        "summary": details[0] if details else None,
    }


@app.post("/api/bookings/{booking_id}/allocate-room")
def allocate_room(booking_id: int, payload: AllocateRoomRequest) -> Dict[str, Any]:
    run_statement(
        "CALL sp_allocate_booking_room(%s, %s, %s)",
        (booking_id, payload.room_id, payload.override_price),
    )
    return {"message": f"Allocated room_id #{payload.room_id} to booking #{booking_id}."}


@app.patch("/api/bookings/{booking_id}/status")
def update_booking_status(booking_id: int, payload: UpdateBookingStatusRequest) -> Dict[str, Any]:
    run_statement(
        "CALL sp_update_booking_status(%s, %s, %s)",
        (booking_id, payload.new_status, payload.employee_id),
    )
    return {"message": f"Booking #{booking_id} transitioned to '{payload.new_status}'."}


@app.post("/api/bookings/{booking_id}/services")
def add_booking_service(booking_id: int, payload: AddServiceRequest) -> Dict[str, Any]:
    run_statement(
        """
        INSERT INTO booking_services (booking_id, service_id, service_date, quantity)
        VALUES (%s, %s, %s, %s)
        """,
        (booking_id, payload.service_id, payload.service_date, payload.quantity),
    )
    return {"message": f"Added service #{payload.service_id} on {payload.service_date} to booking #{booking_id}."}


@app.post("/api/bookings/{booking_id}/invoice")
def generate_or_sync_invoice(booking_id: int) -> Dict[str, Any]:
    """Create or refresh an invoice row from calculated room + service charges."""
    rows = run_select(
        "SELECT booking_status, calculated_subtotal FROM vw_booking_invoice_summary WHERE booking_id = %s",
        (booking_id,),
    )["rows"]
    if not rows:
        raise HTTPException(status_code=404, detail=f"Booking #{booking_id} not found.")
    subtotal = rows[0]["calculated_subtotal"]
    run_statement(
        """
        INSERT INTO invoices (booking_id, total_amount)
        VALUES (%s, %s)
        ON DUPLICATE KEY UPDATE total_amount = VALUES(total_amount), invoice_date = NOW()
        """,
        (booking_id, subtotal),
    )
    return {"message": f"Invoice synced for booking #{booking_id} (total: {subtotal}).", "total_amount": subtotal}


@app.post("/api/bookings/{booking_id}/payments")
def record_payment(booking_id: int, payload: RecordPaymentRequest) -> Dict[str, Any]:
    run_statement(
        """
        INSERT INTO payments (booking_id, amount, payment_method)
        VALUES (%s, %s, %s)
        """,
        (booking_id, payload.amount, payload.payment_method),
    )
    return {"message": f"Recorded {payload.payment_method} payment of ₹{payload.amount:.2f} for booking #{booking_id}."}


@app.post("/api/bookings/{booking_id}/archive")
def archive_booking(booking_id: int, payload: ArchiveBookingRequest) -> Dict[str, Any]:
    run_statement(
        "CALL sp_archive_booking(%s, %s)",
        (booking_id, 1 if payload.purge_live else 0),
    )
    mode = "archived & purged live rows" if payload.purge_live else "archived snapshot"
    return {"message": f"Booking #{booking_id} {mode} via sp_archive_booking."}


@app.patch("/api/rooms/{room_id}/status")
def update_room_status(room_id: int, payload: UpdateRoomStatusRequest) -> Dict[str, Any]:
    run_statement(
        "CALL sp_update_room_status(%s, %s, %s, %s)",
        (room_id, payload.new_status, payload.employee_id, payload.reason),
    )
    return {"message": f"Room #{room_id} status updated to '{payload.new_status}'."}


@app.get("/api/audit-logs")
def get_audit_logs() -> Dict[str, Any]:
    room_logs = run_select(
        """
        SELECT l.log_id, r.room_number, l.previous_status, l.new_status, l.changed_at
        FROM room_status_logs l
        INNER JOIN rooms r ON l.room_id = r.room_id
        ORDER BY l.log_id DESC
        LIMIT 30
        """
    )
    emp_logs = run_select(
        """
        SELECT l.log_id, e.full_name AS employee_name, l.booking_id, l.action_type, l.action_details, l.action_time
        FROM employee_activity_logs l
        INNER JOIN employees e ON l.employee_id = e.employee_id
        ORDER BY l.log_id DESC
        LIMIT 30
        """
    )
    price_logs = run_select(
        """
        SELECT h.history_id, rt.type_name AS room_type, e.full_name AS changed_by, h.old_price, h.new_price, h.changed_at
        FROM room_pricing_history h
        INNER JOIN room_types rt ON h.type_id = rt.type_id
        LEFT JOIN employees e ON h.changed_by = e.employee_id
        ORDER BY h.history_id DESC
        LIMIT 20
        """
    )
    return {
        "room_status_logs": room_logs,
        "employee_activity_logs": emp_logs,
        "room_pricing_history": price_logs,
    }


@app.post("/api/admin/reset-seed")
def admin_reset_seed() -> Dict[str, Any]:
    stmt_count = reset_seed_data()
    return {
        "message": f"Reloaded clean sample dataset from final_project/03_data.sql ({stmt_count} statements)."
    }
