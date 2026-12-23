import type { SurfaceUpdate } from "../../gen/proto/jbot/v1/spatial_pb";

export const MAX_CELLS = 12000;

/** A lost delta invalidates the chain. Never paint a partial map as complete. */
export class Surface {
  readonly cells = new Set<number>();
  private session = "";
  private revision = 0;
  private receivedAt = 0;
  private waiting = true;
  private verified = 0n;
  private readonly retired: string[] = [];

  isFresh(now = performance.now()) {
    return !this.needsSnapshot && now - this.receivedAt < 5500;
  }

  /** Time since the phone last confirmed the surface, changed or not. */
  ageMs(now = performance.now()) {
    return this.waiting ? Infinity : now - this.receivedAt;
  }

  get needsSnapshot() {
    return this.waiting;
  }

  clear() {
    this.cells.clear();
    this.waiting = true;
    this.verified = 0n;
  }

  confirm(check: bigint) {
    this.verified = check;
  }

  activeCheck(check: bigint, now = performance.now()) {
    return check === this.verified && this.cells.size && this.isFresh(now) ? check : 0n;
  }

  apply(update: SurfaceUpdate, now = performance.now()) {
    const { sessionId, revision, snapshot } = update;
    const wasLive = !this.waiting;
    if (!this.isFresh(now) && wasLive) this.clear();
    // Keep the high-water mark across gaps: a delayed snapshot must not roll back
    // the replica to before an obstacle was added. A new session restarts at 1.
    if (!sessionId || !revision || this.retired.includes(sessionId)) return wasLive && this.waiting;
    if (this.session !== sessionId) {
      if (this.session) {
        this.retired.push(this.session);
        if (this.retired.length > 8) this.retired.shift();
      }
      this.clear();
      this.session = sessionId;
      this.revision = 0;
    }
    if (revision <= this.revision) return wasLive && this.waiting;
    const consecutive = revision === this.revision + 1;
    this.revision = revision;
    if (!snapshot && (this.waiting || !consecutive)) {
      this.clear();
      return wasLive;
    }
    if (snapshot) this.clear();
    for (const cell of update.removed) this.cells.delete(cell);
    for (const cell of update.added) {
      this.cells.add(cell);
      if (this.cells.size > MAX_CELLS) {
        this.clear();
        return wasLive;
      }
    }
    this.receivedAt = now;
    this.waiting = false;
    const changed = snapshot || !!(update.added.length || update.removed.length);
    if (changed) this.verified = 0n;
    return changed;
  }

  write(positions: Float32Array) {
    let i = 0;
    for (const key of this.cells) {
      positions[i++] = ((key & 2047) - 1023.5) / 20;
      positions[i++] = (((key >>> 11) & 1023) - 511.5) / 20;
      positions[i++] = ((key >>> 21) - 1023.5) / 20;
    }
  }
}
