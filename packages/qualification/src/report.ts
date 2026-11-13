import { mkdirSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

import { conclusion, qualificationClaim, requiredEntries, unmetRequired } from './derive.ts';
import type {
  ArtifactSet,
  LegResults,
  Manifest,
  Phase,
  Profile,
  RunResult,
  ScenarioResult,
  Trigger,
} from './types.ts';

export const EXIT = {
  success: 0,
  product: 1,
  setup: 2,
  /** Every scenario that ran was taken by the environment; nothing about the product was learned. */
  environment: 3,
  usage: 4,
} as const;

function legFileName(runId: string, sdk: string, network: string, phase: Phase): string {
  return `${runId}--${sdk}--${network}--${phase}.json`;
}

/** Writes one driver leg's results. Called even when the leg fails, so finished scenarios survive. */
export function writeLegResults(
  outDir: string,
  leg: LegResults & { readonly network: string },
): string {
  mkdirSync(outDir, { recursive: true });
  const path = join(outDir, legFileName(leg.run_id, leg.sdk, leg.network, leg.phase));
  const body: LegResults = { run_id: leg.run_id, sdk: leg.sdk, phase: leg.phase, scenario_results: leg.scenario_results };
  writeFileSync(path, `${JSON.stringify(body, null, 2)}\n`);
  return path;
}

/** Reads every leg written for a run. A leg file of another run is refused, not merged. */
export function readLegResults(outDir: string, runId: string): ScenarioResult[] {
  const results: ScenarioResult[] = [];
  for (const name of readdirSync(outDir).sort()) {
    if (!name.startsWith(`${runId}--`) || !name.endsWith('.json')) continue;
    const leg = JSON.parse(readFileSync(join(outDir, name), 'utf8')) as LegResults;
    if (leg.run_id !== runId) throw new Error(`${name} belongs to run '${leg.run_id}', not '${runId}'`);
    results.push(...leg.scenario_results);
  }
  return results;
}

export interface RunInput {
  readonly product: string;
  readonly runId: string;
  readonly startedAt: string;
  readonly trigger: Trigger;
  readonly profile: Profile;
  readonly networks: readonly string[];
  readonly artifactSet: ArtifactSet;
  readonly filtered: boolean;
  readonly results: readonly ScenarioResult[];
}

export function buildRunResult(manifest: Manifest, input: RunInput): RunResult {
  const required = requiredEntries(manifest, input.profile, input.networks);
  return {
    run_id: input.runId,
    product: input.product,
    started_at: input.startedAt,
    trigger: input.trigger,
    profile: input.profile,
    networks: input.networks,
    artifact_set: input.artifactSet,
    filtered: input.filtered,
    scenario_results: input.results,
    required,
    unmet_required: unmetRequired(input.results, required),
    conclusion: conclusion(input.results),
    qualification_claim: qualificationClaim(input.results, required, input.filtered),
    not_covered: manifest.not_covered,
  };
}

/**
 * The process exit code for a run. A setup failure wins, because it means the
 * other results may not be about the product at all; then a product failure;
 * then a run in which the environment took every scenario.
 */
export function exitCode(run: RunResult): number {
  const failed = run.scenario_results.filter((r) => r.outcome === 'failed');
  if (failed.some((r) => r.classification === 'setup')) return EXIT.setup;
  if (failed.some((r) => r.classification === 'product')) return EXIT.product;
  const ran = run.scenario_results.filter((r) => r.outcome !== 'skipped');
  if (ran.length > 0 && ran.every((r) => r.outcome === 'environment_blocked' || r.classification === 'environment')) {
    return EXIT.environment;
  }
  if (ran.length === 0) return EXIT.setup;
  return EXIT.success;
}

/** A plain-text summary for logs and CI step summaries. */
export function summarize(run: RunResult): string {
  const lines = [
    `qualification ${run.product} ${run.profile} on ${run.networks.join(', ')} (run ${run.run_id})`,
    `image ${run.artifact_set.image_revision} ${run.artifact_set.image_digest}`,
  ];
  for (const r of run.scenario_results) {
    const detail = r.reason ? `: ${r.reason}` : '';
    const kind = r.classification ? ` [${r.classification}]` : '';
    lines.push(`  ${r.outcome.padEnd(19)} ${r.scenario_id} (${r.sdk}, ${r.network}, ${r.phase}, ${r.duration})${kind}${detail}`);
  }
  lines.push(`conclusion: ${run.conclusion}; qualification claim: ${run.qualification_claim}`);
  for (const entry of run.unmet_required) {
    lines.push(`  required but not passed: ${entry.scenario_id} (${entry.sdk}, ${entry.network})`);
  }
  if (run.filtered) lines.push('  filtered run: it reports what passed and claims nothing');
  for (const gap of run.not_covered) lines.push(`  not covered: ${gap}`);
  return lines.join('\n');
}
