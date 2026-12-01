# SYNC-001 local validation — 2026-10-15

## Completed

- Added npm run test:integration in backend. It runs the actual sync-pull SQL
  against local PostgreSQL with 5,001 products, a tombstone at the page boundary,
  another store's product, and category timestamp fixtures.
- Test passed: delivered cursor 5,000 then 5,001; deletion retained; other-store
  rows excluded; category timestamp delta correct; empty page does not advance.
- Fixtures use connection-local TEMP tables, pg_temp-only search_path, and a
  transaction rolled back on exit. Public catalog data is not seeded or changed.
- Added npm run verify:readiness for SELECT-only schema and local health checks.
- Added npm run db:migrate:tenant for the existing migration 02. It only accepts
  a local DATABASE_URL, applies in a transaction, verifies row counts, and uses
  bounded lock/statement timeouts. It does not reassign products to a real store.

## Current environment evidence

| Check | Result |
|---|---|
| Local PostgreSQL connection | Passed |
| products and categories tables | Present |
| tenant_id on both tables | Missing |
| http://127.0.0.1:8080/health | HTTP 404 |
| http://127.0.0.1:8081/health | HTTP 404 |
| Keycloak discovery on localhost:9090 | Connection refused |
| adb devices -l | No device/emulator connected |
| Docker command in Windows PATH | Not available |

Migration attempt returned PostgreSQL 42501 (insufficient privilege); the
transaction was rolled back. No migration changes were committed. The application
role must not be granted superuser access just for this test. The table owner can
apply backend/migrations/02_add_tenant_id.sql through the normal local DB workflow.
Do not reseed or truncate the existing catalog to prepare validation.

## Resume acceptance

1. Apply migration 02 using the local table owner. The helper may be used with
   an appropriately configured local owner connection; do not commit credentials.
2. Start the existing dev stack from the documented Windows/VS Code workflow.
   See docs/auth-keycloak/RUNBOOK.md for Keycloak realm/client/test-user setup.
   Identify the services occupying expected ports before starting another server;
   do not terminate unrelated applications. Use the actual configured endpoints.
3. Run npm run verify:readiness from backend. Its default probes match the dev
   runbook; it exits nonzero while required endpoints or columns are missing.
4. Connect the authorized Android device/emulator and confirm adb devices -l.
5. Run the SYNC-001 checklist appended to docs/manual/human_verify.md with a test
   store and credentials supplied through the normal login UI. An already
   incomplete catalog needs reconciled edits before clear/reimport.

## Next development item

SESSION-001: refresh at startup, distinguish connectivity failures from revoked
sessions, define bounded offline access, and bind the local cache to a store.
Estimated implementation/testing effort: 2–3 working days, excluding environment
setup. Details and dependencies are in docs/customer-pilot-plan.md.

This PostgreSQL test does not verify real Keycloak token issuance, the live API
process, camera behavior, or Android persistence. Those acceptance checks remain
pending; the customer pilot is not declared ready.
