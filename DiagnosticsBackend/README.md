# Pal Again testing telemetry and diagnostics

Small Cloudflare Worker + D1 receiver for opt-in testing telemetry and crash diagnostics.

It accepts bounded, allowlisted app-flow events in batches, plus MetricKit crash or hang reports. Chat text or call transcripts, SDK/device tokens, filenames, photos, audio, account details, network targets and the gadget name are not collected. Usage events expire after 90 days and MetricKit reports after 30 days; cleanup runs after accepted uploads. Public ingestion is rate-limited. Reading raw events, summaries or reports requires the private `ADMIN_TOKEN` Worker secret.

Authenticated endpoints:

- `GET /v1/analytics/summary?days=30` — installations, sessions, builds, devices, event counts, problems and recent activity.
- `GET /v1/events?limit=100` — recent raw allowlisted events.
- `GET /v1/reports` — MetricKit and manual diagnostic reports.

## Operations

```sh
npm install
cf build
cf deploy
```

Apply D1 migrations with the current database UUID from `cloudflare.config.ts`:

```sh
cf d1 migrations apply DATABASE_UUID --dir migrations
```

Set `ADMIN_TOKEN` and `IP_HASH_SALT` as Worker secrets. Never put either value in this repository.

