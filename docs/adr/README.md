# Architecture Decision Records — Geodallion

Lightweight ADRs in the Michael-Nygard style, capturing the load-bearing technical decisions for Geodallion.

## Format

Each ADR is a single Markdown file:

- **Filename**: `NNNN-short-slug.md` (4-digit zero-padded sequence + hyphenated slug)
- **Sections**: Title (`# ADR-NNNN: …`), Status, Date, Context, Decision, Consequences — Positive, Negative (or Trade-offs), Follow-ups (or Out of scope)
- **Length target**: ~1 page. If it grows past 2, the decision is probably two decisions.

## Status lifecycle

`Proposed` → `Accepted` → (`Superseded by ADR-NNNN` | `Deprecated`)

Never edit a past decision in place — supersede it with a new ADR and link both ways.

## Index

| ADR                              | Title                                                      | Status   |
| -------------------------------- | ---------------------------------------------------------- | -------- |
| [0001](0001-python-toolchain.md) | Python toolchain — 3.13 pinned, uv, ruff, pyright standard | Accepted |
