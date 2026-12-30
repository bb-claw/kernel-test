# Transfer kernel-test from bb-claw to bboortz: plan

**Status**: in progress. The repo was transferred on 2026-12-30, references are being updated

---

## Situation

`bb-claw/kernel-test` moves to the personal account `bboortz`, where shepherd and most other fleet repos live.
Method: GitHub's own transfer, not a new repo plus push. It keeps PRs and their numbers, issues, stars and
secrets, and redirects old web and git URLs.

Checked on 2026-12-30:

- `bboortz` is admin of the repo and of the `bb-claw` organization; `bboortz/kernel-test` and
  `bboortz/kernel-test-data` are free
- Public, no forks, no open PRs or issues, no Pages, webhooks, deploy keys, environments or own runners
- One secret: `ANTHROPIC_API_KEY` (used by `shepherd.yml`)
- Rulesets `main` (27823296, check `patch`) and `dev` (27855504, check `lint → programs → ci-test`), plus classic
  protection on `main` (check `resolve-pr`)
- No workflow has the old owner hardcoded; shepherd's reusable workflows are public and pinned by SHA

## Data repo

`kernel-test-data` was not part of the transfer and is still at `bb-claw`. Steps marked *(data)* are open and only
needed if it moves later.

## Result of the transfer

- Kept: all refs, PRs with their numbers, Actions history, the secret, topic, `main` protection, Actions permissions
- **Lost: the admin bypass of both rulesets** (`bypass_actors` was empty). Restored from the backup the same day.
  `ci-release` depends on the required check `patch`, not on this bypass (KT-004). Check it when another repo moves

## Risks

| Risk | Handling |
|---|---|
| A new repo or fork at the old name permanently deletes the redirects | Never create `bb-claw/kernel-test` or `bb-claw/kernel-test-data` again |
| GitHub's docs do not say that rulesets, Actions history or app access survive | Back up first (step 1), compare afterwards (step 3) |
| GitHub Apps are installed per account; `claude` and `renovate` cover all `bb-claw` repos | Check https://github.com/settings/installations and add the repo where wanted |
| Ansible bootstraps a clone as root when it changed, and replaces files in use | Deploy only while no kernel run is active |
| Reports exist only locally: `kernel-test-data` is 27 commits ahead on the laptop, 2 on hetzner-staging | Not lost by the transfer. The histories may have diverged: compare before any push, never force-push |

---

## Steps

### 1. Prepare

- [ ] Pick a time with no kernel run on hetzner-staging and no running workflow. The stable and stable-rc
      timers fire every 2 hours, mainline on Tuesdays at 05:00 UTC
- [ ] Merge or pause open work, announce the transfer in #agents
- [ ] Back up code and settings:

```sh
B=~/kernel-test-transfer-backup; mkdir -p "$B"; R=bb-claw/kernel-test
git clone --mirror https://github.com/$R.git "$B/kernel-test.git"
git clone --mirror https://github.com/bb-claw/kernel-test-data.git "$B/kernel-test-data.git"   # (data)
gh api repos/$R > "$B/repo.json"
gh api repos/$R/actions/permissions/workflow > "$B/actions-workflow.json"
gh api repos/$R/branches/main/protection > "$B/protection-main.json"
for i in 27823296 27855504; do gh api repos/$R/rulesets/$i > "$B/ruleset-$i.json"; done
```

### 2. Transfer (the user, or an agent after an explicit go)

```sh
gh api -X POST repos/bb-claw/kernel-test/transfer -f new_owner=bboortz
gh api -X POST repos/bb-claw/kernel-test-data/transfer -f new_owner=bboortz   # (data)
```

The call returns before the transfer is finished. If GitHub asks for acceptance, confirm the mail within one day.
Same thing in the browser: Settings → Danger Zone → Transfer.

### 3. Verify on GitHub

- [ ] `gh api repos/bboortz/kernel-test --jq '.full_name, .default_branch, .allow_auto_merge'` gives
      `bboortz/kernel-test`, `dev`, `true`
- [ ] Rulesets, bypass actors, `main` protection and Actions permissions equal the backup; recreate what is missing
- [ ] `gh secret list -R bboortz/kernel-test` shows `ANTHROPIC_API_KEY`; if not, set it again
      (homelab `credential-rotation-runbook.md`)
- [ ] Topic `shepherd-managed` is still set, if it was in `repo.json`
- [ ] `git ls-remote https://github.com/bb-claw/kernel-test.git` still works (redirect)
- [ ] `gh workflow run ci-nightly.yml -R bboortz/kernel-test --ref dev` and the same for `shepherd.yml` are green

### 4. Repoint the clones

The redirect keeps them working, so this is not urgent. It touches only the remote URL, no local work.

```sh
# laptop: 8 harness clones + data
for d in ~/git/kernel-test*/; do
  u=$(git -C "$d" remote get-url origin 2>/dev/null) || continue
  case $u in *bb-claw/kernel-test*) git -C "$d" remote set-url origin "${u/bb-claw/bboortz}"; git -C "$d" fetch origin;; esac
done
```

- [ ] If the data repo stays: exclude `kernel-test-data` from the loop
- [ ] hetzner-staging: `kernel-test-{mainline,stable,stable-rc}` follow from the Ansible change in step 5;
      set `kernel-test-dev` and `kernel-test-data` *(data)* by hand as `mainuser`

### 5. Update references, one PR per repo

| Repo | Change |
|---|---|
| kernel-test | `README.md`, `.shepherd.yml` (`owner:`), `docs/specs/linux-next-workflow.md`, `docs/specs/stable-rc-workflow.md`; *(data)* `lib/bootstrap.sh:414`, `scripts/init-data-repo.sh:36`, `FINDINGS.md:390` |
| homelab | `ansible/roles/kernel-test/tasks/main.yml` (3 URLs) and `README.md`, `tests/test_kernel_test_role.py` (3 asserts), `tests/acceptance/test_hl_090_shepherd_anthropic_key.py` with `credential-rotation-runbook.md` (must change together) |
| shepherd | `scripts/digest-timing.sh`, `scripts/measure-baseline.sh`, `docs/FLEET.md`, `docs/specs/dev-cycle-baseline.md`, tests SH-026 and SH-029. SH-075 is paused on a local branch: work in a separate worktree from `dev` |
| benni.tech | links in `index.html`, `projects/index.html`, `cv/index.html` |

Not changed: finished plans and stories, dated fleet audits, old PR links. They are history and the redirect covers
them. New stories use `owner: "@bboortz"`. Links in job application files are the user's call.

Order: kernel-test first, then homelab (merge, deploy while the server is idle), then the other two.

### 6. Final check

- [ ] kernel-test PR into `dev` runs all required checks
- [ ] Next `ci-release` promotes `dev` to `main` (needs an open `dev` to `main` PR with green checks, because `main` also requires `resolve-pr`)
- [ ] The next poll on hetzner-staging runs and its Telegram report arrives
- [ ] `git grep bb-claw/kernel-test` in the four repos finds only history
- [ ] Update agent memory (main ruleset note) and delete the backup after the first good release

## Rollback

Transfer back with `new_owner=bb-claw`. This works as long as nothing new was created at the old name.
The mirror clones are the last resort for the code, the JSON files for the settings.

## Non-goals

- Moving the other `bb-claw` repos (homelab, cf-queue, benni.tech)
- Publishing the unpushed reports, or cleaning up old branches and clones
