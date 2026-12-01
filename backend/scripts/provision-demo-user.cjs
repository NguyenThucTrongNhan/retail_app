const fs = require('node:fs/promises');
const path = require('node:path');
const { Client } = require('pg');
require('dotenv').config({ path: path.resolve(__dirname, '../../.local/db-owner.env') });
require('dotenv').config({ path: path.resolve(__dirname, '../.env') });

async function main() {
  const local = JSON.parse(await fs.readFile(path.resolve(__dirname, '../../.local/retail-dev.json'), 'utf8'));
  if (local.realm !== local.tenant_id) throw new Error('Realm name/ID mapping differs');
  const url = new URL(process.env.RETAIL_DB_OWNER_URL || process.env.DATABASE_URL);
  if (!['localhost', '127.0.0.1', '[::1]'].includes(url.hostname)) {
    throw new Error('Local development database required');
  }
  const db = new Client({ connectionString: url.toString(), connectionTimeoutMillis: 5000 });
  await db.connect();
  try {
    await db.query('BEGIN');
    await db.query("SET LOCAL lock_timeout = '5s'");
    await db.query("SET LOCAL statement_timeout = '30s'");
    await db.query('SET LOCAL search_path TO public');
    const before = (await db.query(`SELECT
      (SELECT count(*)::text FROM products) products,
      (SELECT count(*)::text FROM categories) categories`)).rows[0];
    const columns = (await db.query(`SELECT table_name FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name IN ('products','categories')
      AND column_name = 'tenant_id'`)).rows;
    if (columns.length !== 2) {
      await db.query(await fs.readFile(path.resolve(__dirname, '../migrations/02_add_tenant_id.sql'), 'utf8'));
    }
    const staffExists = (await db.query("SELECT to_regclass('public.staff') AS name")).rows[0].name;
    if (!staffExists) {
      await db.query(await fs.readFile(path.resolve(__dirname, '../migrations/03_staff.sql'), 'utf8'));
    }
    // Grant only the application's existing role access to the new identity map.
    const appUrl = new URL(process.env.DATABASE_URL);
    const appRole = decodeURIComponent(appUrl.username);
    const identifier = '"' + appRole.replaceAll('"', '""') + '"';
    const currentRole = (await db.query('SELECT current_user AS name')).rows[0].name;
    if (currentRole !== appRole) {
      await db.query(`GRANT SELECT, INSERT, UPDATE ON staff TO ${identifier}`);
    }
    const result = await db.query(`INSERT INTO staff (id, tenant_id, username, role)
      VALUES ($1, $2, $3, 'pos-staff')
      ON CONFLICT (id) DO UPDATE SET username = EXCLUDED.username, updated_at = NOW()
      WHERE staff.tenant_id = EXCLUDED.tenant_id
      RETURNING id, tenant_id, username, role`, [local.user_id, local.tenant_id, local.username]);
    if (result.rowCount !== 1) throw new Error('Existing subject belongs to a different tenant');
    const after = (await db.query(`SELECT
      (SELECT count(*)::text FROM products) products,
      (SELECT count(*)::text FROM categories) categories`)).rows[0];
    if (JSON.stringify(before) !== JSON.stringify(after)) throw new Error('Catalog row counts changed');
    await db.query('COMMIT');
    console.log(JSON.stringify({ staff: result.rows[0], catalogRowCountsUnchanged: true }, null, 2));
  } catch (error) {
    await db.query('ROLLBACK');
    if (error.code === '42501') {
      const { rows } = await db.query(`SELECT current_user AS connection_role,
        tablename, tableowner FROM pg_tables
        WHERE schemaname = 'public' AND tablename IN ('products','categories')`);
      console.error(JSON.stringify({ error: 'owner_connection_required', tables: rows }));
    } else { console.error(error.code ?? error.message); }
    process.exitCode = 1;
  } finally { await db.end(); }
}
main().catch(error => { console.error(error.code ?? error.message); process.exitCode = 1; });
