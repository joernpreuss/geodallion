# ADR-0008: Sedona on Glue for the Bronze spatial transform

- **Status:** Accepted
- **Date:** 2026-05-19
- **Last updated:** 2026-05-20 (editorial)
- **Relates to:** [ADR-0003: AWS as the cloud platform](0003-aws-as-cloud-platform.md)
- **Relates to:** [ADR-0007: External stage + COPY INTO](0007-external-stage-copy-into.md)
- **Relates to:** [ADR-0009: In-AWS fetch via Glue Python Shell](0009-in-aws-fetch-via-glue-python-shell.md)

## Context

The Bronze layer transforms raw OpenStreetMap PBF (Geofabrik snapshots, ~100M elements for NRW, ~5× that for all of Germany) into typed Parquet that Snowflake loads via External Stage and `COPY INTO` (see [ADR-0007](0007-external-stage-copy-into.md)). The transform has to do four things together: read the OSM PBF binary format, filter spatially-typed features, reproject geometries between coordinate reference systems, and write Parquet with the geometry serialized in a form Snowflake can ingest as `GEOGRAPHY`.

The load-bearing question is **what spatial engine** runs on top of Spark. Two coupled sub-questions follow: **what Spark compute container** hosts it, and **what dev shape** the job takes during build.

Spatial engine candidates:

- **Apache Sedona on Spark** — first-class `ST_*` functions, raster + vector both in scope, native shapefile / GeoPackage / GeoTIFF readers, CRS reprojection via `ST_Transform`. Industry-standard "GIS on Spark" stack.
- **Native Spark + custom UDFs** — pull in `shapely` / `pyproj` / `osmium` as Python UDFs. Workable for trivial cases; quickly becomes a maintenance burden as the spatial surface grows (every new operation is another UDF + serialisation cost).
- **A non-Spark engine entirely** — DuckDB-spatial, PostGIS as a transform layer, Sedona-on-Flink. All viable for batch transforms but introduce a second processing engine alongside Spark, and the load model (External Stage + `COPY INTO`) already assumes the upstream writes Parquet to S3.

Compute container candidates:

- **AWS Glue (Spark mode)** — managed Spark, autoscaling, S3-native, IAM-integrated. Same runtime serves notebook and headless-job forms, so dev artefacts lift to production without a Spark-version change.
- **AWS EMR (with Sedona)** — production-grade Spark cluster. Provision / pay / tear down per workload; per-cluster setup cost dominates the iteration loop in early build.
- **Local Spark on a developer laptop** — fastest iteration loop, but the multi-GB PBFs plus Sedona's dependency footprint exceed comfortable laptop memory once the study area expands past metro scale.

Dev-shape candidates (on Glue):

- **Glue Notebook (interactive)** — Sedona JARs configurable per session, REPL-style iteration. Notebook is a dev artefact, not deployable.
- **Glue Job (`glueetl`, headless)** — same Glue runtime, scheduled via Step Functions or EventBridge, callable with arguments. Production form.

## Decision

Use **Apache Sedona on AWS Glue (Spark mode)** for the Bronze spatial transform. Sedona is the load-bearing decision — it makes spatial-aware Spark a first-class capability rather than a UDF patchwork. Glue is the secondary decision — a managed Spark container that lifts the same code from notebook to scheduled job without a runtime change.

Sedona is wired into the Glue Spark session via JARs staged in S3 (referenced through `--extra-jars` / `--conf` in the Glue job arguments) plus `apache-sedona` and `geopandas` declared in `--additional-python-modules`. Both Python pins follow the project's `==`-pinning rule.

Dev shape is **Glue Notebook for build-time exploration** (REPL on the same runtime, fast iteration on schema inference, partitioning, OOM tuning) and **Glue ETL Job (`glueetl`) for the production shape** (Terraform-managed, callable from Step Functions via `glue:startJobRun`, sized at G.1X × 2 by default). Notebook code lifts into the Job by extracting the cell sequence — no Spark-version change, no Sedona JAR re-wiring.

The production Job declares the Bronze output schema as an explicit Spark `StructType` — typed columns for the tag values extracted from `tags`, and the `geom` column serialized to **WKB** binary (Sedona `ST_AsBinary`) so it lands as `BINARY` in the Parquet schema. Snowflake `COPY INTO` from Parquet cannot map `BINARY` directly into a `GEOGRAPHY` column (the Parquet-into-`GEOGRAPHY` path needs an explicit `COPY` transform, which is incompatible with `MATCH_BY_COLUMN_NAME`); so the Bronze table holds the WKB as `BINARY`, and **dbt converts it to `GEOGRAPHY` via `TO_GEOGRAPHY(...)` in the Silver model**. The Snowflake Parquet file format must set `BINARY_AS_TEXT = FALSE` (or enable `USE_VECTORIZED_SCANNER = TRUE`) so the WKB bytes load as raw binary rather than UTF-8 text — the file-format default is `TRUE` and would silently corrupt the load. Schema inference is reserved for build-time exploration in the notebook.

## Consequences

### Positive

- **One spatial vocabulary across the warehouse stack.** Sedona's `ST_*` functions in Bronze mirror Snowflake's `ST_*` functions in Silver and Gold — the same predicate (`ST_Intersects`, `ST_Distance`, `ST_Transform`) appears in both engines, which keeps the mental model uniform across the Medallion layers.
- **Raster + vector in one engine.** Sedona reads GeoTIFFs (`RS_FromGeoTiff`, `RS_Value`) alongside vector formats. This matters once elevation / slope sampling joins the pipeline — no need to bolt on a second raster stack.
- **CRS reprojection is native.** Source data routinely arrives in projected CRS (German ETRS89 / UTM 32N for federal datasets, Web Mercator for many GIS exports). `ST_Transform(geom, 'EPSG:4326')` happens inside the same Spark job that does the read.
- **Managed Spark removes operational surface.** No cluster lifecycle, no Spark-version skew between dev and prod, autoscaling handled by Glue, pay only for active DPU.
- **Notebook → Job is a well-trodden migration.** Same Glue runtime, same Sedona JARs, same IAM role; the conversion is "extract Python from cells, parameterise inputs/outputs, declare in Terraform". No second proof of concept needed.

### Negative / Trade-offs

- **Sedona JAR + classpath is a setup tax.** First-time wiring requires lining up Sedona, GeoTools, JTS, and the Spark version that Glue runs. Once the JAR set is staged in S3 the friction is gone, but the initial spike is non-trivial.
- **Python wrapper hard-imports `geopandas` for shapefile reading.** Even when the Spark code path does not touch the GeoPandas API, the import resolves eagerly; `geopandas` has to be in `--additional-python-modules` or the job fails at session start. Discovered the hard way during the LANUV Wasserschutzgebiete ingest.
- **Notebook is a dev artefact, not deployable.** State lives in cell order; reproducing a clean run requires "restart kernel + run all". Acceptable for build-time exploration, not acceptable for production — which is why the production form is the headless Job, not the Notebook.
- **Glue DPU billing has a minimum.** Sub-minute jobs still bill the minimum DPU-minute; small-data tests are wasteful on Glue Spark. Tiny one-shot fetches use a different shape — Glue Python Shell at 0.0625 DPU — to avoid that floor (see [ADR-0009](0009-in-aws-fetch-via-glue-python-shell.md)).

### Follow-ups / Out of scope

- **EMR-on-EKS** as a future Spark host if Glue's pricing model ever becomes a bottleneck at scale. The Sedona side of the decision does not change; only the container does.
- **Sedona-on-Flink** for a streaming variant of the same transform — would be the natural escape hatch if a near-real-time OSM diff stream replaced the batch PBF snapshots.
- **dbt-style tests on Parquet output** before Snowflake load — currently the warehouse layer (dbt-snowflake) tests after `COPY INTO`. A pre-load test pass on Parquet would add a contract layer but is out of scope for this iteration.
