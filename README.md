# acme-reporting

[![ci](https://github.com/ffetih/acme-reporting/actions/workflows/ci.yml/badge.svg)](https://github.com/ffetih/acme-reporting/actions/workflows/ci.yml)

Multi-tenant Grafana reporting for **Acme**, a demo tenant of
[identity-provider](https://github.com/ffetih/identity-provider).

Acme sells dashboards to its own customers (**DNN Foods**, **NST Beverages**)
and to their dealers all over Türkiye. A dealer's username tells who they are:

```
DNN-34-0012
 │   │   └── dealer number in that city
 │   └────── licence-plate code of the province (34 = İstanbul)
 └────────── customer (tenant)
```

The repo starts from a setup that is common in real life, then fixes it step by step:

1. Grafana has its **own login**, separate from the SSO every other product uses.
2. All customers live in **one Grafana org**, kept apart only by folders and teams.
3. All customers share **one database and the same tables**, and Grafana reads
   them through **one database user that can see every row**.

Point 3 is the dangerous one. Hiding the data source page from Viewers does not
stop them from using it. Phase 1 proves that with a single `curl`.

## Three locks

```
Keycloak  → WHO you are         login, groups, attributes (customer, plate)
Grafana   → WHAT you can open   org per customer, folders, roles
Postgres  → WHAT data exists    one DB role per customer + Row-Level Security
```

## Roadmap

| Phase | What | Status |
|---|---|---|
| 1 | **As-is**: fake data, one org, folders + teams, local Grafana login, the leak demo | ✅ [guide](docs/phase-1-as-is.adoc) |
| 2 | **SSO**: Grafana as an OAuth client of identity-provider, `auto_login`, single logout | ✅ [guide](docs/phase-2-sso.adoc) |
| 3 | **Customer wall**: org per customer via `org_mapping`, datasource per org, one DB role per customer + RLS | ✅ [guide](docs/phase-3-customer-wall.adoc), [ADR-0001](docs/adr/0001-customer-isolation-in-postgres.adoc) |
| 4 | **Inside a customer**: folders per region, team sync job (Team Sync is Enterprise-only) | planned |
| 5 | **Dealer wall**: Spring Boot metrics API that filters by the dealer in the user's token | ✅ [guide](docs/phase-5-dealer-wall.adoc), [ADR-0002](docs/adr/0002-dealer-isolation-through-the-token.adoc) |
| 6 | k3d + Argo CD, docs site | planned |

## Run Phase 1 (WSL)

```bash
docker compose up -d              # Postgres 18 with fake data + Grafana 13.4 on :3300
./scripts/bootstrap-as-is.sh      # users, teams, folder permissions
./scripts/leak-demo.sh            # a DNN Viewer reads NST's numbers
```

Step-by-step guide with expected output: [docs/phase-1-as-is.adoc](docs/phase-1-as-is.adoc).

## Add SSO (Phase 2)

Needs identity-provider's k3d cluster with tenant `acme` onboarded.

```bash
export ACME_MANAGEMENT_SECRET=...   # tenant acme's management secret
./scripts/setup-sso.sh              # client, roles, users via the Tenant API; sets GRAFANA_SSO=true in .env
docker compose up -d grafana
```

Guide: [docs/phase-2-sso.adoc](docs/phase-2-sso.adoc).

## Customer wall (Phase 3)

```bash
# existing database only (new ones get it from db/init):
docker compose exec -T postgres psql -U postgres -d reporting -v ON_ERROR_STOP=1 < db/init/05-tenant-isolation.sql
./scripts/onboard-customer.sh DNN
./scripts/onboard-customer.sh NST
docker compose up -d grafana        # picks up the new org mapping
```

Guide: [docs/phase-3-customer-wall.adoc](docs/phase-3-customer-wall.adoc).

## Dealer wall (Phase 5)

```bash
docker compose up -d postgres       # picks up METRICS_API_DB_PASSWORD
docker compose exec postgres bash /docker-entrypoint-initdb.d/06-metrics-api.sh   # existing database only
(cd metrics-api && ./mvnw verify)   # unit tests + Testcontainers IT; the image uses this jar
docker compose up -d --build metrics-api grafana
./scripts/enable-dealer-wall.sh DNN
./scripts/enable-dealer-wall.sh NST
```

Guide: [docs/phase-5-dealer-wall.adoc](docs/phase-5-dealer-wall.adoc).

Fresh data (dates are relative to the day the DB was created):

```bash
docker compose down -v && docker compose up -d && ./scripts/bootstrap-as-is.sh
```

## Layout

```
db/init/        schema, 81 provinces, fake dealers and deliveries, Grafana DB user
grafana/        provisioning (datasource, folders) and dashboards
scripts/        bootstrap, SSO setup, customer onboarding, dealer wall, leak demo
metrics-api/    Spring Boot resource server: dealer metrics from the token (Phase 5)
docs/           phase guides and decisions
```
