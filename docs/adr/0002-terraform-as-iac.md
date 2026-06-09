# ADR-0002: Terraform as IaC — AWS + Snowflake in one apply, saved-plan workflow

- **Status:** Accepted
- **Date:** 2026-05-18
- **Last updated:** 2026-05-20 (editorial)

## Context

Geodallion provisions infrastructure across two providers — AWS (S3, IAM, Glue, Lambda, API Gateway, Step Functions) and Snowflake (database, schemas, storage integration, external stage, file format). The two sides are coupled: Snowflake's `STORAGE INTEGRATION` needs the AWS IAM role's ARN, and that role's trust policy needs the Snowflake-side IAM user ARN plus an external-id that the storage integration generates. The handshake has to be set up symmetrically; if one side drifts, the load path breaks silently the next time the integration token rolls.

Four options were on the table:

- **AWS CloudFormation / CDK** — covers AWS only. The Snowflake half would have to be provisioned by hand or via a separate tool, breaking the atomicity of the handshake.
- **Pulumi** — multi-provider with general-purpose-language IaC. Smaller community for cloud-data infrastructure than Terraform, and recruiter-recognisability is lower for a portfolio project.
- **Click-ops in the AWS and Snowflake consoles** — not reproducible; every environment rebuild would replay manual console steps.
- **Terraform** — multi-provider in a single root module, declarative, large ecosystem.

Operational risk also matters: bare `terraform plan` followed by bare `terraform apply` allows drift between what was reviewed and what was applied — the world can change between the two commands, and the apply silently picks up the new diff. Data resources (the S3 bucket holding raw OSM / SRTM inputs, the Snowflake database holding all schemas) are not recreatable without re-ingest, so accidental destruction has to be guarded against explicitly.

## Decision

- **Terraform** as the single IaC tool for AWS + Snowflake.
- **Both providers in one root module** so the storage-integration handshake is wired in a single dependency graph — Terraform sequences the AWS-side IAM role and the Snowflake-side storage integration against each other from one plan, eliminating the manual copy-paste of ARN ↔ external-id between two consoles.
- **Saved-plan workflow** as the default for every change:

  ```bash
  terraform init   # first-time / after provider or module changes
  terraform fmt
  terraform validate
  git add <files> && git commit -m "..."
  terraform plan -out=tfplan
  terraform apply tfplan
  ```

  Reviewing a saved plan and then applying that exact plan binds review and apply to the same intent.

- **`prevent_destroy`** lifecycle policy on non-recreatable resources (S3 raw bucket, Snowflake database). The rule for *which* resources get the guard is spelled out in [ADR-0006](0006-prevent-destroy-non-recreatable.md).
- **`.terraform.lock.hcl`** committed — provider checksums pinned for reproducible installs across machines and CI. Mirrors the same reproducibility goal as the Python `uv.lock`.
- **State files (`*.tfstate`, `*.tfstate.*`)** gitignored — they contain account IDs and resource attributes that may include secret material.

## Consequences

### Positive

- The IAM-role / storage-integration handshake is wired in one dependency graph: Terraform sequences AWS-role creation and Snowflake-side storage-integration creation against each other from a single plan. The symmetric inputs (role ARN, external-id, Snowflake IAM-user ARN) never have to be copy-pasted between two consoles.
- Reviewing a saved plan and applying that exact plan eliminates the "world drifted between plan and apply" failure mode.
- `prevent_destroy = true` on non-recreatable resources (raw bucket, warehouse database) — see [ADR-0006](0006-prevent-destroy-non-recreatable.md).
- Provider-version reproducibility via `.terraform.lock.hcl` removes "works on my machine, fails in CI" surprises caused by provider upgrades.
- Industry-standard tool — readable by anyone who has worked with cloud infrastructure.

### Negative / Trade-offs

- Terraform is not transactional across providers. If a resource fails part-way through `apply`, earlier resources stay created — the operator either rolls forward (fix and re-apply) or `terraform destroy` the partial state. The single-root-module pattern reduces the *blast radius* of mistakes (one plan to review) but does not give all-or-nothing semantics.
- Two languages in the repo: HCL for infrastructure, Python for application code. Contributors comfortable only with one have a learning curve for the other.
- The Snowflake provider requires a programmatic-access token (PAT) in the shell environment. The token has a 60-day lifetime and has to be rotated. Because both providers live in one root module, the Snowflake provider must be authenticable even for AWS-only plans — an expired PAT blocks AWS-only changes until the token is renewed. CI for Snowflake-touching changes needs a separate path with the rotated secret.
- State files live somewhere. For now state is local-only — if the local state file is lost, every `prevent_destroy`-guarded resource has to be re-attached via `terraform import` before management resumes. A multi-operator setup would need a remote backend (S3 + DynamoDB lock), which is itself a chicken-and-egg bootstrap problem.
- HCL's expressiveness is limited compared to general-purpose languages — complex conditional logic gets awkward and is often better extracted into Python that emits HCL or generates inputs.

### Follow-ups / Out of scope

- Remote state backend (S3 + DynamoDB lock) once more than one operator touches the infrastructure.
- A separate apply path or admin role for Snowflake-only changes, so PAT rotation is decoupled from AWS-only changes.
- Module decomposition once the root module grows past roughly thirty resources.
