---
name: commons-change
description: Make a change in guardian-commons and carry it into the products that use it - decide whether the code belongs here at all, run this repo's checks, commit and push in the right order, then move each consumer's pin (guardian-coordinator's COMMONS_REF) and run that consumer's checks. Use when adding or changing a commons crate, Terraform module, qualification code or local tooling, when moving code from a product into commons, or when a product needs a newer commons commit.
---

# Commons change

## 1. Does it belong here?

Read `AGENTS.md` first. Runtime code under `crates/` must pass all three
tests: a bug in it is a security incident, it works unchanged in every
product, and its public API has no Miden, Stellar, EVM, axum, tonic or diesel
types. Terraform, qualification code and local tooling have their own rules
there ("the same for every product"). Code that fails stays a copy in each
product, recorded in that product's `PROVENANCE.md`; say so instead of adding
it.

## 2. Change and check here

Run the checks `AGENTS.md` names for what changed:

| Changed | Checks |
|---|---|
| `crates/` | `cargo fmt --all -- --check`; `cargo clippy --workspace --all-targets -- -D warnings`; `cargo test --workspace`; the same clippy and test with `--all-features` |
| `terraform/` | `terraform fmt -check -recursive terraform`; per touched module or root: `terraform init -backend=false`, `validate`, `test`; `terraform/bin/tests/tf-test.sh` |
| `packages/qualification`, `qualification/` | `npm ci`, `npm run typecheck`, `npm test` in `packages/qualification`; `qualification/stack/tests/harness-test.sh` |
| `observability/` | `OBS_DASHBOARDS=<dir> docker compose -f observability/local/docker-compose.yml config --quiet` |

A Terraform module guarantee needs a `terraform test` run that proves it,
including the inputs it refuses. A qualification rule change needs a test
showing the old and the new reading.

## 3. Carry it into the products

Products build against a sibling checkout (`../guardian-commons`) and pin the
commit their CI, image builds and deploys check out.

1. Commit in commons. Push commons before any product that pins the commit:
   a pin to an unpushed commit fails every product CI job at checkout.
2. In each product that should take the change, move the pin to the full
   40-character commit:
   - guardian-coordinator: `COMMONS_REF` at the repository root
     (`git -C ../guardian-commons rev-parse HEAD > COMMONS_REF`).
3. Refresh the product's lockfiles when commons dependencies changed: the
   image builds with `cargo build --locked`, and the coordinator's root
   `package-lock.json` covers `qualification/driver`, which uses
   `packages/qualification` by `file:`. Run `cargo build` (without `--locked`,
   so Cargo records the new dependencies) and `npm install` there, check that
   `cargo build --locked` then passes, and commit `Cargo.lock` and
   `package-lock.json` with the pin.
4. Run that product's checks against the sibling checkout at the pinned
   commit (in the coordinator: its `coordinator-validation-matrix` skill),
   and commit the pin with the product change that needs it.
5. A product that does not move its pin keeps the old behavior; say which
   products still pin an older commit.

## Guardrails

- Never change a product's code from this repo's task without saying so;
  the pin bump is the product's change.
- A breaking change to a crate API or a module input needs every consuming
  product updated in the same round, or a new crate version or input with the
  old one kept.
- Release tags are `<crate>-vX.Y.Z`, only when a product needs a tagged
  version. Nothing is published to crates.io.
