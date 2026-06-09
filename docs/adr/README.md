# Architecture Decision Records — Geodallion

Lightweight ADRs in the Michael-Nygard style, capturing the architectural decisions for Geodallion.

## Format

Each ADR is a single Markdown file:

- **Filename**: `NNNN-short-slug.md` (4-digit zero-padded sequence + hyphenated slug)
- **Sections**: Title (`# ADR-NNNN: …`), Status, Date, Context, Decision, Consequences — Positive, Negative (or Trade-offs), Follow-ups (or Out of scope)
- **Header cross-references (optional)**: After Status and Date, the header may include `- **Relates to:** [ADR-NNNN: Title](NNNN-slug.md)` for non-supersede relationships (one bullet per related ADR). Use the short title (drop the em-dash subtitle when present) so the header stays scannable. Supersession is expressed via the Status lifecycle, not here.
- **Last-updated marker (on editorial edits)**: When an accepted ADR is edited in place, add `- **Last updated:** YYYY-MM-DD` to the header so a reader of the rendered file sees it was amended after acceptance (see Status lifecycle).
- **Length target**: ~1 page. If it grows past 2, the decision is probably two decisions.

## Status lifecycle

`Proposed` → `Accepted` → (`Superseded by ADR-NNNN` | `Deprecated`)

**Decision changes** require supersession — never edit a recorded decision or its rationale in place; write a new ADR and link both ways via the Status lifecycle.

**Editorial corrections** (typos, factual accuracy fixes, language clarification, scope refinements that do not change the decision itself) are allowed in place, recorded with a `- **Last updated:** YYYY-MM-DD` line in the ADR header, and detailed in the commit message. The boundary is the _substance_ of the decision: what was chosen, the reasoning that led to it, the trade-offs accepted. Edits that scope, clarify, or correct the description of that decision without changing the substance count as editorial; edits that change what would have been chosen or why need supersession.

## Index

| ADR                                                       | Title                                                                   | Status   |
| --------------------------------------------------------- | ----------------------------------------------------------------------- | -------- |
| [0001](0001-python-toolchain.md)                          | Python toolchain — 3.13 pinned, uv, ruff, pyright standard              | Accepted |
| [0002](0002-terraform-as-iac.md)                          | Terraform as IaC — AWS + Snowflake in one apply, saved-plan workflow    | Accepted |
| [0003](0003-aws-as-cloud-platform.md)                     | AWS as the cloud platform                                               | Accepted |
| [0004](0004-snowflake-as-analytical-warehouse.md)         | Snowflake as the analytical warehouse — PostGIS spike flip              | Accepted |
| [0005](0005-s3-raw-bucket-hardening.md)                   | S3 raw bucket hardening — secure defaults from day one                  | Accepted |
| [0006](0006-prevent-destroy-non-recreatable.md)           | prevent_destroy on non-recreatable resources only                       | Accepted |
| [0007](0007-external-stage-copy-into.md)                  | External stage + COPY INTO — S3 to Snowflake load via pull model        | Accepted |
| [0008](0008-glue-sedona-for-bronze-spatial-transforms.md) | Sedona on Glue for the Bronze spatial transform                         | Accepted |
| [0009](0009-in-aws-fetch-via-glue-python-shell.md)        | In-AWS fetch via Glue Python Shell — streaming multipart, no local disk | Accepted |
