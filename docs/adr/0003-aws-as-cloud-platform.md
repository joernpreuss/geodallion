# ADR-0003: AWS as the cloud platform

- **Status:** Accepted
- **Date:** 2026-05-18
- **Last updated:** 2026-05-20 (editorial)

## Context

Geodallion is built on a cloud platform from day one. The pipeline requires object storage (raw and bronze tiers), serverless compute for transforms (PySpark workloads, Lambda functions), managed orchestration (a multi-step ETL DAG), an HTTPS API layer, and IAM that spans compute-to-storage and compute-to-warehouse boundaries. This is enough surface area that the choice of platform shapes every downstream service decision — object storage, serverless PySpark, orchestration, and so on.

Three viable cloud platforms:

- **AWS** — broadest service catalogue for the data-engineering domain (S3, Glue, Lambda, Step Functions, API Gateway, IAM), strong recruiter recognition, mature Snowflake partnership across regions including `eu-central-1`.
- **GCP** — BigQuery and Dataflow are first-class for data work, but Snowflake-on-GCP is less mature in EU regions, and "GCP + Snowflake" is a less common combination in the data-engineering hiring market than "AWS + Snowflake".
- **Azure** — Synapse is competitive, but the surrounding data-engineering ecosystem (community examples, Snowflake-tooling integrations) is narrower than AWS.

## Decision

**AWS** as the cloud platform for all infrastructure-side services. Snowflake (see [ADR-0004](0004-snowflake-as-analytical-warehouse.md)) sits on top of AWS via its Storage Integration with S3.

Concretely: S3 for storage, the Glue family for batch compute (PySpark transforms and Python jobs), Lambda for request-path code, Step Functions for orchestration, API Gateway for HTTP, IAM for cross-service authorisation. The specific service picks within these families (e.g. Glue Python Shell vs. Lambda for fetch) are dedicated decisions in their own ADRs. Region: `eu-central-1` (Frankfurt) — closest to the data subject (German / EU OpenStreetMap data) and aligned with Snowflake-on-AWS region availability.

## Consequences

### Positive

- The broadest data-engineering service catalogue means most pipeline components ship as a managed service rather than as code to write.
- Snowflake-on-AWS in `eu-central-1` is mature: Storage Integration, External Stages, and `COPY INTO` all work without surprises, with traffic staying inside the AWS region.
- Strong portfolio signal — "AWS + Snowflake + dbt" is the most recognisable stack in the data-engineering hiring market.
- IAM is a single authorisation model across all services; no per-service auth model to learn separately.

### Negative / Trade-offs

- **Vendor lock-in** — compute and orchestration are the AWS-specific layers (IAM policies, Glue job definitions, Step Functions state language, API Gateway OpenAPI extensions). S3 is the most portable layer (S3-API-compatible alternatives exist: MinIO, R2, B2). Migration cost would be moderate but non-trivial.
- AWS pricing is opaque at scale, particularly for data egress and inter-region traffic. Service-sprawl can hide costs without explicit dashboarding.
- A smaller "first-class data warehouse" story than GCP (BigQuery is GCP-native); the project deliberately offloads the warehouse to Snowflake rather than picking Amazon Redshift, reducing AWS's value proposition somewhat.
- Console-discoverability is uneven — the Glue and Step Functions UX is less polished than the EC2 / S3 console paths.

### Follow-ups / Out of scope

- Cost dashboarding once monthly spend rises past a threshold.
- Multi-region considerations if the project expands beyond `eu-central-1`.
- Reserved-capacity pricing for Snowflake compute or Glue once usage patterns stabilise.
