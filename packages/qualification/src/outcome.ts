import { isoDuration } from './duration.ts';
import type { Classification, Outcome, Phase, ScenarioResult } from './types.ts';

/**
 * Thrown by an action to report a non-pass with an explicit verdict. Anything
 * else an action throws is classified by {@link classifyError}.
 */
export class ScenarioVerdict extends Error {
  readonly outcome: Exclude<Outcome, 'passed'>;
  readonly classification: Classification | undefined;

  constructor(outcome: Exclude<Outcome, 'passed'>, reason: string, classification?: Classification) {
    super(reason);
    this.name = 'ScenarioVerdict';
    this.outcome = outcome;
    this.classification = classification;
  }
}

/** The product did something wrong. */
export const productFailure = (reason: string) => new ScenarioVerdict('failed', reason, 'product');
/** The run itself is misconfigured (missing secret, unreadable fixture). */
export const setupFailure = (reason: string) => new ScenarioVerdict('failed', reason, 'setup');
/** The network or another external dependency failed mid-scenario. */
export const environmentFailure = (reason: string) => new ScenarioVerdict('failed', reason, 'environment');
/** An external dependency was unavailable before the scenario could run. */
export const environmentBlocked = (reason: string) => new ScenarioVerdict('environment_blocked', reason);
/** The scenario does not apply to this run. */
export const skipped = (reason: string) => new ScenarioVerdict('skipped', reason);

/**
 * Patterns that mark an error as the environment's, not the product's: the
 * transport to an external dependency failed. Products add their own (an RPC
 * provider's rate-limit text, a faucet's error).
 */
export const DEFAULT_ENVIRONMENT_PATTERNS: readonly RegExp[] = [
  /\bECONNREFUSED\b/,
  /\bECONNRESET\b/,
  /\bETIMEDOUT\b/,
  /\bEAI_AGAIN\b/,
  /\bENOTFOUND\b/,
  /\bUND_ERR_(?:CONNECT_TIMEOUT|SOCKET|HEADERS_TIMEOUT)\b/,
  /\bfetch failed\b/i,
  /\b(?:429|502|503|504)\b.*\b(?:rpc|friendbot|faucet|horizon)\b/i,
];

export interface Classified {
  readonly outcome: Exclude<Outcome, 'passed'>;
  readonly classification?: Classification;
  readonly reason: string;
}

/**
 * Classifies what an action threw. A {@link ScenarioVerdict} carries its own
 * verdict. Otherwise the error is the environment's only when its text (or its
 * cause's) matches an environment pattern; everything else, assertion errors
 * included, is a product failure. Defaulting to `product` is deliberate: an
 * unclassified failure that reads as the environment's is a defect the suite
 * stops reporting.
 */
export function classifyError(error: unknown, environmentPatterns: readonly RegExp[] = DEFAULT_ENVIRONMENT_PATTERNS): Classified {
  if (error instanceof ScenarioVerdict) {
    return {
      outcome: error.outcome,
      reason: error.message,
      ...(error.classification ? { classification: error.classification } : {}),
    };
  }
  const reason = describe(error);
  const environmental = environmentPatterns.some((pattern) => pattern.test(reason));
  return { outcome: 'failed', classification: environmental ? 'environment' : 'product', reason };
}

function describe(error: unknown): string {
  const parts: string[] = [];
  let current: unknown = error;
  for (let depth = 0; current !== undefined && current !== null && depth < 5; depth += 1) {
    if (current instanceof Error) {
      const code = (current as Error & { code?: unknown }).code;
      parts.push(typeof code === 'string' ? `${current.message} (${code})` : current.message);
      current = current.cause;
    } else {
      parts.push(String(current));
      break;
    }
  }
  return parts.join(': ') || 'unknown error';
}

/**
 * Whether a result fails the run. A product or setup failure does; an
 * environment failure or an environment-blocked scenario does not, because
 * leaving a schedule red through a network outage is how a signal stops being
 * read. Both still cost the run its `full` claim when the scenario is required.
 */
export function blocksConclusion(result: { readonly outcome: Outcome; readonly classification?: Classification }): boolean {
  return result.outcome === 'failed' && (result.classification === 'product' || result.classification === 'setup');
}

export interface ResultInput {
  readonly scenarioId: string;
  readonly sdk: string;
  readonly runtime: string;
  readonly network: string;
  readonly phase: Phase;
  readonly outcome: Outcome;
  readonly reason?: string;
  readonly classification?: Classification;
  readonly embeddedRetry?: boolean;
  readonly durationMs: number;
}

/** Builds a result, refusing the shapes the report would misread. */
export function buildResult(input: ResultInput): ScenarioResult {
  if (input.outcome !== 'passed' && !input.reason) {
    throw new Error(`scenario ${input.scenarioId} reports ${input.outcome} without a reason`);
  }
  if (input.outcome === 'failed' && !input.classification) {
    throw new Error(`scenario ${input.scenarioId} failed without a classification`);
  }
  if (input.outcome !== 'failed' && input.classification) {
    throw new Error(`scenario ${input.scenarioId} is ${input.outcome} but carries a classification`);
  }
  return {
    scenario_id: input.scenarioId,
    sdk: input.sdk,
    runtime: input.runtime,
    network: input.network,
    phase: input.phase,
    outcome: input.outcome,
    ...(input.reason ? { reason: input.reason } : {}),
    ...(input.classification ? { classification: input.classification } : {}),
    embedded_retry: input.embeddedRetry ?? false,
    duration: isoDuration(input.durationMs),
  };
}
