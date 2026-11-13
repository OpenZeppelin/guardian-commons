import { describe, expect, it } from 'vitest';

import { selectScenarios, validateManifest } from '../src/manifest.ts';
import { manifest } from './fixtures.ts';

const network = (name: string, profile = 'deterministic') => ({ name, profile });
const pair = (n: string, sdk = 'ts') => ({ network: n, sdk, availability: 'available' });
const scenario = (over: Record<string, unknown> = {}) => ({
  id: 'det-x',
  title: 'x',
  profile: 'deterministic',
  sdk: 'ts',
  actions: ['a'],
  step_budget: '10s',
  required: true,
  ...over,
});

describe('manifest validation', () => {
  it('accepts a consistent manifest', () => {
    expect(manifest().scenarios).toHaveLength(4);
  });

  it('reports every problem at once', () => {
    const run = () =>
      validateManifest(
        {
          scenario: [
            scenario({ id: 'Bad Id', step_budget: '10 minutes', actions: [] }),
            scenario({ networks: ['nowhere'] }),
            scenario({ id: 'det-y', profile: 'live', networks: ['n'] }),
          ],
        },
        { network: [network('n')], pair: [pair('n'), pair('ghost')] },
      );
    expect(run).toThrowError(/must be lowercase/);
    expect(run).toThrowError(/step budget '10 minutes'/);
    expect(run).toThrowError(/actions must name at least one action/);
    expect(run).toThrowError(/unknown network 'nowhere'/);
    expect(run).toThrowError(/is live but network 'n' is deterministic/);
    expect(run).toThrowError(/pair names unknown network 'ghost'/);
  });

  it('refuses duplicates and scenarios no pair can run', () => {
    const run = () =>
      validateManifest(
        { scenario: [scenario(), scenario(), scenario({ id: 'det-other', sdk: 'rust' })] },
        { network: [network('n')], pair: [pair('n')] },
      );
    expect(run).toThrowError(/'det-x' is defined twice/);
    expect(run).toThrowError(/'det-other' has no pair for sdk 'rust'/);
  });

  it('links a post-restart scenario to a main-phase one', () => {
    const run = (over: Record<string, unknown>) => () =>
      validateManifest(
        { scenario: [scenario(), scenario({ id: 'det-after', phase: 'post-restart', ...over })] },
        { network: [network('n')], pair: [pair('n')] },
      );
    expect(run({})).toThrowError(/must name restart_of/);
    expect(run({ restart_of: 'det-gone' })).toThrowError(/restarts unknown scenario 'det-gone'/);
    expect(run({ restart_of: 'det-x' })).not.toThrow();
    expect(() =>
      validateManifest({ scenario: [scenario({ restart_of: 'det-x' })] }, { network: [network('n')], pair: [pair('n')] }),
    ).toThrowError(/is not a post-restart scenario/);
  });

  it('requires a reason for an unavailable pair', () => {
    expect(() =>
      validateManifest(
        { scenario: [scenario()] },
        { network: [network('n')], pair: [{ network: 'n', sdk: 'ts', availability: 'unavailable' }] },
      ),
    ).toThrowError(/unavailable pair must give a reason/);
  });
});

describe('selection', () => {
  it('selects by network, phase and ids', () => {
    const m = manifest();
    const ids = (network: string, ids: string[] = []) =>
      selectScenarios(m, { profile: 'deterministic', sdk: 'ts', network, phase: 'main', ids }).map((s) => s.id);
    expect(ids('chain-one')).toEqual(['det-a', 'det-b', 'det-opt']);
    expect(ids('chain-two')).toEqual(['det-a', 'det-opt']);
    expect(ids('chain-one', ['det-b'])).toEqual(['det-b']);
    expect(() => ids('chain-one', ['nope'])).toThrowError(/unknown scenario ids: nope/);
    expect(() => selectScenarios(m, { profile: 'live', sdk: 'ts', network: 'chain-one', phase: 'main' })).toThrowError(
      /belongs to the deterministic profile/,
    );
  });
});
