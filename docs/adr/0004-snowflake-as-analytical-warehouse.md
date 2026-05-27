# ADR-0004: Snowflake as the analytical warehouse — PostGIS spike flip

- **Status:** Accepted
- **Date:** 2026-05-18

## Context

The Silver and Gold tiers need a SQL-queryable store with spatial-function support. Candidate-site scoring works on geometries: points for substations, polygons for residential clusters, distance and clustering primitives, hexagonal-grid aggregation. Four options were on the table:

- **PostgreSQL + PostGIS** — open-source, the reference for spatial SQL, comprehensive geometry types including raster.
- **BigQuery** — managed, strong spatial-function set, but the chosen cloud platform is AWS ([ADR-0003](0003-aws-as-cloud-platform.md)) and cross-cloud egress would add friction.
- **Amazon Redshift** — AWS-native (Redshift Serverless is the project-scale-friendly variant since 2022), but spatial-function maturity lags Snowflake and the External-Stage / `VARIANT` story for semi-structured Bronze ingest is stronger on Snowflake.
- **Snowflake** — managed, AWS-region-co-located, spatial-function support that is a strict subset of PostGIS but covers project needs.

PostGIS was the initial default early in capstone planning — it is the canonical answer for spatial SQL, and a docker-compose Postgres is trivial to spin up locally. A spatial-functionality spike in late April compared each option across five dimensions: spatial-function coverage, geometry types, index control, local-dev fit, and ops overhead. The spike result flipped the default to Snowflake.

| Aspect                         | PostGIS                                                              | Snowflake                                                       |
| ------------------------------ | -------------------------------------------------------------------- | --------------------------------------------------------------- |
| Spatial-function coverage      | Comprehensive (the reference)                                        | Subset — sufficient for centroid, distance, clustering, H3      |
| Geometry types                 | Point/Line/Polygon/Multi\*/Geometry/Geography/Raster                 | Geometry/Geography (no raster, limited topology)                |
| Index control                  | GiST / BRIN / SP-GiST, tunable                                       | Automatic clustering, no explicit spatial index                 |
| Local-dev fit                  | docker-compose trivial, offline-capable                              | Cloud-only, requires connectivity                               |
| Ops overhead                   | Self-managed, or managed via RDS / Aurora (with their cost overhead) | Fully managed                                                   |
| Storage / compute              | Coupled — one instance bundles both                                  | Decoupled — independent scaling, many warehouses on one dataset |
| Time-travel / zero-copy clones | Not native                                                           | Native                                                          |
| Pricing shape                  | Predictable per instance                                             | Per-query compute (warehouse-sized)                             |

The decisive factors were ops overhead and the time-travel / zero-copy-clone features for dbt incremental experimentation. The spatial-function gap was confirmed survivable for the project's use cases.

## Decision

**Snowflake** as the analytical warehouse for the Silver and Gold tiers. Schemas: `RAW` / `BRONZE` / `SILVER` / `GOLD`. Compute via a dedicated warehouse; storage integration with S3 (see [ADR-0002](0002-terraform-as-iac.md)) for the External Stage load path.

## Consequences

### Positive

- No Postgres-ops burden — no patching, no backup configuration, no extension upgrades to track.
- Single SQL engine for analytical and spatial transforms (Silver + Gold), reducing the surface area developers have to learn.
- Decoupled storage and compute — the warehouse (compute) scales independently of the S3-backed storage, can auto-suspend when idle, and several differently-sized warehouses can run against the same data without copying it. This separation is also what makes the time-travel and zero-copy clones below cheap to offer.
- Time-travel and zero-copy clones make dbt incremental-model experiments cheap and reversible.
- Spatial-function subset covers actual project needs — validated by the spike, not assumed.
- Snowflake-on-AWS in `eu-central-1` keeps data traffic in-region with the S3 source-of-truth tier.

### Negative / Trade-offs

- Spatial-function coverage is strictly less than PostGIS. No raster support means SRTM elevation analysis stays at the Bronze-Parquet tier; topology operations are limited.
- Compute-based pricing requires warehouse-sizing care — an oversized warehouse left running idles dollars.
- Snowflake-specific dialect — moderate but real learning cost for SQL developers.
- Local dev requires cloud connectivity. No offline iteration path.

### Follow-ups / Out of scope

- Cost alerting when monthly Snowflake spend rises past a threshold.
- Re-evaluation if a feature gap surfaces — for example, raster support needed for richer elevation analysis would require an external tool or a return to PostGIS for that subset.
- Watch Snowflake release notes for spatial-function additions; the subset gap is shrinking release-over-release.
