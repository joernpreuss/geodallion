# ADR-0001: Python toolchain — 3.13 pinned, uv, ruff, pyright standard

- **Status:** Accepted
- **Date:** 2026-05-15
- **Last updated:** 2026-05-18 (editorial)

## Context

Geodallion runs Python in heterogeneous environments: local development, CI, AWS Lambda (FastAPI handlers), AWS Glue (PySpark + Sedona for the Bronze transform), and the dbt-snowflake adapter for in-warehouse transforms. Versions and dependencies that drift between these environments cause "works on my machine" bugs that are expensive to diagnose once they reach a warehouse-data pipeline.

Four toolchain choices have to be made together at scaffold time, because they all live in the same `pyproject.toml` and one influences the next:

- **Python version.** 3.13 vs. 3.12 vs. 3.11. Trade-off: newer typing/async features and longer support window vs. lag in some managed runtimes.
- **Package manager + lockfile.** uv vs. pip-tools vs. Poetry vs. hatch. The choice determines resolver speed, default pinning behaviour, and lockfile portability.
- **Format / lint / import-sort.** ruff (single tool, Rust) vs. the classic black + flake8 + isort trio. Trade-off: one tool / one config vs. three independent tools with longer track records.
- **Type checker.** Pylance (pyright) vs. mypy. Trade-off: speed + editor-native inference + VS Code default (doesn't over-flag at `standard` mode) vs. mypy's standardisation around the typing PEPs and broader plugin ecosystem.

These decisions are coupled enough — and small enough individually — that splitting them into four ADRs would obscure the actual rationale, which is "set up one reproducible Python project end-to-end."

## Decision

- **Python `==3.13.*`** pinned in `pyproject.toml` via `requires-python` for the project-managed runtimes (API + Lambda handlers + dbt runner + CI + local dev). AWS Glue runtimes use AWS-pinned Python versions (currently 3.11 for Glue Spark and 3.9 for Glue Python Shell) — versioned via the Glue job definition rather than `uv.lock`, with dependencies pinned via `--additional-python-modules` job arguments.
- **uv** as the package manager. `uv.lock` is committed to the repository.
- **All dependencies pinned with `==`** (exact versions), including transitive overrides when needed for CVE response. Floating constraints (`>=`, `~=`) are explicitly avoided.
- **ruff** for formatting, linting, and import sorting. Rule selection `E`, `F`, `W`, `I`, `UP`, `B` — a minimal common set (errors / unused / whitespace / imports / pyupgrade / bugbear). Security scanning is delegated to `pip-audit` against the lockfile, not to a ruff ruleset; naming (`N`) and simplification (`SIM`) rules stay out for now. Line length 88.
- **pyright** in `standard` mode as the static type checker — `pyright` is the standalone CLI, **Pylance** (the VS Code extension) bundles the same pyright engine with extra type stubs and editor-side features. Configured in `pyproject.toml` (`[tool.pyright] typeCheckingMode = "standard"`); both read the block, so minor diagnostic divergences between editor and CLI are possible.

## Consequences

### Positive

- Reproducible builds across the project-managed Python 3.13 runtimes — local dev, CI, Lambda runtime, dbt runner — all resolved by the same `uv.lock`. Glue Spark and Glue Python Shell run on AWS-managed Python versions and pin their dependencies via job arguments.
- Fast install path: uv resolves and installs in seconds, which keeps CI fast and makes iterating on a new dependency cheap.
- `==` pinning makes CVE response unambiguous: bump the pin to a fixed version, regenerate the lock, commit. No accidental version drift caused by widening a constraint.
- Type errors surface at edit time (editor + Pylance) and again in CI, before they reach a Lambda invocation or a dbt run.
- One tool — ruff — replaces three (black + flake8 + isort), removing two tool configs and two CI steps.
- The combined toolchain is small enough that a new contributor can read `pyproject.toml` end-to-end and understand the whole quality bar.

### Negative / Trade-offs

- `==` pinning can produce dependency conflicts when transitive dependencies disagree on a version. Each conflict has to be resolved explicitly (override, accept an older pin, or document the conflict) rather than auto-relaxed.
- `standard` mode is the editor-friendly default — it flags explicit type errors but does not require type annotations everywhere. Hidden `Any` propagation from untyped JSON / external-API boundaries goes uncaught; tightening to `strict` is a one-line change in `pyproject.toml` if a class of bugs starts slipping through.
- `uv.lock` is not pip-compatible. Other tools that expect `requirements.txt` need an explicit `uv export` step.

### Follow-ups / Out of scope

- Add a dependency-audit step to CI for ongoing CVE surfacing — `pip-audit` against the lockfile exported via `uv export` is the available path today; `uv audit` is on uv's roadmap and would replace the export step if and when it ships.
- Consider pre-commit hooks running `ruff format`, `ruff check --fix`, and `pyright` to shift errors left.
- Revisit pyright vs. mypy if the ecosystem shifts — pyright currently leads on speed and inference; mypy leads on standardisation. The choice is reversible.
