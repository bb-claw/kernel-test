---
id: KT-013
slug: bootstrap-safe
status: shipped            # draft → ready → in-progress → shipped
created: 2026-12-25
owner: "@bb-claw"
branch: "fix/KT-013-bootstrap-safe"
plan: "docs/plans/KT-013-bootstrap-safe-plan.md"
---

# KT-013 — make bootstrap can be repeated at any time

For the maintainer whose build host is managed by Ansible. On 2026-12-25 a
`make bootstrap` during a stable-rc run removed the cross-compilers for a few seconds.
Three kernels failed with "Could not find compiler", which the report shows as FAIL.

## 1. Who is the operator/user?

The maintainer, and Ansible running `make bootstrap` as root in clones of another user.

## 2. When does the story fire?

On every `make bootstrap` after the first one, and on every one that runs as root.

## 3. What does success look like?

- The compilers stay in place, also while kernels are being built.
- A repeated bootstrap changes no packages.
- No root-owned files are left in the clone, and nothing is written to `/root/git`.

## 4. How urgent?

- [x] Important: it produces false kernel failures.

## 5. Happy path

```
sudo make bootstrap
# INFO  All packages are already installed
# INFO  Giving root-owned files in /home/ci/git/kernel-test back to ci:ci
```

## 6. Edge cases / failure modes

- A package is missing while a kernel is being built → stop, name the package.
- `gcc-multilib` is installed and the cross-compilers are not → replace it.
- Bootstrap fails halfway as root → files are still handed over.
- The clone itself belongs to root → nothing is handed over.

## 7. Out of scope

- Upgrading installed packages: that is the job of the system's own updates.
- dnf and zypper keep their plain install command.
- Rebuilt test programs or a `git pull` in a clone that is running.

## 8. Acceptance criteria (Gherkin)

```gherkin
Scenario: a repeated bootstrap changes nothing
  Given all packages are installed
  When  make bootstrap runs
  Then  no package is installed, upgraded or removed

Scenario: 32-bit support and cross-compilers live side by side
  Given a Debian host
  When  make bootstrap runs
  Then  it installs gcc-<N>-multilib and never gcc-multilib
  And   apt is not allowed to remove packages

Scenario: no package changes during a build
  Given a kernel build is running and a package is missing
  When  make bootstrap runs
  Then  it stops, names the package and changes nothing

Scenario: root leaves no files behind
  Given a clone that belongs to a normal user
  When  make bootstrap runs as root
  Then  every file in the clone belongs to that user
  And   the data repo is in that user's home
```

## 9. Capabilities delivered or extended

- NEW `cap.host.bootstrap-safe` — bootstrap can be repeated without breaking a running build.

## References

- Plan: `docs/plans/KT-013-bootstrap-safe-plan.md`
- Acceptance test: `tests/ci/test-KT-013-bootstrap-safe.sh`
- PR: https://github.com/bb-claw/kernel-test/pull/183
- Capabilities: `docs/CAPABILITIES.md`
