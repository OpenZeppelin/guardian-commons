---
name: qualification
description: Run, debug or extend a Guardian project's qualification suite built on guardian-commons (packages/qualification and qualification/stack/lib). Use when asked to qualify a build, run qualification locally or in CI, add a scenario, read a run-result.json, or decide whether a failure is the product's, the environment's or the setup's.
---

# Qualification

Every Guardian project qualifies its shipped artifact the same way; the rules
live in guardian-commons and each project owns its scenarios. Read
`qualification/README.md` in guardian-commons for the rules, and the project's
`docs/QUALIFICATION.md` for its profiles and networks.

## Pick the smallest thing that answers the question

| Question | Command (from the project root) |
|---|---|
| Does the manifest hold together? | `node ../guardian-commons/packages/qualification/bin/guardian-qualification.ts validate --manifest qualification/manifest` |
| Do the shared rules still hold? | `npm test` in `guardian-commons/packages/qualification` |
| Do the stack helpers work? | `guardian-commons/qualification/stack/tests/harness-test.sh` |
| Does one scenario work? | `qualification/stack/run.sh --profile <p> --scenario <id>` (filtered: claims nothing) |
| Does the build qualify? | `qualification/stack/run.sh --profile deterministic`, then each live network |

## Reading a run

- Exit 0 is not full coverage. Read `qualification_claim` in
  `run-result.json`: `full`, `partial` (see `unmet_required`) or `none`.
- A `product` failure is a defect until shown otherwise. Do not reclassify it
  as `environment` to get a green run; add an environment pattern only for an
  external dependency's transport or rate-limit error, with a test.
- A `setup` failure means the run proved nothing about the product: fix the
  configuration, secret or fixture first.
- `environment_blocked` scenarios never ran; their network was down.

## Adding a scenario

1. Add it to `qualification/manifest/scenarios.toml` (profile, sdk, networks,
   actions, step budget, required). For restart durability, add a second
   scenario with `phase = "post-restart"` and `restart_of`.
2. Implement unknown actions in the project's driver and register them in its
   `defineQualification` call. Pass by returning; fail by throwing; throw
   `setupFailure`, `environmentBlocked` or `skipped` only when that is true.
3. Validate the manifest, run the scenario alone, then the profile.

## Negative controls

A business-rule scenario is not done until a control shows it fails when the
rule is broken: a patch that breaks the rule, run against an image built from a
throwaway copy, with `guardian-qualification expect` requiring a
`failed` / `product` verdict that names the rule. When a rule is enforced in two
places, the patch must break both, or it is not a defect. A `MISSED` control
means the scenario needs sharpening, not that the control should go.

## Changing the shared rules

A change in `packages/qualification` changes every project's verdicts. Add a
test that shows the old and the new reading, and run each consuming project's
deterministic profile before tagging.
