import { readFileSync } from 'node:fs';
import { join } from 'node:path';

import { parse } from 'smol-toml';

import { parseBudget } from './duration.ts';
import type { Manifest, Network, Pair, Phase, Profile, Scenario } from './types.ts';

const PROFILES: readonly Profile[] = ['deterministic', 'live'];
const PHASES: readonly Phase[] = ['main', 'post-restart'];
const ID = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;

type Table = Record<string, unknown>;

/**
 * Loads `scenarios.toml` and `matrix.toml` from a manifest directory and
 * validates them as one. Every problem is reported, not only the first, so a
 * manifest edit is fixed in one pass.
 */
export function loadManifest(directory: string): Manifest {
  const scenarios = parse(readFileSync(join(directory, 'scenarios.toml'), 'utf8')) as Table;
  const matrix = parse(readFileSync(join(directory, 'matrix.toml'), 'utf8')) as Table;
  return validateManifest(scenarios, matrix);
}

export function validateManifest(scenarioDoc: Table, matrixDoc: Table): Manifest {
  const errors: string[] = [];
  const at = (where: string) => (message: string) => errors.push(`${where}: ${message}`);

  const networks = tables(matrixDoc, 'network').map((raw, index) =>
    readNetwork(raw, at(`network[${index}]`)),
  );
  const pairs = tables(matrixDoc, 'pair').map((raw, index) => readPair(raw, at(`pair[${index}]`)));
  const scenarios = tables(scenarioDoc, 'scenario').map((raw, index) =>
    readScenario(raw, at(`scenario[${index}]${typeof raw.id === 'string' ? ` ${raw.id}` : ''}`)),
  );
  const notCovered = stringList(matrixDoc.not_covered, at('not_covered'), true);

  duplicates(networks.map((n) => n.name)).forEach((name) => errors.push(`network '${name}' is defined twice`));
  duplicates(scenarios.map((s) => s.id)).forEach((id) => errors.push(`scenario '${id}' is defined twice`));
  duplicates(pairs.map((p) => `${p.network}/${p.sdk}`)).forEach((key) =>
    errors.push(`pair '${key}' is defined twice`),
  );

  const networkByName = new Map(networks.map((n) => [n.name, n]));
  const scenarioIds = new Set(scenarios.map((s) => s.id));
  for (const pair of pairs) {
    if (!networkByName.has(pair.network)) errors.push(`pair names unknown network '${pair.network}'`);
    for (const id of pair.excluded_scenarios) {
      if (!scenarioIds.has(id)) errors.push(`pair ${pair.network}/${pair.sdk} excludes unknown scenario '${id}'`);
    }
  }
  for (const scenario of scenarios) {
    for (const name of scenario.networks) {
      const network = networkByName.get(name);
      if (!network) errors.push(`scenario '${scenario.id}' names unknown network '${name}'`);
      else if (network.profile !== scenario.profile) {
        errors.push(`scenario '${scenario.id}' is ${scenario.profile} but network '${name}' is ${network.profile}`);
      }
    }
    if (scenario.phase === 'post-restart') {
      const origin = scenarios.find((s) => s.id === scenario.restart_of);
      if (!scenario.restart_of) errors.push(`post-restart scenario '${scenario.id}' must name restart_of`);
      else if (!origin) errors.push(`scenario '${scenario.id}' restarts unknown scenario '${scenario.restart_of}'`);
      else if (origin.phase !== 'main' || origin.profile !== scenario.profile || origin.sdk !== scenario.sdk) {
        errors.push(`scenario '${scenario.id}' must restart a main-phase scenario of the same profile and sdk`);
      }
    } else if (scenario.restart_of) {
      errors.push(`scenario '${scenario.id}' names restart_of but is not a post-restart scenario`);
    }
    const runnable = networksOf(scenario, networks).some((network) =>
      pairs.some((pair) => pair.network === network.name && pair.sdk === scenario.sdk),
    );
    if (!runnable) {
      errors.push(`scenario '${scenario.id}' has no pair for sdk '${scenario.sdk}' on any of its networks`);
    }
  }

  if (errors.length > 0) {
    throw new Error(`invalid qualification manifest:\n  ${errors.join('\n  ')}`);
  }
  return { scenarios, networks, pairs, not_covered: notCovered };
}

/** The networks a scenario applies to. */
export function networksOf(scenario: Scenario, networks: readonly Network[]): readonly Network[] {
  return networks.filter(
    (network) =>
      network.profile === scenario.profile &&
      (scenario.networks.length === 0 || scenario.networks.includes(network.name)),
  );
}

export interface Selection {
  readonly profile: Profile;
  readonly sdk: string;
  readonly network: string;
  readonly phase: Phase;
  /** Scenario ids to run; empty runs every applicable scenario. */
  readonly ids?: readonly string[];
}

/** Scenarios one driver leg runs on one network in one phase. */
export function selectScenarios(manifest: Manifest, selection: Selection): readonly Scenario[] {
  const network = manifest.networks.find((n) => n.name === selection.network);
  if (!network) throw new Error(`unknown network '${selection.network}'`);
  if (network.profile !== selection.profile) {
    throw new Error(`network '${network.name}' belongs to the ${network.profile} profile, not ${selection.profile}`);
  }
  const unknown = (selection.ids ?? []).filter((id) => !manifest.scenarios.some((s) => s.id === id));
  if (unknown.length > 0) throw new Error(`unknown scenario ids: ${unknown.join(', ')}`);
  return manifest.scenarios.filter(
    (scenario) =>
      scenario.sdk === selection.sdk &&
      scenario.phase === selection.phase &&
      networksOf(scenario, manifest.networks).some((n) => n.name === network.name) &&
      (!selection.ids?.length || selection.ids.includes(scenario.id)),
  );
}

function readScenario(raw: Table, error: (message: string) => void): Scenario {
  const id = string(raw.id, (m) => error(`id ${m}`));
  if (id && !ID.test(id)) error(`id '${id}' must be lowercase words joined by hyphens`);
  const profile = oneOf(raw.profile, PROFILES, (m) => error(`profile ${m}`));
  const budget = string(raw.step_budget, (m) => error(`step_budget ${m}`));
  try {
    if (budget) parseBudget(budget);
  } catch (e) {
    error((e as Error).message);
  }
  const actions = stringList(raw.actions, (m) => error(`actions ${m}`), false);
  if (actions.length === 0) error('actions must name at least one action');
  return {
    id,
    title: string(raw.title, (m) => error(`title ${m}`)),
    profile,
    sdk: string(raw.sdk, (m) => error(`sdk ${m}`)),
    runtime: raw.runtime === undefined ? 'native' : string(raw.runtime, (m) => error(`runtime ${m}`)),
    networks: stringList(raw.networks, (m) => error(`networks ${m}`), true),
    phase: raw.phase === undefined ? 'main' : oneOf(raw.phase, PHASES, (m) => error(`phase ${m}`)),
    ...(raw.restart_of === undefined ? {} : { restart_of: string(raw.restart_of, (m) => error(`restart_of ${m}`)) }),
    actions,
    step_budget: budget,
    required: bool(raw.required, (m) => error(`required ${m}`)),
  };
}

function readNetwork(raw: Table, error: (message: string) => void): Network {
  return {
    name: string(raw.name, (m) => error(`name ${m}`)),
    profile: oneOf(raw.profile, PROFILES, (m) => error(`profile ${m}`)),
    description: raw.description === undefined ? '' : string(raw.description, (m) => error(`description ${m}`)),
  };
}

function readPair(raw: Table, error: (message: string) => void): Pair {
  const availability = oneOf(raw.availability, ['available', 'unavailable'] as const, (m) =>
    error(`availability ${m}`),
  );
  const reason = raw.reason === undefined ? undefined : string(raw.reason, (m) => error(`reason ${m}`));
  if (availability === 'unavailable' && !reason) error('an unavailable pair must give a reason');
  return {
    network: string(raw.network, (m) => error(`network ${m}`)),
    sdk: string(raw.sdk, (m) => error(`sdk ${m}`)),
    availability,
    excluded_scenarios: stringList(raw.excluded_scenarios, (m) => error(`excluded_scenarios ${m}`), true),
    ...(reason ? { reason } : {}),
  };
}

function tables(doc: Table, key: string): Table[] {
  const value = doc[key];
  if (value === undefined) return [];
  if (!Array.isArray(value)) throw new Error(`invalid qualification manifest: '${key}' must be an array of tables`);
  return value as Table[];
}

function string(value: unknown, error: (message: string) => void): string {
  if (typeof value !== 'string' || value.trim() === '') {
    error('must be a non-empty string');
    return '';
  }
  return value;
}

function bool(value: unknown, error: (message: string) => void): boolean {
  if (typeof value !== 'boolean') {
    error('must be true or false');
    return false;
  }
  return value;
}

function oneOf<T extends string>(value: unknown, allowed: readonly T[], error: (message: string) => void): T {
  if (typeof value !== 'string' || !allowed.includes(value as T)) {
    error(`must be one of ${allowed.join(', ')}`);
    return allowed[0]!;
  }
  return value as T;
}

function stringList(value: unknown, error: (message: string) => void, optional: boolean): string[] {
  if (value === undefined && optional) return [];
  if (!Array.isArray(value) || value.some((item) => typeof item !== 'string' || item === '')) {
    error('must be a list of non-empty strings');
    return [];
  }
  return value as string[];
}

function duplicates(values: readonly string[]): string[] {
  const seen = new Set<string>();
  const repeated = new Set<string>();
  for (const value of values) {
    if (value && seen.has(value)) repeated.add(value);
    seen.add(value);
  }
  return [...repeated];
}
