import { networksOf } from './manifest.ts';
import { blocksConclusion } from './outcome.ts';
import type {
  Conclusion,
  Manifest,
  Profile,
  QualificationClaim,
  RequiredEntry,
  ScenarioResult,
} from './types.ts';

/**
 * The entries a run must pass to claim `full`: every required scenario of the
 * profile, on each run network it applies to, for the SDK that runs it, unless
 * that pair is unavailable or excludes it. Keyed on scenario, network and SDK,
 * so one network's pass cannot stand in for another's failure.
 */
export function requiredEntries(manifest: Manifest, profile: Profile, runNetworks: readonly string[]): RequiredEntry[] {
  const entries: RequiredEntry[] = [];
  for (const scenario of manifest.scenarios) {
    if (scenario.profile !== profile || !scenario.required) continue;
    for (const network of networksOf(scenario, manifest.networks)) {
      if (!runNetworks.includes(network.name)) continue;
      const pair = manifest.pairs.find((p) => p.network === network.name && p.sdk === scenario.sdk);
      if (!pair || pair.availability !== 'available' || pair.excluded_scenarios.includes(scenario.id)) continue;
      entries.push({ scenario_id: scenario.id, network: network.name, sdk: scenario.sdk });
    }
  }
  return entries;
}

/** A pass needs every phase of the entry that ran to pass, and at least one to have run. */
function entryPassed(entry: RequiredEntry, results: readonly ScenarioResult[]): boolean {
  const matching = results.filter(
    (r) => r.scenario_id === entry.scenario_id && r.network === entry.network && r.sdk === entry.sdk,
  );
  return matching.length > 0 && matching.every((r) => r.outcome === 'passed');
}

export function unmetRequired(results: readonly ScenarioResult[], required: readonly RequiredEntry[]): RequiredEntry[] {
  return required.filter((entry) => !entryPassed(entry, results));
}

/** Failure when any result is a product or setup failure, otherwise success. */
export function conclusion(results: readonly ScenarioResult[]): Conclusion {
  return results.some(blocksConclusion) ? 'failure' : 'success';
}

/**
 * `none` for a filtered run or an empty required set (an empty set is not a
 * satisfied one: it is the easiest way to reach `full` by accident), `full`
 * when every required entry passed, `partial` otherwise.
 */
export function qualificationClaim(
  results: readonly ScenarioResult[],
  required: readonly RequiredEntry[],
  filtered: boolean,
): QualificationClaim {
  if (filtered || required.length === 0) return 'none';
  return unmetRequired(results, required).length === 0 ? 'full' : 'partial';
}
