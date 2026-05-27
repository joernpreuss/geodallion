# ADR-0005: S3 raw bucket hardening — secure defaults from day one

- **Status:** Accepted
- **Date:** 2026-05-18

## Context

The S3 bucket holding raw inputs (OpenStreetMap PBF dumps, Overpass JSON extracts, SRTM elevation tiles) is the source-of-truth for the entire pipeline. Misconfiguration is a leading source of public S3 leaks across the industry, and the cost of a misconfigured bucket scales with the project's footprint — small now, but the same Terraform module will be reused for Bronze (typed Parquet) and any future buckets the project adds.

The data in the raw bucket is *open* (OSM is ODbL, SRTM is public-domain), so confidentiality is not strictly required — but a uniform security baseline across all project buckets makes audit reasoning consistent and reduces the chance that a future "not-quite-open" bucket inherits weak defaults by drift.

Four AWS S3 settings are routinely missed in casual setups:

- **Server-side encryption** — newly created buckets default to SSE-S3 since January 2023, but configurations that pre-date that change may not set it explicitly.
- **Public access block** — four separate flags that have to be set together; partial coverage is the common mistake.
- **TLS-only access** — not on by default; requires an explicit bucket policy.
- **ACLs** — AWS now recommends disabling them entirely (`BucketOwnerEnforced`); legacy configurations still rely on them.

## Decision

The raw bucket is created with four hardening defaults plus three operational defaults in Terraform.

**Hardening defaults:**

1. **Server-side encryption (SSE-S3)** as the default encryption configuration. No KMS overhead, no per-request KMS fees.
2. **Public access block** with all four flags on: `BlockPublicAcls`, `IgnorePublicAcls`, `BlockPublicPolicy`, `RestrictPublicBuckets`.
3. **TLS-only bucket policy** — denies any request where `aws:SecureTransport = false`. Catches misconfigured clients that would otherwise leak traffic in plaintext.
4. **Bucket ownership control** set to `BucketOwnerEnforced` — disables ACLs entirely. Aligns with AWS's recommended default for new buckets and pre-empts the ACL deprecation path.

**Operational defaults:**

5. **Versioning enabled** — every write creates a new object version; previous versions are retained, giving a recovery window for accidental overwrites or deletions of raw inputs.
6. **Lifecycle rule** with two parts: noncurrent-version expiration at 30 days (bounded storage cost for the recovery window — without this, retained versions would accumulate indefinitely) and `expired_object_delete_marker = true` (cleans up orphan delete-markers, which would otherwise linger after their underlying versions expire).
7. **Abort incomplete multipart uploads after 7 days.** Multipart uploads that never call `CompleteMultipartUpload` (interrupted clients, killed Lambdas mid-stream, network failures) leave staged parts that bill at standard storage rates without being visible in the normal object listing. The lifecycle rule cleans them up at the upload level rather than the object level — defensive against silent cost accumulation.

In addition, `lifecycle { prevent_destroy = true }` is applied to the bucket itself; see [ADR-0006](0006-prevent-destroy-non-recreatable.md).

## Consequences

### Positive

- ACL-disabled is the AWS-recommended default for new buckets — `BucketOwnerEnforced` aligns with that default; not adopting it now would require a future migration if AWS ever tightens further.
- TLS-only blocks any tooling misconfigured to call S3 in plaintext (rare but possible, particularly in legacy SDK paths).
- SSE-S3 meets compliance baselines without per-key management overhead.
- A single Terraform module pattern can be reused for Bronze and any future buckets — uniform defaults reduce audit-cognition cost.
- Versioning + 30-day noncurrent expiration gives a recovery window for accidental overwrites without unbounded storage growth.

### Negative / Trade-offs

- **SSE-KMS would give richer audit** — per-key rotation control, cross-account-access audit via CloudTrail, key-policy as a separate authorisation surface. Chose SSE-S3 because the data is open and the KMS costs (per-key monthly fee + per-request fees) are not justified for this footprint.
- The TLS-only policy has to be merged carefully when adding cross-account access later — the policy must extend, not replace, the deny-on-no-TLS rule.
- Versioning means `DeleteObject` creates a delete-marker rather than a hard-delete. Anyone working directly with the bucket has to expect delete-markers in listings; the lifecycle rule cleans them up once their underlying versions are gone (via `expired_object_delete_marker = true`).

### Follow-ups / Out of scope

- Bronze bucket (typed Parquet) inherits the same hardening defaults via the same module pattern.
- SSE-KMS path becomes attractive once data classification rises — for example if internal logs or user-uploaded content are added to project buckets.
- Object Lock (WORM) as a compliance-level-up if the project ever touches regulated data.
