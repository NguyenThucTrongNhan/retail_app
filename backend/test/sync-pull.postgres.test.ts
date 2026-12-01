import assert from 'node:assert/strict';
import { test } from 'node:test';
import Fastify from 'fastify';
import { Client } from 'pg';
import dotenv from 'dotenv';
import { registerSyncPull } from '../src/routes/sync-pull.js';

dotenv.config();

// Every fixture is session-local. ROLLBACK and disconnect remove all fixtures;
// no public tables are seeded, updated, migrated, truncated, or deleted.
test('sync paging against PostgreSQL with isolated temporary fixtures', async () => {
  const client = new Client({
    connectionString: process.env.DATABASE_URL,
    connectionTimeoutMillis: 5000,
    statement_timeout: 10000,
  });
  await client.connect();
  const app = Fastify();
  try {
    await client.query('BEGIN');
    await client.query(`CREATE TEMP TABLE products (
      id UUID PRIMARY KEY, sku TEXT, name TEXT, category_id UUID,
      price NUMERIC(12,2), stock_quantity INT, barcode TEXT, image_url TEXT,
      version BIGINT, updated_at TIMESTAMPTZ DEFAULT NOW(),
      is_deleted BOOLEAN DEFAULT FALSE, tenant_id TEXT
    ) ON COMMIT DROP`);
    await client.query(`CREATE TEMP TABLE categories (
      id UUID PRIMARY KEY, name TEXT, updated_at TIMESTAMPTZ,
      is_deleted BOOLEAN DEFAULT FALSE, tenant_id TEXT
    ) ON COMMIT DROP`);
    // Pin all unqualified route queries to this connection's temporary schema.
    // A missing fixture table must fail rather than falling through to public.
    await client.query('SET LOCAL search_path TO pg_temp');
    await client.query(`INSERT INTO products
      (id, sku, name, price, stock_quantity, version, tenant_id, is_deleted)
      SELECT ('00000000-0000-0000-0000-' || lpad(i::text, 12, '0'))::uuid,
        'TEST-' || i, 'Fixture ' || i, 2.50, 8, i, 'sync-test-a', i = 5000
      FROM generate_series(1, 5001) AS i`);
    await client.query(`INSERT INTO products
      (id, sku, name, price, stock_quantity, version, tenant_id)
      VALUES ('99999999-0000-0000-0000-000000000001', 'OTHER', 'Other store',
        9.99, 1, 99999, 'sync-test-b')`);
    await client.query(`INSERT INTO categories (id, name, updated_at, tenant_id)
      VALUES ('10000000-0000-0000-0000-000000000001', 'Old',
        '2026-01-01T00:00:00Z', 'sync-test-a'),
      ('10000000-0000-0000-0000-000000000002', 'Recent',
        '2026-10-10T00:00:00Z', 'sync-test-a'),
      ('10000000-0000-0000-0000-000000000003', 'Other store',
        '2026-10-10T00:00:00Z', 'sync-test-b')`);
    app.decorate('requireAuth', async (req: any) => {
      req.user = { tenant_id: 'sync-test-a' };
    });
    app.decorate('pg', { query: client.query.bind(client) });
    registerSyncPull(app);

    const firstResponse = await app.inject('/api/v1/sync/pull?since_version=0');
    assert.equal(firstResponse.statusCode, 200);
    const first = firstResponse.json();
    assert.equal(first.has_more, true);
    assert.equal(first.latest_version, 5000);
    assert.equal(first.changes.products.updated.length, 4999);
    assert.deepEqual(first.changes.products.deleted_ids,
      ['00000000-0000-0000-0000-000000005000']);
    assert.equal(first.changes.categories.updated.length, 2);
    assert.ok(first.changes.products.updated.every((p: any) => p.sku !== 'OTHER'));

    const lastResponse = await app.inject(
      '/api/v1/sync/pull?since_version=5000&since_timestamp=2026-10-01T00%3A00%3A00Z');
    assert.equal(lastResponse.statusCode, 200);
    const last = lastResponse.json();
    assert.equal(last.latest_version, 5001);
    assert.equal(last.has_more, false);
    assert.equal(last.changes.products.updated.length, 1);
    assert.equal(last.changes.products.updated[0].sku, 'TEST-5001');
    assert.equal(last.changes.categories.updated.length, 1);
    assert.equal(last.changes.categories.updated[0].name, 'Recent');

    const empty = (await app.inject('/api/v1/sync/pull?since_version=5001')).json();
    assert.equal(empty.latest_version, 5001);
    assert.equal(empty.has_more, false);
    assert.deepEqual(empty.changes.products.updated, []);
  } finally {
    await app.close();
    try { await client.query('ROLLBACK'); }
    finally { await client.end(); }
  }
});
