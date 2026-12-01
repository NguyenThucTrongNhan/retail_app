# Retail realm and demo login — local development

## Account and endpoints

| Item | Value |
|---|---|
| Existing shared Keycloak | http://localhost:8090 |
| New realm name and internal ID | retail |
| Store code / database tenant_id | retail |
| Demo username | demo_retail_acc |
| Demo password | nothing |
| Keycloak user UUID / database staff.id | 658b26c7-fb7a-4a7b-9844-a8ed103035bf |
| Confidential client | pos-auth-service |
| Staff role | pos-staff |
| Retail backend | http://localhost:18080 |
| Retail auth service | http://localhost:18082 |
| Shared retail entry point | http://localhost:18088 |
| Android emulator server URL | http://10.0.2.2:18088 |

Only the retail realm is provisioned. The existing nplaw realm and tax containers
are not reconfigured. The realm's internal ID was explicitly set to its name,
so the existing issuer-to-tenant mapping and requested database realm ID agree.
User passwords remain in Keycloak. The new staff table stores subject UUID,
username, tenant_id, role and timestamps, never the password.

## Reuse on another Windows development machine

Prerequisites: Python 3, Node.js, local PostgreSQL with the base retail schema,
and access to an existing local Keycloak. Run from the Windows project directory.
The setup script installs locked Node dependencies unless -SkipInstall is used.

1. Make a table-owner connection available in .local/db-owner.env:

   RETAIL_DB_OWNER_URL=postgres://OWNER:URL_ENCODED_PASSWORD@localhost:5432/retail_store

   A template is written to .local/db-owner.env.example. Keep credentials out of
   chat and source control. The application keeps using its existing shop_admin
   connection; the owner connection is used only by the migration/provision helper.
2. Run:

   powershell -NoProfile -ExecutionPolicy Bypass -File scripts/dev/setup-retail.ps1 -AdminUsername YOUR_ADMIN

   Python prompts privately for the Keycloak admin password and retail demo password.
   For this account enter nothing as the demo password. Environment variables
   KEYCLOAK_ADMIN_PASSWORD and RETAIL_DEMO_PASSWORD can also supply these values.
   The helper creates the dedicated realm/roles/confidential client/user, reuses
   existing IDs, and resets only the explicitly selected demo user's password.
   It refuses master/nplaw and refuses an existing realm with a different internal ID.
3. Run:

   powershell -NoProfile -ExecutionPolicy Bypass -File scripts/dev/start-retail.ps1

   Node services start in hidden windows on separate ports. Existing listeners
   are never replaced. Logs are in .local; the generated client secret is stored
   only in .local/retail-dev.json and auth_service/.env.local (both ignored).
4. Open the mobile login screen, tap Server connection, save
   http://10.0.2.2:18088 for the Android emulator, then sign in with the values above.
   Physical devices require an intentionally configured reachable proxy and URL;
   this helper binds to loopback by default.

Migration 02 adds tenant columns, with existing catalog rows retained under the
existing default tenant. Migration 03 creates the staff identity map. The helper
upserts only the selected user's mapping, grants application access to staff, and
checks catalog row counts before committing. It never reseeds or reassigns the
existing catalog to retail. A successful retail sync may therefore have zero
products until that store's catalog is onboarded.

## Repeatable validation

From backend:

- npm run dev:provision-user — migrations plus staff upsert (owner privileges needed).
- npm run test:login:live -- --auth-only — API login, incorrect password, subject/issuer,
  userinfo, refresh, logout, post-logout rejection. No tokens are printed.
- npm run test:login:live — additionally verifies real JWT validation through sync
  and confirms the staff mapping matches the token subject and realm ID.

From mobile:

flutter test --no-pub --dart-define=RETAIL_AUTH_BASE_URL=http://127.0.0.1:18088/api/v1 test/auth_live_test.dart

This uses the real Flutter AuthService, real HTTP endpoints and in-memory secure
storage. It verifies login rejection/success, persisted-token reload, forced token
refresh, and logout cleanup. It does not substitute for Android Keystore/UI tests.
The live test is skipped unless its explicit base-URL define is supplied.

## Fixes made during setup

- Resolve Keycloak settings after dotenv initialization in both Node services.
- Support ignored .env.local files before existing .env defaults.
- Keep temporary provider outages separate from definitive invalid refresh sessions.
  The Flutter service preserves refresh credentials after temporary server failures.
- Add a Server connection action before login so first-time setup is possible.

## Verification status — 2026-10-15

- Keycloak direct password login and userinfo: passed.
- App API login, bad-password rejection, userinfo, refresh, logout and post-logout
  rejection: passed (9 checks via --auth-only).
- Real Flutter AuthService live login/reload/refresh/logout: passed.
- Backend build and 6 existing regression tests: passed.
- Auth-service build and regression test: passed.
- Full normal Flutter suite: 15 passed; explicit live test skipped by default.
- Flutter analysis: no issues.
- Staff insertion and authenticated database pull: waiting for an owner connection.
  Current catalog tables are owned by ai_dgt_user; shop_admin cannot migrate them.
- Physical-device/UI verification remains pending; no device was connected at the
  last check. Do not proceed to SESSION-001 until the requested DB checks are done.

Admin API reference: https://www.keycloak.org/docs-api/24.0.5/rest-api/index.html

Reusable provisioning rerun: passed; realm ID and user UUID remained unchanged.
PowerShell setup/start scripts parsed without syntax errors.


## Ownership correction — intended owner is shop_admin (2026-10-15)

Developer clarified that ai_dgt_user ownership is incorrect. Keep all application
and local owner URLs using shop_admin; the earlier suggestion to switch the owner
URL to ai_dgt_user is superseded by this correction.

Metadata inspection confirms the database retail_store is already owned by
shop_admin, while products, categories and product_change_seq belong to
ai_dgt_user. shop_admin is not a superuser and is not a member of that role.
Being database owner does not by itself permit changing tables owned by another role.

A one-time PostgreSQL administrator action is required:

powershell -NoProfile -ExecutionPolicy Bypass -File scripts/dev/repair-retail-ownership.ps1

This prompts privately for the local postgres administrator password. Alternatively
open backend/scripts/repair-retail-ownership.sql in pgAdmin Query Tool while
connected to retail_store as a superuser. The script transfers only the named
retail tables, sequence, trigger function, and staff table if present; checks the
target database and row counts; and uses a transaction with lock/statement limits.
It does not change role passwords, grant superuser, or run REASSIGN OWNED globally.
Database/schema ownership already supports shop_admin and is left in place.

After repair, run from backend:

- node scripts/inspect-retail-ownership.cjs
- npm run dev:provision-user
- npm run test:login:live

The automated admin-connection probe failed because no postgres administrator
password was available. Ownership repair has therefore been prepared but not
applied. The user's shop_admin URLs have not been edited.

PostgreSQL ownership reference: https://www.postgresql.org/docs/15/sql-altertable.html


## Ownership repair and end-to-end verification completed — 2026-10-15

Developer ran the ownership repair manually in pgAdmin. Subsequent metadata
checks confirm retail_store, products, categories, product_change_seq and staff
are owned by shop_admin. Application and owner connection URLs remain shop_admin;
it has not been granted superuser rights.

Ran npm run dev:provision-user successfully: tenant/staff migrations applied and
staff mapping created for demo_retail_acc, subject
658b26c7-fb7a-4a7b-9844-a8ed103035bf, tenant_id retail, role pos-staff.
Catalog product/category row counts were unchanged. Password remains in Keycloak.

Full npm run test:login:live passed all 11 checks: incorrect password rejection,
login, subject/issuer, user info, missing-token rejection, authenticated tenant DB
pull, database staff mapping, refresh, logout and rejection after logout.
Reran live Flutter AuthService test: passed login, token-storage reload, forced
refresh and logout. This supersedes the earlier pending-owner/DB status above.
Physical Android UI/Keystore verification is still separate and remains pending.
