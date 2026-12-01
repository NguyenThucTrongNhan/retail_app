const fs = require('node:fs/promises');
const path = require('node:path');
const { Client } = require('pg');
require('dotenv').config({ path: path.resolve(__dirname, '../.env') });

async function main() {
  const config = JSON.parse(await fs.readFile(path.resolve(__dirname, '../../.local/retail-dev.json'), 'utf8'));
  const base = 'http://127.0.0.1:18088/api/v1';
  const results = [];
  function check(name, condition) {
    results.push({ check: name, passed: Boolean(condition) });
    if (!condition) process.exitCode = 1;
  }
  async function post(endpoint, body) {
    return fetch(base + endpoint, { method: 'POST',
      headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body),
      signal: AbortSignal.timeout(15000) });
  }
  const credentials = { store_code: config.realm, username: config.username,
    password: process.env.RETAIL_DEMO_PASSWORD || 'nothing' };
  const bad = await post('/auth/login', { ...credentials, password: credentials.password + '-invalid' });
  check('incorrect password rejected', bad.status === 401);
  const login = await post('/auth/login', credentials);
  check('app login API', login.status === 200);
  if (!login.ok) { console.log(JSON.stringify(results, null, 2)); return; }
  const tokens = await login.json();
  const claims = JSON.parse(Buffer.from(tokens.access_token.split('.')[1], 'base64url').toString());
  check('token subject matches provisioned account', claims.sub === config.user_id);
  check('token issuer matches retail realm', claims.iss === `${config.keycloak_url}/realms/${config.realm}`);
  const headers = { Authorization: `Bearer ${tokens.access_token}` };
  const me = await fetch(base + '/auth/me', { headers });
  const user = await me.json();
  check('user info', me.status === 200 && user.sub === config.user_id && user.preferred_username === config.username);
  const unauthenticated = await fetch(base + '/sync/pull?since_version=0&limit=1');
  check('sync without token rejected', unauthenticated.status === 401);

  if (!process.argv.includes('--auth-only')) {
    const sync = await fetch(base + '/sync/pull?since_version=0&limit=1', { headers });
    check('real JWT verified and tenant-filtered DB pull', sync.status === 200);
    const db = new Client({ connectionString: process.env.DATABASE_URL, connectionTimeoutMillis: 3000 });
    try {
      await db.connect();
      const { rows } = await db.query('SELECT id, tenant_id, username FROM staff WHERE id=$1 AND tenant_id=$2',
        [config.user_id, config.tenant_id]);
      check('database staff mapping matches realm ID and token subject',
        rows.length === 1 && rows[0].username === config.username);
    } catch (_) { check('database staff mapping matches realm ID and token subject', false); }
    finally { await db.end(); }
  }
  const refreshed = await post('/auth/refresh', { store_code: config.realm, refresh_token: tokens.refresh_token });
  check('refresh through app auth API', refreshed.status === 200);
  const current = refreshed.ok ? await refreshed.json() : tokens;
  const logout = await post('/auth/logout', { store_code: config.realm, refresh_token: current.refresh_token });
  check('logout through app auth API', logout.status === 204);
  const revoked = await post('/auth/refresh', { store_code: config.realm, refresh_token: current.refresh_token });
  check('refresh after logout rejected', revoked.status === 401);
  console.log(JSON.stringify(results, null, 2));
}
main().catch(error => { console.error(error.code ?? error.name); process.exitCode = 1; });
