# ADR-0006: prevent_destroy on non-recreatable resources only

- **Status:** Accepted
- **Date:** 2026-05-18
- **Last updated:** 2026-05-20 (editorial)
- **Relates to:** [ADR-0002: Terraform as IaC](0002-terraform-as-iac.md)
- **Relates to:** [ADR-0005: S3 raw bucket hardening](0005-s3-raw-bucket-hardening.md)

## Context

Terraform's `lifecycle { prevent_destroy = true }` blocks `terraform destroy` (and certain destructive `terraform apply` diffs) against a resource. It is useful as a guardrail on data the project cannot rebuild from code; it is counterproductive when applied indiscriminately, because every refactor that needs to recreate a resource then requires a manual lifecycle-edit + apply + revert dance.

[ADR-0002](0002-terraform-as-iac.md) introduces `prevent_destroy` as part of the Terraform discipline. This ADR specifies the rule for *which* resources get the guard, so the decision is explicit rather than ad-hoc.

## Decision

`prevent_destroy = true` is applied if and only if the resource is **non-recreatable** from source-of-truth contents plus the `.tf` definitions.

Two resources currently qualify:

- **`aws_s3_bucket.raw`** — holds the actual raw input files (OSM PBF / Overpass JSON / SRTM tiles). Destruction loses real data.
- **`snowflake_database.geodallion`** — destroying the database cascade-drops every schema, table, stage, file format, grant, and the storage-integration handshake. Even though the *data* in the warehouse is rebuildable from S3, the database object itself anchors many non-rebuildable side artefacts (grants, integration metadata).

Resources deliberately without the guard:

- **Snowflake tables, stages, views, file formats** — rebuilt from S3 contents and `.tf` definitions via `terraform apply` and `COPY INTO`.
- **IAM roles and policies, Glue jobs, Lambdas, Step Functions, API Gateway** — fully reconstructable from code; no embedded data.

## Consequences

### Positive

- The guard's signal stays strong: when `terraform destroy` is blocked, it indicates real data is at stake. No alert-fatigue from over-application.
- Lower-risk resources can be torn down and rebuilt freely during development.
- The mental model is a single rule: "rebuildable from current state + code?" If yes, no guard.

### Negative / Trade-offs

- An accidental destroy or a rename-as-destroy refactor in development could drop a Snowflake table that is expensive to recreate (large `COPY INTO` from S3). Mitigation: Snowflake `time-travel` (drop + `UNDROP` within the retention window) and a re-apply. Geodallion runs on Snowflake Standard Edition, where the window is 1 day — recovers same-day mistakes but not a multi-day gap. Enterprise Edition would extend the window up to 90 days.
- Adding a new data-tier resource requires explicit thought: does this need the guard? The rule makes the question routine, not automatic.

### Follow-ups / Out of scope

- Re-evaluate when introducing user-uploaded data or persisted analytics output that is not rebuildable from S3.
- Consider Object Lock (WORM) on the raw bucket if regulatory requirements rise; `prevent_destroy` is a Terraform-side guard but does not stop direct AWS-console deletion.
