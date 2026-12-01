import assert from 'node:assert/strict';
import { test } from 'node:test';
import { createServer } from 'node:http';
import Fastify from 'fastify';
// Import before configuring environment: reproduces the old import-order bug.
import { authRoutes } from '../src/routes/auth.js';

test('auth configuration resolves at request time; upstream outages are not expired sessions', async () => {
  let upstreamStatus = 200;
  let calls = 0;
  const provider = createServer(async (request, response) => {
    calls++;
    const chunks = [];
    for await (const chunk of request) chunks.push(chunk);
    const params = new URLSearchParams(Buffer.concat(chunks).toString());
    assert.equal(params.get('client_id'), 'retail-test-client');
    assert.equal(params.get('client_secret'), 'test-only-secret');
    response.writeHead(upstreamStatus, { 'Content-Type': 'application/json' });
    response.end(JSON.stringify(upstreamStatus === 200 ? {
      access_token: 'test-access', refresh_token: 'test-refresh', expires_in: 300,
    } : { error: 'temporarily_unavailable' }));
  });
  await new Promise<void>(resolve => provider.listen(0, '127.0.0.1', resolve));
  const address = provider.address();
  assert.ok(address && typeof address !== 'string');
  process.env.KEYCLOAK_URL = `http://127.0.0.1:${address.port}`;
  process.env.KEYCLOAK_CLIENT_ID = 'retail-test-client';
  process.env.KEYCLOAK_CLIENT_SECRET = 'test-only-secret';
  const app = Fastify();
  app.register(authRoutes);
  try {
    const login = await app.inject({ method: 'POST', url: '/api/v1/auth/login',
      payload: { store_code: 'retail', username: 'demo', password: 'test' } });
    assert.equal(login.statusCode, 200);
    assert.equal(login.json().access_token, 'test-access');
    const before = calls;
    const unsafeRealm = await app.inject({ method: 'POST', url: '/api/v1/auth/login',
      payload: { store_code: '../other', username: 'demo', password: 'test' } });
    assert.equal(unsafeRealm.statusCode, 400);
    assert.equal(calls, before);
    upstreamStatus = 503;
    const outage = await app.inject({ method: 'POST', url: '/api/v1/auth/refresh',
      payload: { store_code: 'retail', refresh_token: 'test-refresh' } });
    assert.equal(outage.statusCode, 503);
    upstreamStatus = 400;
    const invalid = await app.inject({ method: 'POST', url: '/api/v1/auth/refresh',
      payload: { store_code: 'retail', refresh_token: 'test-refresh' } });
    assert.equal(invalid.statusCode, 401);
  } finally {
    await app.close();
    await new Promise<void>((resolve, reject) => provider.close(error => error ? reject(error) : resolve()));
  }
});
