const path = require('node:path');
const { Client } = require('pg');
require('dotenv').config({ path: path.resolve(__dirname, '../.env') });
async function main() {
  const client = new Client({ connectionString: process.env.DATABASE_URL, connectionTimeoutMillis: 5000 });
  await client.connect();
  try {
    const identity = (await client.query(`SELECT current_database() AS database,
      current_user AS connection_role, r.rolsuper AS is_superuser,
      pg_get_userbyid(d.datdba) AS database_owner,
      pg_has_role(current_user, d.datdba, 'MEMBER') AS member_of_database_owner
      FROM pg_database d JOIN pg_roles r ON r.rolname = current_user
      WHERE d.datname = current_database()`)).rows;
    const objects = (await client.query(`SELECT n.nspname AS schema, c.relname AS object,
      c.relkind AS kind, pg_get_userbyid(c.relowner) AS owner,
      pg_has_role(current_user,c.relowner,'MEMBER') AS member_of_owner
      FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
      WHERE n.nspname='public' AND c.relkind IN ('r','S') ORDER BY c.relname`)).rows;
    const schemas = (await client.query(`SELECT nspname AS schema, pg_get_userbyid(nspowner) AS owner
      FROM pg_namespace WHERE nspname='public'`)).rows;
    console.log(JSON.stringify({ identity, objects, schemas }, null, 2));
  } finally { await client.end(); }
}
main().catch(error => { console.error(error.code ?? error.name); process.exitCode=1; });
