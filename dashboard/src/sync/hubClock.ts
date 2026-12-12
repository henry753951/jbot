/** An estimate of the hub clock. Immutable: a better estimate is a new object. */
export interface HubClock {
  /** Hub time minus local time, in milliseconds. */
  readonly offsetMs: number;
  /** Current hub time in Unix milliseconds. */
  now(): number;
}

interface Sample {
  readonly roundTripMs: number;
  readonly offsetMs: number;
}

const SAMPLE_WINDOW = 16;

/** Local wall-clock time in Unix milliseconds, with sub-millisecond resolution. */
export function localNow(): number {
  return performance.timeOrigin + performance.now();
}

export function unixNsToMs(ns: bigint): number {
  return Number(ns) / 1e6;
}

export function unixMsToNs(ms: number): bigint {
  return BigInt(Math.round(ms * 1e6));
}

/**
 * Estimates the hub clock from TimeSync exchanges. Each sample assumes the hub
 * read its clock halfway through the round trip, so its error is at most half
 * the round trip; the estimate follows the fastest of the recent samples.
 */
export class HubClockEstimator {
  readonly #samples: Sample[] = [];
  #clock: HubClock | undefined;
  #roundTripMs: number | undefined;

  get clock(): HubClock | undefined {
    return this.#clock;
  }

  /** Round trip of the sample the estimate follows; its error is at most half of it. */
  get roundTripMs(): number | undefined {
    return this.#roundTripMs;
  }

  /** Adds one exchange, all times in Unix ms. Returns whether the estimate changed. */
  add(sentMs: number, hubMs: number, receivedMs: number): boolean {
    const roundTripMs = receivedMs - sentMs;
    if (roundTripMs < 0) return false;
    this.#samples.push({ roundTripMs, offsetMs: hubMs - (sentMs + roundTripMs / 2) });
    if (this.#samples.length > SAMPLE_WINDOW) this.#samples.shift();

    const best = this.#samples.reduce((fastest, sample) =>
      sample.roundTripMs < fastest.roundTripMs ? sample : fastest,
    );
    this.#roundTripMs = best.roundTripMs;
    const { offsetMs } = best;
    if (offsetMs === this.#clock?.offsetMs) return false;
    this.#clock = { offsetMs, now: () => localNow() + offsetMs };
    return true;
  }
}
