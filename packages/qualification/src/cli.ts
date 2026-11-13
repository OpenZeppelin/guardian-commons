import { appendFileSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname } from 'node:path';
import { parseArgs } from 'node:util';

import { loadManifest, selectScenarios } from './manifest.ts';
import { buildResult } from './outcome.ts';
import { buildRunResult, EXIT, exitCode, readLegResults, summarize, writeLegResults } from './report.ts';
import type { Phase, Profile, RunResult, Trigger } from './types.ts';

const USAGE = `usage:
  guardian-qualification validate --manifest DIR
  guardian-qualification scenarios --manifest DIR --profile P --network N --sdk S [--phase P] [--scenario ID]...
  guardian-qualification block --manifest DIR --profile P --network N --sdk S --run-id ID --results DIR --reason TEXT
      [--phase P] [--scenario ID]...
  guardian-qualification expect --report FILE --scenario ID --network N [--phase P]
      --outcome O [--classification C] [--reason REGEX]
  guardian-qualification report --manifest DIR --product NAME --run-id ID --results DIR --out FILE
      --profile P --network N [--network N]... --image-digest D --image-revision R
      [--pairing branch|published] [--trigger T] [--started-at ISO] [--filtered]`;

class UsageError extends Error {}

function need(values: Record<string, unknown>, name: string): string {
  const value = values[name];
  if (typeof value !== 'string' || value === '') throw new UsageError(`--${name} is required`);
  return value;
}

export function main(argv: readonly string[]): number {
  const [command, ...rest] = argv;
  const { values } = parseArgs({
    args: rest,
    options: {
      manifest: { type: 'string' },
      profile: { type: 'string' },
      network: { type: 'string', multiple: true },
      sdk: { type: 'string' },
      phase: { type: 'string' },
      scenario: { type: 'string', multiple: true },
      product: { type: 'string' },
      'run-id': { type: 'string' },
      results: { type: 'string' },
      out: { type: 'string' },
      'image-digest': { type: 'string' },
      'image-revision': { type: 'string' },
      pairing: { type: 'string' },
      trigger: { type: 'string' },
      'started-at': { type: 'string' },
      filtered: { type: 'boolean' },
      reason: { type: 'string' },
      report: { type: 'string' },
      outcome: { type: 'string' },
      classification: { type: 'string' },
    },
    strict: true,
  });
  if (command === 'expect') return expectResult(values);
  const manifest = loadManifest(need(values, 'manifest'));
  switch (command) {
    case 'validate':
      console.log(
        `manifest valid: ${manifest.scenarios.length} scenarios, ${manifest.networks.length} networks, ${manifest.pairs.length} pairs`,
      );
      return EXIT.success;
    case 'scenarios': {
      const networks = values.network ?? [];
      if (networks.length !== 1) throw new UsageError('scenarios takes exactly one --network');
      const selected = selectScenarios(manifest, {
        profile: need(values, 'profile') as Profile,
        sdk: need(values, 'sdk'),
        network: networks[0]!,
        phase: (values.phase ?? 'main') as Phase,
        ids: values.scenario ?? [],
      });
      for (const scenario of selected) console.log(scenario.id);
      return EXIT.success;
    }
    case 'block': {
      // A network the stack could not bring up: its scenarios are recorded as
      // environment_blocked rather than missing, so the report says why they did not run.
      const networks = values.network ?? [];
      if (networks.length !== 1) throw new UsageError('block takes exactly one --network');
      const phase = (values.phase ?? 'main') as Phase;
      const sdk = need(values, 'sdk');
      const reason = need(values, 'reason');
      const selected = selectScenarios(manifest, {
        profile: need(values, 'profile') as Profile,
        sdk,
        network: networks[0]!,
        phase,
        ids: values.scenario ?? [],
      });
      const path = writeLegResults(need(values, 'results'), {
        run_id: need(values, 'run-id'),
        sdk,
        network: networks[0]!,
        phase,
        scenario_results: selected.map((scenario) =>
          buildResult({
            scenarioId: scenario.id,
            sdk,
            runtime: scenario.runtime,
            network: networks[0]!,
            phase,
            outcome: 'environment_blocked',
            reason,
            durationMs: 0,
          }),
        ),
      });
      console.log(`recorded ${selected.length} scenarios as environment_blocked in ${path}`);
      return EXIT.success;
    }
    case 'report': {
      const networks = values.network ?? [];
      if (networks.length === 0) throw new UsageError('report needs at least one --network');
      const runId = need(values, 'run-id');
      const pairing = values.pairing ?? 'branch';
      if (pairing !== 'branch' && pairing !== 'published') throw new UsageError('--pairing is branch or published');
      const run = buildRunResult(manifest, {
        product: need(values, 'product'),
        runId,
        startedAt: values['started-at'] ?? new Date().toISOString(),
        trigger: (values.trigger ?? 'local') as Trigger,
        profile: need(values, 'profile') as Profile,
        networks,
        artifactSet: {
          image_digest: need(values, 'image-digest'),
          image_revision: need(values, 'image-revision'),
          pairing,
        },
        filtered: values.filtered ?? false,
        results: readLegResults(need(values, 'results'), runId),
      });
      const out = need(values, 'out');
      mkdirSync(dirname(out), { recursive: true });
      writeFileSync(out, `${JSON.stringify(run, null, 2)}\n`);
      const summary = summarize(run);
      console.log(summary);
      console.log(`wrote ${out}`);
      if (process.env.GITHUB_STEP_SUMMARY) {
        appendFileSync(process.env.GITHUB_STEP_SUMMARY, `\`\`\`\n${summary}\n\`\`\`\n`);
      }
      return exitCode(run);
    }
    default:
      throw new UsageError(`unknown command '${command ?? ''}'`);
  }
}

/**
 * Checks one scenario's verdict in a run result. A negative control uses it:
 * with a deliberate defect in the build, the named scenario must fail with the
 * named classification and reason, or the suite does not detect that defect.
 */
function expectResult(values: Record<string, unknown>): number {
  const run = JSON.parse(readFileSync(need(values, 'report'), 'utf8')) as RunResult;
  const scenario = (values.scenario as string[] | undefined)?.[0];
  if (!scenario) throw new UsageError('expect needs --scenario');
  const network = (values.network as string[] | undefined)?.[0];
  if (!network) throw new UsageError('expect needs --network');
  const phase = (values.phase as string | undefined) ?? 'main';
  const result = run.scenario_results.find(
    (r) => r.scenario_id === scenario && r.network === network && r.phase === phase,
  );
  if (!result) {
    console.error(`${scenario} (${network}, ${phase}) did not run`);
    return EXIT.setup;
  }
  const problems: string[] = [];
  const outcome = need(values, 'outcome');
  if (result.outcome !== outcome) problems.push(`outcome ${result.outcome}, expected ${outcome}`);
  const classification = values.classification as string | undefined;
  if (classification && result.classification !== classification) {
    problems.push(`classification ${result.classification ?? 'none'}, expected ${classification}`);
  }
  const reason = values.reason as string | undefined;
  if (reason && !new RegExp(reason).test(result.reason ?? '')) {
    problems.push(`reason '${result.reason ?? ''}' does not match /${reason}/`);
  }
  if (problems.length > 0) {
    console.error(`${scenario}: ${problems.join('; ')}`);
    return EXIT.product;
  }
  console.log(`${scenario}: ${result.outcome}${result.classification ? ` [${result.classification}]` : ''}: ${result.reason ?? ''}`);
  return EXIT.success;
}

export function run(argv: readonly string[]): number {
  try {
    return main(argv);
  } catch (error) {
    console.error(error instanceof UsageError ? `${error.message}\n${USAGE}` : (error as Error).message);
    return error instanceof UsageError || (error as { code?: string }).code?.startsWith('ERR_PARSE_ARGS')
      ? EXIT.usage
      : EXIT.setup;
  }
}
