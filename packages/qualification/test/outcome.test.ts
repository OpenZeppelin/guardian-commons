import { describe, expect, it } from 'vitest';

import { isoDuration, parseBudget } from '../src/duration.ts';
import { buildResult, classifyError, environmentBlocked, setupFailure } from '../src/outcome.ts';

describe('classification', () => {
  it('reads an explicit verdict', () => {
    expect(classifyError(setupFailure('no secret'))).toEqual({
      outcome: 'failed',
      classification: 'setup',
      reason: 'no secret',
    });
    expect(classifyError(environmentBlocked('rpc down'))).toEqual({ outcome: 'environment_blocked', reason: 'rpc down' });
  });

  it('treats transport errors, including a cause, as the environment', () => {
    const error = new TypeError('fetch failed', { cause: Object.assign(new Error('connect'), { code: 'ECONNREFUSED' }) });
    expect(classifyError(error).classification).toBe('environment');
  });

  it('defaults everything else to the product', () => {
    expect(classifyError(new Error('expected 2 signatures, got 1')).classification).toBe('product');
    expect(classifyError('a string').classification).toBe('product');
  });

  it('takes product-specific patterns', () => {
    expect(classifyError(new Error('friendbot is busy'), [/friendbot is busy/]).classification).toBe('environment');
  });
});

describe('results', () => {
  const base = { scenarioId: 's', sdk: 'ts', runtime: 'native', network: 'n', phase: 'main' as const, durationMs: 1500 };

  it('refuse misleading shapes', () => {
    expect(() => buildResult({ ...base, outcome: 'failed', reason: 'x' })).toThrowError(/without a classification/);
    expect(() => buildResult({ ...base, outcome: 'skipped' })).toThrowError(/without a reason/);
    expect(() => buildResult({ ...base, outcome: 'passed', classification: 'product' })).toThrowError(
      /carries a classification/,
    );
    expect(buildResult({ ...base, outcome: 'passed' }).duration).toBe('PT1.5S');
  });
});

describe('durations', () => {
  it('parse budgets and render ISO durations', () => {
    expect(parseBudget('30s')).toBe(30_000);
    expect(parseBudget('5m')).toBe(300_000);
    expect(() => parseBudget('0s')).toThrowError(/positive/);
    expect(() => parseBudget('5 min')).toThrowError(/whole number/);
    expect(isoDuration(0)).toBe('PT0S');
    expect(isoDuration(3_725_000)).toBe('PT1H2M5S');
    expect(isoDuration(412)).toBe('PT0.412S');
    expect(isoDuration(60_000)).toBe('PT1M');
  });
});
