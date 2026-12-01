const fs = require('node:fs/promises');
const path = require('node:path');
const { Client } = require('pg');
require('dotenv').config({ path: path.resolve(__dirname, '../.env') });

async function main() {
  const url = new URL(process.env.DATABASE_URL);
  if (!['localhost', '127.0.0.1', '[::1]'].includes(url.hostname)) {
    throw new Error('This helper only migrates a local development database');
  }
  const client = new Client({ connectionString: url.toString(), connectionTimeoutMillis: 5000 });
  await client.connect();
  try {
    await client.query('BEGIN');
    await client.query("SET LOCAL lock_timeout = '5s'");
    await client.query("SET LOCAL statement_timeout = '30s'");
    await client.query('SET LOCAL search_path TO public');
    const counts = async () => (await client.query(`SELECT
      (SELECT count(*)::text FROM products) AS products,
      (SELECT count(*)::text FROM categories) AS categories`)).rows[0];
    const before = await counts();
    const sql = await fs.readFile(path.resolve(__dirname, '../migrations/02_add_tenant_id.sql'), 'utf8');
    await client.query(sql);
    const after = await counts();
    if (JSON.stringify(before) !== JSON.stringify(after)) {
      throw new Error('Row counts changed; rolling back');
    }
    await client.query('COMMIT');
    console.log(JSON.stringify({ migration: '02_add_tenant_id', applied: true,
      rowCountsUnchanged: true, products: after.products, categories: after.categories }, null, 2));
  } catch (error) {
    await client.query('ROLLBACK');
    throw error;
  } finally { await client.end(); }
}
main().catch(error => {
  // Avoid exposing connection strings or passwords in diagnostics.
  console.error(error.code ?? error.name);
  if (error.code === '42501') {
    console.error('Migration rolled back: use a local database role with ownership of the catalog tables.');
  }
  process.exitCode = 1;
});
