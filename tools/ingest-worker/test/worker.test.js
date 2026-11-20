import { test } from 'node:test';
import assert from 'node:assert/strict';

import { handle } from '../src/index.js';
import * as auth from '../src/auth.js';
import { slugify, sniffImage, cleanTags, CAPS } from '../src/submission.js';
import { toBase64 } from '../src/github.js';
import * as ratelimit from '../src/ratelimit.js';

const PNG = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1, 2, 3]);
const JPG = new Uint8Array([0xff, 0xd8, 0xff, 0xe0, 9, 9]);
const PREFAB = 'return {\n  meta = { name = "Test" },\n  groups = {},\n}\n';

function fakeKV() {
  const m = new Map();
  return {
    store: m,
    async get(k) { return m.has(k) ? m.get(k) : null; },
    async put(k, v) { m.set(k, v); },
  };
}

// Fake GitHub + raw.githubusercontent. Records every call; `existing` is the
// set of repo paths that exist on main; `index` is the served manifest;
// `sidecars` maps a repo path to the JSON served for it on main.
function fakeGitHub({ existing = [], index = [], openPrs = [], sidecars = {} } = {}) {
  const calls = [];
  const blobs = [];
  const fetchFn = async (url, init = {}) => {
    const method = init.method || 'GET';
    const body = init.body ? JSON.parse(init.body) : undefined;
    calls.push({ method, url, body });
    const ok = (obj, status = 200) => new Response(JSON.stringify(obj), { status });
    if (url.startsWith('https://raw.githubusercontent.com/')) {
      const p = url.replace(/^https:\/\/raw\.githubusercontent\.com\/[^/]+\/[^/]+\/[^/]+\//, '');
      if (p === 'index.json') return ok({ schema: 1, prefabs: index });
      return p in sidecars ? ok(sidecars[p]) : new Response('404: Not Found', { status: 404 });
    }
    const path = url.replace(/^https:\/\/api\.github\.com\/repos\/[^/]+\/[^/]+/, '');
    if (path.startsWith('/contents/')) {
      const p = decodeURI(path.slice('/contents/'.length).split('?')[0]);
      return existing.includes(p) ? ok({ path: p }) : new Response('{}', { status: 404 });
    }
    if (method === 'GET' && path === '/pulls?state=open&per_page=100') return ok(openPrs);
    if (path === '/git/ref/heads/main') return ok({ object: { sha: 'base-sha' } });
    if (path === '/git/commits/base-sha') return ok({ tree: { sha: 'base-tree' } });
    if (path === '/git/blobs') { blobs.push(body); return ok({ sha: `blob-${blobs.length}` }, 201); }
    if (path === '/git/trees') return ok({ sha: 'new-tree' }, 201);
    if (path === '/git/commits') return ok({ sha: 'new-commit' }, 201);
    if (path === '/git/refs') return ok({ ref: body.ref }, 201);
    if (path === '/pulls') return ok({ number: 7, html_url: 'https://github.com/o/r/pull/7' }, 201);
    if (path === '/issues/7/labels') return ok([]);
    return new Response('unexpected', { status: 500 });
  };
  return { fetchFn, calls, blobs };
}

function env(extra = {}) {
  return { GITHUB_TOKEN: 't', GITHUB_REPO: 'o/r', BASE_BRANCH: 'main', RATE_KV: fakeKV(), ...extra };
}

const META = {
  name: 'Test Site', author: 'Shuffle', description: 'A test.', tags: ['FOB', 'fob', ' Props '],
  client: 'me-mod 0.29.0',
};
const T0 = Math.floor(new Date('2026-09-26T12:00:00.123Z').getTime() / 1000);

async function newKey() {
  const kp = await crypto.subtle.generateKey({ name: 'Ed25519' }, true, ['sign', 'verify']);
  const pub = new Uint8Array(await crypto.subtle.exportKey('raw', kp.publicKey));
  return { kp, pubB64: Buffer.from(pub).toString('base64') };
}
const KEY = await newKey();
let nonceCounter = 0;

// Sign the way share_identity.lua does. `sign` overrides: { key, ts, nonce,
// signedMeta (sign different bytes than sent), omit (drop all headers) }.
async function signedHeaders(metaText, sign = {}) {
  const key = sign.key || KEY;
  const ts = sign.ts ?? T0;
  const nonce = sign.nonce || (++nonceCounter).toString(16).padStart(32, '0');
  const msg = auth.message(key.pubB64, ts, nonce, sign.signedMeta ?? metaText);
  const sig = new Uint8Array(await crypto.subtle.sign({ name: 'Ed25519' }, key.kp.privateKey,
    new TextEncoder().encode(msg)));
  return {
    'x-sms-pubkey': key.pubB64, 'x-sms-timestamp': String(ts), 'x-sms-nonce': nonce,
    'x-sms-signature': Buffer.from(sig).toString('base64'),
  };
}

const hexOf = async (bytes) => Buffer.from(await crypto.subtle.digest('SHA-256',
  typeof bytes === 'string' ? new TextEncoder().encode(bytes) : bytes)).toString('hex');

// Builds a signed multipart request the way the mod does. The content hashes
// are added to the signed meta from the bytes actually sent, unless `hashes`
// is false or overrides them ({ prefab_sha256, image_sha256 }). `headers`
// adds or (with null) removes request headers after signing.
async function submissionRequest({ meta, prefab = PREFAB, images = [], ip = '1.2.3.4', sign = {},
  hashes = true, headers: extraHeaders = {} } = {}) {
  const form = new FormData();
  let metaObj = meta === null ? null : { ...(meta || META) };
  if (metaObj && hashes !== false) {
    metaObj.prefab_sha256 = prefab === null ? '0'.repeat(64) : await hexOf(prefab);
    metaObj.image_sha256 = await Promise.all(images.map(hexOf));
    if (typeof hashes === 'object') Object.assign(metaObj, hashes);
  }
  const metaText = metaObj === null ? null : JSON.stringify(metaObj);
  if (metaText !== null) form.set('meta', metaText);
  if (prefab !== null) form.set('prefab', new Blob([prefab]), 'test.prefab');
  images.forEach((b, i) => form.append('image', new Blob([b]), `shot${i}.png`));
  // Serialise the form so the request carries an explicit Content-Length.
  const encoded = new Request('https://x', { method: 'POST', body: form });
  const body = new Uint8Array(await encoded.arrayBuffer());
  const headers = { 'cf-connecting-ip': ip, 'content-type': encoded.headers.get('content-type'),
    'content-length': String(body.length) };
  if (!sign.omit && metaText !== null) Object.assign(headers, await signedHeaders(metaText, sign));
  for (const [k, v] of Object.entries(extraHeaders)) {
    if (v === null) delete headers[k]; else headers[k] = v;
  }
  return new Request('https://ingest.example/v1/submit', { method: 'POST', body, headers });
}

const NOW = () => new Date('2026-09-26T12:00:00.123Z');

test('slugify matches the catalog stems', () => {
  assert.equal(slugify('AC Ammo and Fuel (Bombs) F/A'), 'ac-ammo-and-fuel-bombs-f-a');
  assert.equal(slugify('  Crew Chief 2.0 '), 'crew-chief-2-0');
  assert.equal(slugify('Café Défense'), 'cafe-defense');
  assert.equal(slugify('!!!'), 'prefab');
  assert.ok(slugify('x'.repeat(200)).length <= 60);
});

test('sniffImage recognises PNG/JPEG and rejects the rest', () => {
  assert.equal(sniffImage(PNG), 'png');
  assert.equal(sniffImage(JPG), 'jpg');
  assert.equal(sniffImage(new TextEncoder().encode('MZ\x90\x00')), null);
});

test('cleanTags lowercases, trims, de-duplicates', () => {
  assert.deepEqual(cleanTags(['FOB', 'fob', ' Props ', '', 3]), ['fob', 'props']);
  assert.throws(() => cleanTags('fob'));
});

test('toBase64 handles large arrays', () => {
  const big = new Uint8Array(200000).fill(65);
  assert.equal(Buffer.from(toBase64(big), 'base64').length, 200000);
});

test('happy path opens one PR with prefab, sidecar and images', async () => {
  const gh = fakeGitHub();
  const res = await handle(await submissionRequest({ images: [PNG, JPG] }), env(), { fetch: gh.fetchFn, now: NOW });
  assert.equal(res.status, 202);
  const out = await res.json();
  assert.equal(out.pr_url, 'https://github.com/o/r/pull/7');
  assert.match(out.submission_id, /^[0-9a-f-]{36}$/);

  const tree = gh.calls.find((c) => c.url.endsWith('/git/trees')).body;
  assert.equal(tree.base_tree, 'base-tree');
  assert.deepEqual(tree.tree.map((t) => t.path), [
    'prefabs/test-site.prefab',
    'prefabs/test-site.meta.json',
    'images/test-site/1.png',
    'images/test-site/2.jpg',
  ]);

  // Prefab bytes survive byte-exact.
  assert.equal(Buffer.from(gh.blobs[0].content, 'base64').toString('utf8'), PREFAB);
  const sidecar = JSON.parse(Buffer.from(gh.blobs[1].content, 'base64').toString('utf8'));
  assert.deepEqual(sidecar, {
    name: 'Test Site', author: 'Shuffle', description: 'A test.', tags: ['fob', 'props'],
    images: ['test-site/1.png', 'test-site/2.jpg'], submitted_utc: '2026-09-26T12:00:00Z',
    submitter_key: out.submitter_key,
  });
  assert.match(out.submitter_key, /^sms:[0-9a-f]{32}$/);

  const ref = gh.calls.find((c) => c.url.endsWith('/git/refs')).body;
  assert.match(ref.ref, /^refs\/heads\/submission\/test-site-[0-9a-f]{8}$/);
  const pr = gh.calls.find((c) => c.url.endsWith('/pulls')).body;
  assert.equal(pr.base, 'main');
  assert.equal(pr.draft, false);
  assert.match(pr.body, /Shuffle/);
  const labels = gh.calls.find((c) => c.url.endsWith('/issues/7/labels')).body;
  assert.deepEqual(labels.labels, ['community-submission']);
});

test('slug collisions get a numeric suffix', async () => {
  const gh = fakeGitHub({
    existing: ['prefabs/test-site-2.prefab'],
    index: [{ name: 'Old', path: 'prefabs/test-site.prefab', sha256: 'x' }],
  });
  const res = await handle(await submissionRequest(), env(), { fetch: gh.fetchFn, now: NOW });
  assert.equal(res.status, 202);
  const tree = gh.calls.find((c) => c.url.endsWith('/git/trees')).body;
  assert.equal(tree.tree[0].path, 'prefabs/test-site-3.prefab');
});

test('a prefab already in the catalog is rejected with 409', async () => {
  const digest = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(PREFAB)));
  const sha = Array.from(digest, (b) => b.toString(16).padStart(2, '0')).join('');
  const gh = fakeGitHub({ index: [{ name: 'Existing', path: 'prefabs/e.prefab', sha256: sha }] });
  const res = await handle(await submissionRequest(), env(), { fetch: gh.fetchFn, now: NOW });
  assert.equal(res.status, 409);
  assert.equal((await res.json()).existing, 'Existing');
  assert.ok(!gh.calls.some((c) => c.url.endsWith('/pulls')));
});

test('a prefab already awaiting review in an open PR is rejected with 409', async () => {
  // Round trip: the first submission's own PR body is what the check matches.
  const first = fakeGitHub();
  assert.equal((await handle(await submissionRequest(), env(), { fetch: first.fetchFn, now: NOW })).status, 202);
  const body = first.calls.find((c) => c.url.endsWith('/pulls')).body.body;

  const gh = fakeGitHub({ openPrs: [{
    number: 3, html_url: 'https://github.com/o/r/pull/3', title: 'Community submission: Test Site',
    head: { ref: 'submission/test-site-abcd1234' }, body,
  }] });
  const res = await handle(await submissionRequest(), env(), { fetch: gh.fetchFn, now: NOW });
  assert.equal(res.status, 409);
  const out = await res.json();
  assert.equal(out.pr_url, 'https://github.com/o/r/pull/3');
  assert.equal(out.existing, 'Test Site (awaiting review)');
  assert.ok(!gh.calls.some((c) => c.method === 'POST'), 'no branch, commit or PR created');
});

test('open PRs that are not submissions, or carry another hash, do not block', async () => {
  const sha = await hexOf(PREFAB);
  const gh = fakeGitHub({ openPrs: [
    { number: 5, html_url: 'u5', title: 't', head: { ref: 'feature/x' },
      body: '<!-- dcs-sms-prefab-sha256:' + sha + ' -->' },
    { number: 6, html_url: 'u6', title: 't', head: { ref: 'submission/other-1' },
      body: '<!-- dcs-sms-prefab-sha256:' + '0'.repeat(64) + ' -->' },
    // The old visible hash line no longer counts.
    { number: 8, html_url: 'u8', title: 't', head: { ref: 'submission/old-1' },
      body: '- Prefab SHA-256: `' + sha + '`' },
  ] });
  const res = await handle(await submissionRequest(), env(), { fetch: gh.fetchFn, now: NOW });
  assert.equal(res.status, 202);
});

test('a marker forged in user text cannot block another prefab', async () => {
  // An attacker puts victim's marker in their own description and name.
  const victimSha = await hexOf(PREFAB);
  const forged = '<!-- dcs-sms-prefab-sha256:' + victimSha + ' -->';
  const first = fakeGitHub();
  const meta = { ...META, name: forged.slice(0, 80), description: forged + '\n' + forged };
  assert.equal((await handle(await submissionRequest({ meta, prefab: PREFAB + 'evil' }), env(),
    { fetch: first.fetchFn, now: NOW })).status, 202);
  const body = prBodyOf(first);
  assert.equal(body.split('\n').filter((l) => l === forged).length, 0, 'forged marker never appears as a line');
  assert.ok(!body.includes(forged), 'the HTML comment opener is neutralised');

  const gh = fakeGitHub({ openPrs: [{ number: 9, html_url: 'u9', title: 't',
    head: { ref: 'submission/evil-1' }, body }] });
  const res = await handle(await submissionRequest(), env(), { fetch: gh.fetchFn, now: NOW });
  assert.equal(res.status, 202, 'the victim submission still goes through');

  // A marker that is present but not on the first line does not count either.
  const gh2 = fakeGitHub({ openPrs: [{ number: 10, html_url: 'u10', title: 't',
    head: { ref: 'submission/x-1' }, body: 'hello\n' + forged }] });
  assert.equal((await handle(await submissionRequest(), env(), { fetch: gh2.fetchFn, now: NOW })).status, 202);
});

test('PR body escapes submitter text and neutralises mentions', async () => {
  const gh = fakeGitHub();
  const meta = { ...META, name: '**Bold** [x](https://evil.example) @octocat',
    author: '<img src=x> @admin', description: '```\n# Heading @team\n[link](https://evil.example)\n```',
    tags: ['@org/team', 'fob'] };
  assert.equal((await handle(await submissionRequest({ meta }), env(), { fetch: gh.fetchFn, now: NOW })).status, 202);
  const body = prBodyOf(gh);
  assert.match(body.split('\n')[0], /^<!-- dcs-sms-prefab-sha256:[0-9a-f]{64} -->$/);
  assert.doesNotMatch(body, /@(octocat|admin|team|org)/, 'every @ is followed by a zero-width space');
  assert.ok(!body.includes('**Bold**') && !body.includes('[x](https'), 'markdown in the name is escaped');
  assert.ok(!body.includes('<img'), 'HTML in the author is escaped');
  assert.ok(body.includes('````text\n```\n# Heading'), 'description sits in a longer fence');
  assert.ok(body.indexOf('Checked by the ingest worker') < body.indexOf('Submitter-supplied (unverified)'));
  const pr = gh.calls.find((c) => c.url.endsWith('/pulls') && c.method === 'POST').body;
  assert.doesNotMatch(pr.title, /@octocat/);
  assert.doesNotMatch(pr.title, /\n/);
});

test('validation failures return 400 / 413 and never touch GitHub', async () => {
  const cases = [
    [{ meta: null }, 401],   // no meta means no signature headers either
    [{ hashes: false }, 400],
    [{ hashes: { prefab_sha256: 'ABC' } }, 400],
    [{ hashes: { image_sha256: 'x' } }, 400],
    [{ meta: { name: 'x', author: '', description: 'd', tags: ['fob'] } }, 400],
    [{ meta: { name: 'x', author: 'a', description: '', tags: ['fob'] } }, 400],
    [{ meta: { name: 'x', author: 'a', description: 'd' } }, 400],
    [{ meta: { name: 'x', author: 'a', description: 'd', tags: [] } }, 400],
    [{ prefab: null }, 400],
    [{ prefab: new Uint8Array([0xff, 0xfe, 0x00]) }, 400],
    [{ prefab: new Uint8Array(CAPS.prefabBytes + 1).fill(32) }, 413],
    [{ images: [new TextEncoder().encode('MZ not an image')] }, 400],
    [{ images: Array(CAPS.images + 1).fill(PNG), hashes: { image_sha256: [] } }, 413],
  ];
  for (const [opts, status] of cases) {
    const gh = fakeGitHub();
    const res = await handle(await submissionRequest(opts), env(), { fetch: gh.fetchFn, now: NOW });
    assert.equal(res.status, status, JSON.stringify(Object.keys(opts)));
    assert.equal(gh.calls.length, 0);
  }
});

test('per-IP limit returns 429 with Retry-After', async () => {
  const e = env({ LIMIT_PER_IP_HOUR: '2' });
  const now = () => new Date('2026-09-26T12:12:00Z');
  const ts = T0 + 12 * 60;
  const keys = [await newKey(), await newKey(), await newKey()];   // per-IP, not per-key
  for (let i = 0; i < 2; i++) {
    const res = await handle(await submissionRequest({ prefab: PREFAB + i, sign: { ts, key: keys[i] } }), e,
      { fetch: fakeGitHub().fetchFn, now });
    assert.equal(res.status, 202);
  }
  const res = await handle(await submissionRequest({ prefab: PREFAB + 'x', sign: { ts, key: keys[2] } }), e,
    { fetch: fakeGitHub().fetchFn, now });
  assert.equal(res.status, 429);
  assert.equal(res.headers.get('retry-after'), String(3600 - 12 * 60));
  // A different IP is unaffected.
  const other = await handle(await submissionRequest({ prefab: PREFAB + 'y', ip: '5.6.7.8', sign: { ts, key: keys[2] } }), e,
    { fetch: fakeGitHub().fetchFn, now });
  assert.equal(other.status, 202);
});

test('global breaker opens PRs as drafts', async () => {
  const kv = fakeKV();
  const limits = { perIp: 100, globalDraft: 1 };
  const t = 1_000_000;
  assert.equal((await ratelimit.check(kv, 'a', limits, t)).draft, false);
  assert.equal((await ratelimit.check(kv, 'b', limits, t)).draft, true);
  // Next hour starts a fresh window.
  assert.equal((await ratelimit.check(kv, 'c', limits, t + 3600)).draft, false);
});

test('GitHub failures surface as 502 without leaking details', async () => {
  const fetchFn = async (url) => (url.startsWith('https://raw.')
    ? new Response('{"prefabs":[]}') : new Response('boom', { status: 500 }));
  const orig = console.error;
  console.error = () => {};
  try {
    const res = await handle(await submissionRequest(), env(), { fetch: fetchFn, now: NOW });
    assert.equal(res.status, 502);
    assert.doesNotMatch((await res.json()).error, /boom/);
  } finally {
    console.error = orig;
  }
});

test('unsigned, tampered, malformed and banned submissions are refused', async () => {
  const run = async (opts, e = env()) => {
    const gh = fakeGitHub();
    const res = await handle(await submissionRequest(opts), e, { fetch: gh.fetchFn, now: NOW });
    return { res, body: await res.json(), gh };
  };
  let r = await run({ sign: { omit: true } });
  assert.equal(r.res.status, 401);
  assert.match(r.body.error, /update the dcs-sms mod/);
  assert.equal(r.gh.calls.length, 0);

  r = await run({ sign: { signedMeta: JSON.stringify({ ...META, author: 'Someone Else' }) } });
  assert.equal(r.res.status, 401, 'meta changed after signing');
  assert.match(r.body.error, /does not verify/);

  const other = await newKey();
  r = await run({ sign: { key: { kp: other.kp, pubB64: KEY.pubB64 } } });
  assert.equal(r.res.status, 401, 'signed by a different key than claimed');

  r = await run({ sign: { nonce: 'not-hex' } });
  assert.equal(r.res.status, 401);

  const banned = await auth.fingerprint(Buffer.from(KEY.pubB64, 'base64'));
  r = await run({}, env({ BANNED_KEYS: `sms:${'0'.repeat(32)}, ${banned}` }));
  assert.equal(r.res.status, 403);
  assert.equal(r.gh.calls.length, 0);
});

test('clock skew beyond 5 minutes is refused with a helpful message', async () => {
  const gh = fakeGitHub();
  let res = await handle(await submissionRequest({ sign: { ts: T0 - 20 * 60 } }), env(), { fetch: gh.fetchFn, now: NOW });
  assert.equal(res.status, 401);
  assert.match((await res.json()).error, /clock is 20 minute\(s\) behind/);
  res = await handle(await submissionRequest({ sign: { ts: T0 + 4 * 60 } }), env(), { fetch: fakeGitHub().fetchFn, now: NOW });
  assert.equal(res.status, 202, 'within the window');
});

test('a replayed request is refused', async () => {
  const e = env();
  const nonce = 'ab'.repeat(16);
  const first = await handle(await submissionRequest({ sign: { nonce } }), e, { fetch: fakeGitHub().fetchFn, now: NOW });
  assert.equal(first.status, 202);
  const again = await handle(await submissionRequest({ prefab: PREFAB + 'z', sign: { nonce } }), e,
    { fetch: fakeGitHub().fetchFn, now: NOW });
  assert.equal(again.status, 401);
  assert.match((await again.json()).error, /replay/);
});

test('per-key hourly limit applies across IPs', async () => {
  const e = env({ LIMIT_PER_KEY_HOUR: '2' });
  for (let i = 0; i < 2; i++) {
    const res = await handle(await submissionRequest({ prefab: PREFAB + i, ip: `9.9.9.${i}` }), e,
      { fetch: fakeGitHub().fetchFn, now: NOW });
    assert.equal(res.status, 202);
  }
  const res = await handle(await submissionRequest({ prefab: PREFAB + 'k', ip: '9.9.9.9' }), e,
    { fetch: fakeGitHub().fetchFn, now: NOW });
  assert.equal(res.status, 429);
});

const fpOf = (key) => auth.fingerprint(Buffer.from(key.pubB64, 'base64'));
const labelsOf = (gh) => gh.calls.find((c) => c.url.endsWith('/labels')).body.labels;
const prBodyOf = (gh) => gh.calls.find((c) => c.url.endsWith('/pulls') && c.method === 'POST').body.body;

test('first use registers the key; the PR body counts earlier submissions', async () => {
  const e = env();
  const key = await newKey();
  let gh = fakeGitHub();
  await handle(await submissionRequest({ prefab: PREFAB + 1, sign: { key } }), e, { fetch: gh.fetchFn, now: NOW });
  assert.match(prBodyOf(gh), /first submission from this key/);
  gh = fakeGitHub();
  await handle(await submissionRequest({ prefab: PREFAB + 2, sign: { key } }), e, { fetch: gh.fetchFn, now: NOW });
  assert.match(prBodyOf(gh), /1 earlier submission\(s\) from this key/);
});

test('an open PR claims no author name', async () => {
  const e = env();
  const alice = await newKey();
  const mallory = await newKey();
  // Mallory squats "Shuffle" first; nothing is merged yet.
  let gh = fakeGitHub();
  await handle(await submissionRequest({ prefab: PREFAB + 'm', sign: { key: mallory } }), e, { fetch: gh.fetchFn, now: NOW });
  assert.deepEqual(labelsOf(gh), ['community-submission']);
  gh = fakeGitHub();
  const res = await handle(await submissionRequest({ prefab: PREFAB + 'a', sign: { key: alice } }), e,
    { fetch: gh.fetchFn, now: NOW });
  assert.equal(res.status, 202);
  assert.deepEqual(labelsOf(gh), ['community-submission'], 'the real author is not flagged by an unmerged squat');
  assert.equal([...e.RATE_KV.store.keys()].filter((k) => k.startsWith('handle:')).length, 0, 'no name claims in KV');
});

test('a name owned by a merged entry from another key is flagged, not refused', async () => {
  const e = env();
  const alice = await newKey();
  const mallory = await newKey();
  const merged = {
    index: [{ name: 'Old FOB', author: 'Shuffle', path: 'prefabs/old-fob.prefab' }],
    sidecars: { 'prefabs/old-fob.meta.json': { author: 'Shuffle', submitter_key: await fpOf(alice),
      submitted_utc: '2026-09-20T10:00:00Z' } },
  };
  let gh = fakeGitHub(merged);
  const meta = { ...META, author: '  shuffle ' };   // same handle, normalised
  const res = await handle(await submissionRequest({ meta, prefab: PREFAB + 'm', sign: { key: mallory } }), e,
    { fetch: gh.fetchFn, now: NOW });
  assert.equal(res.status, 202);
  assert.deepEqual(labelsOf(gh), ['community-submission', 'needs-review: handle-conflict']);
  assert.match(prBodyOf(gh), /Author name conflict/);
  assert.ok(prBodyOf(gh).includes(await fpOf(alice)));

  gh = fakeGitHub(merged);
  await handle(await submissionRequest({ prefab: PREFAB + 'a2', sign: { key: alice } }), e, { fetch: gh.fetchFn, now: NOW });
  assert.deepEqual(labelsOf(gh), ['community-submission'], 'the owning key is not flagged');
});

test('the earliest merged keyed entry owns the name; keyless entries own nothing', async () => {
  const e = env();
  const alice = await newKey();
  const mallory = await newKey();
  const gh = fakeGitHub({
    index: [
      { name: 'Legacy', author: 'Shuffle', path: 'prefabs/legacy.prefab' },           // predates keys
      { name: 'Later', author: 'Shuffle', path: 'prefabs/later.prefab' },
      // A key surfaced in index.json itself is used without reading the sidecar.
      { name: 'First', author: 'Shuffle', path: 'prefabs/first.prefab',
        submitter_key: await fpOf(alice), submitted_utc: '2026-09-01T00:00:00Z' },
      { name: 'Other', author: 'Someone Else', path: 'prefabs/other.prefab' },
    ],
    sidecars: {
      'prefabs/legacy.meta.json': { author: 'Shuffle' },
      'prefabs/later.meta.json': { author: 'Shuffle', submitter_key: await fpOf(mallory),
        submitted_utc: '2026-09-10T00:00:00Z' },
    },
  });
  await handle(await submissionRequest({ prefab: PREFAB + 'm2', sign: { key: mallory } }), e, { fetch: gh.fetchFn, now: NOW });
  assert.deepEqual(labelsOf(gh), ['community-submission', 'needs-review: handle-conflict']);
  const reads = gh.calls.filter((c) => c.url.endsWith('.meta.json')).map((c) => c.url.split('/').pop());
  assert.deepEqual(reads.sort(), ['later.meta.json', 'legacy.meta.json'], 'only same-name, keyless index entries are read');

  const gh2 = fakeGitHub({ index: [{ name: 'Legacy', author: 'Shuffle', path: 'prefabs/legacy.prefab' }],
    sidecars: { 'prefabs/legacy.meta.json': { author: 'Shuffle' } } });
  await handle(await submissionRequest({ prefab: PREFAB + 'm3', sign: { key: mallory } }), e, { fetch: gh2.fetchFn, now: NOW });
  assert.deepEqual(labelsOf(gh2), ['community-submission'], 'a name with only keyless entries is unowned');
});

test('a missing or unreadable sidecar never blocks a submission', async () => {
  const gh = fakeGitHub({ index: [{ name: 'Gone', author: 'Shuffle', path: 'prefabs/gone.prefab' }] });
  const res = await handle(await submissionRequest({ prefab: PREFAB + 'g' }), env(), { fetch: gh.fetchFn, now: NOW });
  assert.equal(res.status, 202);
  assert.deepEqual(labelsOf(gh), ['community-submission']);
});

test('fingerprint matches the Lua format for the RFC 8032 test key', async () => {
  const pub = Buffer.from('d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a', 'hex');
  const d = new Uint8Array(await crypto.subtle.digest('SHA-512', pub));
  assert.equal(await auth.fingerprint(pub), 'sms:' + Buffer.from(d).toString('hex').slice(0, 32));
});

test('body size headers are required and checked before the body is read', async () => {
  const run = async (headers) => {
    const gh = fakeGitHub();
    const res = await handle(await submissionRequest({ headers }), env(), { fetch: gh.fetchFn, now: NOW });
    assert.equal(gh.calls.length, 0);
    return res.status;
  };
  assert.equal(await run({ 'content-length': null }), 411);
  assert.equal(await run({ 'transfer-encoding': 'chunked' }), 411);
  assert.equal(await run({ 'content-length': 'abc' }), 411);
  assert.equal(await run({ 'content-length': String(CAPS.bodyBytes + 1) }), 413);
});

test('malformed signature headers are refused before formData()', async () => {
  const bad = [
    { 'x-sms-pubkey': 'short=' },
    { 'x-sms-signature': 'A'.repeat(10) },
    { 'x-sms-nonce': 'Z'.repeat(32) },
    { 'x-sms-timestamp': '12x' },
    { 'x-sms-signature': null },
  ];
  for (const headers of bad) {
    const req = await submissionRequest({ headers });
    let read = false;
    const orig = req.formData.bind(req);
    req.formData = async () => { read = true; return orig(); };
    const res = await handle(req, env(), { fetch: fakeGitHub().fetchFn, now: NOW });
    assert.equal(res.status, 401, JSON.stringify(headers));
    assert.equal(read, false, 'body not parsed');
  }
});

test('content that does not match the signed hashes is refused', async () => {
  const run = async (opts) => {
    const gh = fakeGitHub();
    const res = await handle(await submissionRequest(opts), env(), { fetch: gh.fetchFn, now: NOW });
    assert.equal(gh.calls.length, 0);
    return { status: res.status, error: (await res.json()).error };
  };
  let r = await run({ hashes: { prefab_sha256: 'a'.repeat(64) } });
  assert.equal(r.status, 400);
  assert.match(r.error, /prefab does not match/);
  r = await run({ images: [PNG], hashes: { image_sha256: ['b'.repeat(64)] } });
  assert.equal(r.status, 400);
  assert.match(r.error, /image 1 does not match/);
  r = await run({ images: [PNG, JPG], hashes: { image_sha256: [await hexOf(PNG)] } });
  assert.equal(r.status, 400);
  assert.match(r.error, /image count/);
});

test('hard global PR cap refuses with 429', async () => {
  const e = env({ LIMIT_GLOBAL_PR_HOUR: '1' });
  const a = await handle(await submissionRequest({ prefab: PREFAB + 'g1', ip: '1.1.1.1', sign: { key: await newKey() } }),
    e, { fetch: fakeGitHub().fetchFn, now: NOW });
  assert.equal(a.status, 202);
  const gh = fakeGitHub();
  const b = await handle(await submissionRequest({ prefab: PREFAB + 'g2', ip: '2.2.2.2', sign: { key: await newKey() } }),
    e, { fetch: gh.fetchFn, now: NOW });
  assert.equal(b.status, 429);
  assert.match((await b.json()).error, /too many submissions right now/);
  assert.ok(!gh.calls.some((c) => c.method === 'POST'), 'no PR opened');
});

test('a refused submission does not count toward the global PR cap', async () => {
  const e = env({ LIMIT_GLOBAL_PR_HOUR: '1' });
  const bad = await handle(await submissionRequest({ hashes: { prefab_sha256: 'a'.repeat(64) } }), e,
    { fetch: fakeGitHub().fetchFn, now: NOW });
  assert.equal(bad.status, 400);
  const ok = await handle(await submissionRequest({ prefab: PREFAB + 'r' }), e, { fetch: fakeGitHub().fetchFn, now: NOW });
  assert.equal(ok.status, 202);
});

test('an unconfigured worker refuses submissions without touching GitHub', async () => {
  for (const repo of [undefined, '', 'OWNER/dcs-sms-prefabs', 'not a repo']) {
    const gh = fakeGitHub();
    const res = await handle(await submissionRequest(), env({ GITHUB_REPO: repo }), { fetch: gh.fetchFn, now: NOW });
    assert.equal(res.status, 503, String(repo));
    assert.equal(gh.calls.length, 0);
  }
});

test('routing: health, 404, 405', async () => {
  assert.equal((await handle(new Request('https://i/v1/health'), env())).status, 200);
  assert.equal((await handle(new Request('https://i/nope'), env())).status, 404);
  assert.equal((await handle(new Request('https://i/v1/submit'), env())).status, 405);
});

test('escape helpers: plain, inline and fenced', async () => {
  const { plain, inline, fenced, marker } = await import('../src/index.js');
  const ZW = String.fromCharCode(0x200b);
  assert.equal(plain('a\r\nb @c'), 'a  b @' + ZW + 'c');
  const i = inline('**x** [l](http://a) <!-- y --> @bob');
  assert.ok(!i.includes('<') && !i.includes('**') && !i.includes('[l]('));
  assert.ok(i.includes('@' + ZW + 'bob'));
  const f = fenced('````\n' + marker('a'.repeat(64)));
  assert.ok(f.startsWith('`````text\n'), 'fence longer than any run inside');
  assert.ok(!f.includes('<!--'));
});
