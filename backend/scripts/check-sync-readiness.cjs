// Read-only local readiness check. No migrations, seeds or catalog writes.
const path = require('node:path');
const { Client } = require('pg');
require('dotenv').config({ path: path.resolve(__dirname, '../.env') });

async function health(url) {
  try {
    const response = await fetch(url, { signal: AbortSignal.timeout(3000) });
    return { url, status: response.status, ready: response.ok };
  } catch (error) {
    return { url, ready: false, error: error.cause?.code ?? error.name };
  }
}

async function main() {
  const report = { services: await Promise.all([
    health('http://127.0.0.1:8080/health'),
    health('http://127.0.0.1:8081/health'),
    health('http://127.0.0.1:9090/realms/master/.well-known/openid-configuration'),
  ]), database: { connected: false } };
  const client = new Client({
    connectionString: process.env.DATABASE_URL,
    connectionTimeoutMillis: 3000,
    statement_timeout: 3000,
  });
  try {
    await client.connect();
    // Enforce read-only transactions in addition to using SELECT-only queries.
    await client.query('BEGIN READ ONLY');
    const { rows } = await client.query(`SELECT table_name, column_name
      FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name IN ('products', 'categories')`);
    report.database = {
      connected: true,
      productsPresent: rows.some(r => r.table_name === 'products'),
      categoriesPresent: rows.some(r => r.table_name === 'categories'),
      productsTenantColumn: rows.some(r => r.table_name === 'products' && r.column_name === 'tenant_id'),
      categoriesTenantColumn: rows.some(r => r.table_name === 'categories' && r.column_name === 'tenant_id'),
    };
  } catch (error) {
    report.database.error = error.code ?? error.name;
  } finally {
    await client.query('ROLLBACK').catch(() => undefined);
    await client.end();
  }
  report.ready = report.services.every(s => s.ready) && report.database.connected
    && report.database.productsTenantColumn && report.database.categoriesTenantColumn;
  console.log(JSON.stringify(report, null, 2));
  if (!report.ready) process.exitCode = 1;
}
main().catch(error => { console.error(error.code ?? error.name); process.exitCode = 1; });
