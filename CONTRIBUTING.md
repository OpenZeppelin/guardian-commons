# Contributing

Thanks for helping. This page covers what belongs here, the checks a change
needs, and what a pull request needs. Security issues do not go here: report
them privately as `SECURITY.md` describes.

## What belongs here

Code shared by the Guardian projects: security-critical Rust crates
(`crates/`), AWS Terraform modules (`terraform/`), the qualification
mechanism (`packages/qualification`, `qualification/`) and local tooling
(`observability/`). `AGENTS.md` has the rule for each: code goes here only if
every consuming project uses it unchanged, and a crate only if a bug in it is
a security incident and its API exposes no chain or framework types.

## Checks

| Change touches | Run |
|---|---|
| `crates/` | `cargo fmt --all -- --check`, `cargo clippy --workspace --all-targets --all-features -- -D warnings`, `cargo test --workspace --all-features` |
| `terraform/` | `terraform fmt -check -recursive terraform`, then in each module and root `terraform init -backend=false`, `validate` and `test`; `terraform/bin/tests/tf-test.sh` |
| `packages/qualification`, `qualification/` | `npm ci`, `npm run typecheck` and `npm test` in `packages/qualification`; `qualification/stack/tests/harness-test.sh` |
| `observability/` | `OBS_DASHBOARDS=$(mktemp -d) docker compose -f observability/local/docker-compose.yml config --quiet` |
| any dependency | `cargo deny check` (RustSec advisories, licenses, sources; accepted advisories are in `deny.toml` with the reason) and `npm audit` in `packages/qualification` |

CI runs all of them on every pull request.

## Consumers

Products pin a commit of this repository (guardian-coordinator in its
`COMMONS_REF`), so a merged change reaches a product only when that product
bumps its pin. Run the consumer's checks against your change before merging
when it alters behavior: check the consumer out next to this repository and
build it against your working tree.

## Pull requests

- Keep a pull request to one change; say what it changes, why, and which
  checks you ran (and which you skipped, with the reason).
- Commit subjects use a type prefix: `feat:`, `fix:`, `docs:`, `test:`,
  `refactor:`, `chore:`.
- New behavior comes with a test that fails without it.
- CODEOWNERS review every pull request.

Before a first pull request can be merged, its author signs the
[OpenZeppelin Contributor License Agreement](https://github.com/OpenZeppelin/cla-assistant/blob/main/openzeppelin_2025_cla.md):
the CLA check comments on the pull request with the sentence to post.
Contributions are licensed under the repository's license, AGPL-3.0-only
(`LICENSE`).
