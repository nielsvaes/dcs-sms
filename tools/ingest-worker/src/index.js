// index.js — the dcs-sms community-prefab ingest worker.
//
//   POST /v1/submit   multipart: meta (JSON), prefab (file), image (0-6 files)
//   GET  /v1/health   liveness
//
// A submission becomes a pull request on the catalog repo; a human merge stays
// the gate, and the catalog's validate.yml runs on the PR to prove the prefab
// is pure data. See docs/superpowers/specs/2026-09-19-community-prefab-upload.md.
//
// Every submission is signed with the submitter's per-install Ed25519 key
// (auth.js). The key is trusted on first use (identity.js): it proves "same
// submitter as before", never who they are. An author name belongs to the key
// behind its earliest merged catalog entry, so unmerged PRs claim nothing. The
// shared-key HMAC layer from the spec is not implemented. Other protections:
// size caps, per-IP and per-key limits, the global draft breaker, the hard
// global PR cap, and the manual merge. Keys cost nothing to make, so per-key
// limits and BANNED_KEYS are advisory, not a security boundary.

import { parseSubmission, buildSidecar, slugify, sha256Hex, verifyContentHashes,
  checkBodyHeaders, SubmissionError } from './submission.js';
import { makeClient } from './github.js';
import * as ratelimit from './ratelimit.js';
import * as auth from './auth.js';
import * as identity from './identity.js';

class ConfigError extends Error {}

function json(status, body, headers = {}) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json', ...headers },
  });
}

function config(env) {
  return {
    repo: env.GITHUB_REPO,
    base: env.BASE_BRANCH || 'main',
    perIp: Number(env.LIMIT_PER_IP_HOUR || 10),
    perKeyHour: Number(env.LIMIT_PER_KEY_HOUR || 5),
    perKeyDay: Number(env.LIMIT_PER_KEY_DAY || 20),
    globalDraft: Number(env.LIMIT_GLOBAL_HOUR || 60),
    // Hard cap on PRs opened per hour across all submitters; past it, 429.
    globalPrHour: Number(env.LIMIT_GLOBAL_PR_HOUR || 100),
    banned: String(env.BANNED_KEYS || '').split(',').map((k) => k.trim()).filter(Boolean),
  };
}

// A file on the base branch, parsed as JSON, or null.
async function readBaseJson(fetchFn, cfg, path) {
  try {
    const res = await fetchFn(`https://raw.githubusercontent.com/${cfg.repo}/${cfg.base}/${path}`);
    return res.ok ? await res.json() : null;
  } catch {
    return null;
  }
}

// Manifest entries on the base branch, or [] if the index can't be read (a
// missed dedup only costs a reviewer a duplicate PR; it must not block uploads).
async function loadIndex(fetchFn, cfg) {
  const data = await readBaseJson(fetchFn, cfg, 'index.json');
  return data && Array.isArray(data.prefabs) ? data.prefabs : [];
}

// First free stem: <slug>, <slug>-2, <slug>-3 ... checked against both the
// manifest and the branch itself (the manifest can lag a fresh merge).
async function freeSlug(gh, cfg, base, index) {
  const taken = new Set(index.map((e) => String(e.path || '')));
  for (let n = 1; n <= 50; n++) {
    const slug = n === 1 ? base : `${base}-${n}`;
    const path = `prefabs/${slug}.prefab`;
    if (taken.has(path)) continue;
    if (!(await gh.fileExists(path, cfg.base))) return slug;
  }
  throw new SubmissionError(409, 'could not find a free name for this prefab; rename it and retry');
}

// First line of every PR body the worker writes. findOpenSubmission matches
// only a body whose first line is exactly this, and user text can never start
// the body or contain "<!--" (see inline/fenced), so the marker is
// worker-only and can't be forged to block another submission.
export function marker(sha) {
  return '<!-- dcs-sms-prefab-sha256:' + sha + ' -->';
}

const CONTROL = /[\u0000-\u0008\u000b-\u001f\u007f-\u009f\u2028\u2029]/g;

// Stop @mentions from notifying anyone: a zero-width space after the @.
function noMentions(s) {
  return String(s).replace(/@/g, '@\u200b');
}

// Plain one-line text (PR title, commit message): no newlines or control
// characters, no mentions.
export function plain(s) {
  return noMentions(String(s).replace(/[\r\n\t]/g, ' ').replace(CONTROL, ' '));
}

// Untrusted text shown inline in markdown: one line, HTML and markdown
// punctuation escaped (so no links, images, emphasis or HTML comments), no
// mentions.
export function inline(s) {
  return noMentions(String(s)
    .replace(/[\r\n\t]/g, ' ')
    .replace(CONTROL, ' ')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/[\\`*_{}[\]()#+\-.!|~:]/g, '\\$&'));
}

// Untrusted multi-line text as a fenced code block, so nothing in it renders.
// The fence is one backtick longer than the longest backtick run inside.
export function fenced(s) {
  const body = noMentions(String(s).replace(/\r\n?/g, '\n').replace(CONTROL, ' ')
    .replace(/<!--/g, '<!\u200b--'));
  const longest = Math.max(0, ...(body.match(/`+/g) || []).map((r) => r.length));
  const fence = '`'.repeat(Math.max(3, longest + 1));
  return fence + 'text\n' + body + '\n' + fence;
}

// Worker-written trust lines first, then the submitter's text, escaped and
// labelled as unverified.
function prBody(meta, sha, draft, who) {
  const lines = [
    marker(sha),
    '### Checked by the ingest worker',
    '',
    '- Prefab SHA-256: `' + sha + '`',
    '- Submitter key: `' + who.fingerprint + '` — ' + (who.priorSubmissions === 0
      ? 'first submission from this key'
      : who.priorSubmissions + ' earlier submission(s) from this key'),
  ];
  if (who.handleConflict) {
    lines.push('', '> **Author name conflict:** merged catalog entries by this author name were ' +
      'submitted with a different key (`' + who.handleOwner + "`). Check this isn't someone else's " +
      'name before merging.');
  }
  if (draft) lines.push('', '> Opened as a draft: the hourly submission breaker tripped.');
  lines.push(
    '',
    '_The key proves the same submitter as before, not who they are._',
    '',
    '### Submitter-supplied (unverified)',
    '',
    '- Name: ' + inline(meta.name),
    '- Author (self-declared): ' + inline(meta.author),
    '- Tags: ' + (meta.tags.length ? meta.tags.map(inline).join(', ') : '(none)'),
    '- Client: ' + inline(meta.client || '(unknown)'),
    '- Description:',
    '',
    fenced(meta.description),
    '',
    '_Submitted from the Mission Editor via the dcs-sms ingest worker._',
  );
  return lines.join('\n');
}

export async function submit(request, env, deps = {}) {
  const fetchFn = deps.fetch || fetch;
  const now = deps.now || (() => new Date());
  const cfg = config(env);
  // No default catalog: a worker deployed from the template must not open PRs
  // anywhere until it has been pointed at a repo.
  if (!cfg.repo || !/^[\w.-]+\/[\w.-]+$/.test(cfg.repo) || cfg.repo.startsWith('OWNER/')) {
    throw new ConfigError('GITHUB_REPO is not configured');
  }

  const nowSec = Math.floor(now().getTime() / 1000);
  const ip = request.headers.get('cf-connecting-ip') || '';
  // Cheap gates before the body is read: IP limit (read-only), body size
  // headers, and the shape of the signature headers.
  const early = await ratelimit.peekIp(env.RATE_KV, ip, cfg, nowSec);
  if (!early.allowed) {
    return json(429, { error: 'too many submissions; try again later' },
      { 'retry-after': String(early.retryAfter) });
  }
  checkBodyHeaders(request.headers);
  auth.checkHeaderShape(request.headers);

  const sub = await parseSubmission(request);
  const signer = await auth.verify(request.headers, sub.metaText,
    { kv: env.RATE_KV, nowSec, banned: cfg.banned });
  // The signed meta carries the content hashes; this ties the bytes to the key.
  await verifyContentHashes(sub);

  const rl = await ratelimit.check(env.RATE_KV, ip, cfg, nowSec, signer.fingerprint);
  if (!rl.allowed) {
    const why = rl.reason === 'key-day' ? 'too many submissions today; try again tomorrow'
      : rl.reason === 'global' ? 'the catalog is getting too many submissions right now; try again later'
        : 'too many submissions; try again later';
    return json(429, { error: why }, { 'retry-after': String(rl.retryAfter) });
  }

  const sha = sub.meta.prefab_sha256;   // checked by verifyContentHashes
  const index = await loadIndex(fetchFn, cfg);
  const dup = index.find((e) => e.sha256 === sha);
  if (dup) return json(409, { error: 'this prefab is already in the catalog', existing: dup.name });

  const gh = makeClient({ token: env.GITHUB_TOKEN, repo: cfg.repo, fetchFn });
  // A byte-identical prefab still awaiting review is also a duplicate, or
  // repeated Submit clicks fill the queue with copies. Matched on the hash
  // marker line prBody() writes first. Closed PRs don't count: a rejected submission can
  // be fixed and resent. `existing` keeps older clients' "Already in the
  // catalog as …" message truthful; newer ones use pr_url.
  const pending = await gh.findOpenSubmission(marker(sha));
  if (pending) {
    const name = pending.title.replace(/^Community submission: /, '').split(String.fromCharCode(0x200b)).join('');
    return json(409, {
      error: 'this prefab is already awaiting review',
      existing: `${name} (awaiting review)`,
      pr_url: pending.url,
    });
  }
  const slug = await freeSlug(gh, cfg, slugify(sub.meta.name), index);
  const imagePaths = sub.images.map((img, i) => `${slug}/${i + 1}.${img.ext}`);
  const stamp = now().toISOString().replace(/\.\d{3}Z$/, 'Z');
  const sidecar = buildSidecar(sub.meta, imagePaths, stamp, signer.fingerprint);
  const known = await identity.lookup(env.RATE_KV, signer.fingerprint);
  const handleOwner = await identity.handleOwner(index, sub.meta.author,
    (path) => readBaseJson(fetchFn, cfg, path));
  const who = {
    fingerprint: signer.fingerprint,
    priorSubmissions: known.priorSubmissions,
    handleOwner,
    handleConflict: handleOwner !== null && handleOwner !== signer.fingerprint,
  };

  const files = [
    { path: `prefabs/${slug}.prefab`, bytes: sub.prefab },
    { path: `prefabs/${slug}.meta.json`,
      bytes: new TextEncoder().encode(JSON.stringify(sidecar, null, 2) + '\n') },
    ...sub.images.map((img, i) => ({ path: `images/${imagePaths[i]}`, bytes: img.bytes })),
  ];
  const submissionId = crypto.randomUUID();
  const pr = await gh.openPullRequest({
    base: cfg.base,
    branch: `submission/${slug}-${submissionId.slice(0, 8)}`,
    files,
    message: `add prefab: ${plain(sub.meta.name)}`,
    title: `Community submission: ${plain(sub.meta.name)}`,
    body: prBody(sub.meta, sha, rl.draft, who),
    draft: rl.draft,
    labels: who.handleConflict
      ? ['community-submission', 'needs-review: handle-conflict']
      : ['community-submission'],
  });
  // Only an accepted submission registers the key. The author name is not
  // claimed here; merging the PR is what makes it count (identity.handleOwner).
  await identity.record(env.RATE_KV, signer.fingerprint, stamp);
  await ratelimit.recordPr(env.RATE_KV, nowSec);
  return json(202, { submission_id: submissionId, pr_url: pr.url, submitter_key: signer.fingerprint });
}

export async function handle(request, env, deps = {}) {
  const url = new URL(request.url);
  if (url.pathname === '/v1/health' && request.method === 'GET') {
    return json(200, { ok: true });
  }
  if (url.pathname !== '/v1/submit') return json(404, { error: 'not found' });
  if (request.method !== 'POST') return json(405, { error: 'use POST' }, { allow: 'POST' });
  try {
    return await submit(request, env, deps);
  } catch (e) {
    if (e instanceof SubmissionError) return json(e.status, { error: e.message });
    if (e instanceof ConfigError) {
      console.error(e.message);
      return json(503, { error: 'submissions are not configured on this server' });
    }
    console.error(e && e.stack ? e.stack : e);
    return json(502, { error: 'submission could not be forwarded; try again later' });
  }
}

export default {
  fetch: (request, env) => handle(request, env),
};
