# dcs-sms ingest worker

Cloudflare Worker that turns an in-editor prefab submission into a pull request
on the community catalog repo (set by `GITHUB_REPO`). Design:
[`docs/superpowers/specs/2026-09-19-community-prefab-upload.md`](../../docs/superpowers/specs/2026-09-19-community-prefab-upload.md).

Plain JavaScript, no dependencies, no build step.

## API

`POST /v1/submit` — `multipart/form-data`:

| Part | Content |
|---|---|
| `meta` | JSON: `name`, `author`, `description`, `prefab_sha256` (all required), `image_sha256[]`, `tags[]`, `client` |
| `prefab` | the `.prefab` file (≤ 2 MB, UTF-8) |
| `image` | 0–6 PNG/JPEG files (≤ 8 MB each; total body ≤ 24 MB) |

| Status | Body |
|---|---|
| `202` | `{submission_id, pr_url, submitter_key}` |
| `400` / `413` | `{error}` — bad or oversized submission, or content that doesn't match the signed hashes |
| `411` | `{error}` — no `Content-Length`, or any `Transfer-Encoding` |
| `401` | `{error}` — unsigned, bad signature, clock off by more than 5 minutes, or a replayed request |
| `403` | `{error}` — the submitter key is banned |
| `409` | `{error, existing}` — identical prefab already in the catalog; `{error, existing, pr_url}` — identical prefab awaiting review in an open submission PR |
| `429` | `{error}` + `Retry-After` — per-IP hourly, per-key hourly/daily, or the global PR cap |
| `502` | `{error}` — GitHub call failed |

`GET /v1/health` → `{ok: true}`.

A submission becomes one commit on `submission/<slug>-<id>` adding
`prefabs/<slug>.prefab`, `prefabs/<slug>.meta.json` and
`images/<slug>/<n>.<ext>`, and a PR labelled `community-submission`. The
catalog's `validate.yml` runs on the PR; a human merge is the gate.

### Signing

Every submission is signed with the submitter's per-install **Ed25519** key,
which the mod creates on first use and keeps in
`<Saved Games>\DCS\dcs-sms\identity.json`. Headers:

| Header | Value |
|---|---|
| `X-SMS-PubKey` | base64 32-byte public key |
| `X-SMS-Timestamp` | unix seconds; must be within 5 minutes of the worker's clock |
| `X-SMS-Nonce` | 32 hex chars, single use (kept 10 minutes) |
| `X-SMS-Signature` | base64 Ed25519 signature over `dcs-sms-submit/1\n<pubkey b64>\n<ts>\n<nonce>\n<meta part bytes>` |

The key is **trusted on first use**: the first accepted submission registers
it, and the PR body shows its fingerprint (`sms:` + 32 hex of SHA-512 of the
key) and how many earlier submissions it has made. The fingerprint is also
written to the sidecar as `submitter_key`. The first key to submit under an
author name claims it. A later submission using that name from another key
is **flagged**, not refused: label `needs-review: handle-conflict` plus a note in
the PR. This proves "same submitter as before", never who they are.

`meta.prefab_sha256` and `meta.image_sha256[]` (lowercase hex SHA-256 of the
prefab and of each image, in order) are inside the signed meta, so the
signature covers the files too. The worker refuses a submission whose bytes
don't match.

**The submitter key is not an identity or a security boundary.** Anyone can
make a new key for free, so per-key limits, author-name claims and
`BANNED_KEYS` are advisory: they slow down and flag, they don't stop a
determined sender. The real gates are the per-IP limit, the hard global PR
cap and the human merge.

Other protections: size caps, per-IP and per-key limits, a global hourly
breaker (past it, PRs open as drafts), and the manual merge. The spec's
shared-key HMAC layer is not implemented.

## First-time setup

End to end, from nothing to "Share in the Mission Editor opens a PR". Takes
about 15 minutes. You need a GitHub account that owns (or can write to) the
catalog repo.

### 1. Prerequisites

- **A Cloudflare account.** Free: <https://dash.cloudflare.com/sign-up>. No
  domain and no payment details are needed; the worker gets a `*.workers.dev`
  address.
- **Node.js 22 or newer.** Wrangler (Cloudflare's CLI, fetched on demand by
  `npx`) refuses older versions with *"Wrangler requires at least Node.js
  v22.0.0"*. Distro and toolbox images often ship 18. Without root, use nvm:
  ```sh
  curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/v0.40.3/install.sh | bash
  # open a new shell, then:
  nvm install 22
  node --version   # v22.x
  ```
- **The catalog repo** (`nielsvaes/dcs-sms-prefabs`, or a fork of it) with
  **GitHub Actions enabled**. Forks start with Actions off: open the repo's
  **Actions** tab and click *"I understand my workflows, go ahead and enable
  them"*. Without this, submitted PRs never get the `validate` check and merges
  never regenerate `index.json`.

All commands below run from this directory (`tools/ingest-worker/`).

### 2. Log Wrangler in to Cloudflare

```sh
npx wrangler login
```

Answer `y` when `npx` offers to install Wrangler. A browser tab opens; click
**Allow**.

### 3. Make your local config

The committed `wrangler.toml` is a template with placeholders. Copy it; the
copy is git-ignored, so your repo name and KV id never get committed:

```sh
cp wrangler.toml wrangler.local.toml
```

Every `wrangler` command that deploys or reads config takes
`-c wrangler.local.toml`.

### 4. Create the rate-limit store

```sh
npx wrangler kv namespace create RATE_KV
```

It prints an `id`. Put it in `wrangler.local.toml`, replacing
`REPLACE_WITH_KV_NAMESPACE_ID`:

```toml
[[kv_namespaces]]
binding = "RATE_KV"
id = "<the id it printed>"
```

### 5. Point the worker at the catalog repo

In `wrangler.local.toml`, `[vars]`. `GITHUB_REPO` has no default: until it is
set to a real `owner/name`, the worker answers every submission with `503`.

| Var | Default | Meaning |
|---|---|---|
| `GITHUB_REPO` | *(required)* | `owner/name` of the catalog PRs open against, e.g. `nielsvaes/dcs-sms-prefabs` |
| `BASE_BRANCH` | `main` | branch PRs target; also where `index.json` is read for dedup |
| `LIMIT_PER_IP_HOUR` | `10` | submissions per IP per hour before `429` |
| `LIMIT_PER_KEY_HOUR` | `5` | submissions per submitter key per hour |
| `LIMIT_PER_KEY_DAY` | `20` | submissions per submitter key per day |
| `LIMIT_GLOBAL_HOUR` | `60` | submissions per hour (all IPs) before PRs open as drafts |
| `LIMIT_GLOBAL_PR_HOUR` | `100` | hard cap on PRs opened per hour (all IPs and keys); past it, `429` |
| `BANNED_KEYS` | empty | comma-separated key fingerprints (`sms:…`) refused with `403` (advisory: a new key gets round it) |

### 6. Create the GitHub token

The worker opens PRs with a fine-grained personal access token. PRs appear as
opened by the token's owner.

1. GitHub → **Settings → Developer settings → Personal access tokens →
   Fine-grained tokens → Generate new token**.
2. **Repository access:** *Only select repositories* → the catalog repo only.
3. **Permissions → Repository permissions:**
   - **Contents: Read and write** (branch + commit)
   - **Pull requests: Read and write** (open the PR)

   Metadata: Read-only is added automatically. Nothing else is needed.
4. Pick an expiry, generate, and copy the token. It is shown once.

### 7. Store the token in the worker

```sh
npx wrangler secret put GITHUB_TOKEN -c wrangler.local.toml
```

Paste the token at the prompt. It is stored encrypted in Cloudflare and never
touches the repo. If Wrangler says the worker doesn't exist yet and offers to
create it, say yes.

### 8. Deploy

```sh
npx wrangler deploy -c wrangler.local.toml
```

On an account's first Worker, Wrangler asks you to register a `workers.dev`
subdomain. It then prints the URL, e.g.
`https://dcs-sms-ingest.<subdomain>.workers.dev`.

### 9. Verify

Health:

```sh
curl https://dcs-sms-ingest.<subdomain>.workers.dev/v1/health
# {"ok":true}
```

A real submission has to be signed, so plain `curl` can't make one any more.
Test from the Mission Editor instead (step 10): the first **Submit** creates
your key and opens a PR. Check that PR: it adds `prefabs/<slug>.prefab` and
`prefabs/<slug>.meta.json` (plus `images/<slug>/<n>.<ext>` when images are
attached), is labelled `community-submission`, shows your key fingerprint, and
its `validate` check passes. Close it without merging afterwards.

An unsigned request is a quick check that the submit route is live and
enforcing signatures. It should be refused:

```sh
printf 'return {}\n' > /tmp/t.prefab
curl -X POST https://dcs-sms-ingest.<subdomain>.workers.dev/v1/submit \
  -F 'meta={"name":"x","author":"x","description":"x"}' -F 'prefab=@/tmp/t.prefab'
# 401 {"error":"unsigned submission; update the dcs-sms mod to share prefabs"}
```

### 10. Connect the mod

Set the submit URL in
[`tools/me-mod/lua/dcs_sms_me/community_config.lua`](../me-mod/lua/dcs_sms_me/community_config.lua).
The committed value is empty, which disables Share, so point it at your worker
in your install (and only commit it for the worker that serves the catalog
`RAW_BASE` reads from):

```lua
M.SUBMIT_URL = 'https://dcs-sms-ingest.<subdomain>.workers.dev/v1/submit'
```

Reinstall the mod (`dcs-sms install-me-mod`, or copy the **whole**
`tools/me-mod/lua/dcs_sms_me/` folder over
`<DCS install>/MissionEditor/modules/dcs_sms_me/` — copying single files onto an
older install mixes versions) and restart DCS. In the Prefab Manager,
right-click one of your prefabs → **Share to community...**. The full checklist
is under "Share to community" in
[`docs/release-gate/me-mod-smoke.md`](../../docs/release-gate/me-mod-smoke.md).

The mod also needs the LuaSec payload in `Saved Games\DCS\dcs-sms\lib\`
(installed by `install-me-mod`). If the Community tab can sync, it's there.

## Operating it

- **Redeploy after code changes:** `npx wrangler deploy -c wrangler.local.toml`.
- **Live logs:** `npx wrangler tail -c wrangler.local.toml` streams every request, including the
  GitHub error behind a `502`.
- **Ban a submitter key:** add its fingerprint (from the PR body) to `BANNED_KEYS` and redeploy. This is advisory: regenerating a key is free, but they lose their history and any author name the old key claimed. For a flood, lower `LIMIT_GLOBAL_PR_HOUR`.
- **Rotate the token** (or when it expires): create a new one (step 6), run
  `npx wrangler secret put GITHUB_TOKEN -c wrangler.local.toml` again. Takes effect immediately, no
  redeploy.
- **Change limits:** edit `[vars]` in `wrangler.local.toml`, then redeploy.

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `401 … clock is N minute(s) behind/ahead` | The submitter's PC clock is wrong. Signatures are only accepted within 5 minutes of real time. |
| `401 unsigned submission` | A client without signing, e.g. a hand-made curl request or an old mod build. |
| `Wrangler requires at least Node.js v22.0.0` | Old Node — see Prerequisites (nvm). |
| `502 {"error":"submission could not be forwarded…"}` | A GitHub call failed. `npx wrangler tail -c wrangler.local.toml` shows which. Usually: token missing (`secret put` not run), expired, lacking Contents/Pull requests write, or scoped to a different repo; or `GITHUB_REPO` is wrong. |
| `429` during testing | The per-IP limit (10/hour). Wait for the hour to roll over, or raise `LIMIT_PER_IP_HOUR`. |
| `409` (already in the catalog / awaiting review) | That exact prefab (byte-identical) is in `index.json`, or in an **open** submission PR (the body names it). Close the old PR to resubmit, or change the prefab. |
| PR has no `validate` check | Actions is disabled on the catalog repo (common on forks) — see Prerequisites. |
| Large submissions fail with Cloudflare error 1102 | The free plan's 10 ms CPU limit; base64-encoding big images for the GitHub API is the expensive part. Move to Workers Paid, or lower the image caps (worker `CAPS` and `share_submit.lua` `M.CAPS` together). |
| Mod says "Community uploads are not configured in this build." | `SUBMIT_URL` is empty in the installed `community_config.lua` (step 10). The committed value is empty on purpose. |
| `503 submissions are not configured on this server` | `GITHUB_REPO` is unset or still `OWNER/…` — you deployed the template instead of `-c wrangler.local.toml`. |
| Mod stuck on "Uploading…" or Submit does nothing | Look for `sms.me.share` / `GUI Error` lines in `Saved Games\DCS\Logs\dcs.log`. A "loop or previous error loading module" error means a mixed-version install — copy the whole folder and restart DCS. |

## Test

```sh
npm test      # node --test; no install needed
```
