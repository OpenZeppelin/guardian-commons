import type { Manifest, ScenarioResult } from '../src/types.ts';
import { validateManifest } from '../src/manifest.ts';

export function manifest(): Manifest {
  return validateManifest(
    {
      scenario: [
        { id: 'det-a', title: 'a', profile: 'deterministic', sdk: 'ts', actions: ['x'], step_budget: '30s', required: true },
        {
          id: 'det-b',
          title: 'b',
          profile: 'deterministic',
          sdk: 'ts',
          networks: ['chain-one'],
          actions: ['x'],
          step_budget: '30s',
          required: true,
        },
        { id: 'det-opt', title: 'opt', profile: 'deterministic', sdk: 'ts', actions: ['x'], step_budget: '30s', required: false },
        { id: 'live-a', title: 'live', profile: 'live', sdk: 'ts', actions: ['x'], step_budget: '5m', required: true },
      ],
    },
    {
      network: [
        { name: 'chain-one', profile: 'deterministic' },
        { name: 'chain-two', profile: 'deterministic' },
        { name: 'public', profile: 'live' },
      ],
      pair: [
        { network: 'chain-one', sdk: 'ts', availability: 'available' },
        { network: 'chain-two', sdk: 'ts', availability: 'available', excluded_scenarios: ['det-a'] },
        { network: 'public', sdk: 'ts', availability: 'available' },
      ],
      not_covered: ['the moon'],
    },
  );
}

export function result(
  id: string,
  network: string,
  outcome: ScenarioResult['outcome'],
  classification?: ScenarioResult['classification'],
  phase: ScenarioResult['phase'] = 'main',
): ScenarioResult {
  return {
    scenario_id: id,
    sdk: 'ts',
    runtime: 'native',
    network,
    phase,
    outcome,
    ...(outcome === 'passed' ? {} : { reason: 'because' }),
    ...(classification ? { classification } : {}),
    embedded_retry: false,
    duration: 'PT1S',
  };
}
