# ADR-0001: Python toolchain — 3.13 pinned, uv, ruff, pyright standard

- **Status:** Accepted
- **Date:** 2026-05-15

## Context

Geodallion runs Python in heterogeneous environments: local development, CI, AWS Lambda (FastAPI handlers), AWS Glue (PySpark + Sedona for the Bronze transform), and the dbt-snowflake adapter for in-warehouse transforms. Versions and dependencies that drift between these environments cause "works on my machine" bugs that are expensive to diagnose once they reach a warehouse-data pipeline.

Four toolchain choices have to be made together at scaffold time, because they all live in the same `pyproject.toml` and one influences the next:

- **Python version.** 3.13 vs. 3.12 vs. 3.11. Trade-off: newer typing/async features and longer support window vs. lag in some managed runtimes.
- **Package manager + lockfile.** uv vs. pip-tools vs. Poetry vs. hatch. The choice determines resolver speed, default pinning behaviour, and lockfile portability.
- **Format / lint / import-sort.** ruff (single tool, Rust) vs. the classic black + flake8 + isort trio. Trade-off: one tool / one config vs. three independent tools with longer track records.
- **Type checker.** Pylance (pyright) vs. mypy. Trade-off: speed + editor-native inference + low-friction default (Pylance is the VS Code default and stays out of the way at `standard` mode) vs. mypy's standardisation around the typing PEPs and broader plugin ecosystem.

These decisions are coupled enough — and small enough individually — that splitting them into four ADRs would obscure the actual rationale, which is "set up one reproducible Python project end-to-end."

## Decision

- **Python `==3.13.*`** pinned in `pyproject.toml` via `requires-python`.
- **uv** as the package manager. `uv.lock` is committed to the repository.
- **All dependencies pinned with `==`** (exact versions), including transitive overrides when needed for CVE response. Floating constraints (`>=`, `~=`) are explicitly avoided.
- **ruff** for formatting, linting, and import sorting. Rule selection `E`, `F`, `W`, `I`, `UP`, `B`. Line length 88.
- **Pylance / pyright** in `standard` mode for static type checking, configured in `pyproject.toml` (`[tool.pyright] typeCheckingMode = "standard"`) so editor and CLI agree.

## Consequences

### Positive

- Reproducible builds across local dev, CI, Lambda runtime, and Glue runtime. The same `uv.lock` resolves the same versions everywhere.
- Fast install path: uv resolves and installs in seconds, which keeps CI fast and makes iterating on a new dependency cheap.
- `==` pinning makes CVE response unambiguous: bump the pin to a fixed version, regenerate the lock, commit. No accidental version drift caused by widening a constraint.
- Type errors surface at edit time (editor + Pylance) and again in CI, before they reach a Lambda invocation or a dbt run.
- One tool — ruff — replaces three (black + flake8 + isort), removing two tool configs and two CI steps.
- The combined toolchain is small enough that a new contributor can read `pyproject.toml` end-to-end and understand the whole quality bar.

### Negative / Trade-offs

- `==` pinning can produce dependency conflicts when transitive dependencies disagree on a version. Each conflict has to be resolved explicitly (override, accept an older pin, or document the conflict) rather than auto-relaxed.
- `standard` mode is the editor-friendly default — it flags explicit type errors but does not require type annotations everywhere. Hidden `Any` propagation from untyped JSON / external-API boundaries goes uncaught; tightening to `strict` is a one-line change in `pyproject.toml` if a class of bugs starts slipping through.
- `uv.lock` is not pip-compatible. Other tools that expect `requirements.txt` need an explicit `uv export` step.
- Python 3.13 is recent enough that some managed runtimes lag. Deployment artefacts have to be explicit about runtime (Lambda runtime configured per function; Glue job version pinned in Terraform).

### Follow-ups / Out of scope

- Add a dependency-audit step (e.g. `pip-audit` against the exported requirements, or `uv audit` once stable) to CI for ongoing CVE surfacing.
- Consider pre-commit hooks running `ruff format`, `ruff check --fix`, and `pyright` to shift errors left.
- Revisit pyright vs. mypy if the ecosystem shifts — pyright currently leads on speed and inference; mypy leads on standardisation. The choice is reversible.
