// ratelimit.js — fixed-window counters in Workers KV.
//
// KV is eventually consistent, so a burst can slip a few submissions past a
// limit. That is acceptable: this is a spam filter in front of a manual merge,
// not a quota. Past the global draft breaker PRs still open, but as drafts;
// past the hard global PR cap they are refused with 429.
//
// Limits: per IP per hour, per submitter key per hour and per day, the global
// hourly draft breaker, and a hard global cap on PRs opened per hour
// (globalPrHour). Every window is read before any is bumped, so a refused
// request doesn't consume quota. The PR cap is bumped only after a PR opens
// (recordPr), so refused or failed submissions never count against it.
//
// Per-key limits are advisory: a key is free to make, so anyone can rotate
// keys. The per-IP and global caps are the ones that hold.

const HOUR = 3600;
const DAY = 86400;

function key(prefix, id, span, nowSec) {
  return `${prefix}:${id}:${span}:${Math.floor(nowSec / span)}`;
}

async function count(kv, k) {
  return Number((await kv.get(k)) || 0);
}

async function bump(kv, k, span) {
  const n = (await count(kv, k)) + 1;
  // Expire well after the window closes; KV's minimum TTL is 60s.
  await kv.put(k, String(n), { expirationTtl: span * 2 });
  return n;
}

// Returns { allowed, retryAfter, draft, reason }.
// `limits` = { perIp, perKeyHour, perKeyDay, globalDraft, globalPrHour }. `fp` optional.
export async function check(kv, ip, limits, nowSec = Math.floor(Date.now() / 1000), fp = null) {
  const windows = [{ k: key('ip', ip || 'unknown', HOUR, nowSec), max: limits.perIp, span: HOUR, reason: 'connection' }];
  if (fp) {
    windows.push({ k: key('key', fp, HOUR, nowSec), max: limits.perKeyHour, span: HOUR, reason: 'key-hour' });
    windows.push({ k: key('key', fp, DAY, nowSec), max: limits.perKeyDay, span: DAY, reason: 'key-day' });
  }
  // Hard global cap, read here but bumped only by recordPr() once a PR opens.
  windows.push({ k: prKey(nowSec), max: limits.globalPrHour, span: HOUR, reason: 'global', readOnly: true });
  for (const w of windows) {
    if (w.max !== undefined && (await count(kv, w.k)) >= w.max) {
      return { allowed: false, retryAfter: w.span - (nowSec % w.span), draft: false, reason: w.reason };
    }
  }
  for (const w of windows) if (!w.readOnly) await bump(kv, w.k, w.span);
  const global = await bump(kv, key('global', 'all', HOUR, nowSec), HOUR);
  return { allowed: true, retryAfter: 0, draft: global > limits.globalDraft, reason: null };
}

const prKey = (nowSec) => key('prs', 'all', HOUR, nowSec);

// Read-only per-IP check, run before the body is parsed or the signature is
// verified, so an IP already over its limit costs no parse and no KV write.
// Returns { allowed, retryAfter }.
export async function peekIp(kv, ip, limits, nowSec = Math.floor(Date.now() / 1000)) {
  if (limits.perIp === undefined) return { allowed: true, retryAfter: 0 };
  const n = await count(kv, key('ip', ip || 'unknown', HOUR, nowSec));
  return n >= limits.perIp
    ? { allowed: false, retryAfter: HOUR - (nowSec % HOUR) }
    : { allowed: true, retryAfter: 0 };
}

// Count one opened PR against the hard global cap.
export async function recordPr(kv, nowSec = Math.floor(Date.now() / 1000)) {
  return bump(kv, prKey(nowSec), HOUR);
}
