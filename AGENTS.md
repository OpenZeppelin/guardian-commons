# Agent instructions for guardian-commons

Code shared by `guardian`, `guardian-coordinator` and `guardian-confidential`:
small Rust crates under `crates/`, and the qualification mechanism under
`packages/qualification` and `qualification/`.

## The rule for adding runtime code

Code under `crates/` belongs here only if all three hold:

1. A bug in it is a security incident.
2. It works unchanged in every consuming project (no per-project edits).
3. Its public API exposes no domain or framework types: no Miden, Stellar,
   EVM, axum, tonic or diesel types.

Reject any addition that fails one of them. Such code stays a copy in each
project, recorded in that project's `PROVENANCE.md`.

Known exclusions: HTTP middleware (body limit, client IP, CORS, rate limit),
error envelopes, metrics export (the recorder, metric names and the scrape
endpoint), migration runners, chain and RPC clients, and anything a
crates.io-published Guardian SDK needs (a crates.io crate cannot depend on a
git repo).

Logging setup is the one operations exception (`guardian-logging`): its
silenced-target filter is what keeps RPC URLs with API keys, secret ids and
signed AWS requests out of the logs, so a bug in it is a security incident.

## The rule for adding qualification code

Code under `packages/qualification` and `qualification/` belongs here only if
every product reads it the same way: the manifest format, outcome and
classification rules, the claim, the run report, the vitest runner and the
stack helpers. Scenarios, actions, fixtures, networks and a product's `run.sh`
stay in the product. A change to a rule changes every product's verdicts, so
it needs a test that shows the old and the new reading.

The package is TypeScript run directly by Node (22.18 or newer) and vitest:
erasable syntax only, relative imports with the `.ts` extension, no build step.
Before a change: `npm ci`, `npm run typecheck` and `npm test` in
`packages/qualification`, and `qualification/stack/tests/harness-test.sh`.

## The rule for adding Terraform

Code under `terraform/` belongs here only if it is the same for every product:
state, network, database, the ECS service shape, generic alarms, deploy roles.
Product environment variables, product secrets, product metric alarms and DNS
stay in the product's root module. Every module:

- takes the stack's KMS key ARN as a required input and creates nothing
  unencrypted;
- defaults to the production-safe setting; a weaker one is an explicit input;
- has `terraform test` coverage (mock providers) for each guarantee it makes,
  including the inputs it refuses.

Before a change: `terraform fmt -check -recursive terraform`, then for each
module and root `terraform init -backend=false`, `validate` and `test`, and
`terraform/bin/tests/tf-test.sh`.

## The rule for adding local tooling

Code under `observability/` belongs here only if it is the same for every
product and takes the product's parts (dashboards, scrape target) as inputs.
Product dashboards stay in the product.

## Repo rules

- One crate per concern under `crates/`, so a consumer pulls only what it needs.
- Toolchain matches the products: edition 2024, Rust 1.98.1.
- License AGPL-3.0-only; record where copied code came from in `PROVENANCE.md`.
- Tests live with the code. No test may need a product repo.
- Each crate is versioned on its own. Release by tagging `<crate>-vX.Y.Z`
  (for example `secret-v0.1.0`).
- Not published to crates.io.
- Before a change: `cargo fmt --all -- --check`,
  `cargo clippy --workspace --all-targets -- -D warnings`, `cargo test --workspace`.
