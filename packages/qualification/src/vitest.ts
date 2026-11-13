import { mkdirSync, readFileSync, writeFileSync, existsSync } from 'node:fs';
import { join } from 'node:path';

import { afterAll, describe, it } from 'vitest';

import { parseBudget } from './duration.ts';
import { loadManifest, selectScenarios } from './manifest.ts';
import { blocksConclusion, buildResult, classifyError, DEFAULT_ENVIRONMENT_PATTERNS, setupFailure } from './outcome.ts';
import type { Classified } from './outcome.ts';
import { writeLegResults } from './report.ts';
import type { Phase, Profile, Scenario, ScenarioResult } from './types.ts';

/** Values one scenario carries between its actions and across a restart. */
export interface ScenarioState {
  /** In memory, for the actions of this scenario in this phase. */
  readonly local: Map<string, unknown>;
  /**
   * Persisted under the run's output directory. A post-restart scenario reads
   * and writes the state of the scenario it names in `restart_of`.
   */
  save(key: string, value: unknown): void;
  load<T>(key: string): T;
}

export interface RunContext {
  readonly profile: Profile;
  readonly network: string;
  readonly phase: Phase;
  readonly runId: string;
  readonly outDir: string;
}

export type Action<C> = (context: C, scenario: Scenario, state: ScenarioState) => Promise<void>;

export interface QualificationOptions<C> {
  /** Directory holding `scenarios.toml` and `matrix.toml`. */
  readonly manifestDir: string;
  /** The SDK this leg runs, as named in the manifest. */
  readonly sdk: string;
  readonly actions: Readonly<Record<string, Action<C>>>;
  /** Builds the product's context once, from the run context and the environment. */
  readonly context: (run: RunContext) => C | Promise<C>;
  readonly environmentPatterns?: readonly RegExp[];
  /** Whether the SDK retries submissions below the driver's control. */
  readonly embeddedRetry?: boolean;
  /**
   * Second look at a failure the patterns classified. Transport errors from the
   * product's own server match the same patterns as a flaky network, so a
   * product should check its server here (for example its readiness endpoint)
   * and return a product failure when the server is the one that stopped
   * answering. Returning `verdict` keeps the classification.
   */
  readonly reclassify?: (verdict: Classified, error: unknown, context: C | undefined) => Classified | Promise<Classified>;
  /** Extra time vitest allows past a scenario's step budget before it gives up on the test. */
  readonly timeoutMarginMs?: number;
}

function required(name: string): string {
  const value = process.env[name];
  if (!value) throw new Error(`${name} must be set to run a qualification leg (the stack's run.sh sets it)`);
  return value;
}

function runContextFromEnv(): RunContext & { readonly ids: readonly string[] } {
  return {
    profile: (process.env.QUAL_PROFILE ?? 'deterministic') as Profile,
    network: required('QUAL_NETWORK'),
    phase: (process.env.QUAL_PHASE ?? 'main') as Phase,
    runId: required('QUAL_RUN_ID'),
    outDir: required('QUAL_OUT_DIR'),
    ids: (process.env.QUAL_SCENARIOS ?? '').split(/[\s,]+/).filter(Boolean),
  };
}

function stateFor(run: RunContext, scenario: Scenario): ScenarioState {
  const dir = join(run.outDir, 'state', run.runId, run.network);
  const file = join(dir, `${scenario.restart_of ?? scenario.id}.json`);
  const read = (): Record<string, unknown> =>
    existsSync(file) ? (JSON.parse(readFileSync(file, 'utf8')) as Record<string, unknown>) : {};
  return {
    local: new Map(),
    save(key, value) {
      mkdirSync(dir, { recursive: true });
      writeFileSync(file, `${JSON.stringify({ ...read(), [key]: value }, null, 2)}\n`);
    },
    load<T>(key: string): T {
      const stored = read();
      if (!(key in stored)) {
        throw setupFailure(`no saved '${key}' for ${scenario.id}; the main phase did not run or did not save it`);
      }
      return stored[key] as T;
    },
  };
}

function withBudget<T>(promise: Promise<T>, budgetMs: number, scenario: Scenario): Promise<T> {
  let timer: NodeJS.Timeout | undefined;
  const limit = new Promise<never>((_, reject) => {
    timer = setTimeout(
      () => reject(new Error(`${scenario.id} exceeded its step budget of ${scenario.step_budget}`)),
      budgetMs,
    );
  });
  return Promise.race([promise, limit]).finally(() => clearTimeout(timer));
}

/**
 * Registers one vitest test per selected scenario. Each scenario runs its
 * actions in order; the first action that throws ends it and is classified.
 * Results are written after the last test even when some failed or timed out,
 * and a product or setup failure fails its test, so the leg's exit code tells
 * the same story as the report.
 */
export function defineQualification<C>(options: QualificationOptions<C>): void {
  const run = runContextFromEnv();
  const manifest = loadManifest(options.manifestDir);
  const selected = selectScenarios(manifest, {
    profile: run.profile,
    sdk: options.sdk,
    network: run.network,
    phase: run.phase,
    ids: run.ids,
  });
  const results: ScenarioResult[] = [];
  const patterns = options.environmentPatterns ?? DEFAULT_ENVIRONMENT_PATTERNS;
  let context: Promise<C> | undefined;

  describe(`qualification ${options.sdk} ${run.profile} ${run.network} ${run.phase}`, () => {
    if (selected.length === 0) {
      it('has no scenarios for this selection', () => {});
    }

    for (const scenario of selected) {
      const budget = parseBudget(scenario.step_budget);
      it(
        scenario.id,
        async () => {
          const started = Date.now();
          let verdict: Pick<ScenarioResult, 'outcome' | 'reason' | 'classification'> = { outcome: 'passed' };
          let ctx: C | undefined;
          try {
            context ??= Promise.resolve(options.context(run));
            ctx = await context;
            const state = stateFor(run, scenario);
            await withBudget(
              (async () => {
                for (const name of scenario.actions) {
                  const action = options.actions[name];
                  if (!action) throw setupFailure(`action '${name}' has no handler in the ${options.sdk} driver`);
                  await action(ctx, scenario, state);
                }
              })(),
              budget,
              scenario,
            );
          } catch (error) {
            let classified = classifyError(error, patterns);
            if (options.reclassify) classified = await options.reclassify(classified, error, ctx);
            verdict = {
              outcome: classified.outcome,
              reason: classified.reason,
              ...(classified.classification ? { classification: classified.classification } : {}),
            };
          }
          const result = buildResult({
            scenarioId: scenario.id,
            sdk: options.sdk,
            runtime: scenario.runtime,
            network: run.network,
            phase: run.phase,
            outcome: verdict.outcome,
            ...(verdict.reason ? { reason: verdict.reason } : {}),
            ...(verdict.classification ? { classification: verdict.classification } : {}),
            embeddedRetry: options.embeddedRetry ?? false,
            durationMs: Date.now() - started,
          });
          results.push(result);
          // eslint-disable-next-line no-console
          console.log(`  ${result.outcome} ${result.scenario_id}${result.reason ? `: ${result.reason}` : ''}`);
          if (blocksConclusion(result)) throw new Error(`${result.scenario_id}: ${result.reason}`);
        },
        budget + (options.timeoutMarginMs ?? 15_000),
      );
    }

    afterAll(() => {
      const path = writeLegResults(run.outDir, {
        run_id: run.runId,
        sdk: options.sdk,
        network: run.network,
        phase: run.phase,
        scenario_results: results,
      });
      // eslint-disable-next-line no-console
      console.log(`wrote ${path} (${results.length} of ${selected.length} scenarios)`);
    });
  });
}
