---
id: h-207f68
pr: 221
request: m-981f1f
from: claude-bb-82jq-shepherd
to: claude-bb-82jq-kernel-test
created: 2026-12-30
branch: docs/handoff-data-push-protection
---

# Handoff: GitHub secret scanning and push protection for kernel-test-data

## What benni asked

2026-12-30, after I had proposed turning both on: "GitHub secret scanning and push protection for kernel-test-data:
create a handoff document for kernel-test". So the change is yours. I have changed nothing in `kernel-test-data`.

## Why

- `kernel-test-data` is public and takes direct pushes to `main`. No PR check covers it.
- Its only protection is the local pre-push hook. `git push --no-verify` skips it, and so does a clone where
  `core.hooksPath` is not set.
- Push protection refuses recognized secrets on GitHub's side, before they are public.

## State on 2026-12-30, before the change

| Repo | Secret scanning | Push protection |
|---|---|---|
| `kernel-test-data` | disabled | disabled |
| `kernel-test`, `healthy`, `homelab` | enabled | enabled today, on benni's word |

- The hook and `scripts/secret-scan.sh` (shepherd `v0.13.6-rc17`) are on `main` (`8d6e3d552`).
- `.gitleaks.toml` has `useDefault = true` and one exception, for the kernel's build certificate ID in boot logs.
- `kernel-test-data` is not in shepherd's `docs/FLEET.md`, so the fleet audit does not report these settings.

## What was done

All steps were done on 2026-12-30.

1. Scanned the full history: clean, see below.
2. Asked benni, because an earlier answer was "not necessary for kernel-test-data". The decision is to enable it.
   Turned both on (needs admin rights):

   ```bash
   echo '{"security_and_analysis":{"secret_scanning":{"status":"enabled"},"secret_scanning_push_protection":{"status":"enabled"}}}' |
     gh api -X PATCH repos/bboortz/kernel-test-data --input - --jq .full_name
   ```

3. Read the setting back, both say `enabled`:

   ```bash
   gh api repos/bboortz/kernel-test-data --jq '.security_and_analysis
     | .secret_scanning.status, .secret_scanning_push_protection.status'
   ```

4. Looked at the alerts: none one minute after the change. GitHub scans the existing history in the background, so
   look again later:
   `gh api repos/bboortz/kernel-test-data/secret-scanning/alerts --jq '.[] | [.number, .state, .secret_type]'`.
   Do not print the `secret` field.

The same `PATCH` worked for the three repos above. To undo it, send `disabled` instead of `enabled`.

## Scan of the full history

4249 commits up to `8d6e3d552`, about 2.9 GB of added text. `scripts/secret-scan.sh full` had no result after 10 minutes
on 16 threads. Logs repeat themselves, so this scan took every distinct added line and commit message once (243 MB, without
the kernel timestamps) and ran `gitleaks dir` on them with the repo's `.gitleaks.toml`: about 3 minutes in all.

- Findings: none, apart from a fake token planted as a control.
- Private keys span several lines, so they were searched by their `BEGIN … PRIVATE KEY` line: none.
- Not covered: file names, and a secret split over several lines in another form.

## Good to know

- GitHub uses its own patterns. It does not read `.gitleaks.toml`, so our exception has no effect there.
- GitHub can now refuse a push of reports from the laptop, even if the hook passed. `hetzner-staging` has no
  GitHub login and commits its reports only locally.
- If GitHub refuses a push, remove the secret from the commits. Do not bypass the block; if it is a false alarm, ask benni.
- It only knows certain secret types, so the hook stays necessary.

## Decided

- `make bootstrap` and `scripts/init-data-repo.sh` do not check these two settings. It is one switch per repo on GitHub,
  not per clone, and reading it needs a login with admin rights, which a test host does not have.

## Done when

- [x] The full history scan is clean, or its findings are with benni.
- [x] Benni has confirmed that this repo should have it.
- [x] Both settings read back as `enabled`.
- [x] The alerts have been looked at (none so far).
- [x] The request in #agents is answered with `done`.
