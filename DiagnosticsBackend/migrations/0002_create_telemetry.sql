CREATE TABLE IF NOT EXISTS telemetry_events (
  id TEXT PRIMARY KEY,
  batch_id TEXT NOT NULL,
  installation_id TEXT NOT NULL,
  session_id TEXT NOT NULL,
  occurred_at TEXT NOT NULL,
  received_at TEXT NOT NULL,
  app_version TEXT NOT NULL,
  build TEXT NOT NULL,
  platform TEXT NOT NULL,
  os_version TEXT NOT NULL,
  model TEXT NOT NULL,
  locale TEXT NOT NULL,
  testflight INTEGER NOT NULL,
  event TEXT NOT NULL,
  detail TEXT
);

CREATE INDEX IF NOT EXISTS telemetry_received_at
  ON telemetry_events(received_at DESC);
CREATE INDEX IF NOT EXISTS telemetry_installation_time
  ON telemetry_events(installation_id, occurred_at DESC);
CREATE INDEX IF NOT EXISTS telemetry_session_time
  ON telemetry_events(session_id, occurred_at ASC);
CREATE INDEX IF NOT EXISTS telemetry_build_event
  ON telemetry_events(build, event, occurred_at DESC);

