import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

import { defineQualification } from '../../src/vitest.ts';
import { productFailure } from '../../src/outcome.ts';

defineQualification<{ greeting: string }>({
  manifestDir: join(dirname(fileURLToPath(import.meta.url)), 'manifest'),
  sdk: 'ts',
  context: () => ({ greeting: 'hi' }),
  // The sample's own server: a transport error naming it is the product's.
  reclassify: (verdict, error) =>
    verdict.classification === 'environment' && String((error as Error).message).includes('own server')
      ? { ...verdict, classification: 'product' }
      : verdict,
  actions: {
    ok: async (ctx) => {
      if (ctx.greeting !== 'hi') throw productFailure('context not built');
    },
    save: async (_ctx, _s, state) => state.save('value', 42),
    load: async (_ctx, _s, state) => {
      if (state.load<number>('value') !== 42) throw productFailure('value lost');
    },
    boom: async () => {
      throw new Error('expected 2 approvals, got 1');
    },
    'network-down': async () => {
      throw new TypeError('fetch failed', { cause: Object.assign(new Error('x'), { code: 'ECONNREFUSED' }) });
    },
    'own-server-down': async () => {
      throw new TypeError('fetch failed (own server)', { cause: Object.assign(new Error('x'), { code: 'ECONNREFUSED' }) });
    },
    slow: () => new Promise((resolve) => setTimeout(resolve, 2_000)),
  },
});
