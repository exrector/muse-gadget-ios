import { env } from "cloudflare:workers";

const MAX_BODY_BYTES = 256 * 1024;
const MAX_REPORTS_PER_HOUR = 60;
const MAX_EVENT_BATCHES_PER_HOUR = 240;
const REPORT_RETENTION_DAYS = 30;
const TELEMETRY_RETENTION_DAYS = 90;
const ALLOWED_KINDS = new Set(["metrickit_crash", "metrickit_hang", "manual"]);
const ALLOWED_EVENTS = new Set([
  "app_launch", "app_foreground", "app_background", "diagnostics_consent",
  "gadget_chat", "pairing_state", "runtime_state", "pairing_start", "pairing_stop",
  "permission_request", "permission_result", "command_finish", "chat_send",
  "photo_send", "document_send", "voice_record_start", "voice_record_finish",
  "voice_send", "request_finish", "call", "shortcut", "history_sync", "reply_detached",
  "late", "late_reply", "presentation", "chat_pruned", "wake_word",
  "skin_change", "edge_dock", "file_drop", "file_download", "folder_access", "edition",
]);

type Breadcrumb = { at: string; event: string; detail?: string };
type ReportEnvelope = {
  schemaVersion: number;
  reportID: string;
  sentAt: string;
  appVersion: string;
  build: string;
  platform: "ios" | "ipados" | "macos";
  osVersion: string;
  model: string;
  locale: string;
  testFlight: boolean;
  kind: "metrickit_crash" | "metrickit_hang" | "manual";
  reason?: string;
  diagnostic: unknown;
  breadcrumbs: Breadcrumb[];
};

type TelemetryEvent = { id: string; at: string; event: string; detail?: string };
type TelemetryBatch = {
  schemaVersion: number;
  batchID: string;
  installationID: string;
  sessionID: string;
  sentAt: string;
  appVersion: string;
  build: string;
  platform: "ios" | "ipados" | "macos";
  osVersion: string;
  model: string;
  locale: string;
  testFlight: boolean;
  events: TelemetryEvent[];
};

function json(value: unknown, status = 200): Response {
  return Response.json(value, {
    status,
    headers: {
      "cache-control": "no-store",
      "content-type": "application/json; charset=utf-8",
      "x-content-type-options": "nosniff",
    },
  });
}

function boundedString(value: unknown, max: number): value is string {
  return typeof value === "string" && value.length > 0 && value.length <= max;
}

function optionalBoundedString(value: unknown, max: number): value is string | undefined {
  return value === undefined || (typeof value === "string" && value.length <= max);
}

function validISODate(value: unknown): value is string {
  return boundedString(value, 40) && !Number.isNaN(Date.parse(value));
}

function validUUID(value: unknown): value is string {
  return typeof value === "string" && /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(value);
}

function validPlatformMetadata(value: Record<string, unknown>): boolean {
  return boundedString(value.appVersion, 32)
    && boundedString(value.build, 24)
    && (value.platform === "ios" || value.platform === "ipados" || value.platform === "macos")
    && boundedString(value.osVersion, 32)
    && boundedString(value.model, 64)
    && boundedString(value.locale, 32)
    && typeof value.testFlight === "boolean";
}

function validateReport(value: unknown): ReportEnvelope | null {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null;
  const report = value as Record<string, unknown>;
  if (report.schemaVersion !== 1 || !validUUID(report.reportID)) return null;
  if (!validISODate(report.sentAt) || !validPlatformMetadata(report)) return null;
  if (typeof report.kind !== "string" || !ALLOWED_KINDS.has(report.kind)) return null;
  if (!optionalBoundedString(report.reason, 512)) return null;
  if (!Array.isArray(report.breadcrumbs) || report.breadcrumbs.length > 100) return null;
  for (const item of report.breadcrumbs) {
    if (!item || typeof item !== "object" || Array.isArray(item)) return null;
    const crumb = item as Record<string, unknown>;
    if (!validISODate(crumb.at) || !boundedString(crumb.event, 64)) return null;
    if (!optionalBoundedString(crumb.detail, 160)) return null;
  }
  const diagnosticSize = new TextEncoder().encode(JSON.stringify(report.diagnostic ?? {})).byteLength;
  if (diagnosticSize > 192 * 1024) return null;
  return report as ReportEnvelope;
}

function validateTelemetryBatch(value: unknown): TelemetryBatch | null {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null;
  const batch = value as Record<string, unknown>;
  if (batch.schemaVersion !== 1 || !validUUID(batch.batchID)
      || !validUUID(batch.installationID) || !validUUID(batch.sessionID)) return null;
  if (!validISODate(batch.sentAt) || !validPlatformMetadata(batch)) return null;
  if (!Array.isArray(batch.events) || batch.events.length < 1 || batch.events.length > 100) return null;
  for (const item of batch.events) {
    if (!item || typeof item !== "object" || Array.isArray(item)) return null;
    const event = item as Record<string, unknown>;
    if (!validUUID(event.id) || !validISODate(event.at)
        || typeof event.event !== "string" || !ALLOWED_EVENTS.has(event.event)) return null;
    if (!optionalBoundedString(event.detail, 160)) return null;
  }
  return batch as TelemetryBatch;
}

async function digestHex(value: string): Promise<string> {
  const bytes = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return Array.from(new Uint8Array(bytes), (byte) => byte.toString(16).padStart(2, "0")).join("");
}

async function authorized(request: Request): Promise<boolean> {
  const provided = request.headers.get("authorization")?.replace(/^Bearer\s+/i, "") ?? "";
  if (!provided || !env.ADMIN_TOKEN) return false;
  const [actualHash, expectedHash] = await Promise.all([digestHex(provided), digestHex(env.ADMIN_TOKEN)]);
  let difference = actualHash.length ^ expectedHash.length;
  const length = Math.max(actualHash.length, expectedHash.length);
  for (let index = 0; index < length; index += 1) {
    difference |= (actualHash.charCodeAt(index) || 0) ^ (expectedHash.charCodeAt(index) || 0);
  }
  return difference === 0;
}

async function withinRateLimit(request: Request, bucket: string, maximum: number): Promise<boolean> {
  const ip = request.headers.get("cf-connecting-ip") ?? "unknown";
  const key = await digestHex(`${env.IP_HASH_SALT}:${bucket}:${ip}`);
  const now = Math.floor(Date.now() / 1000);
  const existing = await env.DB.prepare("SELECT window_start, count FROM rate_limits WHERE key = ?")
    .bind(key).first<{ window_start: number; count: number }>();
  if (!existing || now - existing.window_start >= 3600) {
    await env.DB.prepare(
      "INSERT INTO rate_limits(key, window_start, count) VALUES (?, ?, 1) ON CONFLICT(key) DO UPDATE SET window_start = excluded.window_start, count = 1"
    ).bind(key, now).run();
    return true;
  }
  if (existing.count >= maximum) return false;
  await env.DB.prepare("UPDATE rate_limits SET count = count + 1 WHERE key = ?").bind(key).run();
  return true;
}

async function decodeBoundedJSON(request: Request): Promise<unknown | Response> {
  const contentLength = Number(request.headers.get("content-length") ?? "0");
  if (contentLength > MAX_BODY_BYTES) return json({ error: "payload_too_large" }, 413);
  const raw = await request.arrayBuffer();
  if (raw.byteLength > MAX_BODY_BYTES) return json({ error: "payload_too_large" }, 413);
  try {
    return JSON.parse(new TextDecoder().decode(raw));
  } catch {
    return json({ error: "invalid_json" }, 400);
  }
}

async function cleanup(): Promise<{ reports: number; telemetry: number; rateLimits: number }> {
  const results = await env.DB.batch([
    env.DB.prepare("DELETE FROM reports WHERE received_at < strftime('%Y-%m-%dT%H:%M:%fZ', 'now', ?)")
      .bind(`-${REPORT_RETENTION_DAYS} days`),
    env.DB.prepare("DELETE FROM telemetry_events WHERE received_at < strftime('%Y-%m-%dT%H:%M:%fZ', 'now', ?)")
      .bind(`-${TELEMETRY_RETENTION_DAYS} days`),
    env.DB.prepare("DELETE FROM rate_limits WHERE window_start < ?")
      .bind(Math.floor(Date.now() / 1000) - 172800),
  ]);
  return {
    reports: results[0].meta.changes ?? 0,
    telemetry: results[1].meta.changes ?? 0,
    rateLimits: results[2].meta.changes ?? 0,
  };
}

async function ingestReport(request: Request, context: ExecutionContext): Promise<Response> {
  const decoded = await decodeBoundedJSON(request);
  if (decoded instanceof Response) return decoded;
  const report = validateReport(decoded);
  if (!report) return json({ error: "invalid_report" }, 400);
  if (!(await withinRateLimit(request, "reports", MAX_REPORTS_PER_HOUR))) return json({ error: "rate_limited" }, 429);

  const result = await env.DB.prepare(
    `INSERT OR IGNORE INTO reports
      (id, installation_id, received_at, sent_at, app_version, build, platform, os_version, model, locale, testflight, kind, reason, payload_json, breadcrumbs_json)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
  ).bind(
    report.reportID,
    "",
    new Date().toISOString(),
    report.sentAt,
    report.appVersion,
    report.build,
    report.platform,
    report.osVersion,
    report.model,
    report.locale,
    report.testFlight ? 1 : 0,
    report.kind,
    report.reason ?? null,
    JSON.stringify(report.diagnostic ?? {}),
    JSON.stringify(report.breadcrumbs)
  ).run();

  context.waitUntil(cleanup());
  console.log(JSON.stringify({ event: "report_ingested", id: report.reportID, kind: report.kind, inserted: result.meta.changes === 1 }));
  return json({ accepted: true, duplicate: result.meta.changes !== 1 }, 202);
}

async function ingestTelemetry(request: Request, context: ExecutionContext): Promise<Response> {
  const decoded = await decodeBoundedJSON(request);
  if (decoded instanceof Response) return decoded;
  const batch = validateTelemetryBatch(decoded);
  if (!batch) return json({ error: "invalid_telemetry_batch" }, 400);
  if (!(await withinRateLimit(request, "telemetry", MAX_EVENT_BATCHES_PER_HOUR))) {
    return json({ error: "rate_limited" }, 429);
  }

  const receivedAt = new Date().toISOString();
  const statements = batch.events.map((event) => env.DB.prepare(
    `INSERT OR IGNORE INTO telemetry_events
      (id, batch_id, installation_id, session_id, occurred_at, received_at, app_version, build, platform, os_version, model, locale, testflight, event, detail)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
  ).bind(
    event.id, batch.batchID, batch.installationID, batch.sessionID, event.at, receivedAt,
    batch.appVersion, batch.build, batch.platform, batch.osVersion, batch.model, batch.locale,
    batch.testFlight ? 1 : 0, event.event, event.detail ?? null
  ));
  const results = await env.DB.batch(statements);
  const inserted = results.reduce((total, result) => total + (result.meta.changes ?? 0), 0);
  context.waitUntil(cleanup());
  console.log(JSON.stringify({ event: "telemetry_ingested", batch: batch.batchID, received: batch.events.length, inserted }));
  return json({ accepted: true, received: batch.events.length, inserted }, 202);
}

async function listReports(url: URL): Promise<Response> {
  const requested = Number(url.searchParams.get("limit") ?? "50");
  const limit = Number.isFinite(requested) ? Math.min(100, Math.max(1, Math.floor(requested))) : 50;
  const result = await env.DB.prepare(
    `SELECT id, received_at, sent_at, app_version, build, platform, os_version, model, locale, testflight, kind, reason
     FROM reports ORDER BY received_at DESC LIMIT ?`
  ).bind(limit).all();
  return json({ reports: result.results });
}

async function getReport(id: string): Promise<Response> {
  if (!validUUID(id)) return json({ error: "invalid_id" }, 400);
  const report = await env.DB.prepare("SELECT * FROM reports WHERE id = ?").bind(id).first();
  return report ? json({ report }) : json({ error: "not_found" }, 404);
}

async function listEvents(url: URL): Promise<Response> {
  const requested = Number(url.searchParams.get("limit") ?? "100");
  const limit = Number.isFinite(requested) ? Math.min(500, Math.max(1, Math.floor(requested))) : 100;
  const result = await env.DB.prepare(
    `SELECT occurred_at, received_at, installation_id, session_id, app_version, build,
            platform, os_version, model, locale, testflight, event, detail
     FROM telemetry_events ORDER BY occurred_at DESC LIMIT ?`
  ).bind(limit).all();
  return json({ events: result.results });
}

async function analyticsSummary(url: URL): Promise<Response> {
  const requested = Number(url.searchParams.get("days") ?? "30");
  const days = Number.isFinite(requested) ? Math.min(90, Math.max(1, Math.floor(requested))) : 30;
  const modifier = `-${days} days`;
  const [totals, builds, devices, events, problems, recent] = await env.DB.batch([
    env.DB.prepare(
      `SELECT COUNT(*) AS events, COUNT(DISTINCT installation_id) AS installations,
              COUNT(DISTINCT session_id) AS sessions, MIN(occurred_at) AS first_event,
              MAX(occurred_at) AS last_event
       FROM telemetry_events WHERE occurred_at >= strftime('%Y-%m-%dT%H:%M:%fZ', 'now', ?)`
    ).bind(modifier),
    env.DB.prepare(
      `SELECT app_version, build, testflight, COUNT(*) AS events,
              COUNT(DISTINCT installation_id) AS installations, COUNT(DISTINCT session_id) AS sessions
       FROM telemetry_events WHERE occurred_at >= strftime('%Y-%m-%dT%H:%M:%fZ', 'now', ?)
       GROUP BY app_version, build, testflight ORDER BY MAX(occurred_at) DESC`
    ).bind(modifier),
    env.DB.prepare(
      `SELECT model, os_version, platform, locale, COUNT(*) AS events,
              COUNT(DISTINCT installation_id) AS installations, COUNT(DISTINCT session_id) AS sessions
       FROM telemetry_events WHERE occurred_at >= strftime('%Y-%m-%dT%H:%M:%fZ', 'now', ?)
       GROUP BY model, os_version, platform, locale ORDER BY installations DESC, events DESC LIMIT 100`
    ).bind(modifier),
    env.DB.prepare(
      `SELECT event, detail, COUNT(*) AS count, COUNT(DISTINCT installation_id) AS installations,
              COUNT(DISTINCT session_id) AS sessions
       FROM telemetry_events WHERE occurred_at >= strftime('%Y-%m-%dT%H:%M:%fZ', 'now', ?)
       GROUP BY event, detail ORDER BY count DESC LIMIT 200`
    ).bind(modifier),
    env.DB.prepare(
      `SELECT event, detail, COUNT(*) AS count, COUNT(DISTINCT installation_id) AS installations
       FROM telemetry_events
       WHERE occurred_at >= strftime('%Y-%m-%dT%H:%M:%fZ', 'now', ?)
         AND (lower(COALESCE(detail, '')) LIKE '%fail%'
              OR lower(COALESCE(detail, '')) LIKE '%error%'
              OR event IN ('late', 'reply_detached'))
       GROUP BY event, detail ORDER BY count DESC LIMIT 100`
    ).bind(modifier),
    env.DB.prepare(
      `SELECT occurred_at, installation_id, session_id, app_version, build, model, os_version, event, detail
       FROM telemetry_events WHERE occurred_at >= strftime('%Y-%m-%dT%H:%M:%fZ', 'now', ?)
       ORDER BY occurred_at DESC LIMIT 100`
    ).bind(modifier),
  ]);
  return json({
    days,
    totals: totals.results[0] ?? {},
    builds: builds.results,
    devices: devices.results,
    events: events.results,
    problems: problems.results,
    recent: recent.results,
  });
}

export default {
  async fetch(request, _env, context) {
    try {
      const url = new URL(request.url);
      if (request.method === "GET" && url.pathname === "/health") {
        return json({ ok: true, service: "pal-again-diagnostics" });
      }
      if (request.method === "POST" && url.pathname === "/v1/reports") {
        return ingestReport(request, context);
      }
      if (request.method === "POST" && url.pathname === "/v1/events") {
        return ingestTelemetry(request, context);
      }
      if (url.pathname === "/v1/reports" || url.pathname.startsWith("/v1/reports/")
          || url.pathname === "/v1/events" || url.pathname === "/v1/analytics/summary") {
        if (!(await authorized(request))) return json({ error: "unauthorized" }, 401);
        if (request.method !== "GET") return json({ error: "method_not_allowed" }, 405);
        if (url.pathname === "/v1/reports") return listReports(url);
        if (url.pathname.startsWith("/v1/reports/")) return getReport(url.pathname.slice("/v1/reports/".length));
        if (url.pathname === "/v1/events") return listEvents(url);
        return analyticsSummary(url);
      }
      return json({ error: "not_found" }, 404);
    } catch (error) {
      console.error(JSON.stringify({ event: "request_failed", error: error instanceof Error ? error.message : String(error) }));
      return json({ error: "internal_error" }, 500);
    }
  },
} satisfies ExportedHandler;

