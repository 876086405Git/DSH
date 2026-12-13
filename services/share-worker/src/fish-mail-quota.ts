// A single rolling hour across all recipients and Cloudflare locations.
// Only the digest used to name the object leaves the ingress Worker.
import { json } from './api';

const HOUR = 3_600_000;
const MAX_POSTS = 128;
const MAX_BYTES = 256 * 1024;

interface Delivery { at: number; bytes: number }

export class FishMailQuota {
  now = () => Date.now();

  constructor(private readonly state: DurableObjectState) {}

  private window(): { live: Delivery[]; now: number; pruned: boolean } {
    const deliveries = this.state.storage.kv.get<Delivery[]>('deliveries') ?? [];
    // Stored order is admission order. Older objects may contain raw clock
    // readings from before a correction; never age a later admission first.
    let last = -Infinity;
    for (const d of deliveries) {
      d.at = Math.max(last, d.at);
      last = d.at;
    }
    const now = Math.max(this.now(), last);
    const live = deliveries.filter(d => d.at > now - HOUR);
    return { live, now, pruned: live.length < deliveries.length };
  }

  // The Worker calls this only after accepting a non-empty, bounded frame.
  async fetch(request: Request): Promise<Response> {
    const bytes = Number(await request.text());
    const { live, now, pruned } = this.window();
    const allowed = live.length < MAX_POSTS && live.reduce((sum, d) => sum + d.bytes, bytes) <= MAX_BYTES;
    if (allowed) live.push({ at: now, bytes });
    if (allowed || pruned) {
      this.state.storage.kv.put('deliveries', live);
      if (pruned || live.length === 1) await this.state.storage.setAlarm(live[0]!.at + HOUR);
    }
    if (allowed) return new Response(null, { status: 204 });
    // Backoff is relative to wall time, not the clamped admission clock.
    const retryAfter = Math.max(1, Math.ceil((live[0]!.at + HOUR - this.now()) / 1000));
    return json(429, { error: 'rate_limited' }, { 'Retry-After': String(retryAfter) });
  }

  async alarm(): Promise<void> {
    const { live } = this.window();
    if (!live.length) return this.state.storage.deleteAll();
    this.state.storage.kv.put('deliveries', live);
    await this.state.storage.setAlarm(live[0]!.at + HOUR);
  }
}
