# DynamicNotch M1b handoff

Status: **M1b stage 1 is implemented** in `tweak/` on the M1b branch and stops at the M1b review
gate. Supervised device test 1 (0.1.0) ran: arming and resprings were stable, and the notch animated
and expanded, but a timer showed no Live Activity. 0.1.1 corrected the then most likely cause, the
activity observer timing ([RESEARCH.md §8.10](RESEARCH.md)); device test 2 refuted it. 0.1.2 added
diagnostic logging ([RESEARCH.md §8.11](RESEARCH.md)). Retest 3 placed the stall in ClockAngel (§8.13),
and 0.1.3 adds the approved ClockAngel-only component (§8.14). Device test 4 showed ClockAngel's sandbox
hiding the arm file; 0.1.4 moves the shared state under the jailbreak root (§8.15). Device test 6 showed the native timer in the notch (§8.17): 0.1.4 is the functional baseline (tag `m1b-0.1.4-baseline`), 0.1.5 corrects the ClockAngel crash guard (§8.18), and the M1b close-out is in ROADMAP.md. The PR description holds the council rounds, test output,
package digests and final head SHA. The owner decisions from the M1a gate are recorded below and in
[RESEARCH.md §8.9](RESEARCH.md).

## 1. Repository state

| | |
| --- | --- |
| Base | `main` at `d797a29a28dd072f9ae87f2cb3c0f9bb3b2d1b63` (merge of PR #2) |
| M1b branch | `m1b/native-island-stage1`, PR into `main`; no merge before the gate |
| New code | `tweak/` (Theos subproject, package `com.aimeeaidanu.dynamicnotch` 0.1.3: `zDynamicNotch.dylib`, filter `com.apple.springboard`; `zDynamicNotch-ClockAngel.dylib`, filter `com.apple.ClockAngel`) |
| New scripts | `scripts/verify-tweak-package.sh` (tweak package check), `scripts/test-tweak-rules.sh` (host test of the pure rules and the fingerprint table) |
| Unchanged | `probe/`, `scripts/verify-package.sh` (still the probe's strict read-only check; it rejects the tweak) |
| CI | None. Keep it that way (AGENTS.md rule 6) |

> [!IMPORTANT]
> Read [AGENTS.md](../AGENTS.md) first. In short:
> - Exact target only: `iPhone14,7`, 20E252, Dopamine rootless, arm64e. Stay inert on any mismatch.
> - Never touch the iPhone without the owner's approval for each action, and never set
>   `DN_ALLOW_DEVICE_INSTALL`.
> - No MobileGestalt writes. Do not disable or alter DynamicPeninsula or any other tweak.
> - Build with `-Wall -Wextra -Werror` and ARC, and never assert in SpringBoard.

## 2. What was built

- The constructor follows [RESEARCH.md §8.2](RESEARCH.md) with the M1b changes: exact target →
  **arming** (arm file required, kill switch overrides) → crash-guard read → load order →
  resolve and fingerprints → **crash-guard record** → native S call (must be 2532) → add-image
  callback → hooks (pill `init`, then the two metrics, then S last) → read-back → `ready`.
- Enable layer ([§8.4](RESEARCH.md)): one `MSHookFunction(S, replacement, NULL)` that never calls the
  original, matched on the stripped return address against the 10 tier-A sites; a four-state latch
  decided at `749360` on the main thread, or tentatively earlier at `da298` (yes only, §8.10); a
  pill-`init` token held in a global owner slot and
  cleared in `@finally`.
- Geometry layer ([§8.5](RESEARCH.md)): `sensorRegionSize` → 161.333 × 33.667 pt,
  `minimumScreenEdgeInsets.top` → 0, active only after latch "yes", which requires the measured
  notch.
- Plain C hooks (no Logos). The pill hook carries `ns_consumed` / `ns_returns_retained`; the compiled
  code is balanced (§8.9).
- Disabled by default: the package does nothing until
  `/var/jb/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.armed` exists (0.1.4 location, RESEARCH.md §8.15).

## 3. Owner and coordinator decisions (M1a gate)

- Stage 1 is tier A only. Tier B, `26793c` and `3c0b14` stay excluded until the §8.7 promotion rule is met.
- The native Jindo flag is preserved. `interSensorRegionInWindowSpace` is not hooked. The recording
  indicator, ProudLock, MobileGestalt and `UISDisplayContext` stay stock.
- `zDynamicNotch.dylib` and the conservative load-order guard are approved.
- DynamicPeninsula is refused before activation. The late-load risk is accepted for supervised
  testing only, and the tweak never unhooks live. The other non-Apple image is not refused by name.
- The process-wide `SBUIIsSystemApertureEnabled` effect is accepted for supervised testing, with
  regression checks (DEVICE_TESTING.md §11.6 stage 5).
- `c5834` is accepted provisionally and is the first removal candidate if startup misbehaves.
- **Risk 8, option (a):** the privacy-indicator and status-bar overlap is an accepted development
  defect for controlled testing only. No speculative privacy hook. Before normal use or acceptance,
  the camera and microphone indicators must be visible and correct in every state and the time and
  battery legible wherever a stock iPhone 14 Pro shows them. If the first test hides them: stop, disable, and design a separately reviewed fix.
- **Risk 9, option (a):** no further probe run and no IPSW download.
- **Risk 10:** resolved by moving the persistent attempt record ahead of the native call.
- **Pill token:** `@finally` adopted (the earlier rejection assumed, without evidence, that nothing in
  SpringBoard catches exceptions).

## 4. Hypotheses and checks for the first armed launch

| # | Hypothesis / unknown | Status | How it gets settled |
| --- | --- | --- | --- |
| H1 | `UIScreen._exclusionArea` is ready when site `749360` runs during scene connection | Supported by inference from device test 1 (the 0.1.0 island ran, and only `749360` could store "yes"); open for `da298` if it runs first | 0.1.1 log: a `da298` decided or not-decided line |
| H2 | ElleKit `MSHookFunction` with a `NULL` original builds no trampoline | **Hypothesis** (not inspected; irrelevant to correctness because the trampoline never runs) | The step-9 read-back confirms the patch itself on the device |
| H3 | `c5834` is needed for island parity | Hypothesis, provisional | Device test; first removal candidate |
| H4 | The "Arbiter is unexpectedly nil" and second-window assertions fire only on internal errors | Hypothesis | Soak test (risk 9) |
| H5 | Compact, minimal and expanded layouts all derive from the two hooked metrics | Hypothesis | Stage 2 of the device checklist |
| H6 | The unhooked `interSensorRegionInWindowSpace` causes no visible artifact | Hypothesis | Stage 5 of the device checklist |
| H7 | Out-of-process `SBSIsSystemApertureAvailable() == NO` is harmless | Doubtful: now the leading explanation for the missing timer (§8.11 hypothesis B); a client-side gate (SBUI `66b68`) is confirmed | 0.1.2 retest: the `25b980`/`697c9c` trace lines and Apple's own lines around the timer start |
| H8 | `_enableActivities:` ran before the latch, got 2532 and never created `SBActivitySystemApertureElementObserver` | **Refuted** for device test 2: `da298` answered after "yes" (§8.11) | Done; 0.1.2 also logs the observer ivar |
| R5 | Allowlisted calls before the latch answer 2532, then 2556 | Expected, logged once per site | Pre-latch log |
| R8 | The island covers the camera/mic dots or the time and battery | Owner decision (a); **blocking** for acceptance | Stage 3 of the device checklist |
| R9 | 14 untraced sites stay on 2532 while the aperture runs | Owner decision (a) | Soak test; a crash log names the site |
| R10 | The native S call ran before the crash guard counted a launch | **Resolved** (record moved first; tradeoffs in RESEARCH.md §8.7) | First-launch log order |

## 5. Device test

The owner procedure is [DEVICE_TESTING.md §11](DEVICE_TESTING.md): preconditions (DynamicPeninsula
excluded with Choicy, empty guard state), package check, install, arming, expected log lines, the
crash-guard spacing rule, the staged checklist (startup stability → native activity behavior →
privacy indicators and status bar, then the ten-minute soak → Face ID → system integration → safety
controls; an obscured indicator at any point stops the test immediately), stop conditions, recovery
ladder and rollback. Nothing happens on the phone without the owner's approval for that action.

## 6. Private diagnostics (gitignored; never commit, quote or name third-party tweaks from them)

| Path | Content |
| --- | --- |
| `diagnostics/run1/probe-report.txt` | Run 1, probe 0.0.2, DynamicPeninsula loaded |
| `diagnostics/run2/probe-report.txt` | Run 2, probe 0.0.3, DynamicPeninsula excluded by Choicy. The source for every M1b fingerprint |
| `diagnostics/release/*.deb` | Probe packages and the M1b tweak build handed over for the device test |

- **Privacy rule:** the repository names only DynamicPeninsula, DynamicPenUIKit, ElleKit and Choicy.
  Before each commit, check every `[image]`/`[load]` dylib name from both reports with
  `git grep -il -w` across the tree. It must print nothing.

## 7. Toolchain and checks

- CLT-only Theos (see [TOOLCHAIN.md](TOOLCHAIN.md)). Use `gmake`; delete `packages/` before packaging.
- Build and check the tweak:

  ```sh
  (cd tweak && rm -rf packages .theos && gmake package FINALPACKAGE=1)
  scripts/test-tweak-rules.sh && scripts/test-decode-rules.sh
  scripts/verify-tweak-package.sh tweak/packages/*.deb
  ```

- Install goals stay blocked unless `DN_ALLOW_DEVICE_INSTALL=1`. Agents never set it.

## 8. Next steps

1. Owner review at the M1b gate (PR description: council results, digests, risks).
2. Done: supervised device test 1 with 0.1.0 (results in RESEARCH.md §8.10).
3. Done: device test 2 with 0.1.1 (RESEARCH.md §8.11). With the owner's approval for each action:
   done: retest 3 with 0.1.2 (RESEARCH.md §8.12, §8.13). Next: device test 4 with 0.1.3 per
   DEVICE_TESTING.md §11.11, then the privacy-indicator and Now Playing checks that tests 1 and 2 did
   not reach.
4. From device evidence only: a separately reviewed privacy-indicator correction if needed (risk 8),
   removal of `c5834` if it is implicated, or a stage-2 site after the promotion rule.
