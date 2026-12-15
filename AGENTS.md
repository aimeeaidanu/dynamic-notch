# AGENTS.md: rules for anyone (human or agent) working on DynamicNotch

## Product

DynamicNotch adapts Apple's **native** Dynamic Island (System Aperture, internal codename
"Jindo") to the physical notch of one specific phone. The goal is for it to feel as if Apple
designed it for a notched iPhone. Prefer native activity management, content, animations,
gestures and haptics. Do not reimplement them.

## Exclusive target (do not generalize)

- iPhone 14, `iPhone14,7`, A15, **arm64e only**
- iOS **16.4.1** (20E252) only
- Dopamine, **rootless** (`/var/jb`), ElleKit injection
- Personal use. Do not add compatibility layers, other devices, other firmwares or rootful/roothide builds.

All runtime code must check the exact target first (`DNPIsExactTarget` or its successor) and
stay inert on mismatch.

## Development policy (owner, 2026-12-13)

Personal tweak, one device: prioritize functionality, simplicity and speed. Order of work: native
Now Playing and other Dynamic Island features first, then geometry and visual polish.
- Keep safeguards light: the manual kill switch, the SpringBoard crash-loop guard, and runtime checks
  that address concrete compatibility risks (exact device, symbol ownership, function fingerprints,
  DynamicPeninsula loaded). No extra guards for hypothetical failures.
- No mandatory reviews, council rounds or per-step approval gates. Self-review, run the local tests,
  build, and stop at the installation gate.
- Don't block on hypothetical regressions or exhaustive checklists; investigate real regressions when
  observed. Don't investigate other tweaks without concrete evidence of interference.
- Keep docs short: record what was found and decided, not speculative risk analysis.

## Hard safety rules

1. **Never connect to, install on, respring or modify the iPhone** without the owner's approval. `gmake install`/`do` (and every `*install`
   goal) are blocked unless `DN_ALLOW_DEVICE_INSTALL=1` is set. Agents never set it.
2. Do not disable DynamicPeninsula or alter the owner's other tweaks.
3. **No persistent MobileGestalt modification**. Do not write to
   `com.apple.MobileGestalt.plist` or any other cache. Do not modify iOS system files. Do not
   weaken security controls.
4. Preserve iOS security and privacy functionality: Face ID, privacy indicators (camera/mic dots,
   recording indicator), emergency calls. If a hooked symbol or fingerprint does not match, do
   nothing and log once.
5. Ask before installing Mac dependencies or changing system-wide Mac configuration.
6. Local builds only. **No GitHub Actions / CI.**
7. Never commit proprietary binaries (SDKs, dyld caches, decrypted frameworks), device dumps,
   probe reports, crash logs, credentials or `.deb` files. Use `diagnostics/` (gitignored) for
   anything pulled off the device.

## Engineering rules

- Check a private function's signature and bytes before hooking it; keep the fingerprint in code.
  Note key findings briefly in `docs/RESEARCH.md`, with hypotheses labeled as such.
- Check upstream licenses before reusing any code. As of M0, **no upstream code is reused**:
  VisibleIsland and DynamicNotLand have no license, and DynamicCowTS is GPL-3.0. The only vendored
  third-party files are the MIT-licensed Council skill (`.agents/skills/council/`), which is an agent
  process document, not product code.
- Keep code minimal, modular and readable. Use one Theos subproject per package
  (`probe/`, `tweak/`). Shared build settings live in `mk/toolchain.mk`.
- Code compiles with `-Wall -Wextra -Werror` and ARC.
- Never use assertions or exceptions that can take down SpringBoard. Guard, log and return instead.
- The probe stays strictly read-only. It installs no hooks and calls no setters. It sends only the
  messages whitelisted in `probe/src/DNPLiveState.h`, never dereferences ivars, and never calls
  the gate functions it disassembles. `verify-package.sh` fails on hooking or mutating imports.

## Build and verify

```sh
(cd probe && rm -rf packages && gmake package FINALPACKAGE=1)   # gmake clean keeps stale .debs
scripts/verify-package.sh probe/packages/*.deb
(cd tweak && rm -rf packages .theos && gmake package FINALPACKAGE=1)
scripts/verify-tweak-package.sh tweak/packages/*.deb
scripts/test-tweak-rules.sh && scripts/test-decode-rules.sh
scripts/disasm-words.sh diagnostics/probe-report.txt [Function]
```

Use `gmake` (GNU make 4.x), not `/usr/bin/make` (3.81). Theos lives at `~/theos`, or wherever
`THEOS` points. The toolchain is CLT-only; see `docs/TOOLCHAIN.md`.

## Layout

```
mk/toolchain.mk        shared Theos target/toolchain settings and install safety rail
probe/                 M0 read-only SpringBoard diagnostic (no hooks)
tweak/                 the tweak (zDynamicNotch.dylib in SpringBoard; zDynamicNotch-Client.dylib enables
                       ClockAngel, MediaRemoteUI, Maps, BluetoothUIService and InCallService and observes other
                       SpringBoardUIServices clients;
                       disabled until armed)
scripts/               package verification (probe and tweak), host rule tests, offline disassembly
docs/                  architecture, research, toolchain, device testing, roadmap
diagnostics/           (gitignored) device reports pulled with owner approval
.agents/skills/council vendored upstream council skill (see its UPSTREAM.md)
.claude/skills/council symlink to the above, for Claude Code
```

## Workflow

Development happens on branches with PRs into `main`. Implement, self-review, run the local tests and
build the package, then stop at the installation gate: the owner installs and tests. Reviews are
optional (see below).

## Council review (optional; only when the owner asks)

The skill is vendored at `.agents/skills/council/` (upstream `t3dotgg/tstack` at
`1a1d7b076a633d31a33b2f3b984b7f9a9351246d`; see `UPSTREAM.md`). The settings below override the
upstream defaults for this repository.

**Members.** Exactly two independent reviewers, started through T3 Code cross-provider delegation
(`orchestrator_capabilities`, then one `delegate_task` per reviewer, in parallel):

| Reviewer | providerInstanceId | model | options |
| --- | --- | --- | --- |
| Claude Opus 5.5 High | `claudeAgent` | `claude-opus-5-5` | `effort: high` |
| Gemini 4 Neon XHigh | `antigravity` | `gemini-4-neon` | `thought_level: xhigh` |

- No third member and no fallback. Do not invoke Sol, Codex or any other paid model unless the owner
  explicitly changes this table.
- If a member's provider or model is unavailable, stop and report it. Do not substitute.
- Check the model each child thread actually ran on, using the T3 task or thread metadata rather than
  the reviewer's own claim. Record it with the results.

**Reviewer rules.**

- Reviewers work independently, in parallel, and read-only. They never modify files, commit,
  push, comment on the PR, or touch a device.
- Each review targets an exact commit SHA. Reviewers inspect the actual code and docs at that
  commit and run local read-only checks where useful. The implementation agent's summary is not a
  substitute.
- Every finding names the file (and line), a severity (P0 crash, data loss or safety; P1 wrong
  behavior or broken gate; P2 real defect with limited impact; P3 nit), a concrete failure
  scenario, and a proposed correction.
- Each reviewer scores every applicable category from 0 to 10, or marks it N/A with a reason:
  1. runtime correctness
  2. SpringBoard stability and safety
  3. error handling and recovery
  4. architecture and maintainability
  5. package and build integrity
  6. documentation accuracy
  7. scope discipline
- Do not deduct points for missing permanent tests on narrow fixes when verification proof is
  given. Flag low-value tests.

**Implementation agent rules.**

- Fix known issues before a round starts. Do not edit the reviewed checkout while a round runs.
- Evaluate each finding against the code yourself. Resolve disagreements with evidence (code,
  disassembly, docs, test output), never by majority vote. Record rejected findings with the reason.
- After each correction round, commit and start a fresh round on the new SHA. One full pass by both
  reviewers counts as one round.
- Never inflate or invent scores. A missing score is written as `no score`.
- Resist scope creep. Optional nits do not justify new features, tests or abstractions.
- After five rounds, or once returns are clearly diminishing, escalate unresolved disagreements to the
  owner instead of looping.

**Acceptance.** Both reviewers score at least 9/10 in every applicable category, and no P0, P1
or P2 finding remains unresolved. Scores do not replace objective tests or supervised device
validation.

**Reporting.** Put the per-round scores, findings and their resolutions, local test results and the
final head SHA in the PR description (edit it; do not post a comment).
