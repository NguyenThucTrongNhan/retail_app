-- Application-side identity mapping. Passwords remain exclusively in Keycloak.
-- id is the verified Keycloak subject; tenant_id is the Keycloak realm ID.
CREATE TABLE IF NOT EXISTS staff (
    id UUID PRIMARY KEY,
    tenant_id VARCHAR(50) NOT NULL,
    username VARCHAR(100) NOT NULL,
    role VARCHAR(50) NOT NULL DEFAULT 'pos-staff',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (tenant_id, username)
);
CREATE INDEX IF NOT EXISTS idx_staff_tenant ON staff (tenant_id);
