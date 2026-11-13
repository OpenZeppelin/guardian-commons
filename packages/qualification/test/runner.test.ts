import { spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

import { describe, expect, it } from 'vitest';

import type { RunResult } from '../src/types.ts';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const manifest = join(root, 'test/sample/manifest');

function leg(outDir: string, phase: string) {
  return spawnSync('npx', ['vitest', 'run', '--config', 'test/sample/vitest.config.ts'], {
    cwd: root,
    encoding: 'utf8',
    env: { ...process.env, QUAL_NETWORK: 'local', QUAL_RUN_ID: 'run1', QUAL_OUT_DIR: outDir, QUAL_PHASE: phase },
  });
}

function cli(args: string[]) {
  return spawnSync(process.execPath, [join(root, 'bin/guardian-qualification.ts'), ...args], { encoding: 'utf8' });
}

describe('a driver leg and the report', () => {
  it('records every verdict, survives a restart and maps the run to an exit code', { timeout: 60_000 }, () => {
    const out = mkdtempSync(join(tmpdir(), 'qual-run-'));
    const main = leg(out, 'main');
    expect(main.status, main.stdout + main.stderr).not.toBe(0);
    const restart = leg(out, 'post-restart');
    expect(restart.status, restart.stdout + restart.stderr).toBe(0);

    const report = join(out, 'run-result.json');
    const done = cli([
      'report', '--manifest', manifest, '--product', 'sample', '--run-id', 'run1', '--results', out,
      '--out', report, '--profile', 'deterministic', '--network', 'local',
      '--image-digest', 'sha256:x', '--image-revision', 'abc',
    ]);
    expect(done.status, done.stdout + done.stderr).toBe(2); // a setup failure outranks the product failure
    const run = JSON.parse(readFileSync(report, 'utf8')) as RunResult;
    const by = Object.fromEntries(run.scenario_results.map((r) => [`${r.scenario_id}/${r.phase}`, r]));
    expect(by['det-pass/main']?.outcome).toBe('passed');
    expect(by['det-pass-restart/post-restart']?.outcome).toBe('passed');
    expect(by['det-product/main']).toMatchObject({ outcome: 'failed', classification: 'product' });
    expect(by['det-env/main']).toMatchObject({ outcome: 'failed', classification: 'environment' });
    expect(by['det-own-server-down/main']).toMatchObject({ outcome: 'failed', classification: 'product' });
    expect(by['det-unknown-action/main']).toMatchObject({ outcome: 'failed', classification: 'setup' });
    expect(by['det-slow/main']).toMatchObject({ outcome: 'failed', classification: 'product' });
    expect(by['det-slow/main']?.reason).toMatch(/exceeded its step budget of 100ms/);
    expect(run.qualification_claim).toBe('partial');
    expect(run.unmet_required.map((e) => e.scenario_id)).toEqual(['det-env']);

    const check = (args: string[]) => cli(['expect', '--report', report, '--network', 'local', ...args]).status;
    expect(check(['--scenario', 'det-product', '--outcome', 'failed', '--classification', 'product', '--reason', 'got 1'])).toBe(0);
    expect(check(['--scenario', 'det-product', '--outcome', 'failed', '--reason', 'got 3'])).toBe(1);
    expect(check(['--scenario', 'det-pass', '--outcome', 'failed'])).toBe(1);
    expect(check(['--scenario', 'det-nope', '--outcome', 'failed'])).toBe(2);
  });

  it('records a network that never came up as environment_blocked', () => {
    const out = mkdtempSync(join(tmpdir(), 'qual-block-'));
    const blocked = cli([
      'block', '--manifest', manifest, '--profile', 'deterministic', '--network', 'local', '--sdk', 'ts',
      '--run-id', 'run2', '--results', out, '--reason', 'the chain did not start',
    ]);
    expect(blocked.status, blocked.stderr).toBe(0);
    const report = join(out, 'run-result.json');
    const done = cli([
      'report', '--manifest', manifest, '--product', 'sample', '--run-id', 'run2', '--results', out,
      '--out', report, '--profile', 'deterministic', '--network', 'local',
      '--image-digest', 'sha256:x', '--image-revision', 'abc',
    ]);
    expect(done.status).toBe(3);
    const run = JSON.parse(readFileSync(report, 'utf8')) as RunResult;
    expect(run.scenario_results.every((r) => r.outcome === 'environment_blocked')).toBe(true);
    expect(run.conclusion).toBe('success');
    expect(run.qualification_claim).toBe('partial');
  });

  it('validates a manifest and refuses bad usage', () => {
    expect(cli(['validate', '--manifest', manifest]).stdout).toMatch(/manifest valid: 7 scenarios/);
    expect(cli(['report', '--manifest', manifest]).status).toBe(4);
    expect(cli(['nope', '--manifest', manifest]).status).toBe(4);
    expect(cli(['validate', '--bogus']).status).toBe(4);
  });
});
