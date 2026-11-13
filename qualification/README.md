# Shared qualification mechanism

Qualification answers one question about a build: does the shipped artifact,
against a real database and real networks, still do what its integrators rely
on? This directory and `packages/qualification` hold the parts every Guardian
product answers the same way. Each product keeps its own scenarios, manifest,
driver actions and stack.

## What is shared

| Part | Where | What it does |
|---|---|---|
| Vocabulary | `packages/qualification/src/types.ts` | Profiles (`deterministic`, `live`), phases (`main`, `post-restart`), outcomes, classifications, the run result |
| Manifest | `src/manifest.ts` | Loads `scenarios.toml` and `matrix.toml`, validates them as one, selects a leg's scenarios |
| Outcome rules | `src/outcome.ts` | Verdicts an action throws (`productFailure`, `setupFailure`, `environmentBlocked`, ...), classification of anything else, which failures fail a run |
| Claim | `src/derive.ts` | Required entries, conclusion, `full` / `partial` / `none` |
| Report | `src/report.ts` | Leg files, the run result, exit codes, a text summary |
| Vitest runner | `src/vitest.ts` | `defineQualification`: one test per scenario, step budgets, saved state across a restart, leg file written even when tests fail |
| CLI | `bin/guardian-qualification.ts` | `validate`, `scenarios`, `block`, `report`, `expect` (checks one scenario's verdict, for negative controls) |
| Stack helpers | `qualification/stack/lib/common.sh` | Waits, free ports, container networking on Linux and Docker Desktop, secret redaction, cleanup |

## Rules every product reads the same way

- **Outcomes**: `passed`, `failed` (with a classification), `skipped`,
  `environment_blocked`.
- **Classification** of a failure: `product`, `environment` (the network or
  another external dependency failed mid-scenario) or `setup` (the run is
  misconfigured). An unclassified error is `product` unless its text matches an
  environment pattern; defaulting to the environment is how a suite stops
  reporting defects. Transport errors from the product's own server match
  the same patterns, so a product passes `reclassify` to `defineQualification`
  and turns an environment verdict into a product failure when its server is
  the one that stopped answering.
- **Conclusion**: `failure` when any result is a product or setup failure.
  Environment failures and blocked scenarios do not fail a run, so a network
  outage does not leave a schedule red until nobody reads it.
- **Claim**: `full` when every required entry (scenario, network, SDK) passed
  in every phase it ran; `partial` otherwise; `none` for a filtered run or an
  empty required set.
- **Exit codes**: 0 success, 1 product failure, 2 setup failure (wins over 1),
  3 the environment took every scenario, 4 usage error. A zero exit is not full
  coverage; read `qualification_claim`.

## Using it in a product

1. Depend on the package (TypeScript is run directly by Node 22.18+ and by
   vitest, so there is no build step):

   ```json
   "@openzeppelin/guardian-qualification": "file:../guardian-commons/packages/qualification"
   ```

2. Write `qualification/manifest/scenarios.toml` and `matrix.toml`. A scenario
   names its profile, SDK, networks (empty means every network of its profile),
   phase, actions, step budget and whether it is required. A `post-restart`
   scenario names the main-phase scenario whose saved state it reads in
   `restart_of`. `matrix.toml` lists the networks, the network and SDK pairs
   (with `excluded_scenarios` that run there but are not required) and
   `not_covered`, the surfaces a run does not prove.

3. Write a driver spec:

   ```ts
   import { defineQualification } from '@openzeppelin/guardian-qualification/vitest';
   import { productFailure } from '@openzeppelin/guardian-qualification';

   defineQualification<MyContext>({
     manifestDir: '../manifest',
     sdk: 'typescript',
     context: (run) => buildContext(run),
     actions: {
       'status-identity': async (ctx) => { /* throw to fail; productFailure(...) to be explicit */ },
       'proposal-flow': async (ctx, _scenario, state) => state.save('proposal', id),
     },
   });
   ```

   The leg reads `QUAL_PROFILE`, `QUAL_NETWORK`, `QUAL_PHASE`, `QUAL_RUN_ID`,
   `QUAL_OUT_DIR` and `QUAL_SCENARIOS` from the environment.

4. Write the product's `run.sh`: source `qualification/stack/lib/common.sh`,
   start the artifact and its networks, run one driver leg per network and
   phase, restart the server between the phases when post-restart scenarios are
   selected, record a network that never came up with `guardian-qualification
   block`, and finish with `guardian-qualification report`, whose exit code is
   the run's.

5. Prove the suite detects what it claims to. For each business rule, keep a
   negative control: a patch that breaks the rule, applied to a throwaway copy
   of the source, an image built from it, the scenario run against that image,
   and `guardian-qualification expect --outcome failed --classification product
   --reason <regex>` on the report. A control that passes is a rule the suite
   does not guard. Never ship a fault-injection switch in the product instead:
   a switch that ships can be left on.

guardian-coordinator (`qualification/`, `qualification/controls/`) is the first
product built this way and the reference for the steps above.
