-- One-time repair: run as a PostgreSQL superuser in the retail_store database.
-- Application connection URLs stay on shop_admin. No data is moved or reseeded.
-- Only named retail objects are changed; no cluster-wide REASSIGN OWNED is used.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
DO $repair$
DECLARE
    products_before BIGINT;
    categories_before BIGINT;
BEGIN
    IF current_database() <> 'retail_store' THEN
        RAISE EXCEPTION 'Connect to retail_store before running this repair';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'shop_admin') THEN
        RAISE EXCEPTION 'Required application role shop_admin does not exist';
    END IF;
    IF (SELECT pg_get_userbyid(datdba) FROM pg_database
        WHERE datname = current_database()) <> 'shop_admin' THEN
        RAISE EXCEPTION 'Unexpected database owner; inspect ownership before proceeding';
    END IF;
    SELECT count(*) INTO products_before FROM public.products;
    SELECT count(*) INTO categories_before FROM public.categories;

    ALTER TABLE public.products OWNER TO shop_admin;
    ALTER TABLE public.categories OWNER TO shop_admin;
    ALTER SEQUENCE public.product_change_seq OWNER TO shop_admin;
    IF to_regprocedure('public.update_product_sync_metadata()') IS NOT NULL THEN
        ALTER FUNCTION public.update_product_sync_metadata() OWNER TO shop_admin;
    END IF;
    IF to_regclass('public.staff') IS NOT NULL THEN
        ALTER TABLE public.staff OWNER TO shop_admin;
    END IF;

    IF products_before <> (SELECT count(*) FROM public.products)
       OR categories_before <> (SELECT count(*) FROM public.categories) THEN
        RAISE EXCEPTION 'Catalog row counts changed; rolling back ownership repair';
    END IF;
END;
$repair$;
COMMIT;

SELECT current_database() AS database, n.nspname AS schema,
       c.relname AS object, pg_get_userbyid(c.relowner) AS owner
FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname='public' AND c.relname IN
    ('products','categories','product_change_seq','staff')
ORDER BY c.relname;
