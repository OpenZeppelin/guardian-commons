import { describe, expect, it } from 'vitest';

import { conclusion, qualificationClaim, requiredEntries } from '../src/derive.ts';
import { manifest, result } from './fixtures.ts';

describe('required entries', () => {
  it('follow networks, pairs and exclusions', () => {
    const entries = requiredEntries(manifest(), 'deterministic', ['chain-one', 'chain-two']);
    expect(entries).toEqual([
      { scenario_id: 'det-a', network: 'chain-one', sdk: 'ts' },
      { scenario_id: 'det-b', network: 'chain-one', sdk: 'ts' },
    ]);
  });

  it('cover only the networks the run used', () => {
    expect(requiredEntries(manifest(), 'live', ['public'])).toHaveLength(1);
    expect(requiredEntries(manifest(), 'live', [])).toHaveLength(0);
  });
});

describe('claim and conclusion', () => {
  const required = requiredEntries(manifest(), 'deterministic', ['chain-one']);

  it('claims full only when every required entry passed', () => {
    const results = [result('det-a', 'chain-one', 'passed'), result('det-b', 'chain-one', 'passed')];
    expect(qualificationClaim(results, required, false)).toBe('full');
    expect(qualificationClaim(results.slice(0, 1), required, false)).toBe('partial');
  });

  it('does not let one network stand in for another', () => {
    const results = [result('det-a', 'chain-two', 'passed'), result('det-b', 'chain-one', 'passed')];
    expect(qualificationClaim(results, required, false)).toBe('partial');
  });

  it('needs every phase of an entry to pass', () => {
    const results = [
      result('det-a', 'chain-one', 'passed'),
      result('det-b', 'chain-one', 'passed'),
      result('det-b', 'chain-one', 'failed', 'product', 'post-restart'),
    ];
    expect(qualificationClaim(results, required, false)).toBe('partial');
  });

  it('claims nothing when filtered or when nothing is required', () => {
    const results = [result('det-a', 'chain-one', 'passed'), result('det-b', 'chain-one', 'passed')];
    expect(qualificationClaim(results, required, true)).toBe('none');
    expect(qualificationClaim(results, [], false)).toBe('none');
  });

  it('fails only on product and setup failures', () => {
    expect(conclusion([result('det-a', 'chain-one', 'failed', 'product')])).toBe('failure');
    expect(conclusion([result('det-a', 'chain-one', 'failed', 'setup')])).toBe('failure');
    expect(conclusion([result('det-a', 'chain-one', 'failed', 'environment')])).toBe('success');
    expect(conclusion([result('det-a', 'chain-one', 'environment_blocked')])).toBe('success');
  });

  it('an environment-blocked run can succeed and still claim less than full', () => {
    const results = [result('det-a', 'chain-one', 'passed'), result('det-b', 'chain-one', 'environment_blocked')];
    expect(conclusion(results)).toBe('success');
    expect(qualificationClaim(results, required, false)).toBe('partial');
  });
});
