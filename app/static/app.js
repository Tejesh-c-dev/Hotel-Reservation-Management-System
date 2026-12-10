const state = {
  meta: null,
  queries: [],
  reports: [],
  activeQueryId: "Q1",
  activeReportId: "R1",
  bookings: [],
  activeBookingId: null,
  auditData: null,
  activeAuditTab: "employee_activity_logs",
  roomStatusFilter: "all",
  roomFloorFilter: "",
  bookingStatusFilter: "all",
  bookingSearchTerm: "",
  queryFilterTerm: "",
  reportFilterTerm: "",
};

const CURRENCY_KEYS = new Set([
  "price_per_night",
  "booked_price_per_night",
  "total_room_bill",
  "total_billed_amount",
  "total_bill",
  "total_paid",
  "outstanding_balance",
  "room_charges",
  "service_charges",
  "calculated_subtotal",
  "invoiced_amount",
  "paid_amount",
  "balance_due",
  "seasonal_catalog_rate",
  "seasonal_room_revenue",
  "total_collected",
  "avg_transaction_amount",
  "unit_price",
  "total_service_revenue",
  "total_billed",
  "old_price",
  "new_price",
]);

const PCT_KEYS = new Set([
  "live_occupancy_pct",
  "occupancy_rate_pct",
  "collection_share_pct",
  "pct_change",
]);

const STATUS_KEYS = new Set([
  "current_status",
  "status",
  "booking_status",
  "new_status",
  "previous_status",
]);

const inrFormatter = new Intl.NumberFormat("en-IN", {
  style: "currency",
  currency: "INR",
  minimumFractionDigits: 2,
  maximumFractionDigits: 2,
});

function escapeHtml(str) {
  return String(str ?? "")
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;");
}

function formatCell(key, val) {
  if (val === null || val === undefined) {
    return '<span class="null-pill">NULL</span>';
  }
  if (CURRENCY_KEYS.has(key) && typeof val === "number") {
    return escapeHtml(inrFormatter.format(val));
  }
  if (PCT_KEYS.has(key) && typeof val === "number") {
    return `${val.toFixed(2)}%`;
  }
  if (STATUS_KEYS.has(key)) {
    return `<span class="status-badge status-${escapeHtml(val)}">${escapeHtml(val)}</span>`;
  }
  return escapeHtml(val);
}

function isNumericCol(key, rows) {
  if (CURRENCY_KEYS.has(key) || PCT_KEYS.has(key)) return true;
  for (const r of rows) {
    if (r[key] !== null && r[key] !== undefined) {
      return typeof r[key] === "number";
    }
  }
  return false;
}

function renderTable(columns, rows, caption = "Query Results") {
  if (!columns || columns.length === 0) {
    return '<div class="empty-state">No columns returned.</div>';
  }
  if (!rows || rows.length === 0) {
    return '<div class="empty-state">0 rows matched this query.</div>';
  }

  const numFlags = columns.map((c) => isNumericCol(c, rows));
  const headHtml = columns
    .map((col, idx) => `<th class="${numFlags[idx] ? "num" : ""}">${escapeHtml(col)}</th>`)
    .join("");

  const bodyHtml = rows
    .map((row) => {
      const cells = columns
        .map((col, idx) => {
          const cls = numFlags[idx] ? ' class="num"' : "";
          return `<td${cls} data-label="${escapeHtml(col)}">${formatCell(col, row[col])}</td>`;
        })
        .join("");
      return `<tr>${cells}</tr>`;
    })
    .join("");

  return `
    <div tabindex="0" role="region" aria-label="${escapeHtml(caption)}" class="table-wrapper table-responsive">
      <table>
        <thead><tr>${headHtml}</tr></thead>
        <tbody>${bodyHtml}</tbody>
      </table>
    </div>
  `;
}

async function apiFetch(url, options = {}) {
  const res = await fetch(url, {
    headers: { "Content-Type": "application/json", ...(options.headers || {}) },
    ...options,
  });
  const data = await res.json().catch(() => ({}));
  if (!res.ok) {
    const detail = data.detail;
    const msg =
      typeof detail === "object" && detail !== null
        ? `MySQL Error ${detail.error_code ?? ""}: ${detail.message}`
        : detail || `Request failed (${res.status})`;
    throw new Error(msg);
  }
  return data;
}

function showBanner(message, type = "success", targetId = "banner") {
  const el = document.getElementById(targetId);
  el.innerHTML = `
    <span>${escapeHtml(message)}</span>
    <button type="button" class="btn-icon banner-close" aria-label="Dismiss notification">
      <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
        <path d="M18 6 6 18" />
        <path d="m6 6 12 12" />
      </svg>
    </button>
  `;
  el.className = `banner ${type}`;
  el.classList.remove("hidden");
  el.querySelector(".banner-close")?.addEventListener("click", () => hideBanner(targetId));
  if (targetId === "banner") {
    showToast(message, type);
  }
}

function hideBanner(targetId = "banner") {
  document.getElementById(targetId)?.classList.add("hidden");
}

function showToast(message, type = "success") {
  const region = document.getElementById("toast-region");
  if (!region) return;
  const toast = document.createElement("div");
  toast.className = `toast ${type}`;
  toast.innerHTML = `<span class="toast-dot" aria-hidden="true"></span><span>${escapeHtml(message)}</span>`;
  region.appendChild(toast);
  window.setTimeout(() => {
    toast.remove();
  }, 3600);
}

// ---------------------------------------------------------------------------
// Color Scheme Toggle (modern-web-guidance: two-state system/override model)
// ---------------------------------------------------------------------------

function getSystemScheme() {
  return window.matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light";
}

function getEffectiveScheme() {
  const metaContent = document.querySelector('meta[name="color-scheme"]')?.content;
  if (metaContent === "light" || metaContent === "dark") return metaContent;
  return getSystemScheme();
}

function syncThemeToggleA11y() {
  const btn = document.getElementById("btn-theme-toggle");
  if (!btn) return;
  const nextScheme = getEffectiveScheme() === "dark" ? "light" : "dark";
  btn.setAttribute("aria-label", `Switch to ${nextScheme} theme`);
  btn.title = `Switch to ${nextScheme} theme`;
}

function toggleColorScheme() {
  const target = getEffectiveScheme() === "dark" ? "light" : "dark";
  const system = getSystemScheme();
  const meta = document.querySelector('meta[name="color-scheme"]');

  try {
    if (target === system) {
      localStorage.removeItem("color-scheme");
      if (meta) meta.content = "light dark";
    } else {
      localStorage.setItem("color-scheme", target);
      if (meta) meta.content = target;
    }
  } catch (_) {
    if (meta) meta.content = target;
  }
  syncThemeToggleA11y();
}

// ---------------------------------------------------------------------------
// Mobile Sidebar Drawer
// ---------------------------------------------------------------------------

function setSidebarOpen(open) {
  const sidebar = document.getElementById("app-sidebar");
  const backdrop = document.getElementById("sidebar-backdrop");
  const toggleBtn = document.getElementById("btn-mobile-nav");
  if (!sidebar || !backdrop || !toggleBtn) return;

  sidebar.classList.toggle("open", open);
  backdrop.classList.toggle("open", open);
  toggleBtn.setAttribute("aria-expanded", String(open));
}

// ---------------------------------------------------------------------------
// Health & Overview
// ---------------------------------------------------------------------------

async function loadHealth() {
  const pill = document.getElementById("db-status-pill");
  const dot = document.getElementById("db-status-dot");
  const compactBadge = document.getElementById("db-compact-badge");
  try {
    const data = await apiFetch("/api/health");
    const db = data.database;
    pill.textContent = `MySQL ${db.mysql_version} • ${db.table_count} tables • ${db.view_count} views • ${db.procedure_count} procs • ${db.trigger_count} triggers`;
    pill.className = "status-pill ok";
    if (dot) dot.className = "status-dot ok";
    if (compactBadge) {
      compactBadge.textContent = `MySQL ${db.mysql_version}`;
      compactBadge.className = "compact-db-badge ok";
    }
  } catch (err) {
    pill.textContent = `DB Offline: ${err.message}`;
    pill.className = "status-pill error";
    if (dot) dot.className = "status-dot error";
    if (compactBadge) {
      compactBadge.textContent = "DB Offline";
      compactBadge.className = "compact-db-badge error";
    }
  }
}

async function loadMeta() {
  state.meta = await apiFetch("/api/meta");
  renderOverview();
  populateOperationDropdowns();
}

function renderOccupancyVisuals(occupancySummary) {
  const host = document.getElementById("occupancy-visual-bars");
  if (!host) return;
  if (!occupancySummary || !occupancySummary.length) {
    host.innerHTML = "";
    return;
  }

  host.innerHTML = occupancySummary
    .map((row) => {
      const total = Number(row.total_rooms) || 0;
      const occ = Number(row.occupied_rooms) || 0;
      const res = Number(row.reserved_rooms) || 0;
      const avail = Number(row.available_rooms) || 0;
      const maint = Number(row.maintenance_rooms) || 0;
      const pct = Number(row.live_occupancy_pct) || 0;

      const wOcc = total ? (occ / total) * 100 : 0;
      const wRes = total ? (res / total) * 100 : 0;
      const wAvail = total ? (avail / total) * 100 : 0;
      const wMaint = total ? (maint / total) * 100 : 0;

      return `
        <div class="occ-bar-item">
          <div class="occ-bar-head">
            <span class="occ-bar-name">${escapeHtml(row.room_type ?? row.type_name)}</span>
            <span class="occ-bar-pct">${pct.toFixed(1)}% occ</span>
          </div>
          <svg class="occ-svg-track" viewBox="0 0 100 10" preserveAspectRatio="none" role="img" aria-label="${escapeHtml(row.room_type ?? row.type_name)}: ${occ} occupied, ${res} reserved, ${avail} available, ${maint} maintenance out of ${total} rooms">
            <rect x="0" y="0" width="100" height="10" fill="var(--border)" />
            <rect x="0" y="0" width="${wOcc}" height="10" fill="var(--info)" />
            <rect x="${wOcc}" y="0" width="${wRes}" height="10" fill="var(--warning)" />
            <rect x="${wOcc + wRes}" y="0" width="${wAvail}" height="10" fill="var(--success)" />
            <rect x="${wOcc + wRes + wAvail}" y="0" width="${wMaint}" height="10" fill="var(--danger)" />
          </svg>
          <div class="occ-bar-legend">
            <span class="legend-item"><span class="legend-swatch" style="background: var(--info)"></span>${occ} occ</span>
            <span class="legend-item"><span class="legend-swatch" style="background: var(--warning)"></span>${res} res</span>
            <span class="legend-item"><span class="legend-swatch" style="background: var(--success)"></span>${avail} avail</span>
            <span class="legend-item"><span class="legend-swatch" style="background: var(--danger)"></span>${maint} maint</span>
          </div>
        </div>
      `;
    })
    .join("");
}

function renderRoomCards() {
  if (!state.meta) return;
  const { rooms } = state.meta;
  const statuses = ["available", "occupied", "reserved", "maintenance"];

  const filtered = rooms.filter((r) => {
    const matchStatus = state.roomStatusFilter === "all" || r.current_status === state.roomStatusFilter;
    const matchFloor = !state.roomFloorFilter || String(r.floor) === String(state.roomFloorFilter);
    return matchStatus && matchFloor;
  });

  const grid = document.getElementById("room-grid");
  if (!filtered.length) {
    grid.innerHTML = `
      <div class="empty-state full-span">
        No rooms match the active filters.
        <button type="button" id="btn-clear-room-filters" class="btn btn-sm btn-secondary" style="margin-left: 0.5rem;">Reset Filters</button>
      </div>
    `;
    document.getElementById("btn-clear-room-filters")?.addEventListener("click", () => {
      state.roomStatusFilter = "all";
      state.roomFloorFilter = "";
      document.getElementById("room-floor-filter").value = "";
      renderRoomFilterChips();
      renderRoomCards();
    });
    return;
  }

  grid.innerHTML = filtered
    .map((r) => {
      const opts = statuses
        .map((st) => `<option value="${st}" ${r.current_status === st ? "selected" : ""}>${st}</option>`)
        .join("");
      return `
        <div class="room-card">
          <div class="room-card-top">
            <span class="room-num">Room ${escapeHtml(r.room_number)}</span>
            <span class="status-badge status-${escapeHtml(r.current_status)}">${escapeHtml(r.current_status)}</span>
          </div>
          <div class="room-meta">
            ${escapeHtml(r.type_name)} &bull; Floor ${r.floor} &bull; Cap ${r.capacity}<br/>
            <span class="room-rate">${inrFormatter.format(r.price_per_night)}</span> / night
          </div>
          <select id="room-status-${r.room_id}" name="room_status_${r.room_id}" class="room-status-select" data-room-id="${r.room_id}" aria-label="Change status for Room ${escapeHtml(r.room_number)}">
            ${opts}
          </select>
        </div>
      `;
    })
    .join("");

  grid.querySelectorAll(".room-status-select").forEach((sel) => {
    sel.addEventListener("change", async (e) => {
      const roomId = Number(e.target.dataset.roomId);
      const newStatus = e.target.value;
      const employeeId = Number(document.getElementById("overview-actor-select").value) || null;
      try {
        hideBanner();
        const res = await apiFetch(`/api/rooms/${roomId}/status`, {
          method: "PATCH",
          body: JSON.stringify({
            new_status: newStatus,
            employee_id: employeeId,
            reason: "Updated from Overview board",
          }),
        });
        showBanner(res.message, "success");
        await loadMeta();
      } catch (err) {
        showBanner(err.message, "error");
        await loadMeta();
      }
    });
  });
}

function renderRoomFilterChips() {
  if (!state.meta) return;
  const { rooms } = state.meta;
  const counts = {
    all: rooms.length,
    available: rooms.filter((r) => r.current_status === "available").length,
    occupied: rooms.filter((r) => r.current_status === "occupied").length,
    reserved: rooms.filter((r) => r.current_status === "reserved").length,
    maintenance: rooms.filter((r) => r.current_status === "maintenance").length,
  };

  const chipLabels = [
    ["all", "All"],
    ["available", "Available"],
    ["occupied", "Occupied"],
    ["reserved", "Reserved"],
    ["maintenance", "Maintenance"],
  ];

  const host = document.getElementById("room-status-filters");
  host.innerHTML = chipLabels
    .map(
      ([key, label]) =>
        `<button type="button" class="filter-chip ${state.roomStatusFilter === key ? "active" : ""}" data-room-filter="${key}">${label} (${counts[key]})</button>`
    )
    .join("");

  host.querySelectorAll("[data-room-filter]").forEach((btn) => {
    btn.addEventListener("click", () => {
      state.roomStatusFilter = btn.dataset.roomFilter;
      renderRoomFilterChips();
      renderRoomCards();
    });
  });
}

function renderOverview() {
  const { rooms, occupancy_summary, billing_totals, employees } = state.meta;
  const totalRooms = rooms.length;
  const availRooms = rooms.filter((r) => r.current_status === "available").length;
  const occupiedRooms = rooms.filter((r) => r.current_status === "occupied").length;
  const maintRooms = rooms.filter((r) => r.current_status === "maintenance").length;

  document.getElementById("kpi-grid").innerHTML = `
    <div class="kpi-card">
      <div class="kpi-label">Room Inventory</div>
      <div class="kpi-value">${totalRooms} Rooms</div>
      <div class="kpi-sub">${availRooms} available &bull; ${occupiedRooms} occupied &bull; ${maintRooms} maintenance</div>
    </div>
    <div class="kpi-card">
      <div class="kpi-label">Total Bookings</div>
      <div class="kpi-value">${billing_totals.total_bookings ?? 0}</div>
      <div class="kpi-sub">Across <code>vw_customer_bill</code></div>
    </div>
    <div class="kpi-card">
      <div class="kpi-label">Total Billed</div>
      <div class="kpi-value">${inrFormatter.format(billing_totals.total_billed || 0)}</div>
      <div class="kpi-sub">Collected: ${inrFormatter.format(billing_totals.total_collected || 0)}</div>
    </div>
    <div class="kpi-card">
      <div class="kpi-label">Outstanding Balance</div>
      <div class="kpi-value">${inrFormatter.format(billing_totals.total_outstanding || 0)}</div>
      <div class="kpi-sub">Live receivables across all guests</div>
    </div>
  `;

  const actorSelect = document.getElementById("overview-actor-select");
  const prevActor = actorSelect.value;
  actorSelect.innerHTML = employees
    .map((e) => `<option value="${e.employee_id}">Actor: ${escapeHtml(e.full_name)} (${escapeHtml(e.role)})</option>`)
    .join("");
  if (prevActor) actorSelect.value = prevActor;

  const floorSelect = document.getElementById("room-floor-filter");
  const floors = Array.from(new Set(rooms.map((r) => r.floor))).sort((a, b) => a - b);
  floorSelect.innerHTML =
    '<option value="">All Floors</option>' +
    floors.map((fl) => `<option value="${fl}">Floor ${fl}</option>`).join("");
  floorSelect.value = state.roomFloorFilter;

  renderRoomFilterChips();
  renderRoomCards();
  renderOccupancyVisuals(occupancy_summary);

  const occCols = occupancy_summary.length ? Object.keys(occupancy_summary[0]) : [];
  document.getElementById("overview-occupancy-table").innerHTML = renderTable(
    occCols,
    occupancy_summary,
    "Room Occupancy Summary"
  );
}

// ---------------------------------------------------------------------------
// Assignment Queries (Q1-Q10 + Bonus)
// ---------------------------------------------------------------------------

function renderQueriesNav() {
  const nav = document.getElementById("queries-nav");
  const term = state.queryFilterTerm.trim().toLowerCase();
  const list = term
    ? state.queries.filter((q) =>
        `${q.id} ${q.title} ${q.category} ${q.concepts}`.toLowerCase().includes(term)
      )
    : state.queries;

  if (!list.length) {
    nav.innerHTML = '<div class="empty-state">No queries match filter.</div>';
    return;
  }

  nav.innerHTML = list
    .map(
      (q) =>
        `<button type="button" class="query-nav-btn ${q.id === state.activeQueryId ? "active" : ""}" data-qid="${q.id}">${escapeHtml(q.title)}</button>`
    )
    .join("");

  nav.querySelectorAll(".query-nav-btn").forEach((btn) => {
    btn.addEventListener("click", () => {
      state.activeQueryId = btn.dataset.qid;
      nav.querySelectorAll(".query-nav-btn").forEach((b) => b.classList.toggle("active", b === btn));
      renderQueryParams();
      runActiveQuery();
    });
  });
}

async function loadQueriesList() {
  state.queries = await apiFetch("/api/queries");
  renderQueriesNav();
  renderQueryParams();
  await runActiveQuery();
}

function renderQueryParams() {
  const spec = state.queries.find((q) => q.id === state.activeQueryId);
  if (!spec) return;
  document.getElementById("q-category").textContent = spec.category;
  document.getElementById("q-concepts").textContent = spec.concepts;
  document.getElementById("q-title").textContent = spec.title;
  document.getElementById("q-desc").textContent = spec.description;
  document.getElementById("q-sql-code").textContent = spec.sql_display;

  const form = document.getElementById("q-params-form");
  if (!spec.params || spec.params.length === 0) {
    form.innerHTML = "";
    form.classList.add("hidden");
    return;
  }

  form.classList.remove("hidden");
  form.innerHTML = spec.params
    .map((p) => {
      if (p.type === "room_type_select" && state.meta) {
        const opts = state.meta.room_types
          .map(
            (rt) =>
              `<option value="${escapeHtml(rt.type_name)}" ${rt.type_name === p.default ? "selected" : ""}>${escapeHtml(rt.type_name)}</option>`
          )
          .join("");
        return `<label>${escapeHtml(p.label)}<select name="${escapeHtml(p.name)}">${opts}</select></label>`;
      }
      if (p.type === "datetime") {
        const val = p.default.replace(" ", "T").slice(0, 16);
        return `<label>${escapeHtml(p.label)}<input type="datetime-local" name="${escapeHtml(p.name)}" value="${escapeHtml(val)}" required /></label>`;
      }
      return "";
    })
    .join("");

  form.querySelectorAll("select, input").forEach((el) => {
    el.addEventListener("change", () => runActiveQuery());
  });
}

async function runActiveQuery() {
  const form = document.getElementById("q-params-form");
  const runBtn = document.getElementById("q-run-btn");
  const qs = new URLSearchParams();
  if (!form.classList.contains("hidden")) {
    new FormData(form).forEach((val, key) => qs.set(key, String(val)));
  }
  const suffix = qs.toString() ? `?${qs.toString()}` : "";
  runBtn.disabled = true;
  try {
    const data = await apiFetch(`/api/queries/${state.activeQueryId}${suffix}`);
    const r0 = data.results[0];
    document.getElementById("q-meta-bar").innerHTML = `
      <span><strong>Rows:</strong> ${r0.row_count}</span>
      <span><strong>Execution Time:</strong> ${r0.elapsed_ms} ms</span>
    `;
    document.getElementById("q-results").innerHTML = data.results
      .map((res) => renderTable(res.columns, res.rows, res.label))
      .join("");
  } catch (err) {
    showBanner(err.message, "error");
  } finally {
    runBtn.disabled = false;
  }
}

// ---------------------------------------------------------------------------
// Reporting Queries (R1-R11)
// ---------------------------------------------------------------------------

function renderReportsNav() {
  const nav = document.getElementById("reports-nav");
  const term = state.reportFilterTerm.trim().toLowerCase();
  const list = term
    ? state.reports.filter((r) =>
        `${r.id} ${r.title} ${r.category} ${r.concepts}`.toLowerCase().includes(term)
      )
    : state.reports;

  if (!list.length) {
    nav.innerHTML = '<div class="empty-state">No reports match filter.</div>';
    return;
  }

  nav.innerHTML = list
    .map(
      (r) =>
        `<button type="button" class="query-nav-btn ${r.id === state.activeReportId ? "active" : ""}" data-rid="${r.id}">${escapeHtml(r.title)}</button>`
    )
    .join("");

  nav.querySelectorAll(".query-nav-btn").forEach((btn) => {
    btn.addEventListener("click", () => {
      state.activeReportId = btn.dataset.rid;
      nav.querySelectorAll(".query-nav-btn").forEach((b) => b.classList.toggle("active", b === btn));
      runActiveReport();
    });
  });
}

async function loadReportsList() {
  state.reports = await apiFetch("/api/reports");
  renderReportsNav();
  await runActiveReport();
}

async function runActiveReport() {
  const runBtn = document.getElementById("r-run-btn");
  runBtn.disabled = true;
  try {
    const data = await apiFetch(`/api/reports/${state.activeReportId}`);
    document.getElementById("r-category").textContent = data.category;
    document.getElementById("r-concepts").textContent = data.concepts;
    document.getElementById("r-title").textContent = data.title;
    document.getElementById("r-desc").textContent = data.description;
    document.getElementById("r-sql-code").textContent = data.sql_display;

    const totalRows = data.results.reduce((acc, r) => acc + r.row_count, 0);
    const totalMs = data.results.reduce((acc, r) => acc + r.elapsed_ms, 0).toFixed(2);
    document.getElementById("r-meta-bar").innerHTML = `
      <span><strong>Result Sets:</strong> ${data.results.length}</span>
      <span><strong>Total Rows:</strong> ${totalRows}</span>
      <span><strong>Execution Time:</strong> ${totalMs} ms</span>
    `;

    document.getElementById("r-results").innerHTML = data.results
      .map((res) => {
        const heading =
          data.results.length > 1
            ? `<div class="result-subtable-title">${escapeHtml(res.label)} (${res.row_count} rows)</div>`
            : "";
        return heading + renderTable(res.columns, res.rows, res.label);
      })
      .join("");
  } catch (err) {
    showBanner(err.message, "error");
  } finally {
    runBtn.disabled = false;
  }
}

// ---------------------------------------------------------------------------
// Live Operations: Availability, Reservations, Bookings Lifecycle
// ---------------------------------------------------------------------------

function populateOperationDropdowns() {
  const { customers, employees, room_types, rooms, services } = state.meta;

  document.getElementById("avail-type").innerHTML =
    '<option value="">All Room Types</option>' +
    room_types.map((rt) => `<option value="${rt.type_id}">${escapeHtml(rt.type_name)}</option>`).join("");

  document.getElementById("res-customer").innerHTML = customers
    .map((c) => `<option value="${c.customer_id}">${escapeHtml(c.full_name)} (#${c.customer_id})</option>`)
    .join("");

  document.getElementById("res-employee").innerHTML = employees
    .map((e) => `<option value="${e.employee_id}">${escapeHtml(e.full_name)} (${escapeHtml(e.role)})</option>`)
    .join("");

  document.getElementById("res-rooms-picker").innerHTML = rooms
    .map(
      (r) => `
      <label class="room-check-item" for="res-room-${r.room_id}">
        <input id="res-room-${r.room_id}" type="checkbox" name="res_room_ids" value="${r.room_id}" />
        <span><strong>${escapeHtml(r.room_number)}</strong> &bull; ${escapeHtml(r.type_name)} (${escapeHtml(r.current_status)})</span>
      </label>
    `
    )
    .join("");

  document.getElementById("svc-select").innerHTML = services
    .map((s) => `<option value="${s.service_id}">${escapeHtml(s.service_name)} (${inrFormatter.format(s.service_price)})</option>`)
    .join("");

  document.getElementById("alloc-room-select").innerHTML = rooms
    .map((r) => `<option value="${r.room_id}">Room ${escapeHtml(r.room_number)} — ${escapeHtml(r.type_name)} (${escapeHtml(r.current_status)})</option>`)
    .join("");

  const ciInput = document.getElementById("avail-checkin");
  const coInput = document.getElementById("avail-checkout");
  if (!ciInput.value) ciInput.value = "2028-02-15T14:00";
  if (!coInput.value) coInput.value = "2028-02-18T11:00";

  const resCi = document.getElementById("res-checkin");
  const resCo = document.getElementById("res-checkout");
  if (!resCi.value) resCi.value = "2028-04-10T14:00";
  if (!resCo.value) resCo.value = "2028-04-12T11:00";
}

function renderBookingFilterChips() {
  const host = document.getElementById("booking-status-filters");
  if (!host) return;
  const counts = {
    all: state.bookings.length,
    booked: state.bookings.filter((b) => b.booking_status === "booked").length,
    "checked-in": state.bookings.filter((b) => b.booking_status === "checked-in").length,
    "checked-out": state.bookings.filter((b) => b.booking_status === "checked-out").length,
    cancelled: state.bookings.filter((b) => b.booking_status === "cancelled").length,
  };

  const items = [
    ["all", "All"],
    ["booked", "Booked"],
    ["checked-in", "Checked-In"],
    ["checked-out", "Checked-Out"],
    ["cancelled", "Cancelled"],
  ];

  host.innerHTML = items
    .map(
      ([key, label]) =>
        `<button type="button" class="filter-chip ${state.bookingStatusFilter === key ? "active" : ""}" data-booking-filter="${key}">${label} (${counts[key]})</button>`
    )
    .join("");

  host.querySelectorAll("[data-booking-filter]").forEach((btn) => {
    btn.addEventListener("click", () => {
      state.bookingStatusFilter = btn.dataset.bookingFilter;
      renderBookingFilterChips();
      renderBookingsTable();
    });
  });
}

function renderBookingsTable() {
  const container = document.getElementById("bookings-table");
  const term = state.bookingSearchTerm.trim().toLowerCase();

  const filtered = state.bookings.filter((b) => {
    const matchStatus = state.bookingStatusFilter === "all" || b.booking_status === state.bookingStatusFilter;
    const matchText =
      !term ||
      `#${b.booking_id} ${b.customer_name} ${b.assigned_rooms} ${b.handled_by || ""}`.toLowerCase().includes(term);
    return matchStatus && matchText;
  });

  if (!filtered.length) {
    container.innerHTML = '<div class="empty-state">No bookings match your current filter.</div>';
    return;
  }

  const rowsHtml = filtered
    .map((b) => {
      const actions = [];
      if (b.booking_status === "booked") {
        actions.push(`<button type="button" class="btn btn-sm btn-primary" data-status-action="checked-in" data-bid="${b.booking_id}">Check-In</button>`);
        actions.push(`<button type="button" class="btn btn-sm btn-outline-danger" data-status-action="cancelled" data-bid="${b.booking_id}">Cancel</button>`);
      } else if (b.booking_status === "checked-in") {
        actions.push(`<button type="button" class="btn btn-sm btn-primary" data-status-action="checked-out" data-bid="${b.booking_id}">Check-Out</button>`);
      }
      actions.push(`<button type="button" class="btn btn-sm btn-secondary" data-manage-bid="${b.booking_id}">Manage</button>`);

      const balClass = b.balance_due > 0 ? "num balance-due-cell" : "num";

      return `
        <tr>
          <td class="num" data-label="ID">#${b.booking_id}</td>
          <td data-label="Customer">${escapeHtml(b.customer_name)}</td>
          <td data-label="Rooms">${escapeHtml(b.assigned_rooms)}</td>
          <td data-label="Stay">${escapeHtml(b.check_in.slice(0, 10))} &rarr; ${escapeHtml(b.check_out.slice(0, 10))} (${b.nights}n)</td>
          <td data-label="Status"><span class="status-badge status-${escapeHtml(b.booking_status)}">${escapeHtml(b.booking_status)}</span></td>
          <td class="num" data-label="Subtotal">${inrFormatter.format(b.calculated_subtotal)}</td>
          <td class="num" data-label="Invoiced">${b.has_invoice ? inrFormatter.format(b.invoiced_amount) : '<span class="null-pill">None</span>'}</td>
          <td class="num" data-label="Paid">${inrFormatter.format(b.paid_amount)}</td>
          <td class="${balClass}" data-label="Balance">${inrFormatter.format(b.balance_due)}</td>
          <td data-label="Actions"><div class="action-group">${actions.join("")}</div></td>
        </tr>
      `;
    })
    .join("");

  container.innerHTML = `
    <div tabindex="0" role="region" aria-label="Bookings Ledger" class="table-wrapper table-responsive">
      <table>
        <thead>
          <tr>
            <th class="num">ID</th>
            <th>Customer</th>
            <th>Assigned Rooms</th>
            <th>Stay Window</th>
            <th>Status</th>
            <th class="num">Subtotal</th>
            <th class="num">Invoiced</th>
            <th class="num">Paid</th>
            <th class="num">Balance Due</th>
            <th>Actions</th>
          </tr>
        </thead>
        <tbody>${rowsHtml}</tbody>
      </table>
    </div>
  `;

  container.querySelectorAll("[data-status-action]").forEach((btn) => {
    btn.addEventListener("click", async () => {
      const bid = Number(btn.dataset.bid);
      const newStatus = btn.dataset.statusAction;
      const empId = Number(document.getElementById("res-employee").value) || null;
      try {
        hideBanner();
        const out = await apiFetch(`/api/bookings/${bid}/status`, {
          method: "PATCH",
          body: JSON.stringify({ new_status: newStatus, employee_id: empId }),
        });
        showBanner(out.message, "success");
        await refreshAllOperationalViews();
      } catch (err) {
        showBanner(err.message, "error");
      }
    });
  });

  container.querySelectorAll("[data-manage-bid]").forEach((btn) => {
    btn.addEventListener("click", () => openBookingModal(Number(btn.dataset.manageBid)));
  });
}

async function loadBookings() {
  const res = await apiFetch("/api/bookings");
  state.bookings = res.rows;
  renderBookingFilterChips();
  renderBookingsTable();
}

function openBookingModal(bookingId, preserveBanner = false) {
  state.activeBookingId = bookingId;
  const b = state.bookings.find((x) => x.booking_id === bookingId);
  if (!b) return;
  if (!preserveBanner) {
    hideBanner("modal-feedback");
  }
  document.getElementById("modal-booking-title").textContent = `Manage Booking #${b.booking_id} — ${b.customer_name}`;
  document.getElementById("modal-booking-summary").innerHTML = `
    <strong>Status:</strong> <span class="status-badge status-${escapeHtml(b.booking_status)}">${escapeHtml(b.booking_status)}</span> &bull;
    <strong>Rooms:</strong> ${escapeHtml(b.assigned_rooms)} &bull;
    <strong>Subtotal:</strong> ${inrFormatter.format(b.calculated_subtotal)} &bull;
    <strong>Invoiced:</strong> ${b.has_invoice ? inrFormatter.format(b.invoiced_amount) : "Not invoiced"} &bull;
    <strong>Paid:</strong> ${inrFormatter.format(b.paid_amount)} &bull;
    <strong>Balance Due:</strong> ${inrFormatter.format(b.balance_due)}
    ${b.is_archived ? ' &bull; <span class="badge">Archived</span>' : ""}
  `;
  document.getElementById("svc-date").value = b.check_in.slice(0, 10);
  document.getElementById("pay-amount").value = b.balance_due > 0 ? b.balance_due : "";
  const modal = document.getElementById("booking-modal");
  if (!modal.open) modal.showModal();
}

async function refreshAllOperationalViews() {
  await Promise.all([loadMeta(), loadBookings()]);
}

// ---------------------------------------------------------------------------
// Audit Logs Modal
// ---------------------------------------------------------------------------

async function openAuditLogs() {
  try {
    state.auditData = await apiFetch("/api/audit-logs");
    renderAuditTab();
    document.getElementById("audit-modal").showModal();
  } catch (err) {
    showBanner(err.message, "error");
  }
}

function renderAuditTab() {
  const block = state.auditData[state.activeAuditTab];
  document.getElementById("audit-table-container").innerHTML = renderTable(
    block.columns,
    block.rows,
    state.activeAuditTab
  );
}

// ---------------------------------------------------------------------------
// Event Wiring & Boot
// ---------------------------------------------------------------------------

function wireEvents() {
  // Theme toggle & cross-tab storage sync
  syncThemeToggleA11y();
  document.getElementById("btn-theme-toggle")?.addEventListener("click", toggleColorScheme);
  window.addEventListener("storage", (e) => {
    if (e.key === "color-scheme") {
      const meta = document.querySelector('meta[name="color-scheme"]');
      if (meta) {
        meta.content = e.newValue === "light" || e.newValue === "dark" ? e.newValue : "light dark";
      }
      syncThemeToggleA11y();
    }
  });

  // Mobile sidebar drawer
  document.getElementById("btn-mobile-nav")?.addEventListener("click", () => setSidebarOpen(true));
  document.getElementById("btn-sidebar-close")?.addEventListener("click", () => setSidebarOpen(false));
  document.getElementById("sidebar-backdrop")?.addEventListener("click", () => setSidebarOpen(false));

  // Main sidebar navigation tabs
  document.querySelectorAll(".tab-btn").forEach((btn) => {
    btn.addEventListener("click", () => {
      document.querySelectorAll(".tab-btn").forEach((b) => b.classList.toggle("active", b === btn));
      document.querySelectorAll(".tab-panel").forEach((p) => p.classList.toggle("active", p.id === `tab-${btn.dataset.tab}`));
      const titleEl = document.getElementById("page-title");
      const subEl = document.getElementById("page-subtitle");
      if (titleEl && btn.dataset.pageTitle) titleEl.textContent = btn.dataset.pageTitle;
      if (subEl && btn.dataset.pageSubtitle) subEl.textContent = btn.dataset.pageSubtitle;
      setSidebarOpen(false);
    });
  });

  // Overview floor filter
  document.getElementById("room-floor-filter")?.addEventListener("change", (e) => {
    state.roomFloorFilter = e.target.value;
    renderRoomCards();
  });

  // Query & report sidebar filters
  document.getElementById("queries-filter-input")?.addEventListener("input", (e) => {
    state.queryFilterTerm = e.target.value;
    renderQueriesNav();
  });
  document.getElementById("reports-filter-input")?.addEventListener("input", (e) => {
    state.reportFilterTerm = e.target.value;
    renderReportsNav();
  });

  // Bookings search filter
  document.getElementById("bookings-search-input")?.addEventListener("input", (e) => {
    state.bookingSearchTerm = e.target.value;
    renderBookingsTable();
  });

  // Copy SQL buttons
  document.querySelectorAll("[data-copy-target]").forEach((btn) => {
    btn.addEventListener("click", async () => {
      const codeEl = document.getElementById(btn.dataset.copyTarget);
      if (!codeEl) return;
      try {
        await navigator.clipboard.writeText(codeEl.textContent || "");
        const prev = btn.textContent;
        btn.textContent = "Copied";
        showToast("SQL copied to clipboard", "success");
        window.setTimeout(() => {
          btn.textContent = prev;
        }, 1600);
      } catch (_) {
        showToast("Clipboard unavailable", "error");
      }
    });
  });

  // Query & Report run buttons
  document.getElementById("q-run-btn").addEventListener("click", runActiveQuery);
  document.getElementById("r-run-btn").addEventListener("click", runActiveReport);
  document.getElementById("btn-refresh-bookings").addEventListener("click", refreshAllOperationalViews);

  // Availability check
  document.getElementById("availability-form").addEventListener("submit", async (e) => {
    e.preventDefault();
    const ci = document.getElementById("avail-checkin").value;
    const co = document.getElementById("avail-checkout").value;
    const typeId = document.getElementById("avail-type").value;
    const qs = new URLSearchParams({ check_in: ci, check_out: co });
    if (typeId) qs.set("type_id", typeId);
    try {
      hideBanner();
      const res = await apiFetch(`/api/availability?${qs.toString()}`);
      document.getElementById("availability-results").innerHTML =
        `<div class="meta-bar"><span><strong>Available Rooms:</strong> ${res.row_count}</span><span><strong>Elapsed:</strong> ${res.elapsed_ms} ms</span></div>` +
        renderTable(res.columns, res.rows, "Available Rooms");
    } catch (err) {
      showBanner(err.message, "error");
    }
  });

  // Create multi-room reservation
  document.getElementById("reservation-form").addEventListener("submit", async (e) => {
    e.preventDefault();
    const roomIds = Array.from(document.querySelectorAll('input[name="res_room_ids"]:checked')).map((cb) => Number(cb.value));
    if (roomIds.length === 0) {
      showBanner("Select at least one room to create a reservation.", "error");
      return;
    }
    try {
      hideBanner();
      const res = await apiFetch("/api/reservations", {
        method: "POST",
        body: JSON.stringify({
          customer_id: Number(document.getElementById("res-customer").value),
          employee_id: Number(document.getElementById("res-employee").value),
          check_in: document.getElementById("res-checkin").value,
          check_out: document.getElementById("res-checkout").value,
          room_ids: roomIds,
        }),
      });
      showBanner(res.message, "success");
      document.querySelectorAll('input[name="res_room_ids"]').forEach((cb) => (cb.checked = false));
      await refreshAllOperationalViews();
    } catch (err) {
      showBanner(err.message, "error");
    }
  });

  // Modal forms
  document.getElementById("modal-service-form").addEventListener("submit", async (e) => {
    e.preventDefault();
    try {
      const res = await apiFetch(`/api/bookings/${state.activeBookingId}/services`, {
        method: "POST",
        body: JSON.stringify({
          service_id: Number(document.getElementById("svc-select").value),
          service_date: document.getElementById("svc-date").value,
          quantity: Number(document.getElementById("svc-qty").value),
        }),
      });
      showBanner(res.message, "success", "modal-feedback");
      await refreshAllOperationalViews();
      openBookingModal(state.activeBookingId, true);
    } catch (err) {
      showBanner(err.message, "error", "modal-feedback");
    }
  });

  document.getElementById("modal-room-form").addEventListener("submit", async (e) => {
    e.preventDefault();
    try {
      const res = await apiFetch(`/api/bookings/${state.activeBookingId}/allocate-room`, {
        method: "POST",
        body: JSON.stringify({
          room_id: Number(document.getElementById("alloc-room-select").value),
        }),
      });
      showBanner(res.message, "success", "modal-feedback");
      await refreshAllOperationalViews();
      openBookingModal(state.activeBookingId, true);
    } catch (err) {
      showBanner(err.message, "error", "modal-feedback");
    }
  });

  document.getElementById("btn-sync-invoice").addEventListener("click", async () => {
    try {
      const res = await apiFetch(`/api/bookings/${state.activeBookingId}/invoice`, { method: "POST" });
      showBanner(res.message, "success", "modal-feedback");
      await refreshAllOperationalViews();
      openBookingModal(state.activeBookingId, true);
    } catch (err) {
      showBanner(err.message, "error", "modal-feedback");
    }
  });

  document.getElementById("modal-payment-form").addEventListener("submit", async (e) => {
    e.preventDefault();
    try {
      const res = await apiFetch(`/api/bookings/${state.activeBookingId}/payments`, {
        method: "POST",
        body: JSON.stringify({
          amount: Number(document.getElementById("pay-amount").value),
          payment_method: document.getElementById("pay-method").value,
        }),
      });
      showBanner(res.message, "success", "modal-feedback");
      await refreshAllOperationalViews();
      openBookingModal(state.activeBookingId, true);
    } catch (err) {
      showBanner(err.message, "error", "modal-feedback");
    }
  });

  document.getElementById("modal-archive-form").addEventListener("submit", async (e) => {
    e.preventDefault();
    const purge = document.getElementById("archive-purge").checked;
    try {
      const res = await apiFetch(`/api/bookings/${state.activeBookingId}/archive`, {
        method: "POST",
        body: JSON.stringify({ purge_live: purge }),
      });
      showBanner(res.message, "success");
      document.getElementById("booking-modal").close();
      await refreshAllOperationalViews();
    } catch (err) {
      showBanner(err.message, "error", "modal-feedback");
    }
  });

  // Dialog close buttons & closedby="any" fallback for older browsers
  document.querySelectorAll("[data-close-dialog]").forEach((btn) => {
    btn.addEventListener("click", () => document.getElementById(btn.dataset.closeDialog).close());
  });
  if (!("closedBy" in HTMLDialogElement.prototype)) {
    const outside = (e, dlg) => {
      const r = dlg.getBoundingClientRect();
      return e.clientX < r.left || e.clientX > r.right || e.clientY < r.top || e.clientY > r.bottom;
    };
    for (const dlg of document.querySelectorAll('dialog[closedby="any"]')) {
      let pressedOutside = false;
      dlg.addEventListener("pointerdown", (e) => {
        pressedOutside = outside(e, dlg);
      });
      dlg.addEventListener("pointerup", (e) => {
        if (pressedOutside && outside(e, dlg)) dlg.close();
      });
    }
  }

  // Audit logs
  document.getElementById("btn-audit-logs").addEventListener("click", openAuditLogs);
  document.querySelectorAll(".audit-tab").forEach((btn) => {
    btn.addEventListener("click", () => {
      state.activeAuditTab = btn.dataset.audit;
      document.querySelectorAll(".audit-tab").forEach((b) => b.classList.toggle("active", b === btn));
      renderAuditTab();
    });
  });

  // Reset seed data
  document.getElementById("btn-reset-seed").addEventListener("click", async () => {
    if (!window.confirm("Reload final_project/03_data.sql? Any demo changes you made will be reset to the initial sample dataset.")) {
      return;
    }
    try {
      hideBanner();
      const res = await apiFetch("/api/admin/reset-seed", { method: "POST" });
      showBanner(res.message, "success");
      await Promise.all([refreshAllOperationalViews(), runActiveQuery(), runActiveReport()]);
    } catch (err) {
      showBanner(err.message, "error");
    }
  });
}

async function init() {
  wireEvents();
  await Promise.all([loadHealth(), loadMeta()]);
  await Promise.all([loadQueriesList(), loadReportsList(), loadBookings()]);
}

init().catch((err) => showBanner(`Initialization error: ${err.message}`, "error"));
