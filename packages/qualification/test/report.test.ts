import { mkdtempSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

import { describe, expect, it } from 'vitest';

import { buildRunResult, EXIT, exitCode, readLegResults, summarize, writeLegResults } from '../src/report.ts';
import type { ScenarioResult } from '../src/types.ts';
import { manifest, result } from './fixtures.ts';

function run(results: ScenarioResult[], filtered = false) {
  return buildRunResult(manifest(), {
    product: 'demo',
    runId: 'r1',
    startedAt: '2026-11-13T00:00:00Z',
    trigger: 'local',
    profile: 'deterministic',
    networks: ['chain-one'],
    artifactSet: { image_digest: 'sha256:abc', image_revision: 'abc123', pairing: 'branch' },
    filtered,
    results,
  });
}

describe('run result', () => {
  it('names what is missing from a partial claim', () => {
    const r = run([result('det-a', 'chain-one', 'passed')]);
    expect(r.qualification_claim).toBe('partial');
    expect(r.unmet_required).toEqual([{ scenario_id: 'det-b', network: 'chain-one', sdk: 'ts' }]);
    expect(r.not_covered).toEqual(['the moon']);
    expect(summarize(r)).toMatch(/required but not passed: det-b/);
  });

  it('maps results to exit codes', () => {
    expect(exitCode(run([result('det-a', 'chain-one', 'passed')]))).toBe(EXIT.success);
    expect(exitCode(run([result('det-a', 'chain-one', 'failed', 'product')]))).toBe(EXIT.product);
    expect(
      exitCode(run([result('det-a', 'chain-one', 'failed', 'product'), result('det-b', 'chain-one', 'failed', 'setup')])),
    ).toBe(EXIT.setup);
    expect(
      exitCode(run([result('det-a', 'chain-one', 'environment_blocked'), result('det-b', 'chain-one', 'failed', 'environment')])),
    ).toBe(EXIT.environment);
    expect(exitCode(run([]))).toBe(EXIT.setup);
  });
});

describe('leg files', () => {
  it('round-trip and refuse another run', () => {
    const dir = mkdtempSync(join(tmpdir(), 'qual-'));
    writeLegResults(dir, {
      run_id: 'r1',
      sdk: 'ts',
      network: 'chain-one',
      phase: 'main',
      scenario_results: [result('det-a', 'chain-one', 'passed')],
    });
    expect(readLegResults(dir, 'r1')).toHaveLength(1);
    expect(readLegResults(dir, 'r2')).toHaveLength(0);
    writeFileSync(join(dir, 'r1--ts--x--main.json'), JSON.stringify({ run_id: 'other', scenario_results: [] }));
    expect(() => readLegResults(dir, 'r1')).toThrowError(/belongs to run 'other'/);
  });
});
