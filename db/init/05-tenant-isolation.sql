-- Phase 3: the customer wall, inside Postgres.
--
-- Every customer gets its own LOGIN role (created by scripts/onboard-customer.sh),
-- e.g. grafana_dnn. All of them are members of the group role grafana_tenant,
-- and Row-Level Security lets a member see only its own customer's rows,
-- whatever SQL it sends. Acme staff keep using grafana_reader, which sees all.
--
-- Safe to run more than once. On an existing database:
--   docker compose exec -T postgres psql -U postgres -d reporting -v ON_ERROR_STOP=1 < db/init/05-tenant-isolation.sql

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'grafana_tenant') THEN
        CREATE ROLE grafana_tenant NOLOGIN;
    END IF;
END $$;

-- Which login role belongs to which customer. Tenants cannot read this table.
CREATE TABLE IF NOT EXISTS tenant_role (
    role_name      name       PRIMARY KEY,
    customer_code  varchar(3) NOT NULL REFERENCES customer (code)
);
REVOKE ALL ON tenant_role FROM PUBLIC;

-- The customer of the role that opened the connection.
-- SECURITY DEFINER lets it read tenant_role on the tenant's behalf. Inside such a
-- function current_user is the function's OWNER, so it must use session_user.
CREATE OR REPLACE FUNCTION tenant_customer() RETURNS varchar
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path = public, pg_temp
AS $$
    SELECT customer_code FROM tenant_role WHERE role_name = session_user
$$;
REVOKE ALL ON FUNCTION tenant_customer() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION tenant_customer() TO grafana_tenant;

GRANT USAGE ON SCHEMA public TO grafana_tenant;
GRANT SELECT ON customer, province, dealer, product, delivery TO grafana_tenant;

-- RLS on every table that carries a customer. province is shared reference data.
-- "(SELECT tenant_customer())" is evaluated once per query, not once per row.
ALTER TABLE customer ENABLE ROW LEVEL SECURITY;
ALTER TABLE dealer   ENABLE ROW LEVEL SECURITY;
ALTER TABLE product  ENABLE ROW LEVEL SECURITY;
ALTER TABLE delivery ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS tenant_rows ON customer;
CREATE POLICY tenant_rows ON customer FOR SELECT TO grafana_tenant
    USING (code = (SELECT tenant_customer()));

DROP POLICY IF EXISTS tenant_rows ON dealer;
CREATE POLICY tenant_rows ON dealer FOR SELECT TO grafana_tenant
    USING (customer_code = (SELECT tenant_customer()));

DROP POLICY IF EXISTS tenant_rows ON product;
CREATE POLICY tenant_rows ON product FOR SELECT TO grafana_tenant
    USING (customer_code = (SELECT tenant_customer()));

DROP POLICY IF EXISTS tenant_rows ON delivery;
CREATE POLICY tenant_rows ON delivery FOR SELECT TO grafana_tenant
    USING (customer_code = (SELECT tenant_customer()));

-- Once RLS is on, a role with no matching policy sees NO rows. Acme staff
-- (the Main Org datasource) still read everything through this policy.
DROP POLICY IF EXISTS staff_all_rows ON customer;
CREATE POLICY staff_all_rows ON customer FOR SELECT TO grafana_reader USING (true);
DROP POLICY IF EXISTS staff_all_rows ON dealer;
CREATE POLICY staff_all_rows ON dealer   FOR SELECT TO grafana_reader USING (true);
DROP POLICY IF EXISTS staff_all_rows ON product;
CREATE POLICY staff_all_rows ON product  FOR SELECT TO grafana_reader USING (true);
DROP POLICY IF EXISTS staff_all_rows ON delivery;
CREATE POLICY staff_all_rows ON delivery FOR SELECT TO grafana_reader USING (true);
