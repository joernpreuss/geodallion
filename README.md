# Geodallion

Spatial scoring pipeline for datacenter siting on open infrastructure data.

> **Status: work in progress.** Active development through May 2026. Scaffold and decision records first; runnable end-to-end pipeline lands incrementally.

## What this is

A Medallion-pattern data pipeline that takes open spatial data (OpenStreetMap power infrastructure, SRTM terrain) and produces a map UI for exploring candidate datacenter sites. Scoring is multi-factor (grid proximity, terrain, residential distance) and multi-preset — Balanced, Hyperscaler, Edge, Green, Regulatory Compliant — rather than single-criterion optimization.

Initial geographic scope is **Regierungsbezirk Köln** (Germany, ~7,400 km²), with **NRW** as the next-step extension via the Geofabrik PBF.

## Stack

| Layer            | Technology                                         |
| ---------------- | -------------------------------------------------- |
| Object storage   | AWS S3 (Raw, Bronze)                               |
| Bronze transform | AWS Glue + Apache Sedona (Spark) → Parquet         |
| Warehouse        | Snowflake (RAW / BRONZE / SILVER / GOLD)           |
| Transforms       | dbt-snowflake (Silver / Gold)                      |
| Orchestration    | AWS Step Functions + Lambda                        |
| API              | FastAPI on Lambda + API Gateway                    |
| Frontend         | TypeScript + React + Leaflet on S3 + CloudFront    |
| IaC              | Terraform (AWS + Snowflake providers in one apply) |

## Architecture

Raw OpenStreetMap PBF / Overpass JSON → S3 (`raw/`) → Glue+Sedona transform → S3 (`bronze/`, typed Parquet) → Snowflake External Stage → Bronze tables → dbt Silver (geometry assembly, tag normalisation) → dbt Gold (scoring) → API → Map UI.

S3 stays the source-of-truth tier for raw and bronze (cheap, audit-friendly); Snowflake holds the queried subset (Silver + Gold).

## Architecture decisions

Load-bearing technical decisions are captured as Michael-Nygard-style ADRs in [docs/adr/](docs/adr/). See the [index](docs/adr/README.md) for the current list.

## Roadmap

- Bronze infra: hardened S3 raw bucket + Glue/Sedona PBF → typed Parquet (Terraform-managed)
- Warehouse: Snowflake RAW / BRONZE / SILVER / GOLD schemas, External Stage, `COPY INTO`
- Modeling: dbt Silver (geometry assembly, tag normalisation) + Gold (multi-preset scoring)
- Serving: FastAPI on Lambda + React / Leaflet SPA against generated OpenAPI
- Orchestration: Step Functions stitching fetch → Glue → Snowflake-ingest → dbt
- H3 hexagonal heatmap aggregation (stretch)

## Setup

Requires Python 3.13 and uv (<https://docs.astral.sh/uv/>).

```bash
uv sync
```

This resolves `pyproject.toml` + `uv.lock` into a local `.venv/`.

## Conventions

- Python 3.13, pinned via `requires-python = "==3.13.*"` and `uv.lock`
- ruff + pyright (standard mode); Pylance picks up the same `[tool.pyright]` config in VS Code

## License

Code is licensed under the [MIT License](LICENSE).

Data sources retain their respective upstream licenses:

- **OpenStreetMap data** — Open Database License (ODbL) — <https://www.openstreetmap.org/copyright>
- **SRTM elevation** — public domain (NASA) — <https://www2.jpl.nasa.gov/srtm/>
