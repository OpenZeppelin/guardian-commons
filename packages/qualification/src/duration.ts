const UNIT_MS: Readonly<Record<string, number>> = { ms: 1, s: 1_000, m: 60_000, h: 3_600_000 };

/** Parses a step budget such as `500ms`, `30s`, `5m` or `1h` into milliseconds. */
export function parseBudget(budget: string): number {
  const match = /^(\d+)(ms|s|m|h)$/.exec(budget.trim());
  if (!match) {
    throw new Error(`step budget '${budget}' must be a whole number followed by ms, s, m or h`);
  }
  const value = Number(match[1]) * (UNIT_MS[match[2]!] ?? 0);
  if (value <= 0) throw new Error(`step budget '${budget}' must be positive`);
  return value;
}

/** Renders milliseconds as an ISO 8601 duration to the millisecond, for example `PT1M5.25S`. */
export function isoDuration(milliseconds: number): string {
  const total = Math.max(0, Math.round(milliseconds));
  const hours = Math.floor(total / 3_600_000);
  const minutes = Math.floor((total % 3_600_000) / 60_000);
  const seconds = (total % 60_000) / 1000;
  let rendered = 'PT';
  if (hours > 0) rendered += `${hours}H`;
  if (minutes > 0) rendered += `${minutes}M`;
  if (seconds > 0 || (hours === 0 && minutes === 0)) rendered += `${seconds}S`;
  return rendered;
}
