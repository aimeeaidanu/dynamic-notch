# Supervised device testing and recovery

This procedure covers the **read-only diagnostic probe** (`com.aimeeaidanu.dynamicnotch.probe`,
version 0.0.2 for M1a run 1). Agents never run any step that touches the iPhone. The owner runs
every device step, or approves each one explicitly. No SSH is needed: the package goes over by
AirDrop, Filza installs it, and the report comes back by AirDrop.

## 0. What the probe does and does not do

| Does | Does not |
| --- | --- |
| Loads into SpringBoard only (filter `com.apple.springboard`). | Install hooks, swizzle, or call setters. |
| Activates only on iPhone14,7 + iOS 16.4.1 (build 20E252) + `/var/jb`. Elsewhere it logs one line and stays inert. | Write MobileGestalt, preferences, or system files. |
| Waits until SpringBoard finishes launching, then 5 s more, then runs once on the main thread. It is one-shot: `probe.done` keeps later launches inert. | Run again after a crash, a caught exception or a failed report write. The `probe.inprogress` sentinel stays behind in each of those cases. |
| Reads class/selector metadata, gate symbols (decoding instruction bytes without calling them), screen/scene/window geometry, and the dyld image list. | Talk to the network or any daemon. |
| Writes `/var/mobile/Library/Logs/DynamicNotch/probe-report.txt` (capped at 4 MiB of UTF-8) and logs status lines publicly and summaries privately to os_log (§4.1). | Interfere with DynamicPeninsula. It only notes whether it is loaded, and flags code another tweak has patched (`[FOREIGN]` / `[HOOKED?]`). |

The package has no maintainer scripts and no `INSTALL_TARGET_PROCESSES`, so installing
it does not respring by itself.

## 1. Preconditions (owner)

- [ ] Explicit approval for this session, recorded in the PR or chat.
- [ ] Device is iPhone 14 (iPhone14,7) on iOS 16.4.1, jailbroken with Dopamine (rootless).
- [ ] Filza (rootless build) and Sileo are installed and open normally.
- [ ] Record the Dopamine version (Dopamine app → settings). Take screenshots of Sileo's
      **Installed** tab so the package list can be compared afterwards. If NewTerm is installed,
      `dpkg -l > /var/mobile/dpkg-before.txt` is an exact alternative.
- [ ] Battery above 50%, or connected to power.
- [ ] Know the hard reboot: press Volume Up, press Volume Down, then hold Side until the Apple logo appears.
- [ ] Know where Dopamine's **Tweak Injection** toggle is (Dopamine app → Settings).
- [ ] Recent backup of anything important on the device.
- [ ] Leave DynamicPeninsula installed and enabled. The probe records whether it is
      loaded. Do **not** disable or reconfigure it for this test.
- [ ] Make sure `/var/mobile/Library/Logs/DynamicNotch/` does not exist yet, or is empty (Filza).
      If it holds anything from an earlier test, move `probe-report.txt` out of the folder (keeping a
      copy on the Mac is not enough) and delete `probe.done` / `probe.inprogress`; with a marker
      present the probe will not run. §4 and §6 rely on this: a report in the folder is then
      always from the current run.

## 2. Get the verified package (Mac)

The agent builds the package from the reviewed commit, verifies it and copies it to
`diagnostics/release/` (gitignored). The PR description records that file's `.deb` sha256 and its
payload digests. The `.deb` digest is **not** reproducible (tar mtimes differ on every build), so
it identifies that one file only. Do not rebuild before installing; just check the file:

```sh
shasum -a 256 diagnostics/release/com.aimeeaidanu.dynamicnotch.probe_0.0.2_iphoneos-arm64.deb
scripts/verify-package.sh diagnostics/release/com.aimeeaidanu.dynamicnotch.probe_0.0.2_iphoneos-arm64.deb
```

The first command must print the `.deb` digest from the PR. The second must print
`ALL CHECKS PASSED` and the payload digests (dylib and filter plist) from the PR.

Optional, if you want to build it yourself instead: on the reviewed commit, run
`(cd probe && rm -rf packages .theos && gmake package FINALPACKAGE=1)`, then
`scripts/verify-package.sh probe/packages/*.deb` and `scripts/test-decode-rules.sh` (must print
`0 bad`). Your `.deb` digest will differ from the PR. The **payload digests** must match the PR
(they are reproducible from any checkout path with the same toolchain; see TOOLCHAIN.md
§Reproducibility). Install that `.deb`.

## 3. Install (owner)

1. On the Mac, in Finder, right-click the verified `.deb` → **Share** → **AirDrop** → your iPhone.
2. On the iPhone, accept it. When iOS asks which app to open it with, choose **Filza**. (If iOS
   saves it to Files instead, open **Files → Downloads**, long-press the `.deb` → **Share** → **Filza**.)
3. In Filza, tap the `.deb`. Check that the package screen shows
   `com.aimeeaidanu.dynamicnotch.probe`, version `0.0.2`, then tap **Install**. The log should end
   with `Setting up com.aimeeaidanu.dynamicnotch.probe (0.0.2)` and no error. Installing does not
   respring and does not run the probe yet.
4. Respring: if Filza's install screen offers **Respring**, tap it. Otherwise tap **Done**, open the
   Dopamine app and use its respring action (labeled **Respring** or **Restart SpringBoard**, depending on the
   version), or **Reboot Userspace**.
5. Unlock and wait **at least 30 seconds** on the Home Screen without doing anything. (The probe
   runs 5 s after SpringBoard finishes launching; the extra time covers a slow launch.)

Expected result: nothing visible changes. If SpringBoard crashes or resprings within
about a minute, go to §6. If no report appears in §4, look at which marker file exists (§4 step 2).

## 4. Collect results (owner)

1. Open Filza and go to `/var/mobile/Library/Logs/DynamicNotch/`.
2. Check the marker files:
   - `probe.done` and `probe-report.txt`, no `probe.inprogress`: the run succeeded.
   - `probe.inprogress` present: the run did not finish successfully. Because the folder was empty
     before the run (§1), a `probe-report.txt` next to it is from **this** run (its first line,
     `run at`, is in UTC and should be just after the respring); no report means the run stopped
     before or during the report write. Check Analytics Data (step 6) for a new `SpringBoard-*.ips`: if
     there is one, see §6 row 1a, otherwise row 1b. Send the report (if any) and the crash log (if any).
   - The folder is missing or empty: the probe did not activate (target mismatch, or it never
     loaded). Send a screenshot of the folder and the Sileo package page.
3. Tap `probe-report.txt` to read it. **Review it before you share it** (§4.1).
4. Long-press `probe-report.txt` (or select it) → **Share** → **AirDrop** → your Mac.
5. On the Mac, move it from `~/Downloads` into the repository's `diagnostics/` folder (gitignored).
   Do not rename it to anything that `.gitignore` would not catch, and never commit it.
6. If SpringBoard crashed, also send the crash log: **Settings → Privacy & Security →
   Analytics & Improvements → Analytics Data → `SpringBoard-<date>.ips`** → share icon → AirDrop.

Optional, needs a cable and must be started **before** the respring (Console.app streams live logs
only): in Console.app on the Mac with the phone connected, filter on
`subsystem:com.aimeeaidanu.dynamicnotch.probe`. Only status lines (run start, skip reasons,
`[EXCEPTION]` names, `[FOREIGN]`/`[HOOKED?]` flags, the summary with `sectionsMs=`) are readable
there. Everything else shows as `<private>`; the report is the full record.

Quick look in the report:
- `completed=1` and a `sectionsMs=` value in the `Summary` section
- the `Environment` section shows `iPhone14,7` / `20E252` / `16.4.1`
- the `Candidate gate functions` / `Gate-consuming methods` sections and their `[found]` lines
- `systemApertureWindowPresent=` (expected to be `0` on stock behavior)
- the `Screen` section (geometry, §8.3)

Never commit reports to git. `.gitignore` excludes `diagnostics/` and `probe-report*.txt`.

### 4.1 Privacy of the report

| Contained | Redacted or omitted |
| --- | --- |
| Device model, iOS version and build, `/var/jb` presence. | UDID, serial number, ECID, phone number, account data: never queried. |
| Names of loaded non-Apple images (tweaks, ElleKit) and their `/var/jb/...` paths. | The randomized `/private/preboot/<hash>/jb-<id>` prefix: rewritten to `/var/jb`, or masked as `/private/preboot/<redacted>/...`. The `/var/jb` symlink target shows only its last component. |
| Screen, scene and window geometry; class, method and ivar metadata. | Heap pointers: ivars are logged as `set`/`nil` only. |
| Instruction words and symbolized references (`image`+offset or `image`\`symbol+offset`). | Absolute addresses, except for code outside every image (`0x... (not in any image)`, e.g. a hook trampoline). These are per-boot (ASLR), not identifiers. Values loaded from global slots that point outside every image (heap singletons) are shown as `<non-image value>`; small scalars as `#n`. |

os_log: status lines are public. Summary lines use `%{private}` and show as `<private>`
unless private logging was enabled on the device. Detail lines (image list, instruction
words, timings) go to the report only.

Offline disassembly of the dumped instruction words, run on the Mac:

```sh
scripts/disasm-words.sh diagnostics/probe-report.txt            # all [found] tokens
scripts/disasm-words.sh diagnostics/probe-report.txt SBEnable   # filter by label
```

## 5. Remove (owner)

1. Sileo → **Installed** → **DynamicNotch Probe** → **Modify** (or **Remove**) → **Remove** → confirm
   the queue. (With NewTerm: `sudo dpkg -r com.aimeeaidanu.dynamicnotch.probe`.)
2. Respring: the respring button Sileo shows when the queue finishes, or the Dopamine app (§3 step 4).
3. Optionally delete `/var/mobile/Library/Logs/DynamicNotch/` in Filza. Uninstalling does not
   delete it, and while `probe.done` is there a reinstalled probe stays inert.
4. Compare Sileo's Installed tab with the screenshots from §1 (or `dpkg -l` with
   `dpkg-before.txt`): only the probe line may differ.

## 6. Recovery ladder

Stop at the first step that works.

| # | Symptom | Action |
| --- | --- | --- |
| 1a | One SpringBoard crash or respring during the probe (`probe.inprogress` present, new `SpringBoard-*.ips`) | No emergency action needed. The `probe.inprogress` sentinel stays behind and every later launch skips the probe. Remove the package (§5) and send the crash log (`Settings → Privacy & Security → Analytics & Improvements → Analytics Data → SpringBoard-*.ips`), the sentinel's date (Filza shows it), and the report if one exists. |
| 1b | `probe.inprogress` present, no new crash log | No emergency action needed. The sentinel stays, as in 1a. If `probe-report.txt` exists it is from this run (§1 empty-folder precondition): its `Summary` section shows `completed=` and any `[EXCEPTION]` lines. Confirm its `run at` line (UTC) is just after the respring. If no report exists, the run stopped before or during the report write (for example killed without a SpringBoard crash log). Send the report, or a Filza screenshot of the folder. Console.app shows the status lines (`unsuccessful`, `cannot create probe.done`) only if it was already streaming from the connected phone before the respring. |
| 2 | You want the probe to stay off without uninstalling | In Filza, create an empty file `/var/mobile/Library/Logs/DynamicNotch/probe.disabled` (Filza **+** → **Create File**), then respring. |
| 3 | SpringBoard keeps crashing (it should not, because of the sentinel) | Dopamine app → disable **Tweak Injection** (writes `/var/jb/basebin/.safe_mode`) → userspace reboot → remove the package → re-enable Tweak Injection → userspace reboot. |
| 4 | Device drops into a "safe mode" respring loop | Dopamine's watchdog turns userspace panics into a userspace reboot in safe mode with tweaks off. Remove the package from Sileo/terminal there, then exit safe mode. |
| 5 | Device unusable or the UI is frozen | Hard reboot (Vol+, Vol−, hold Side). The phone boots **stock, not jailbroken**. Open Dopamine and jailbreak again. If injection crashes again, use step 3 before anything else loads. |

The sentinel is removed only when every section completed, no exception was caught, the
report was written and `probe.done` was created. After a crash, a caught exception, a
failed report write or a failed `probe.done` creation it stays. To re-arm the probe after you have looked at the cause, delete
it by hand (Filza, or `rm /var/mobile/Library/Logs/DynamicNotch/probe.inprogress`).
To run it again after a successful run (e.g. after a tweak change), delete
`/var/mobile/Library/Logs/DynamicNotch/probe.done` and respring. Without that, later resprings only log
"already ran" to os_log and leave the existing report alone.

## 7. If run 1 is contaminated or inconclusive

Run 1 happens with DynamicPeninsula loaded, as §1 requires. Its hooks can change what the probe
sees, for example gate functions that return island values, extra windows or a resized aperture.
The probe marks code that is not Apple's: `[FOREIGN]` (the method implementation lives outside
Apple images) and `[HOOKED?]` (the first instructions branch to non-Apple code). The loaded-image
list names every tweak. Results from run 1 are labeled **"with DynamicPeninsula"** in
`docs/RESEARCH.md` until a clean run confirms them.

Run 1 counts as **contaminated** for a function when that function carries `[FOREIGN]` or
`[HOOKED?]`, and as **inconclusive** when `completed=0`, a needed section is missing, or a gate's
behavior cannot be decided from the dump. In either case the agent **proposes** run 2 in the PR or
chat, with the reason. Nothing changes on the phone until the owner approves that specific run.
No agent does any of it.

| Order | Option | What | Device change | Revert |
| --- | --- | --- | --- | --- |
| 1st (proposed run 2) | B. Per-process injection exclusion | Use an injection manager (for example Choicy) to stop **only DynamicPeninsula** (both of its images, `DynamicPeninsula.dylib` and `DynamicPenUIKit.dylib`; run 1 showed both load into SpringBoard) from loading into SpringBoard for one respring, confirm run 1's report is saved in `diagnostics/` on the Mac and move `probe-report.txt` out of the folder (§1), delete `probe.done` (§6), respring, collect the new report, then restore the setting. | Temporary config change in another tweak's settings. If no injection manager is installed, installing one is itself a device change that needs separate approval. | Restore the setting, respring, confirm DynamicPeninsula works. |
| Deferred | A. Offline firmware analysis | Static analysis of the iOS 16.4.1 iPhone14,7 IPSW's dyld shared cache on the Mac. | None on the phone. | n/a. Needs approval to download about 6 GB and to install an analysis tool. Only proposed if B's results show it is needed (A cannot show live state anyway). The cache is never committed. |
| Last resort | C. Temporary removal | Remove DynamicPeninsula, run the probe, reinstall the same version. Only if B is impossible. | Package removal. | Reinstall from the saved `.deb` / repo, compare the package list with the §1 screenshots. |

Clean-run evidence counts when the report shows no DynamicPeninsula image, no
`[FOREIGN]`/`[HOOKED?]` lines and `completed=1`. If `SBEnableJindo`'s branch stays unresolved, RESEARCH.md §6.7 says what the run still counts for;
`SBEnableJindo` itself then stays unresolved.

## 8. Analyzing the report (agent, on the Mac)

### 8.1 Evidence levels

Every finding in `docs/RESEARCH.md` names exactly one of these levels.

| Level | What establishes it | Report source |
| --- | --- | --- |
| 1. Symbol presence | The class, selector or C symbol exists on 16.4.1. | `[found]` lines, class/method listings |
| 2. Inferred signature | An ObjC type encoding, or a guess from heuristic annotations. | method listings with encodings; `ref`, `load`, `bl … -> stub`, `cmp #`/`mov #` annotations |
| 3. Confirmed signature | Offline disassembly (`scripts/disasm-words.sh`) of a function that is neither `[FOREIGN]` nor `[HOOKED?]`, showing its argument and return-register use, **plus** its ObjC type encoding (methods) or, for exported C functions, the disassembly of at least one caller that agrees. Written up in RESEARCH.md with the words used. | instruction words of `[found]` symbols and callers |
| 4. Runtime behavior | Observed live state in the report, or a later supervised hook test. | `Screen`, `Scenes and windows`, `SpringBoard application object` sections |

The probe's annotations (`ref`, `load`, `bl … -> stub`, `cmp #`/`mov #`, `[HOOKED?]`) are heuristic leads,
never evidence on their own. A hook target needs level 3. Prologue fingerprints for hooks
come **only** from a clean run (§7): never from a function that is `[FOREIGN]`/`[HOOKED?]`, and
never from a report in which DynamicPeninsula is loaded and could have patched it.

### 8.2 Timing

The report has one `[time]` line per section and the Summary line has `sectionsMs=`, the total
main-thread time of the sections. It excludes the report write that follows (up to 4 MiB, also on
the main thread), so the real stall is somewhat longer. The thresholds below are a project policy choice, not an Apple
limit:

| `sectionsMs` | Action |
| --- | --- |
| up to 250 ms | Acceptable for a one-shot run. |
| 250 ms to 1 s | Find the slow sections from the `[time]` lines and explain them before any re-run. |
| over 1 s | Do not re-run the probe until the slow section is fixed. |

### 8.3 Geometry

Fill the "Observed" column from the `Screen` section and record the result in RESEARCH.md §4.

| Value | Expected | Basis | Observed |
| --- | --- | --- | --- |
| `bounds` | 390 × 844 pt | Apple specification (confirmed for the model) | |
| `nativeBounds`, `scale` | 1170 × 2532 px, 3.0 | Apple specification (confirmed for the model) | |
| `_artworkSubtype` | 2532 | Hypothesis: equals the native pixel height (ARCHITECTURE.md; the probe's own log line) | |
| `_exclusionArea` rect | `{{114.333, 0}, {161.333, 33.667}}` | Hypothesis: iOS 18.2 notch size, mapping to iPhone14,7 unconfirmed | |
| `_displayCornerRadius` | no recorded expectation | to be measured | |
| `_peripheryInsets` | no recorded expectation | to be measured | |

## 9. Acceptance checklist (probe run)

- [ ] No respring, crash or visual change was caused by the probe.
- [ ] Report exists and contains `completed=1`.
- [ ] Face ID unlock, notifications, Control Center and calls still behave normally.
- [ ] DynamicPeninsula behaves exactly as before.
- [ ] Probe removed afterwards, unless the owner chose to keep it, and the package list matches §1.

## 10. Do not

- Edit MobileGestalt (`com.apple.MobileGestalt.plist`) or any cache, even temporarily.
- Disable, uninstall or reconfigure DynamicPeninsula or other tweaks for run 1. Run 2 (§7) is a
  separate test that needs its own approval.
- Run `gmake do` / `gmake install`. The repo blocks this unless `DN_ALLOW_DEVICE_INSTALL=1` is set,
  and agents must never set it.
- Share the raw report publicly without reviewing it.
