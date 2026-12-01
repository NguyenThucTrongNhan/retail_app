# Customer pilot plan and kickoff

Kickoff: 2026-10-15. Repository: D:/2026/retail_app.

## Goal and assumptions

Enable one retail store to find a product, build a basket, record a sale offline,
reconnect without losing or duplicating work, and review sales and stock.
Initial target: Android, one store and one checkout device. Estimates assume one
full-time developer and access to representative products and a physical device.
They are effort ranges, not promised calendar delivery dates. Card processing,
fiscal/tax compliance, receipt printing, multi-device concurrent stock edits, and
supplier management remain outside this pilot. Existing tax/printing deferrals
in concerns_and_decisions.md still apply.

## Current code baseline

- Catalog search, barcode scanning, visual lookup, basket total, and local edits exist.
- Keycloak login/refresh and tenant-filtered sync exist in code; older F1 notes are stale.
- No sale model, checkout endpoint, sales history, or sales dashboard exists.
- Startup requires a currently valid access token. Offline restart after token expiry
  is still blocked. Define and implement a bounded offline session policy separately.
- Visual search currently lacks authenticated store filtering. Store switching also
  needs local cache/outbox isolation before introducing real customer data.

## Prioritized delivery sequence

| Order | Priority | Deliverable and acceptance | Effort |
|---|---|---|---|
| 1 | P0 | Reliable sync: all pages downloaded, resumable cursor, unsent edits preserved, per-product acknowledgements, failed-edit visibility and explicit retry | 4–6 days total; kickoff changes below |
| 2 | P0 | Offline sessions: refresh on startup; bounded previously authorized local access; clear expired/revoked-session behavior; device restart tests | 2–3 days, additional to sync estimate |
| 3 | P0 | Store isolation/permissions: authenticated tenant-scoped vision and admin operations, cache isolation on store change, price/stock edit authorization | 3–5 days |
| 4 | P0 | Onboarding: validated CSV import, duplicate report, currency display, representative catalog/photos, first-sync feedback | 3–5 days |
| 5 | P0 | Checkout: persisted basket, quantities/removal, cash/change, immutable sale lines with money represented accurately, atomic local sale + stock movement + upload queue; server deduplication by sale ID | 6–9 days |
| 6 | P1 | History/corrections: searchable sales, detail, pending status, authorized reversal with reason and compensating stock movement | 3–5 days |
| 7 | P1 | Dashboard: daily sales, low stock, clear local versus server-confirmed totals | 2–3 days |
| 8 | P1 | Lens usability: alternative matches, uncertain/no-match handling, manual/barcode fallback, representative product evaluation | 2–4 days |
| 9 | P0 | Pilot gate: physical-device acceptance, release install, backup/restore rehearsal, diagnostics, customer walkthrough | 4–6 days |

Dependencies: complete sync/session/isolation foundations before real customer use;
checkout precedes history and sales metrics. Customer introduction is approximately
2–4 weeks after kickoff if foundations/onboarding and a focused device pass succeed.
A checkout pilot is approximately 8–12 weeks with contingency. Re-estimate after
physical-device testing and the customer's sample catalog are available.

## Kickoff implementation: SYNC-001

Scope delivered in code:

1. Backend fetches one extra row to determine has_more. latest_version now means
   the last delivered product version, including tombstones, or the supplied
   checkpoint on an empty page. It never advances to an undelivered global sequence.
2. Mobile follows has_more, atomically saves each page and cursor, keeps the prior
   category timestamp until the final page, and rejects nonadvancing page cursors.
3. Pulls overlay pending and failed local edits rather than replacing their values.
   Server deletions do not silently erase products with saved local edits.
4. Push snapshots are sorted by insertion ID, merge partial fields, and clear only
   explicitly applied product acknowledgements. New edits written during the
   request survive. Failed entries remain saved; automatic retries still stop at 3.
5. Sync Diagnostics shows remaining/failed edits and offers an explicit Retry
   action that requeues failures. Retry does not resolve a missing product: those
   cases still need follow-up review/discard/reconciliation UI.
6. Clear local data refuses while saved edits exist, and resets product/category
   checkpoints after an allowed clear so a subsequent sync restores the catalog.
7. Existing Isar search calls use offset().limit().findAll(), required to compile
   with the declared Isar version. Restored already-declared jose/secure-storage
   dependencies and corresponding lockfiles; no dependency version upgrade intended.

The global in-process sync guard prevents overlapping sync operations on the
shared local database. This is not multi-device conflict resolution.

### Contract and rollout

Deploy backend before the mobile update. Request/response field names are unchanged;
latest_version is a delivered-row cursor. Old servers returning the global sequence
are incompatible with safe pagination by new clients. Keep versions paired.

An earlier client may already have saved an advanced cursor while missing products.
This patch cannot identify all such missing rows. Sync/reconcile saved edits, then
use Settings > Clear local product data and run a full sync on affected devices.
The operation now resets the cursor; never discard an outbox to force a reset.

This remains the existing single-device, last-edit-wins contract. Concurrent server
transactions can allocate product sequence versions before committing; strict
multi-writer commit ordering requires a separate change-feed design before expanding
to multiple checkout devices. Category delta timestamps remain part of the contract.

### Automated verification

- Backend route injection: 5001 products, exact page boundary, deletion-only page,
  empty page/category changes, tenant parameters, malformed query, database failure.
- Mobile with HTTP/storage fakes: pagination, interruption/resume, category timestamp,
  stuck cursor, partial/malformed acknowledgements, exhausted retry retention,
  newest partial fields, new edits during push, and overlapping sync prevention.
- Native Isar: pending values across pulls, failed retries and database reopen;
  explicit retry; deletion handling; clear guard/checkpoint reset; search pagination.

Commands from backend: npm run build; npm test.
Commands from mobile: flutter test --no-pub test/sync_service_test.dart
  test/database_sync_test.dart; flutter analyze --no-pub.
Native tests use the installed isar_flutter_libs core library, without downloading it.

### Remaining before SYNC-001 pilot acceptance

- Run the physical-device checklist in docs/manual/human_verify.md (SYNC-001 section).
- Confirm real PostgreSQL and Keycloak integration; injected route tests do not
  substitute for a live authenticated end-to-end run.
- Complete offline-session and store-isolation work before customer data is loaded.
- Add per-product failure details and a controlled resolution flow for deleted or
  otherwise rejected products; blind retries cannot fix persistent rejection.

## Next ticket: SESSION-001

Outcome: previously authorized staff can reopen the local catalog during a temporary
outage under a documented time limit. First login stays online. Attempt token refresh
on startup, distinguish network failure from invalid/revoked credentials, and require
online authentication after the offline allowance expires. Validate cold start,
clock changes, logout, refresh failure, and store switching. Couple the local cache
identity to the authenticated store before allowing an offline session.

## Checkout design handoff

After foundations, implement Sale/SaleLine and a separate sale outbox rather than
reusing absolute stock-edit messages. Assign the sale UUID on device and enforce a
unique (tenant, sale UUID) key on the backend. Persist item price/name snapshots and
cash details, deduct stock in the same transaction, and replay retries without
another deduction. Preserve pending sale records across app termination. Reversals
create compensating records rather than deleting history. Use focused tests for
rounding, crash/restart, timeout-after-commit, and duplicate delivery.


## Kickoff verification results — 2026-10-15

- Backend TypeScript build: passed.
- Backend route/auth tests: 6 passed.
- Full Flutter suite: 13 passed (8 sync-service, 4 native Isar, 1 existing app smoke).
- Deferred authentication hook lookup until request handling so routes declared
  before the JWT plugin boots still enforce authentication. Covered by a real
  plugin registration test; no Keycloak/network dependency in that test.
- Live PostgreSQL/Keycloak and physical Android acceptance remain pending.

Final static checks: flutter analyze --no-pub reported no issues; git diff --check passed.


## Approved-plan continuation — local acceptance check (2026-10-15)

Real PostgreSQL paging integration passed using isolated temporary fixtures;
public catalog data was not changed. Repeat with backend npm run test:integration.
Added npm run verify:readiness and npm run db:migrate:tenant helpers.

Live acceptance remains pending: no Android device is connected, API/vision health
paths return 404, Keycloak is not listening on the documented port, and tenant
columns are absent. Applying the existing migration with the configured app role
failed with 42501 and rolled back. A local table owner must apply migration 02.
See sync-001-validation.md for evidence and resumption steps. SESSION-001 remains
the next implementation ticket (2–3 working days); this does not mark it complete.


## Retail account/database acceptance update — 2026-10-15

Developer repaired object ownership in pgAdmin; verified all retail tables and
sequence use shop_admin. Tenant/staff provisioning succeeded with no catalog
row-count changes. Realm/internal tenant ID retail maps demo_retail_acc to its
Keycloak subject in staff. All 11 live API/JWT/database login checks and the live
Flutter AuthService reload/refresh/logout test now pass. Earlier ownership and
Keycloak availability blockers are resolved for the dedicated localhost:18088
retail entry point. Physical-device acceptance remains pending. SESSION-001 has
not been implemented by this verification step.
