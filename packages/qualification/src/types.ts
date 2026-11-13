/**
 * Shared vocabulary of a qualification run. Product repositories define their
 * own scenarios, networks and SDK names; the rules that turn results into a
 * verdict live here so every product reads a run the same way.
 */

export type Profile = 'deterministic' | 'live';

/** Which run of a stack a scenario belongs to; `post-restart` runs after the stack restarts the server. */
export type Phase = 'main' | 'post-restart';

export type Outcome = 'passed' | 'failed' | 'skipped' | 'environment_blocked';

/**
 * Who a failure is about: the product under test, the environment it ran in
 * (network, RPC, faucet), or the run's own setup (missing secret, bad config).
 */
export type Classification = 'product' | 'environment' | 'setup';

export type Availability = 'available' | 'unavailable';

export interface Scenario {
  readonly id: string;
  readonly title: string;
  readonly profile: Profile;
  /** The SDK (driver leg) that runs it, as the product names its SDKs. */
  readonly sdk: string;
  readonly runtime: string;
  /** Networks the scenario applies to; empty means every network of its profile. */
  readonly networks: readonly string[];
  readonly phase: Phase;
  /** For a `post-restart` scenario: the main-phase scenario whose saved state it reads. */
  readonly restart_of?: string;
  /** Action names, resolved by the product's driver. */
  readonly actions: readonly string[];
  /** Upper bound on the scenario's run time, for example `30s` or `5m`. */
  readonly step_budget: string;
  readonly required: boolean;
}

export interface Network {
  readonly name: string;
  readonly profile: Profile;
  readonly description: string;
}

export interface Pair {
  readonly network: string;
  readonly sdk: string;
  readonly availability: Availability;
  /** Scenarios that run on this pair but are not required on it. */
  readonly excluded_scenarios: readonly string[];
  readonly reason?: string;
}

export interface Manifest {
  readonly scenarios: readonly Scenario[];
  readonly networks: readonly Network[];
  readonly pairs: readonly Pair[];
  /** Surfaces the product knows a run does not cover, stated in every report. */
  readonly not_covered: readonly string[];
}

export interface ScenarioResult {
  readonly scenario_id: string;
  readonly sdk: string;
  readonly runtime: string;
  readonly network: string;
  readonly phase: Phase;
  readonly outcome: Outcome;
  readonly reason?: string;
  readonly classification?: Classification;
  readonly embedded_retry: boolean;
  /** ISO 8601 duration, for example `PT12S`. */
  readonly duration: string;
}

/** What one driver leg writes; the report folds legs together. */
export interface LegResults {
  readonly run_id: string;
  readonly sdk: string;
  readonly phase: Phase;
  readonly scenario_results: readonly ScenarioResult[];
}

export type Conclusion = 'success' | 'failure';

export type QualificationClaim = 'full' | 'partial' | 'none';

export type Trigger = 'schedule' | 'dispatch' | 'pull_request' | 'push' | 'local' | 'pre_release';

export interface ArtifactSet {
  readonly image_digest: string;
  readonly image_revision: string;
  /** `branch`: built from the checkout; `published`: a pulled image. */
  readonly pairing: 'branch' | 'published';
  readonly sdk_versions?: Readonly<Record<string, string>>;
}

/** One required entry: a scenario, on a network, run by an SDK. */
export interface RequiredEntry {
  readonly scenario_id: string;
  readonly network: string;
  readonly sdk: string;
}

export interface RunResult {
  readonly run_id: string;
  readonly product: string;
  readonly started_at: string;
  readonly trigger: Trigger;
  readonly profile: Profile;
  readonly networks: readonly string[];
  readonly artifact_set: ArtifactSet;
  readonly filtered: boolean;
  readonly scenario_results: readonly ScenarioResult[];
  readonly required: readonly RequiredEntry[];
  /** Required entries with no passing result, so a `partial` claim names what is missing. */
  readonly unmet_required: readonly RequiredEntry[];
  readonly conclusion: Conclusion;
  readonly qualification_claim: QualificationClaim;
  readonly not_covered: readonly string[];
}
