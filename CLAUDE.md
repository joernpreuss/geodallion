# CLAUDE.md

Guidance for working in this repository.

## Project

Geodallion — a spatial scoring pipeline for datacenter siting on open infrastructure data (OpenStreetMap power infrastructure, SRTM terrain). Work in progress: the repo is scaffolded first and the runnable pipeline lands incrementally. See `README.md` for the intended stack and architecture.

Current scope is the **S3 raw infrastructure tier**, provisioned with Terraform. There is no Python application code yet — the repo is toolchain + infrastructure + architecture decision records.

## Python toolchain

Python 3.13, managed with uv. Dependencies are exact-pinned (`==`) and locked in `uv.lock`.

```bash
uv sync              # resolve pyproject.toml + uv.lock into .venv/
uv run ruff format   # format
uv run ruff check    # lint + import sort
uv run pyright       # type-check
```

- Python pinned via `requires-python = "==3.13.*"`; `uv.lock` is committed.
- Pin dependencies with `==` (no floating `>=` / `~=`); regenerate the lock on a bump.
- ruff: line length 88, rule selection `E`, `F`, `W`, `I`, `UP`, `B`.
- pyright in `standard` mode; config lives in `pyproject.toml` so editor (Pylance) and CLI agree.
- Rationale: `docs/adr/0001-python-toolchain.md`.

## Infrastructure (Terraform)

The live infrastructure is the hardened S3 raw bucket (`main.tf`, AWS provider, region defaults to `eu-central-1`). Hardening is specified in `docs/adr/0005-s3-raw-bucket-hardening.md`.

Saved-plan workflow (per `docs/adr/0002-terraform-as-iac.md`) — review the saved plan and apply *that exact plan*, never a bare `apply`:

```bash
terraform init
terraform fmt
terraform validate
# commit before plan, so the reviewed plan maps to a committed state
git add <files>
git commit -m "..."
terraform plan -out=tfplan
terraform apply tfplan
```

- Run `plan` / `apply` manually in a shell with AWS credentials in the environment (`AWS_PROFILE` or `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY`) and a `terraform.tfvars` setting `expected_aws_account_id` (template: `examples/terraform.tfvars.example`). The bucket precondition fails fast if the active profile resolves to a different account.
- `prevent_destroy` is set on non-recreatable data resources only (`docs/adr/0006-prevent-destroy-non-recreatable.md`); currently the raw bucket.
- Commit `.terraform.lock.hcl`. `*.tfvars` and `*.tfstate*` are gitignored; state is local-only for now.

## Architecture decisions

Load-bearing decisions are captured as Michael-Nygard-style ADRs in `docs/adr/` (see the index in `docs/adr/README.md`). When adding or changing one, follow the format and status lifecycle there: decision changes are made by superseding, editorial corrections in place.

## Shell commands

- Multiple commands in one Bash call: newline-separated by default, `&&` only for fail-fast (e.g. `mkdir foo && cd foo`); avoid `;`-chaining. Put each command and its `echo` label on its own line so the output is easy to read.
- Put a blank line between a command and an `echo` line; keep consecutive `echo` lines together (no blank line between them). For example:

  ```bash
  echo "=== ruff ==="

  uv run ruff check

  echo "exit: $?"
  echo "=== pyright ==="

  uv run pyright
  ```
