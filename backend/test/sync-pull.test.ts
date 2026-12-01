import assert from 'node:assert/strict';
import { test } from 'node:test';
import Fastify from 'fastify';
import jwtAuthPlugin from '../src/plugins/jwt-auth.js';
import { registerSyncPull } from '../src/routes/sync-pull.js';

async function appFor(products: any[], categories: any[] = []) {
  const app = Fastify();
  const calls: { sql: string; params: any[] }[] = [];
  app.decorate('requireAuth', async (req: any) => {
    req.user = { tenant_id: 'store-a' };
  });
  app.decorate('pg', {
    async query(sql: string, params: any[]) {
      calls.push({ sql, params });
      if (sql.includes('FROM categories')) return { rows: categories };
      return { rows: products.filter(p => Number(p.version) > params[1]).slice(0, params[2]) };
    },
  });
  registerSyncPull(app);
  await app.ready();
  return { app, calls };
}

test('5001 products page without skipping the last item', async () => {
  const products = Array.from({ length: 5001 }, (_, i) => ({
    id: `p-${i + 1}`, version: String(i + 1), is_deleted: false,
  }));
  const { app, calls } = await appFor(products);
  try {
    const first = (await app.inject('/api/v1/sync/pull?since_version=0')).json();
    assert.equal(first.changes.products.updated.length, 5000);
    assert.equal(first.latest_version, 5000);
    assert.equal(first.has_more, true);
    const last = (await app.inject(`/api/v1/sync/pull?since_version=${first.latest_version}`)).json();
    assert.equal(last.changes.products.updated[0].id, 'p-5001');
    assert.equal(last.latest_version, 5001);
    assert.equal(last.has_more, false);
    assert.ok(calls.every(c => c.params[0] === 'store-a'));
    assert.ok(calls.every(c => c.sql.includes('tenant_id = $1')));
  } finally { await app.close(); }
});

test('exact page size has no more pages; tombstones advance the cursor', async () => {
  const { app } = await appFor([
    { id: 'deleted', version: '9', is_deleted: true },
    { id: 'live', version: '12', is_deleted: false },
  ]);
  try {
    const first = (await app.inject('/api/v1/sync/pull?limit=1')).json();
    assert.deepEqual(first.changes.products.updated, []);
    assert.deepEqual(first.changes.products.deleted_ids, ['deleted']);
    assert.equal(first.latest_version, 9);
    assert.equal(first.has_more, true);
    const last = (await app.inject('/api/v1/sync/pull?since_version=9&limit=1')).json();
    assert.equal(last.latest_version, 12);
    assert.equal(last.has_more, false);
  } finally { await app.close(); }
});

test('empty page preserves the checkpoint and includes category changes', async () => {
  const { app } = await appFor([], [
    { id: 'category', is_deleted: false }, { id: 'removed', is_deleted: true },
  ]);
  try {
    const result = (await app.inject('/api/v1/sync/pull?since_version=42')).json();
    assert.equal(result.latest_version, 42);
    assert.equal(result.has_more, false);
    assert.equal(result.changes.categories.updated[0].id, 'category');
    assert.deepEqual(result.changes.categories.deleted_ids, ['removed']);
  } finally { await app.close(); }
});

test('reject invalid checkpoints, timestamps and page sizes before querying', async () => {
  const { app, calls } = await appFor([]);
  try {
    for (const query of ['since_version=-1', 'since_version=abc', 'limit=0',
      'limit=1.5', 'limit=NaN', 'since_timestamp=invalid', 'since_version=9007199254740992']) {
      assert.equal((await app.inject(`/api/v1/sync/pull?${query}`)).statusCode, 400, query);
    }
    assert.equal(calls.length, 0);
  } finally { await app.close(); }
});

test('database failure does not return a successful checkpoint', async () => {
  const app = Fastify();
  app.decorate('requireAuth', async (req: any) => { req.user = { tenant_id: 'store-a' }; });
  app.decorate('pg', { async query() { throw new Error('offline'); } });
  registerSyncPull(app);
  try { assert.equal((await app.inject('/api/v1/sync/pull')).statusCode, 500); }
  finally { await app.close(); }
});


test('auth hook is available after asynchronous plugin registration', async () => {
  const app = Fastify();
  app.register(jwtAuthPlugin);
  // Like server.ts, routes are declared before Fastify boots its plugins.
  registerSyncPull(app);
  try {
    const response = await app.inject('/api/v1/sync/pull');
    assert.equal(response.statusCode, 401);
    assert.equal(response.json().error, 'Missing Bearer token');
  } finally { await app.close(); }
});
