# Supervised device testing and recovery

§0–§10 cover the probe. **§11 covers the M1b tweak** (`com.aimeeaidanu.dynamicnotch`, stage 1), which
hooks SpringBoard and has its own procedure, stop conditions and recovery.

This procedure covers the **read-only diagnostic probe** (`com.aimeeaidanu.dynamicnotch.probe`):
version 0.0.2 for M1a run 1 (done) and version **0.0.3** for run 2 (§7.1; done 2026-12-10, results in
RESEARCH.md §7). Agents never run any step that touches the iPhone. The owner runs
every device step, or approves each one explicitly. No SSH is needed: the package goes over by
AirDrop, Filza installs it, and the report comes back by AirDrop.

## 0. What the probe does and does not do

| Does | Does not |
| --- | --- |
| Loads into SpringBoard only (filter `com.apple.springboard`). | Install hooks, swizzle, or call setters. |
| Activates only on iPhone14,7 + iOS 16.4.1 (build 20E252) + `/var/jb`. Elsewhere it logs one line and stays inert. | Write MobileGestalt, preferences, or system files. |
| Waits until SpringBoard finishes launching, then 5 s more, then runs once on the main thread. It is one-shot: `probe.done` keeps later launches inert. 0.0.3 also counts loaded images in its constructor and at launch, in memory only, and only when no marker file (`probe.disabled`, `probe.done`, `probe.inprogress`) exists. | Run again after a crash, a caught exception or a failed report write. The `probe.inprogress` sentinel stays behind in each of those cases. |
| Reads class/selector metadata, gate symbols (decoding instruction bytes without calling them), cached gate values from memory, SpringBoard's code for call sites (bounded, 0.0.3), feature-flag files, screen/scene/window geometry, and the dyld image list. | Talk to the network or any daemon. |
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
- [ ] Run 1 only: leave DynamicPeninsula installed and enabled. The probe records whether it is
      loaded. Do **not** disable or reconfigure it for run 1. Run 2 changes only its Choicy setting,
      as §7.1 describes.
- [ ] Make sure `/var/mobile/Library/Logs/DynamicNotch/` does not exist yet, or is empty (Filza).
      If it holds anything from an earlier test, move `probe-report.txt` out of the folder (keeping a
      copy on the Mac is not enough) and delete `probe.done` / `probe.inprogress`; with a marker
      present the probe will not run. §4 and §6 rely on this: a report in the folder is then
      always from the current run.

## 2. Get the verified package (Mac)

The agent builds the package from the reviewed commit, verifies it and copies it to
`diagnostics/release/` (gitignored). The PR description records that file's `.deb` sha256 and its
payload digests. The `.deb` digest is **not** reproducible (tar mtimes differ on every build), so
it identifies that one file only. Do not rebuild before installing; just check the file (`0.0.3` for
run 2):

```sh
shasum -a 256 diagnostics/release/com.aimeeaidanu.dynamicnotch.probe_0.0.3_iphoneos-arm64.deb
scripts/verify-package.sh diagnostics/release/com.aimeeaidanu.dynamicnotch.probe_0.0.3_iphoneos-arm64.deb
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
   `com.aimeeaidanu.dynamicnotch.probe` with the version from the PR (`0.0.3` for run 2), then tap
   **Install**. The log should end with `Setting up com.aimeeaidanu.dynamicnotch.probe (<version>)`
   and no error. If an older probe version is still installed, this replaces it. Installing does not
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
- 0.0.3 only: `scanComplete=`, `sitesDropped=`, `truncatedDumps=` and `reportTruncated=` in the
  Summary, the `[load]` lines, `[gate-state]`, and the `Call-site scan` section (`[scan] starting at`,
  `sitesNotAttributed=`)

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
| 2 | You want the probe to stay off without uninstalling | In Filza, create an empty file `/var/mobile/Library/Logs/DynamicNotch/probe.disabled` (Filza **+** → **Create File**), then respring. With any marker file present, 0.0.3 also skips its constructor and launch image counts. |
| 3 | SpringBoard keeps crashing (it should not, because of the sentinel) | Dopamine app → disable **Tweak Injection** (writes `/var/jb/basebin/.safe_mode`) → userspace reboot → remove the package → re-enable Tweak Injection → userspace reboot. |
| 4 | Device drops into a "safe mode" respring loop | Dopamine's watchdog turns userspace panics into a userspace reboot in safe mode with tweaks off. Remove the package from Sileo/terminal there, then exit safe mode. |
| 5 | Device unusable or the UI is frozen | Hard reboot (Vol+, Vol−, hold Side). The phone boots **stock, not jailbroken**. Open Dopamine and jailbreak again. If injection crashes again, use step 3 before anything else loads. |

The sentinel is removed only when every section completed, no exception was caught, the
report was written and `probe.done` was created. After a crash, a caught exception, a
failed report write or a failed `probe.done` creation it stays. To re-arm the probe after you have looked at the cause, delete
it by hand (Filza, or `rm /var/mobile/Library/Logs/DynamicNotch/probe.inprogress`).
To run it again after a successful run (e.g. after a tweak change), move `probe-report.txt` out of
the folder (§1), delete `/var/mobile/Library/Logs/DynamicNotch/probe.done` and respring. For run 2, use
§7.1. Without deleting `probe.done`, later resprings only log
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
| 1st (run 2, preparation approved) | B. Per-process injection exclusion | Use Choicy to stop **only DynamicPeninsula** (both of its images, `DynamicPeninsula.dylib` and `DynamicPenUIKit.dylib`; run 1 showed both load into SpringBoard) from loading into SpringBoard for one respring, with probe 0.0.3. Step by step in §7.1. | Temporary config change in another tweak's settings (Choicy is already installed). | Restore the setting from the §7.1 screenshots, respring, confirm DynamicPeninsula works. |
| Deferred | A. Offline firmware analysis | Static analysis of the iOS 16.4.1 iPhone14,7 IPSW's dyld shared cache on the Mac. | None on the phone. | n/a. Needs approval to download about 6 GB and to install an analysis tool. Only proposed if B's results show it is needed (A cannot show live state anyway). The cache is never committed. |
| Last resort | C. Temporary removal | Remove DynamicPeninsula, run the probe, reinstall the same version. Only if B is impossible. | Package removal. | Reinstall from the saved `.deb` / repo, compare the package list with the §1 screenshots. |

Clean-run evidence counts when the report shows no DynamicPeninsula image (0.0.3: `peninsulaImages=0`
in both `[load]` lines), no `[FOREIGN]`/`[HOOKED?]` lines and `completed=1`. For 0.0.3,
`scanComplete=1` means the planned code was covered. The site list is exhaustive only if also
`sitesDropped=0`; otherwise it is a partial list. Sites counted in `sitesNotAttributed=` print without
attribution. A dump with `truncated`
covers only the part that was read. If `SBEnableJindo`'s branch stays unresolved, RESEARCH.md §6.7 says what the run still counts for;
`SBEnableJindo` itself then stays unresolved.

### 7.1 Run 2 procedure (probe 0.0.3, DynamicPeninsula excluded by Choicy)

Status: run once on 2026-12-10 and the probe was uninstalled afterwards. The report was a clean
baseline (RESEARCH.md §7.1). Kept as the reference procedure; no further run is planned. The M1b
tweak test gets its own procedure at the M1b gate.

The owner runs every step. Each device step needs the owner's approval in the current session. Do
**not** respring between steps 3 and 6, so that the first respring runs 0.0.3 with the exclusion
already in effect. The folder is reset last (step 5): until then a marker file (run 1's `probe.done`,
or the `probe.disabled` that step 3 creates if none is left) keeps 0.0.3 inert, so an accidental
respring during steps 3–4 runs nothing. Only Choicy's SpringBoard setting changes. DynamicPeninsula
stays installed, and no other tweak is touched. Offline IPSW analysis stays deferred.

1. **Mac: check the inputs.**
   - `shasum -a 256 diagnostics/run1/probe-report.txt` must print the run-1 hash recorded in
     RESEARCH.md §6 (`922b737d…ee20be`). This proves run 1's report is safe on the Mac before anything
     on the phone changes.
   - Check the 0.0.3 `.deb` as in §2 (`.deb` digest and payload digests from the PR).
2. **Record Choicy's current configuration.** Open Choicy's settings (its Settings pane, or its app if
   one is installed), go to its process list and open **SpringBoard**. Screenshot every screen of that
   page: the tweak-injection switch, whether a custom tweak configuration is on and in which mode
   (deny-list/"Blacklist" or allow-list/"Whitelist"), and the full per-tweak list, scrolled to the end.
   Also screenshot any global Choicy option that affects SpringBoard. Change nothing yet.
3. **Install 0.0.3.** First, in Filza, check that `/var/mobile/Library/Logs/DynamicNotch/` holds
   `probe.done`, `probe.inprogress` or `probe.disabled`. If none of them (or the folder) exists,
   create the folder if needed and an empty `probe.disabled` in it (Filza **+** → **Create File**), so that 0.0.3 stays inert until step 5.
   Then install as in §3 steps 1–3 (AirDrop to Filza, check the package screen shows version
   `0.0.3`, tap **Install**). If Filza offers **Respring**, tap **Done** instead.
4. **Exclude DynamicPeninsula from SpringBoard in Choicy.** On the SpringBoard page from step 2, leave
   SpringBoard's tweak injection itself on and change exactly `DynamicPeninsula.dylib` and
   `DynamicPenUIKit.dylib` so that they are not injected. The switch direction depends on the mode
   (Choicy's labels may differ slightly between versions):
   - deny-list ("Blacklist") mode: switch **on** only those two entries;
   - allow-list ("Whitelist") mode: switch those two **off**, and check that `DynamicNotchProbe` is
     **on** (otherwise the probe does not load);
   - no custom configuration yet: turn it on in deny-list mode, then switch on only those two entries.

   Leave every other entry as it was. If Choicy lists another entry that looks like it belongs to
   DynamicPeninsula but is neither of these two, **leave it as it is** and note in the PR or chat that
   it was listed (RESEARCH.md §6.9, open question). Run 2's report shows whether that image still
   loads and whether it patches anything. If it does, that is grounds for a follow-up decision, not
   for changing more settings now. If Choicy offers a respring, decline it for now.
5. **Preserve run 1's report and reset the folder** (Filza, `/var/mobile/Library/Logs/DynamicNotch/`).
   - Move `probe-report.txt` out of the folder. In Filza: select it, **Cut**, go to
     `/var/mobile/Documents/`, **Paste**, then rename it `probe-report-run1.txt`. Keep it until run 2
     has been analysed. If there is no `probe-report.txt`, skip this; the Mac copy checked in step 1
     is the run-1 record.
   - Delete `probe.done` and `probe.inprogress`, whichever exist.
   - If `probe.disabled` exists, delete it (otherwise the probe stays off).
   - The folder must now be empty. §4 relies on this: any report in it afterwards is from run 2.
6. **Respring** (Choicy's respring action, or the Dopamine app as in §3 step 4). Unlock and wait **at
   least 30 seconds** on the Home Screen. Expected: no visible change, and no Dynamic Island from
   DynamicPeninsula for this one session. If SpringBoard crashes, go to §6, then do steps 8–9.
7. **Collect the report** as in §4, then on the Mac move it to `diagnostics/run2/probe-report.txt`
   (gitignored; create the folder). Quick look before restoring anything:
   - `completed=1`, `scanComplete=1`, `sitesDropped=0` (or note the number), `truncatedDumps=0` (or
     note the number) and `reportTruncated=0` in the Summary;
   - the `[scan] starting at … ms` line and `sitesNotAttributed=` (note both);
   - `peninsulaImages=0` in both `[load] constructor:` and `[load] didFinishLaunching:`;
   - no `[FOREIGN]` and no `[HOOKED?]` status lines.

   If a DynamicPeninsula image is still loaded (for example as a dependency of another image), the
   run is not clean. Continue with step 8 and report it; do not change more settings.
8. **Restore Choicy** to exactly the step-2 screenshots: set both DynamicPeninsula entries (and, if
   step 4 turned it on, the custom configuration) back to how the screenshots show them, and undo
   anything else that differs.
9. **Remove the probe** (§5 step 1, Sileo). Then respring once and confirm that DynamicPeninsula works
   again (for example, start a timer and check its island). Compare Sileo's Installed tab with the §1
   screenshots (§5 step 4). `probe-report-run1.txt` in `/var/mobile/Documents/` can be deleted once both
   reports are on the Mac.

**Run it again** (only with new approval, for example after a probe fix): repeat steps 1 and 3–9 in
order, without a respring before step 6. Step 2's screenshots still apply if Choicy was not changed in
between. In step 5, move the previous run's `probe-report.txt` out of the folder before deleting the
markers. The empty folder matters as much as the markers themselves: §4's triage assumes every report
in the folder is from the current run.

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
the main thread), so the real stall is somewhat longer. Probe 0.0.3's optional sections stop
themselves on a cooperative budget (RESEARCH.md §6.7.1): the SpringBoard and SpringBoardUIServices
call-site scans stop at the first clock check past 160 ms, and the IMP table, call-site attribution and
feature-flag files at the first check past 180 ms. That aims to keep `sectionsMs` under 250 ms
but is not a hard cap. The thresholds below are a project policy choice, not an Apple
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
- Disable, uninstall or reconfigure DynamicPeninsula or other tweaks for run 1. Run 2 changes only
  Choicy's SpringBoard setting for DynamicPeninsula's two images, as §7.1 describes, and needs its
  own approval.
- Run `gmake do` / `gmake install`. The repo blocks this unless `DN_ALLOW_DEVICE_INSTALL=1` is set,
  and agents must never set it.
- Share the raw report publicly without reviewing it.
- Install, arm or respring with the M1b tweak without the owner's approval for that specific action,
  or keep using it normally before §11.6's acceptance checklist has passed.
- Re-enable DynamicPeninsula in Choicy while the tweak is armed, except for the one deliberate
  refusal check in §11.6 stage 6.
- Work around a privacy-indicator problem on the device (§11.7). It needs a separately reviewed fix.

## 11. M1b tweak (stage 1)

The tweak is `com.aimeeaidanu.dynamicnotch` 0.1.5. It is the 0.1.4 functional baseline (tag
`m1b-0.1.4-baseline`; arming and ClockAngel guard files under the jailbreak root, §11.12) with a
two-tier ClockAngel crash guard (§11.15). It installs two dylibs, each with a one-process
filter: `zDynamicNotch.dylib` (SpringBoard, `com.apple.springboard`; behavior unchanged since 0.1.2) and
`zDynamicNotch-ClockAngel.dylib` (`com.apple.ClockAngel` only; one `SBUIIsSystemApertureEnabled`
hook, RESEARCH.md §8.14). §11.11 is the 0.1.3 procedure. The design is in RESEARCH.md §8 and
ARCHITECTURE.md. The owner runs every step and approves each device action (install, arm, respring,
remove) in the current session. Agents never touch the phone.

### 11.1 What it does and does not do

| Does | Does not |
| --- | --- |
| Activates only in SpringBoard and (0.1.3) `com.apple.ClockAngel` on iPhone14,7, iOS 16.4.1 (20E252), with `/var/jb`. | Change MobileGestalt, caches, system files or the Jindo flag (`SBSEnableJindo` stays native). |
| Does nothing until it is **armed** (§11.4). Installed and unarmed means inert. | Hook privacy indicators, the recording indicator, ProudLock, `UISDisplayContext` or `interSensorRegionInWindowSpace`. |
| When armed, refuses to start if any fingerprint, call target, load-order rule or the native value 2532 differs, and logs one reason. | Hook any process other than SpringBoard and ClockAngel. App-visible display geometry stays stock. |
| Returns the Dynamic Island subtype (2556) from `SBFEffectiveArtworkSubtype` at ten verified SpringBoard call sites (tier A), once the latch has passed its checks (at SB+0x749360, or earlier at SB+0xda298 if every check already passes there). All other callers get the native 2532. | Refuse, unhook or fight DynamicPeninsula live. With DynamicPeninsula loaded it stays inert (§11.6 stage 6). |
| Sizes the island to the measured notch (`sensorRegionSize` → 161.333 × 33.667 pt, `minimumScreenEdgeInsets.top` → 0). | Run maintainer scripts or respring by itself. |
| Counts armed launches in `/var/mobile/Library/Logs/DynamicNotch/tweak.launches` and launches stock after the third within ten minutes. | Clear `tweak.launches` on success (the ClockAngel guard file is cleared, §11.11). Three deliberate resprings within ten minutes also trip it (§11.5). |

Known side effect, accepted for supervised testing only: once the latch says yes, `SBUIIsSystemApertureEnabled`
returns yes for every SpringBoard caller, not only the ten sites (RESEARCH.md §8.7 risk 5).
§11.6 stage 5 checks for regressions.

Known open defect, accepted for controlled testing only: the camera/microphone indicators and the
status bar may overlap the island (RESEARCH.md §8.7 risk 8). §11.7 says what to do if they do.

### 11.2 Files on the phone

| Path | Who writes it | Meaning |
| --- | --- | --- |
| `/var/jb/Library/MobileSubstrate/DynamicLibraries/zDynamicNotch.dylib` and `.plist` | the package | The tweak. On Dopamine this directory is a link to `/var/jb/usr/lib/TweakInject/`. |
| `/var/jb/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.armed` | owner | Empty regular file, shared by both components (0.1.4; ClockAngel's sandbox cannot read `/var/mobile/Library/Preferences`). Without it the tweak stays inert. The pre-0.1.4 arm file in `/var/mobile/Library/Preferences/` no longer arms. |
| `/var/jb/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.disabled` | owner | Kill switch for both components. Any file (or an unreadable state) beats the arm file. The pre-0.1.4 path `/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.disabled` still works too. |
| `/var/mobile/Library/Logs/DynamicNotch/tweak.launches` | tweak | Crash guard: one or two launch times, or `tripped`. Delete it to clear the guard. |
| `…/DynamicLibraries/zDynamicNotch-ClockAngel.dylib` and `.plist` | the package | The ClockAngel component (0.1.3). |
| `/var/jb/var/mobile/Library/DynamicNotch/clockangel.launches` | ClockAngel component | Its own crash guard, tier 1: unconfirmed ClockAngel launches (removed 3 s after each good start since 0.1.5; 30 s in 0.1.3–0.1.4), or `tripped`. Delete it to clear. |
| `/var/jb/var/mobile/Library/DynamicNotch/clockangel.rate` | ClockAngel component (0.1.5) | Crash guard, tier 2: the last two ClockAngel launch times, never cleared by a good start; `tripped` on the third launch within 2 minutes. Delete it to clear. |

The arm file and the kill switch are read at SpringBoard launch (constructor) and again once, when the
latch is decided, and by the ClockAngel component at each ClockAngel launch. Changing them takes effect
at the next respring **and** the next ClockAngel launch. A respring does not restart ClockAngel
(§11.11).

### 11.3 Preconditions (owner)

- [ ] Approval for this session, recorded in the PR or chat, for each action you will take.
- [ ] Everything in §1 except the run-1 and probe-folder items: device and jailbreak, Filza and Sileo,
      Dopamine version recorded (2.0 or later, §11.8 note), Sileo **Installed** screenshots, battery,
      hard reboot known, Tweak Injection toggle known, recent backup.
- [ ] The probe is not installed (Sileo).
- [ ] **DynamicPeninsula is excluded from SpringBoard in Choicy**, exactly as in §7.1 steps 2 and 4:
      screenshot Choicy's SpringBoard page first, then stop only `DynamicPeninsula.dylib` and
      `DynamicPenUIKit.dylib` from injecting. In allow-list mode, also check after installing that
      `zDynamicNotch` is **on**. Do not respring yet. (With DynamicPeninsula loaded the tweak refuses
      to start; that is a safety rule, not a bug.)
- [ ] `/var/mobile/Library/Logs/DynamicNotch/tweak.launches` does not exist (Filza). Other files in
      that folder (old probe markers) do not matter.
- [ ] Neither `com.aimeeaidanu.dynamicnotch.armed` nor `.disabled` exists in
      `/var/jb/var/mobile/Library/Preferences/` or `/var/mobile/Library/Preferences/`.
- [ ] Recommended: a cable and Console.app on the Mac, streaming **before** each respring, with the
      filter `subsystem:com.aimeeaidanu.dynamicnotch`. All tweak lines are public. Without a cable the
      only signals are what you see and the contents of `tweak.launches`.
- [ ] Keep a stopwatch or the clock in view: armed resprings count toward the guard (§11.5).

### 11.4 Install, arm, first launch (owner)

1. **Mac: check the package.** The agent copied the reviewed build to `diagnostics/release/`. Do not
   rebuild:

   ```sh
   shasum -a 256 diagnostics/release/com.aimeeaidanu.dynamicnotch_0.1.4_iphoneos-arm64.deb
   scripts/verify-tweak-package.sh diagnostics/release/com.aimeeaidanu.dynamicnotch_0.1.4_iphoneos-arm64.deb
   ```

   The first must print the `.deb` digest from the PR. The second must print `ALL CHECKS PASSED` and
   the two dylib and two plist digests from the PR. (A self-built `.deb` from the reviewed commit has a
   different `.deb` digest but the same payload digests; TOOLCHAIN.md §Reproducibility.)
2. **Install** as in §3 steps 1–3, but check that Filza shows `com.aimeeaidanu.dynamicnotch` version
   `0.1.4`. If Filza offers **Respring**, tap **Done** instead. **Upgrading over 0.1.0 or 0.1.1:**
   before installing, delete the pre-0.1.4 arm file in `/var/mobile/Library/Preferences/` and `tweak.launches` in Filza so that the §11.3
   preconditions hold again, then install over the old version and continue with steps 3–6 as written.
3. **Optional inert check.** Respring. Nothing must change, and the guard file must not appear.
   Console.app shows `start: inert, not armed (no arm file)`.
4. **Arm.** In Filza, go to `/var/jb/var/mobile/Library/Preferences/`, tap **+** → **Create File**, name it
   `com.aimeeaidanu.dynamicnotch.armed`, leave it empty.
5. **Start Console.app streaming** (if you have the cable), then **respring** (Dopamine app, §3 step 4).
6. Unlock and look at the notch. Expected: a black island in the notch, idle, no duplicate pill.

Expected Console.app lines, in this order up to `latch: decided yes`; the lines after it follow in any
order (they depend on when layout runs and the pill is created). Offsets may vary in the `subtype:`
lines; the geometry values are the stock ones the tweak replaced. The latch line names SB+0xda298 or
SB+0x749360 (RESEARCH.md §8.10); copy it into the report either way:

```
load: ok (N TweakInject images before ours, M DynamicPen* files on disk, not loaded)
resolve: ok (S, SBSEnableJindo, 10 stage-1 sites, 3 methods)
guard: attempt recorded (1 stored launch times)
start: native SBFEffectiveArtworkSubtype() = 2532
hooks: installed; ready (latch undecided until SB+0xda298 or SB+0x749360)
subtype: native answer at SB+0x… (latch undecided, main thread)      zero or more, before the latch
latch: not decided at SB+0xda298 (…); left to SB+0x749360            only if a check failed there
latch: decided yes at SB+0xda298 (all checks passed)                 or ... at SB+0x749360
geometry: sensorRegionSize … x … -> notch
geometry: minimumScreenEdgeInsets.top … -> 0
subtype: pill token consumed at SB+0x4fe9ec (expected)
subtype: first island answer at SB+0x…                               one per site that runs after yes
trace: …                                                             0.1.2 diagnostics, any order (§11.10)
activity (after _enableActivities:): …                               0.1.2 diagnostics (§11.10)
```

For the activity check (stage 2, timer), the deciding information is whether a `da298` line appears:
`decided yes at SB+0xda298`, `first island answer at SB+0xda298`, `not decided at SB+0xda298`, or
none of them.

Any `refusing`, `latch: decided no`, `unexpected`, `another caller` or `token` error line means the tweak
stayed stock or saw something new: note it, send the Console.app output, and do not respring again
until the agent has looked at it. Pre-latch `subtype: native answer` lines are expected and are
diagnostic data. A pre-latch line at `SB+0xc5834` is noted specially: that site is the first removal
candidate if startup misbehaves (RESEARCH.md §8.7).

### 11.5 Crash guard and resprings

Every armed SpringBoard launch that gets past the read-only checks writes its time into
`tweak.launches` **before** the tweak calls any SpringBoard code. The file keeps the last two times.
When a launch finds two times within the last ten minutes, it writes `tripped` and launches stock;
every later launch stays stock until the file is deleted. So:

- A crash loop stops by itself on the third armed launch. Dopamine's own watchdog may act first (§6).
- **Three deliberate armed resprings within ten minutes also trip it.** Space armed resprings at least
  six minutes apart (the third launch trips when both stored times are at most 600 s old), or accept
  the trip and delete the file afterwards.
- Any content other than one or two time lines or `tripped` (for example an empty file) counts as
  malformed: the tweak refuses without writing, and logs `guard: refusing, guard file malformed`.
- To clear a trip after you know why it happened: delete `tweak.launches` in Filza, then respring.
- Without a cable, `tweak.launches` is your log: `tripped` means the guard fired; two times close
  together after one respring mean an extra launch (a crash) happened.

### 11.6 Staged acceptance checklist (owner, with the agent)

Stages run in order. A stage's failure stops the test (§11.7) before the next one starts. Record each
result (pass/fail, screenshots or screen recordings) in the PR or chat.

**Standing rule, every stage.** **Stop immediately** if, at any moment and even before stage 3 (a
call in stage 2 lights the microphone dot):

- the island covers or hides the camera or microphone dot or the recording indicator, even briefly; or
- the time or battery is hidden in a state where a stock iPhone 14 Pro shows them, or stays hidden
  after the island collapses. An expanded island covering them while it is expanded is native
  behavior, not a stop.

Create the kill switch, respring and report (§11.7). Do not finish the stage first.

**Stage 1. Startup stability**

- [ ] SpringBoard launches once per respring: no crash, freeze, respring loop or safe mode.
- [ ] `tweak.launches` gains exactly one new time per armed respring (it keeps the last two) and never
      reads `tripped`.
- [ ] No new `SpringBoard-*.ips` in Analytics Data.
- [ ] Console.app (if used) shows the §11.4 lines and no `refusing` line.
- [ ] Lock and unlock work, the Home Screen responds, apps open.

**Stage 2. Native activity behavior**

- [ ] Idle: the island sits in the notch, aligned with it, with no visible gap or offset, and only one pill.
- [ ] Timer (Clock app): start it, then go to the Home Screen. Compact view, minimal view next to a
      second activity, and long-press for the expanded view. If nothing appears in the island, note
      whether the timer shows on the Lock Screen. Animations look native and haptics fire.
- [ ] Now Playing (Music or Podcasts): compact, expanded and controls.
- [ ] Incoming and outgoing call (or FaceTime): compact and expanded, answer and hang up work.
- [ ] Tap and swipe on the island open or dismiss it as on an iPhone 14 Pro.
- [ ] Island transitions while rotating into landscape apps and back.

Keep stage 2 short: exercise each activity once. The long soak comes after the privacy checks.

**Stage 3. Privacy indicators and status bar (blocking), then the soak**

- [ ] Camera indicator (green dot): visible and correct in idle, compact, minimal and expanded states
      (open Camera, then start a timer and switch apps).
- [ ] Microphone indicator (orange dot): same, using Voice Memos.
- [ ] Screen recording indicator behaves as stock.
- [ ] Status-bar time and battery stay fully legible in idle, compact and minimal states, and
      reappear when an expanded island collapses (an expanded island may cover them, as on a stock
      iPhone 14 Pro).

If any indicator is hidden, wrong or unreadable: **stop immediately** (kill switch, respring, §11.7).
Do not start the soak or stage 4.

- [ ] Soak, only after every item above has passed: at least 10 minutes of normal use with a timer or
      Now Playing running. The island never resizes back to stock or disappears (RESEARCH.md §8.7
      risk 9). Keep watching the indicators, time and battery; the standing rule applies.

**Stage 4. Face ID**

- [ ] Face ID unlock works from the lock screen and in apps.
- [ ] The lock glyph appears and animates as stock; no duplicate or misplaced glyph.
- [ ] CoverSheet (pull down from the top) works and looks right.

**Stage 5. System integration**

- [ ] Notification banners appear below the island and can be opened and dismissed.
- [ ] Control Center and Notification Center open from their corners.
- [ ] Screenshots work; the island is not captured oddly.
- [ ] App status bars (Safari, Settings, a full-screen video) look right; note any artifact around the
      notch edges (`interSensorRegionInWindowSpace` is deliberately not hooked).
- [ ] Emergency SOS screen: press and hold Side + a volume button only until the slider screen
      appears, release, then tap **Cancel**. Never slide and never keep holding (that starts the
      countdown call). The screen must show and dismiss normally.
- [ ] `SBUIIsSystemApertureEnabled` regression checks: Lock Screen, Home Screen, App Switcher, Siri,
      volume HUD, AirPods/Bluetooth connection banner, Focus change banner, and charging indicator all
      look and behave as stock apart from the island.

**Stage 6. Safety controls (each exercised once, spaced per §11.5)**

- [ ] Optional, guard file before the first unlock (do this first, while `tweak.launches` from an
      earlier armed launch still exists, so the read path is exercised): Dopamine → userspace reboot,
      and do **not** enter the passcode. With Console.app streaming from the connected phone, check that the launch logs
      `guard: attempt recorded` and no `guard: refusing, guard file unreadable` line. Then unlock. (A
      userspace reboot may not fully reproduce a cold before-first-unlock state; an unreadable-file
      refusal would still be a stock launch, so this step is safe either way. Report the result.)
- [ ] Kill switch: create `com.aimeeaidanu.dynamicnotch.disabled`, respring → stock, no island,
      `start: inert, kill switch present`. Delete it again.
- [ ] Disarm: remove the arm file, respring → stock, `start: inert, not armed (no arm file)`. Re-create it.
- [ ] Crash guard: replace the contents of `tweak.launches` with `tripped` (Filza text editor),
      respring → stock, and `guard: refusing, tripped …` (or `… malformed …` if the editor dropped
      the final newline; both are stock launches). Delete the file.
- [ ] DynamicPeninsula refusal: restore Choicy to the §11.3 screenshots (DynamicPeninsula injected
      again), respring → DynamicPeninsula's island, ours inert, `load: refusing, a DynamicPen* image is
      loaded`. Then exclude DynamicPeninsula again if testing continues, or go to §11.9.

M1b is accepted only when every stage passes. Council scores do not replace this checklist.

### 11.7 Stop conditions

Stop the test and turn the tweak off (kill switch, respring) if any of these happens, then send the
Console.app output, `tweak.launches` and any crash log:

- a crash, freeze, respring loop or guard trip you did not cause on purpose;
- a hidden or wrong camera/microphone indicator, or a hidden time or battery as defined by the
  standing rule in §11.6, at any stage (stop immediately, without finishing the stage);
- Face ID, the lock glyph, emergency calls or calls misbehave;
- a duplicate pill, a misplaced island, or a visual problem in another app;
- any `refusing`, `unexpected` or `another caller` line you cannot explain.

A privacy-indicator problem is a blocker: it gets a separately reviewed correction, never a workaround
on the phone.

### 11.8 Recovery ladder

Stop at the first step that works.

| # | Situation | Action |
| --- | --- | --- |
| 1 | The tweak misbehaves but the phone is usable | Create `/var/jb/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.disabled` in Filza (the old `/var/mobile/Library/Preferences/` path works too), respring, then restart ClockAngel (§11.11 "Restart ClockAngel"). |
| 2 | SpringBoard crashes repeatedly | Wait: the third armed launch within ten minutes writes `tripped` and launches stock. Then do step 1 and remove the package (§11.9). |
| 3 | You cannot reach Filza | Remove the arm file or create the kill switch from NewTerm or Filza as soon as you can, then restart ClockAngel (§11.11); otherwise continue below. |
| 4 | Still crashing | Dopamine app → disable **Tweak Injection** → userspace reboot → remove the package → re-enable Tweak Injection → userspace reboot (§6 step 3). |
| 5 | Safe-mode respring loop | §6 step 4. |
| 6 | Device unusable or frozen | Hard reboot (§6 step 5). The phone boots stock, not jailbroken. **Before** tapping Jailbreak, open Dopamine → Settings and turn **Tweak Injection** off. Then tap Jailbreak: no tweak loads, so the armed tweak cannot either. Create the kill switch (step 1), remove the package and the arm file (§11.9), then Dopamine → Settings → Tweak Injection on → **Reboot Now** (userspace reboot). Only if the switch is missing (not expected on Dopamine 2.0 or later; note below): jailbreak and go straight to step 4. The crash guard still trips on the third armed launch within ten minutes. |

Step 6 was checked against Dopamine's public source, not on the phone. The owner's exact Dopamine
version is not recorded (§1 asks for it). The run-2 report shows Dopamine's ChOma library loaded from
`/var/jb/basebin`, and only Dopamine 2.0 and later ship it (the 1.x branch has none). In releases 2.0,
2.4.9 and 3.0.13, and on the 2.x and 3.x branch heads:

- Settings shows the **Tweak Injection** switch while the phone is not jailbroken. Off then only saves
  the preference `tweakInjectionEnabled`.
- Jailbreak reads that preference. When it is off, Jailbreak writes `/var/jb/basebin/.safe_mode`.
- While that file exists, Dopamine's system hook loads no tweaks (`should_enable_tweaks()`, named
  `shouldEnableTweaks()` in 2.0, returns false).
- Turning the switch back on while jailbroken deletes the file and offers a userspace reboot.

If Settings shows a version below 2.0, stop and tell the agent before installing.

### 11.9 Rollback (owner)

1. Create the kill switch (§11.8 step 1) if the tweak is still active.
2. Sileo → **Installed** → **DynamicNotch** → **Remove** → confirm. (NewTerm:
   `sudo dpkg -r com.aimeeaidanu.dynamicnotch`.)
3. In Filza delete `com.aimeeaidanu.dynamicnotch.armed` and `.disabled` from
   `/var/jb/var/mobile/Library/Preferences/` and from `/var/mobile/Library/Preferences/`, `tweak.launches` from
   `/var/mobile/Library/Logs/DynamicNotch/`, and the folder `/var/jb/var/mobile/Library/DynamicNotch/`.
4. Restore Choicy to the §11.3 screenshots.
5. Respring, then restart ClockAngel and check that its pid changed (§11.11). Check that DynamicPeninsula
   works again (start a timer). No `clockangel` line may appear any more.
6. Compare Sileo's Installed tab with the §11.3 screenshots: they must match (DynamicNotch is gone).

### 11.10 Retest 3: the 0.1.2 diagnostic build (owner)

0.1.2 behaves exactly like 0.1.1: same sites, same answers, same latch, guards and geometry. It only
adds one-time log lines (RESEARCH.md §8.11) that show where the timer stops. Every §11 rule still
applies, including the standing rule in §11.6 and the stop conditions in §11.7.

**Capture.** Console.app streaming can miss lines. This time collect the full log from the Mac after
the test instead; this reads the phone's log over the cable and changes nothing on it (it needs the
Mac's administrator password). On macOS, call `/usr/bin/log` by its full path: in zsh, the default
shell, a bare `log` is a shell builtin and fails with `too many arguments`. Checked on macOS 14.6:
`collect` needs root (`Must be root to run 'collect' command`), and `--device`, `--last` and `--output`
are documented options; `show` accepts `--archive`, `--info`, `--debug`, `--start`, `--end`,
`--predicate` and `--style`. `--device` was not run by the agent, because it connects to the phone:

```sh
mkdir -p diagnostics/test3
sudo /usr/bin/log collect --device --last 15m --output diagnostics/test3/test3.logarchive
```

Run it within 15 minutes of the respring (or use a larger `--last`). The archive holds all of the
phone's recent logs, including personal data: it stays in `diagnostics/` (gitignored), is never
committed, and the agent reads it only if you ask. Console.app streaming at the same time is fine.

**If the archive is incomplete.** A finished archive contains `Info.plist`. Without it, `log show`
reports `The log archive is corrupt or incomplete`, and Apple message text does not decode. Let
`log collect` run until the shell prompt returns, then check:

```sh
ls diagnostics/test3/test3.logarchive/Info.plist && \
/usr/bin/log show --archive diagnostics/test3/test3.logarchive --style compact --last 1m | head -3
```

To recover an earlier test window, collect again from a start time instead of `--last`, into a new
folder (errors and default-level lines are usually still on the phone for hours, info-level lines
for less):

```sh
sudo /usr/bin/log collect --device --start '2026-12-13 16:55:30' --output diagnostics/test3b/test3b.logarchive
```

**Steps** (note the clock time of each step to the second):

1. Install and arm as in §11.4 (upgrade note in step 2), then respring once. Do not touch the phone
   for 30 seconds after the Lock Screen appears.
2. Unlock. Open Clock, start a 5-minute timer (note the time), go to the Home Screen, wait 15 seconds.
3. Lock the phone and look at the Lock Screen: does the timer show there? Unlock.
4. Open Clock, cancel the timer (note the time).
5. Optional, if time allows: play something in Music for 15 seconds, then pause (note both times).
6. Then continue with §11.6 stage 3 (privacy indicators before any soak) only if you also want to
   test them this time. The standing rule applies throughout.
7. Collect the archive (above), within 15 minutes of step 1.

**What to send.** The step times, whether the timer appeared in the island or on the Lock Screen, and
the tweak's lines, which hold no personal data:

```sh
/usr/bin/log show --archive diagnostics/test3/test3.logarchive --info --debug --style compact \
    --predicate 'subsystem == "com.aimeeaidanu.dynamicnotch"' > diagnostics/test3/dynamicnotch.txt
```

If you are willing, also the Apple lines from the 40 seconds around the timer start (replace the
times; this file can contain personal data, so look through it first):

```sh
/usr/bin/log show --archive diagnostics/test3/test3.logarchive --info --debug --style compact \
    --start '2026-12-13 16:20:00' --end '2026-12-13 16:20:40' \
    --predicate 'process == "SpringBoard" OR process == "MobileTimer" OR eventMessage CONTAINS[c] "aperture" OR eventMessage CONTAINS[c] "activit"' \
    > diagnostics/test3/timer-window.txt
```

**New lines in 0.1.2** (each appears once):

| Line | Meaning |
| --- | --- |
| `trace: SBUIIsSystemApertureEnabled native (NO) for call at <image>+0x… (latch undecided, …)` | A caller that asked before the latch; the agent checks whether it keeps the NO |
| `trace: SBUIIsSystemApertureEnabled island (YES) for call at SB+0x25b980 …` | `SBActivityManager` received an activity (expected at the timer start) |
| `trace: SBUIIsSystemApertureEnabled island (YES) for call at SB+0x697c9c …` | SpringBoard created a hosted-scene island element |
| `trace: S native for unlisted call at <image>+0x… (…)` | A caller outside the allowlist ran; the times show which ones run at the timer start |
| `activity (after _enableActivities:): SpringBoard._activitySystemApertureElementObserver = …` | The observer exists (a class name) or not (`nil`) |
| `activity: observer class ivars (N): …` | The observer class's ivar names and types (metadata only), for a later check |
| `activity (1 s after the first activity start): …` | Whether the observer still exists just after the first activity started |
| `resolve: SBUIIsSystemApertureEnabled frame mismatch; its callers are not traced` | Not expected; the tweak runs as 0.1.1 without the caller lines. Report it |
| `trace: all 64 entries used; …` | The trace is full; later new callers are not logged. Not a fault |

`a non-system image` or `an object of another class` in a line means something outside Apple's
code or not the expected class; the tweak does not log its name. Without `--info --debug`, `log show`
prints only default-level lines; the tweak's own lines are default or error level, Apple's may not be.
Debug lines are often not kept on the phone, so their absence proves nothing.

### 11.11 0.1.3: the ClockAngel component (owner)

0.1.3 adds `zDynamicNotch-ClockAngel.dylib`. It loads only into `com.apple.ClockAngel`, the Clock
activity renderer that hosts the timer's island and Lock Screen scenes. In that process it makes
`SBUIIsSystemApertureEnabled` answer the native `SBSEnableJindo()` (RESEARCH.md §8.14). The SpringBoard
dylib behaves exactly as in 0.1.2. Every §11 rule applies: the standing rule in §11.6 (privacy
indicators, status bar), the stop conditions in §11.7, and approval for each device action.

**Restart ClockAngel (needed at install, kill-switch, rollback and recovery).** A respring does **not**
restart ClockAngel: in retest 3 the same ClockAngel process (pid 8833) served the new SpringBoard. So
after every respring that should change ClockAngel's state:

1. Cancel any running timer, and leave the Clock app.
2. In NewTerm, note the pid (no output means it is not running):

   ```sh
   ps -A | grep '[C]lockAngel'
   ```

3. End it. If you get `Operation not permitted`, use `sudo killall ClockAngel` instead:

   ```sh
   killall ClockAngel
   ```

4. Run step 2 again. Expected: no output, or a **different** pid. The same pid means it did not
   restart: stop. iOS relaunches ClockAngel when the next timer starts.
5. Avoid ending a ClockAngel that started less than 30 s ago while the component is armed: such a
   launch counts toward its crash guard (below). Wait for the `guard: launch confirmed stable` line
   (or 30 s) first.

Without NewTerm, the log is the proof: each ClockAngel launch with the component logs
`start: process com.apple.ClockAngel, …` with the new pid in the line's `ClockAngel[pid]` prefix.

**ClockAngel crash guard.** It is separate from SpringBoard's and uses its own file,
`/var/jb/var/mobile/Library/DynamicNotch/clockangel.launches` (0.1.4; under `/var/jb/var/mobile`,
which Dopamine 2.x lets every process write, RESEARCH.md §8.15).

- Each armed ClockAngel launch records its time.
- 30 s after a good start, the record is removed, so normal on-demand relaunches never add up.
- Three launches in a row that die within 30 s, inside ten minutes, write `tripped`. ClockAngel then
  stays stock until you delete the file.
- If the file exists while no timer is running, a ClockAngel launch did not survive 30 s: report it.
- **0.1.5 changes this** (RESEARCH.md §8.18): the confirmation comes 3 s after a good start, and a
  second file, `clockangel.rate`, trips on the third ClockAngel launch within 2 minutes whether or not
  the launches were confirmed. See §11.15.

**Steps** (note the clock time of each step to the second; Console.app streaming with the filter
`subsystem:com.aimeeaidanu.dynamicnotch`, or collect the archive afterwards as in §11.10):

1. **Mac:** check the package as in §11.4 step 1 (0.1.3 digests from the PR).
2. **Install** 0.1.3 over 0.1.2 (§11.4 step 2; tap **Done**, not Respring). The arm file from earlier
   tests may stay. Delete `tweak.launches` if it exists, and make sure `clockangel.launches` does not
   exist.
3. **Respring**, wait 30 s after the Lock Screen appears, unlock. Expected (category `tweak`): the
   §11.4 lines as before.
4. **Restart ClockAngel** (above). Record the old pid, and confirm it is gone.
5. **Timer start.** Open Clock, start a 5-minute timer (note the time). Expected, category
   `clockangel`, from the new ClockAngel pid:

   ```
   start: process com.apple.ClockAngel, executable /…/ClockAngel.app/ClockAngel
   load: ok (no DynamicPen* image loaded)
   resolve: ok (SBUIIsSystemApertureEnabled 46 words, SBSIsSystemApertureAvailable, SBSEnableJindo)
   guard: attempt recorded (1 stored launch times)
   hooks: installed; ready (SBUIIsSystemApertureEnabled answers SBSEnableJindo() in ClockAngel)
   enabled: SBUIIsSystemApertureEnabled original NO, answer YES, for call at <image>+0x… (… thread)
   guard: launch confirmed stable; record cleared                         about 30 s later
   ```

   The first five lines, and the confirmation 30 s later, belong to the new ClockAngel launch. If
   iOS relaunched ClockAngel right after step 4, they appear there already; only the `enabled:` line
   follows the timer start. Copy the executable path into the report; it is recorded in RESEARCH.md §8.14. While Clock is in
   front, the island shows no timer: that is native behavior.
6. **Compact.** Go to the Home Screen. Expected: the timer in the island (icon and countdown) at the
   notch, in the notch's size. Screenshot. Check the status bar time and battery as in the §11.6
   standing rule.
7. **Expanded.** Touch and hold the island. Expected: the expanded timer with its controls. Then tap
   outside to collapse it. Screenshot or screen-record.
8. **Lock Screen.** Lock the phone, wake it: the timer shows on the Lock Screen. Unlock.
9. **Cancel.** Open Clock and cancel the timer (or use the expanded island's cancel control, note
   which). Expected: the timer leaves the island and the Lock Screen, and the island returns to idle.
10. **Privacy indicators.** Run §11.6 stage 3's camera and microphone checks once with a timer in
    the island (start a new timer first, cancel it afterwards).
11. **Kill switch (both components).** Create the kill switch (§11.8 step 1), respring, restart
    ClockAngel, and start a timer. Expected: `tweak` logs `start: inert, kill switch present`, and
    `clockangel` logs `start: inert, kill switch present (…, kill switch errno 0, …)` from the new pid.
    No timer appears in the island. Cancel the timer. Delete the kill switch afterwards only if
    testing continues.

**Report:** the step times, screenshots, the old and new ClockAngel pids, the `clockangel` and
`tweak` lines, and whether `clockangel.launches` exists after step 9.

**Stop and report** (the coordinator decides; do not retry) if any of these happens:

- `refusing` or `inert` from `clockangel` in steps 5–10. `inert … arm file errno 1` means ClockAngel's
  sandbox hides the arm file (device test 4 with 0.1.3; fixed in 0.1.4, §11.12).
- `load: refusing, a DynamicPen* image is loaded`: DynamicPeninsula also loads into ClockAngel.
  Changing Choicy for ClockAngel is your decision, not part of this test.
- No `enabled:` line after a timer start: ClockAngel never asked, and the hypothesis is refuted
  (RESEARCH.md §8.13).
- ClockAngel restarts repeatedly (new pids, `guard: attempt recorded (2 …)`), or `guard: tripped`.
- Anything the §11.6 standing rule or §11.7 covers.

**Rollback:** §11.9. It includes the ClockAngel restart and deleting the ClockAngel guard folder. After
it, start a timer once: no `clockangel` line may appear, and the ClockAngel pid must differ from the
one before the rollback.

### 11.12 0.1.4: shared state under the jailbreak root (owner)

Device test 4 (0.1.3) showed ClockAngel's sandbox denying `lstat` on the arm file in
`/var/mobile/Library/Preferences/` (`arm file errno 1`). In 0.1.4 both components read their shared
state from the jailbreak root, which Dopamine opens to every process (RESEARCH.md §8.15). Nothing else
changed: the same hook, guards and SpringBoard behavior.

| Purpose | 0.1.4 path |
| --- | --- |
| Arm file (both components) | `/var/jb/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.armed` |
| Kill switch (both components) | `/var/jb/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.disabled`; the old `/var/mobile/Library/Preferences/…disabled` still counts too |
| ClockAngel guard | `/var/jb/var/mobile/Library/DynamicNotch/clockangel.launches` (the component creates the folder) |
| SpringBoard guard | unchanged: `/var/mobile/Library/Logs/DynamicNotch/tweak.launches` |

**Steps:**

1. **Mac:** check the 0.1.4 package (§11.4 step 1, the digests from the PR).
2. Note Dopamine's version (Dopamine app → Settings). Writing the ClockAngel guard file needs the
   read-write extension that Dopamine 2.x issues for `/var/jb/var/mobile`; the 2.0 release issued only
   read access. With 2.0, step 5 shows `guard: refusing, …` and ClockAngel stays stock: report it.
3. Install 0.1.4 over 0.1.3 (tap **Done**). In Filza:
   - **delete** the old arm file `/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.armed`
     (it no longer arms);
   - **create** the new empty file `/var/jb/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.armed`;
   - make sure no `.disabled` file exists at either path. Delete `tweak.launches` if present.
4. Respring, wait 30 s, unlock. `tweak` must log the §11.4 lines (armed as before).
5. Restart ClockAngel (§11.11) and start a timer. Expected `clockangel` lines from the new pid:
   `start: process …`, `load: ok …`, `resolve: ok …`, `guard: attempt recorded (1 stored launch
   times)`, `hooks: installed; ready …`, `enabled: … original NO, answer YES …`, and 30 s later
   `guard: launch confirmed stable; record cleared`.
6. Continue with §11.11 steps 6–11: compact, expanded, Lock Screen, cancel, privacy indicators, kill
   switch. For step 11, create the kill switch at the **new** path.

**Stop and report** under the same conditions as §11.11. Also stop on `start: inert, not armed`
from either component after step 3 (copy the errnos in the line), or on `guard: refusing, cannot
create log directory (errno 1)` or `cannot write guard file`: then the jailbreak root is not
writable for ClockAngel.

### 11.13 Controlled retest of 0.1.4: both components active (owner)

Device test 5 never had both components active at once (RESEARCH.md §8.16):
- while SpringBoard was armed, ClockAngel was an old, unhooked process;
- when ClockAngel was hooked, SpringBoard's guard had tripped after the third respring.

This retest uses the installed 0.1.4. Do not reinstall. **Budget: one armed respring and one
ClockAngel restart for steps 1–9.** A second armed respring is allowed only for step 10.

1. Cancel every timer and leave the Clock app.
2. In Filza, delete `/var/mobile/Library/Logs/DynamicNotch/tweak.launches` (it says `tripped`) and
   `/var/jb/var/mobile/Library/DynamicNotch/clockangel.launches`. The latter still counts the
   18:27:38 ClockAngel launch, because ClockAngel was suspended before its 30 s confirmation
   (RESEARCH.md §8.16).
3. Check that `/var/jb/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.armed` exists, and
   that there is no `.disabled` file at either path.
4. **Respring once** (note the time). Wait 30 s, unlock. Expected, category `tweak`:
   `guard: attempt recorded (1 stored launch times)`, `hooks: installed; ready`,
   `latch: decided yes …`.
5. **Restart ClockAngel once:** `ps -A | grep '[C]lockAngel'`, `killall ClockAngel`, then the `ps` again.
   The old pid must be gone. Do not restart it again in this test: an idle ClockAngel is suspended
   after about 20 s, before its guard confirmation, so every restart counts.
6. **Start a 5-minute timer** in Clock (note the time). Expected:
   - `clockangel` from a **new** pid: `start`, `load: ok`, `resolve: ok`, `guard: attempt recorded (1
     …)`, `hooks: installed; ready`, then one or more `enabled: … original NO, answer YES, for call at
     …` lines. Copy every caller; new callers beyond `SpringBoardUIServices+0x6386c` are the key data.
   - `tweak`: `SBUIIsSystemApertureEnabled island (YES) for call at SB+0x697c9c` and `SB+0x25b980`
     (only if not already logged in this SpringBoard launch).
7. Go to the Home Screen: **compact** timer in the island. Touch and hold: **expanded**. Lock and wake:
   **Lock Screen**. Unlock and **cancel** the timer. Take screenshots, and note the time of each step.
8. With a new timer in the island: the §11.6 stage 3 camera and microphone checks. Then cancel it.
9. Collect the archive right away (§11.10 commands) into `diagnostics/test6/test6.logarchive`. Check
   that `Info.plist` exists.
10. **Kill switch (both components), last:** create
    `/var/jb/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.disabled`, respring (armed
    launch 2 of 2 in ten minutes), restart ClockAngel, and start a timer. Expected: both categories log
    `start: inert, kill switch present …`, and no timer appears in the island. Cancel the timer.

**Stop and report** under the §11.11 conditions, and if the island stays empty after step 7 while
step 6's lines all appear. In that case, send the archive: SpringBoard's registration lines ("Asked
to register element", "Elements ordered by promotion") decide the next step.

### 11.14 Remaining M1b acceptance on 0.1.4 (owner)

**Device test 6 passed** (RESEARCH.md §8.17):
- stage 1 for this launch;
- stage 2's timer item for **compact and expanded** with native transitions;
- ClockAngel's guard confirmation while the timer was active.

Still open, in §11.6 order. Use one armed respring and one ClockAngel restart per session, as in
§11.13; if a session needs more, delete both guard files first.

1. **Timer, the rest of stage 2:**
   - Lock Screen presentation;
   - minimal, which needs a second activity, for example Now Playing;
   - tap to open Clock;
   - cancel from the expanded view, after which the element must disappear from the island.
2. **Now Playing, a call, and tap or swipe on the island**, then rotation into a landscape app and back.
3. **Stage 3, blocking: privacy indicators and status bar.**
   - Camera, microphone and screen-recording indicators in idle, compact, minimal and expanded states.
   - Time and battery legible in idle, compact and minimal, and back after a collapse.
   - Then the 10-minute soak.
4. **Stage 4 (Face ID) and stage 5 (system integration).** Stage 5 includes app status bars around the
   notch edges and the Emergency SOS screen; cancel it only.
5. **Stage 6 for both components.**
   - Kill switch at the jailbreak-root path: both log `inert, kill switch present` after a respring
     **and** a ClockAngel restart.
   - Disarm.
   - SpringBoard crash guard set to `tripped`.
   - ClockAngel guard set to `tripped`: ClockAngel stays stock, and the timer stays off the island.
   - DynamicPeninsula refusal.
6. **Rollback (§11.9):** remove the package, respring **and** restart ClockAngel. Then confirm there is
   no island, no `dynamicnotch` log line from either process, and the stock notch.

Record the times and screenshots for each item. Note any Auto Layout conflict that appears in a new
place: ClockAngel's expanded-layout conflict (RESEARCH.md §8.17) is known and is not a stop.

### 11.15 0.1.5: ClockAngel crash-guard correction (owner)

The only change from 0.1.4 is ClockAngel's crash guard (RESEARCH.md §8.18).
- SpringBoard, both hooks, the geometry, the arm file and the kill switch are unchanged.
- The 0.1.4 baseline stays available for a downgrade: tag `m1b-0.1.4-baseline` and
  `diagnostics/release/baseline-0.1.4/`.

**How the ClockAngel guard behaves now:**
- **Tier 1, `clockangel.launches`:**
  - Each armed launch records its time.
  - The record is cleared **3 s** after `ready`, by the main thread.
  - Three unconfirmed launches within 10 minutes write `tripped`. Unconfirmed means a crash or a hang
    in the first 3 s.
- **Tier 2, `clockangel.rate`:**
  - Each armed launch records its time, and nothing clears it.
  - The third launch within **2 minutes** writes `tripped`. That catches repeated crashes that happen
    later, after the confirmation.
- **Restart budget:** at most two ClockAngel restarts within 2 minutes. Wait more than 2 minutes before
  a third, or delete `clockangel.rate` first.

**Steps** (Console.app filter `subsystem:com.aimeeaidanu.dynamicnotch`, or the archive as in §11.10):

1. **Mac:** check the `.deb` SHA-256 against the PR.
2. **Install** 0.1.5 over 0.1.4 and tap **Done**. Delete `tweak.launches`, `clockangel.launches` and
   `clockangel.rate` if they exist.
3. **Respring once.** Wait 30 s, then unlock. The `tweak` lines should be the same as in test 6.
4. **Restart ClockAngel once** (§11.13 step 5), then **start a timer**. Expected from the new pid:
   - `guard: attempt recorded (1 stored launch times)` twice, once for each tier;
   - `hooks: installed; ready`, then `enabled: …`;
   - **`guard: launch confirmed stable; record cleared`**, about 3 s after `ready`, or, if ClockAngel
     was suspended before that (it often is while the Clock app is in front), within moments of its
     first resume, for example when you leave the Clock app and the timer appears in the island.
   - Check in Filza: `clockangel.launches` is gone and `clockangel.rate` holds one time. The timer
     shows in the island as in test 6.
5. **Idle relaunch check:**
   - Cancel the timer and go to the Home Screen.
   - Wait 2 minutes, `killall ClockAngel`, then start a timer.
   - The confirmation must appear again, and `clockangel.rate` holds two times. This is the
     test 5 case: before 0.1.5, an idle launch never confirmed.
6. Continue with §11.14, the remaining M1b acceptance. Keep the restart budget above.
7. **Optional tier-2 trip, as the last step of a session.** Restart ClockAngel **three times within
   2 minutes**, starting a timer after each restart.
   - Expected: `guard: tripped now (third attempted launch within 2 minutes); stock launch`, then
     `guard: (the refusal above is the launch-rate file clockangel.rate)`.
   - The timer stays off the island.
   - To recover, delete **both** `clockangel.rate` and `clockangel.launches`, because the tripped launch was
     already recorded in tier 1. Then restart ClockAngel.

**Stop** if a confirmation line is still missing after the timer has been shown in the island or on the
Lock Screen, if `tripped` appears
outside step 7, or under the §11.11 conditions.

### 11.16 Test 7: Now Playing and island integrations on 0.1.5 (owner)

**One session, on the installed 0.1.5:**
- no install;
- **one respring**;
- **at most one ClockAngel restart**, only if the timer check needs it;
- no MobileGestalt or system change.

It collects the evidence that RESEARCH §8.19 needs and folds in the timer and Focus regression
checks. Every step is ordinary phone use.

**Why the order matters.** The SpringBoard dylib logs each new gate caller only once, in 32 entries
per SpringBoard launch.
- Startup and ordinary use take about 27 of them (test 6).
- The timer takes 2 more (`697c9c`, `25b980`).
- So Now Playing goes **first**, right after the respring.

If `trace: all 32 entries used` appears later, the remaining steps are still useful: registrations and
process launches are logged by iOS, not by the trace.

**Console.app** (optional live view; the archive is what counts). Choose **Any** and include Info and
Debug messages:
- `subsystem:com.aimeeaidanu.dynamicnotch`
- `category:Manager`
- `process:MediaRemoteUI`
- `message:register element`

**Before you start**
1. Cancel all timers, stop all playback, and close Clock, Music and the third-party music app.
2. In Filza, delete `tweak.launches`, `clockangel.launches` and `clockangel.rate` if they exist
   (paths in §11.15), so the guard budget starts fresh.
3. Check that the `.armed` file exists and that there is no `.disabled` file at either path.
4. **Respring once.** Wait 30 s, then unlock. Note the time as **T0**.

For each step below, note the phone's time to the second. Leave about 15 s between steps, and take a
screenshot whenever the island shows something.

**A. Now Playing (first)**
1. **Music:**
   - Play any song and leave it playing for 5 s in the app.
   - Go to the Home Screen and wait 10 s. Note the island: is there compact artwork with a waveform, or
     nothing?
   - If something shows, touch and hold it for the expanded view.
2. **Lock Screen:** lock, wake without unlocking, and note the Lock Screen player and the island. Then
   unlock, open Control Center and note its player. Pause from Control Center.
3. **The third-party music app:** repeat A1 and A2.
4. Leave everything paused for 30 s.

**B. Regression**
1. **Timer:**
   - Start a 3-minute timer in Clock, go to the Home Screen, and check for the compact timer.
   - Touch and hold for the expanded view.
   - If the timer does not appear: restart ClockAngel once (§11.13 step 5) and start the timer again.
2. **Minimal view:** with the timer running, play a song in Music and go to the Home Screen. Note
   whether the island shows two elements (minimal plus compact) or only the timer. Pause the song, then
   cancel the timer.
3. **Focus:** in Control Center, turn Do Not Disturb on and then off. Note the Focus notice in the
   island.

**C. Other integrations** (skip any that are impractical; the first four are the most useful)
1. **Silent switch:** flip it to silent and back.
2. **Charging:** unplug and replug the cable.
3. **Face ID:** lock, then unlock with Face ID, and watch the island for the lock animation.
4. **Microphone and camera:**
   - Record 5 s in Voice Memos and check the island and the **orange dot**.
   - Open Camera for 5 s and check the **green dot**.
5. **Screen recording:** start it from Control Center, record 5 s, stop, and delete the recording.
6. Optional:
   - a Live Activity from any third-party app that offers one;
   - Maps walking directions started and ended;
   - Personal Hotspot on, with another device connected;
   - AirDrop;
   - AirPlay screen mirroring;
   - a call to your own voicemail. **Never an emergency number.**

**D. Collect**
1. Collect the archive right away, using the §11.10 commands with `--start` one minute before T0, into
   `diagnostics/test7/test7.logarchive`.
2. Check that its `Info.plist` exists.
3. Report, for each step, what the island showed, with the noted times and screenshots.

**Stop** and follow §11.7 and §11.8 if any of these happens:
- a privacy indicator (orange or green dot, screen-recording indicator) is hidden or misplaced. This is
  the §11.6 standing rule: create the `.disabled` kill switch and respring;
- SpringBoard or ClockAngel crashes or loops;
- a `guard: … tripped` line appears.

**How the agent reads the archive (RESEARCH §8.19).** For each element:

| Question | Evidence in the archive |
| --- | --- |
| **Publisher** | the `clientIdentifier` in SpringBoard's `Asked to register element`, or the process hosting the FrontBoard scene |
| **Availability checks** | SpringBoard trace lines, ClockAngel `enabled:` lines, and the logged processes that start at each step |
| **Registration failure** | the host starts or connects, but no registration follows |
| **Rendering failure** | registered, but nothing on screen |

Calls in processes without our dylib, such as MediaRemoteUI, are not logged. For those, the gate is
inferred from the pattern, as it was for ClockAngel in §8.13.

If several out-of-process elements fail in the same way, the next step is one analysis of the shared
SBUI client gate (§8.19 item 2), not a hook per feature.

### 11.17 Before 0.1.6: media players and privacy indicators on 0.1.5 (owner)

The coordinator requires two checks before 0.1.6 is implemented (RESEARCH §8.20):
- whether the test 7 Lock Screen and Control Center results are real regressions, or only missing
  island content;
- the outstanding stage 3 privacy-indicator checks.

This is **one session on the installed 0.1.5: no install and no respring.** SpringBoard and ClockAngel
are already armed. The checks are visual. Take a screenshot at every check.

**Reading the result:** in this build, **no island content for Now Playing is expected** (§8.20).

**A. Media players** (Music, then the third-party music app)
1. Play a song and lock the phone. Wake it without unlocking.
   - **Expected:** the Lock Screen Now Playing player, with artwork and working pause and play.
   - Press pause, then play.
2. Unlock and open Control Center.
   - **Expected:** the media module shows the song, and pause, play and skip work.
   - Tap the AirPlay icon: the route picker must open. Close it without connecting.
3. Pause.

**Report** whether each player appeared and whether its controls worked. If a player is **missing**,
note it, then continue to section B. Do not respring now: comparing with the kill switch (stock
behavior) would be a separate, later step.

**B. Privacy indicators** (§11.6 stage 3)

| # | Island state | Steps | Expected |
| --- | --- | --- | --- |
| B1 | **Idle** (nothing in the island) | Open Camera for 5 s. Start a Voice Memos recording, go to the Home Screen for 5 s, then stop it. Start a screen recording from Control Center, go to the Home Screen for 5 s, stop it, and delete it | green dot in Camera; orange dot on the Home Screen; screen-recording indicator on the Home Screen |
| B2 | **Compact** (timer running) | Start a 5-minute timer and go to the Home Screen. Repeat the Voice Memos and screen-recording checks from B1 | orange dot and screen-recording indicator visible next to the compact timer |
| B3 | **Expanded** | While recording a Voice Memo, touch and hold the timer | orange dot still visible, or shown in the island the way stock shows it |
| B4 | **Status bar** | After each step | time and battery legible |

Then cancel the timer.

**Stop** if any indicator is hidden or misplaced: this is the §11.6 standing rule. Create the
`.disabled` kill switch, respring, and report.

**C. MediaRemoteUI identity** (read-only, in a terminal on the phone): `ps -A | grep '[M]ediaRemoteUI'`.
Report the full executable path and the pid.
- In test 7 the pid (12805) was the same before and after the respring: **a respring does not restart
  MediaRemoteUI.**
- 0.1.6 will therefore need an explicit MediaRemoteUI restart after install (§11.18, to be written
  with 0.1.6).

No log archive is needed unless something fails. In that case, collect one as in §11.10 into
`diagnostics/test8/`.

### 11.18 Install and test 0.1.6 (owner)

0.1.6 replaces `zDynamicNotch-ClockAngel.dylib` with `zDynamicNotch-Client.dylib`. It is the same hook,
now injected into ClockAngel and MediaRemoteUI. The client has no crash guard any more: use the kill
switch if a client misbehaves. The log category changes from `clockangel` to `client`.

1. Check the `.deb` SHA-256 against the PR, install it, and tap **Done**.
2. Optional cleanup: delete the old `clockangel.launches` and `clockangel.rate` files in
   `/var/jb/var/mobile/Library/DynamicNotch/`; nothing reads them now.
3. **Respring**, then **restart both clients**, which a respring does not restart (test 7):
   `killall ClockAngel MediaRemoteUI`. Both are relaunched on demand.
4. Play a song in Music, then in the third-party app, and go to the Home Screen. Expected in Console
   (`subsystem:com.aimeeaidanu.dynamicnotch`, category `client`):
   - `start: process com.apple.MediaRemoteUI, executable /Applications/MediaRemoteUI.app/MediaRemoteUI`
   - `hooks: installed; ready`, then `enabled: … original NO, answer YES …`
   - SpringBoard's `Asked to register element … clientIdentifier: com.apple.MediaRemoteUI`
   - Now Playing compact in the island; touch and hold for expanded.
5. Check that the timer still works, alone and together with music (the minimal view).
6. Check the Lock Screen player, the Control Center player and AirPlay as before.
7. If MediaRemoteUI logs `start: inert … errno 1` (EPERM), its sandbox hides the arm file. Report it;
   that needs a different shared-state location.

**Rollback:** create the `.disabled` kill switch, respring, and run `killall ClockAngel MediaRemoteUI`.
Or reinstall the 0.1.4 baseline `.deb`.

### 11.19 Install and test 0.2.0 (owner, M2)

0.2.0 changes only the SpringBoard dylib: notch-shaped island corners plus layout logging (RESEARCH
§8.22). The client dylib is unchanged.

1. Check the `.deb` SHA-256 against the PR, install it, and **respring**. ClockAngel and MediaRemoteUI
   need no restart.
2. Expected in Console (category `tweak`): `shape: notch corners installed`, then after the first island
   appears, `metrics: …` lines and `shape: island {{x, y}, {w, h}} corner radius r` lines.
3. Look at the island: top flush with the screen edge with square top corners, rounded bottom corners.
   The detached minimal island (music + timer) should still be a full circle or pill.
4. Screenshots, each with the island visible: idle Home Screen, compact music, compact timer, music and
   timer together, expanded timer (touch and hold), expanded music, and an app with its status bar.
5. Export the `metrics:` and `shape:` lines (category `tweak`) to `diagnostics/`. These drive the
   status-bar, expanded-timer and spacing fixes.

**Rollback:** reinstall the 0.1.6 baseline (`diagnostics/release/baseline-0.1.6/`), or create the
`.disabled` kill switch and respring.

### 11.20 Install and test 0.2.1 (owner, M2)

0.2.1 applies the notch shape to the island's real background views (RESEARCH §8.22). Install the same
way as §11.19: check the SHA-256 against the PR, install, and respring.

1. Console (category `tweak`): `shape: notch corners installed (8 of 8 background views)`. When the first
   wide island appears, a few `shape: _backgroundGroupingView … in …` and `shape: layer …` lines follow.
2. Idle, compact music, compact timer, expanded timer and expanded music: square top corners flush with
   the screen edge, rounded bottom corners. Touch and hold: no corner flicker during the squish.
3. Music and timer together: the detached minimal island in the ear stays fully round.
4. If the shape is still unchanged, export the `shape:` lines to `diagnostics/`.

**Rollback:** reinstall the 0.1.6 baseline, or create the `.disabled` kill switch and respring.

### 11.21 Install and test 0.2.2 (owner, M2)

0.2.2 adds the notch silhouette (top extension and concave ears), the compact width cap and the
stable-launch guard (RESEARCH §8.23). If `tweak.launches` says `tripped`, delete it first. Install, then
respring.

1. Console: `shape: notch corners installed (8 of 8 …)`. About 30 s later, `guard: launch confirmed
   stable; record cleared`. After a long timer, `geometry: maximumCompactSize width 316.667 -> 274.000`.
2. Idle, compact and expanded, including during expand and collapse and touch and hold: the island
   meets the screen edge with smooth concave corners. No notch shows above it, and there are no seams.
3. Music and timer together: the detached island stays fully round. Collapsing back shows no stray
   black pieces.
4. Long timer (over 1 hour): how much of the time and battery is still covered.
5. Respring three times in a row: the tweak stays active.

**Rollback:** reinstall the 0.1.6 baseline, or create the `.disabled` kill switch and respring.

### 11.22 Install and test 0.2.3 (owner, M2)

0.2.3 changes both dylibs: three-section sides in SpringBoard, and the timer-button fit in ClockAngel
(RESEARCH §8.24). It also removes the 0.2.2 compact width cap.

1. Install, **respring**, then `killall ClockAngel MediaRemoteUI`.
2. Console: category `client`, `controls: timer button fit installed` (ClockAngel only). After the first
   expanded timer, `controls: 2 timer buttons may shrink to fit beside the notch`.
3. Sides, compact and expanded, including during animations: concave ear, then a straight edge, then
   the rounded bottom, with no S-curve. The detached island stays round.
4. Expanded timer: both buttons round and fully left of the notch. Pause and cancel work.
5. Long timer (over 1 hour): full countdown readable.
6. A screenshot of a compact timer and of music + timer on the Home Screen and in an app, for the
   status-bar decision (RESEARCH §8.24).

**Rollback:** reinstall the 0.1.6 baseline (respring, `killall ClockAngel MediaRemoteUI`), or create the
`.disabled` kill switch.

### 11.23 Install and test 0.2.4 (owner, M2)

0.2.4 changes both dylibs (RESEARCH §8.25). Install, **respring**, then `killall ClockAngel MediaRemoteUI`.

1. Expanded timer: both buttons are circles left of the notch, with centred symbols, and pause and
   cancel work. Console, category `client`: `controls: button {{x, y}, {w, h}} radius r`, with w = h and
   r = w / 2.
2. The silhouette is unchanged from 0.2.3 in every state (ear, straight side, rounded bottom), and the
   detached island is round.
3. Long timer: full countdown readable.
4. About 20 s after the respring, export the `statusbar:` lines (category `tweak`) to `diagnostics/`, with
   screenshots of a compact timer and of music + timer on the Home Screen and in an app.

**Rollback:** reinstall the 0.1.6 baseline, or create the `.disabled` kill switch.

### 11.24 Install and test 0.2.5 (owner, M2)

0.2.5 changes both dylibs (RESEARCH §8.26). Install, **respring**, then `killall ClockAngel MediaRemoteUI`.

1. Expanded timer, then collapse and expand again at least five times, including a quick collapse
   during the expansion: both buttons are circles every time. Symbols are centred, and press, pause and
   cancel work. Console, category `client`: `controls: button … radius …, N circular layers`, with
   w = h on every line.
2. Each side of the island: concave ear, then one straight edge, then the rounded bottom. No step or
   indentation where the ear meets the side, in compact, expanded and while animating. The detached
   island is round.
3. Long timer: full countdown readable.
4. About 20 s after the respring, export the `statusbar:` lines (category `tweak`) to `diagnostics/`.

**Rollback:** reinstall the 0.1.6 baseline, or create the `.disabled` kill switch.

### 11.25 Install and test 0.2.6 (owner, M2)

0.2.6 changes only the SpringBoard dylib (RESEARCH §8.27). Install, then **respring**.

1. Idle: the island's bottom corners match the physical notch's (no sharper corner outside the cut-out).
2. Compact and expanded, and while growing, shrinking and squishing: each side is a concave ear, a
   straight edge and a round bottom corner of the same curvature at every width. The top is always
   covered, and there is no step at the ear.
3. Music and timer together: the detached island is round, Apple's shape.
4. Expanded timer: buttons stay circles (unchanged). Long timer readable.

**Rollback:** reinstall 0.2.5 or the 0.1.6 baseline, or create the `.disabled` kill switch.

### 11.26 Install and test 0.2.7 (owner, M2)

0.2.7 adds `zDynamicNotch-StatusBar.dylib` (all UIKit apps) and the island span in the SpringBoard dylib
(RESEARCH §8.28). The silhouette is unchanged. Install, **respring**, then reopen the apps you test:
apps already running before the respring keep their old status bar until relaunched.

1. Timer and music compact, Home Screen and one or two apps: the time moves left and the icons move
   right, clear of the island. Time and battery stay readable. Nothing overlaps the island.
2. The island grows, shrinks and expands: the items follow with a smooth animation. When it returns to
   the bare notch, the status bar is exactly as before.
3. Music and timer together (detached island): the items clear both.
4. Lock Screen and Control Center: no clipped or overlapping items.
5. Logs: `statusbar: ready`, one `statusbar: … cutout … wide` line per process, `island: span …`
   lines from SpringBoard. If `statusbar: cutout guide constraints not as expected` appears, send the
   lines after it.

**Rollback:** create the `.disabled` kill switch and respring (apps then stay native on relaunch), or
reinstall the 0.2.6 baseline.

### 11.27 Install and test 0.2.8 (owner, M2)

0.2.8 fixes the status-bar dylib and the span publication (RESEARCH §8.29). The silhouette is
unchanged. Install, **respring**, then quit and reopen the apps you test.

1. Same checks as §11.26 (compact timer, music, both together, Home Screen, an app, Lock Screen).
2. Privacy indicator: with the camera or microphone in use, the dot stays visible.
3. Collect the log archive. Expect `statusbar: ready` in SpringBoard and in each app, one `statusbar: …
   cutout … for island …` line per process, and a `statusbar: view …` dump after it. Any `statusbar:
   inert …`, `no notch provider …` or `cutout guide …` line explains a failure.

**Rollback:** create the `.disabled` kill switch and respring, or reinstall the 0.2.6 baseline.

### 11.28 Install and test 0.2.9 (owner, M2)

0.2.9 removes `zDynamicNotch-StatusBar.dylib` and moves the status bar's own regions from SpringBoard
(RESEARCH §8.30). The silhouette is unchanged. Install, **respring**.

1. Compact timer, compact music and both together, on the Home Screen and in an app: the time moves
   left and the icons move right as the island grows, then back as it shrinks.
2. Privacy indicator (camera or microphone in use): the dot stays visible.
3. Lock Screen and Control Center: nothing clipped.
4. Collect the log archive. Expect `statusbar: region hook installed`, a `left region …` and a `right
   region …` line with their constraints, and a `statusbar: view …` dump after the first compact island.

**Rollback:** create the `.disabled` kill switch and respring, or reinstall the 0.2.6 baseline.

### 11.29 Install and test 0.2.10 (owner, M2)

0.2.10 moves the status bar's items themselves, by their measured frames, in step with the island
(RESEARCH §8.31). The silhouette is unchanged. Install, **respring**.

1. Compact timer, compact music and both together, on the Home Screen and in an app: the time moves
   left and stays on screen; the battery stays fully visible; icons that do not fit fade; the movement
   lands with the island and reverses smoothly when it shrinks.
2. Idle island: every item in its stock position.
3. Privacy indicator (camera or microphone in use): the dot stays visible.
4. Collect the log archive. Expect `statusbar: item hook installed`, `statusbar: left … right … by …`
   lines, and a `statusbar: view …` dump after the first move.

**Rollback:** create the `.disabled` kill switch and respring, or reinstall the 0.2.6 baseline.

### 11.30 Install and test 0.2.11 (owner, M2)

0.2.11 composes the item shifts with Apple's own item updates and ignores cosmetic island animations
(RESEARCH §8.32). The silhouette is unchanged. Install, **respring**.

1. Start, cancel and restart timers and music several times; expand and collapse; switch apps. The
   time and icons move aside every time and return to stock when the island is idle.
2. Tap the idle notch repeatedly: the status bar does not move.
3. With an activity showing, turn Focus or Wi-Fi on or off: the new icon appears in place.
4. Privacy indicator (camera or microphone in use): the dot stays visible.
5. Collect the log archive. Expect `statusbar: display item hooks installed`, `island: … activity` /
   `idle` / `transient` lines, and `statusbar: left … right …` lines.

**Rollback:** create the `.disabled` kill switch and respring, or reinstall the 0.2.6 baseline.

### 11.31 Install and test 0.2.12 (owner, M2)

0.2.12 replaces 0.2.11, which hid every status-bar item (RESEARCH §8.33). The silhouette is unchanged.
Install, **respring**.

1. Idle: every status-bar item visible in its stock position, on the Home Screen, in apps and on the
   Lock Screen.
2. Start, cancel and restart timers and music several times; expand and collapse; switch apps. The
   time and icons move aside every time and return to stock when idle.
3. Tap the idle notch repeatedly: the status bar does not move.
4. With an activity showing, turn Focus or Wi-Fi on or off: the new icon appears in place.
5. Privacy indicator: the dot stays visible.
6. Collect the log archive. Expect `statusbar: hooks installed`, `island: …` lines and
   `statusbar: left … right …` lines.

**Rollback:** create the `.disabled` kill switch and respring, or reinstall the 0.2.6 baseline.

### 11.32 Install and test 0.2.13 (owner, M2)

0.2.13 is 0.2.12 plus one change: the Focus icon beside the time fades when a long timer leaves no room
(RESEARCH §8.34). Install, **respring**.

1. Focus on, long timer: Focus fades out, the time stays fully visible; Focus returns when the island
   shrinks or goes idle.
2. Focus on, compact music and short timer: Focus stays visible if it fits.
3. Quick repeat of test 21: idle stock positions, repeated activities, the idle pop, privacy dot.

**Rollback:** reinstall the 0.2.12 status-bar baseline (`diagnostics/release/baseline-0.2.12/`), or
create the `.disabled` kill switch and respring.

## 12. M3

### 12.1 Install and test 0.3.0 (owner, M3 test 23)

0.3.0 changes no behavior: it maps which checks keep native island features off (RESEARCH §8.35). The
client dylib now also loads, observe-only, in every process that loads SpringBoardUIServices.
Install, **respring**, then wait 40 s (the gate map runs once, 35 s after launch). Note the time of each
step:

1. Plug in and unplug the charger.
2. Flip the silent switch both ways.
3. Connect AirPods (open the case near the phone), then disconnect.
4. Lock and unlock with Face ID.
5. Turn the flashlight on and off from Control Center.
6. Start Maps navigation for a minute, then end it.
7. A short call (not an emergency number), and a missed call if convenient.
8. A third-party app with a Live Activity (a delivery, sports or timer app), if available: start it.
9. Quick regression: timer, Now Playing, idle stock status bar.
10. Collect the log archive. Expect `gatemap:` lines (functions, references, native sites) and
    `observe:` lines from other processes.

**Rollback:** reinstall the 0.2.13 baseline (`diagnostics/release/baseline-0.2.13/`), or create the
`.disabled` kill switch and respring.

Result (2026-12-14): see RESEARCH §8.36.

### 12.2 Install and test 0.3.1 (owner, M3 test 24)

0.3.1 turns on the Face ID lock element, silent mode and charging in SpringBoard, and the island in Maps
and BluetoothUIService (AirPods). Install, respring, then note the time of each step:

1. Lock, then unlock with Face ID: is there a padlock in the island, and does the lock screen still
   unlock normally? Also unlock once with the passcode.
2. Flip the silent switch both ways.
3. Plug in and unplug the charger (unlocked, then once on the lock screen).
4. Connect and disconnect AirPods.
5. Start Maps navigation: is the compact island showing turn or ETA? Tap and long-press it.
6. Regression: timer, the music app, status bar. If items disappear, note the time, the screen
   (home, lock screen, an app) and which items.
7. Collect the log archive.

**Rollback:** reinstall 0.2.13 (`diagnostics/release/baseline-0.2.13/`) or 0.3.0, or create the
`.disabled` kill switch and respring.

Result (2026-12-14): see RESEARCH §8.37.

### 12.3 Install and test 0.3.2 (owner, M3 test 25)

Install, respring, then note the time of each step:

1. Connect and disconnect AirPods: does the island show the connection?
2. Reproduce the status-bar disappearance: start a timer, interact with the island (tap, long-press,
   swipe) until items vanish. Note the time it happens and the screen (home, lock screen, an app).
   Then wait 5 s, and if they are still gone, lock and unlock once and note whether they come back.
3. Collect the log archive (`statusbar state` lines show what each status bar holds).

**Rollback:** reinstall 0.3.1 or 0.2.13, or create the `.disabled` kill switch and respring.

Result (2026-12-14): see RESEARCH §8.38.

### 12.4 Install and test 0.3.3 (owner, M3 test 26)

Two runs, same steps. Note the time when items disappear.

- **Run A (normal):** install, respring. Start a timer, interact with the island until status-bar items
  disappear, then lock and unlock once.
- **Run B (placement off):** create `/var/jb/var/mobile/Library/Preferences/com.aimeeaidanu.dynamicnotch.nostatusbar`
  (empty file), respring, repeat run A. The status bar will overlap the island (expected); note whether
  items still disappear. Then delete the file and respring.
- Collect one log archive after both runs.

**Rollback:** reinstall 0.3.2 or 0.2.13, or create the `.disabled` kill switch and respring.

Result (2026-12-14): see RESEARCH §8.39.

### 12.5 Install and test 0.3.4 (owner, M3 test 27)

Make sure the `nostatusbar` file is deleted. Install, respring, then:

1. Start a timer and interact with the island (tap, long-press, swipe) as in test 26: items should stay.
2. Lock and unlock; open and close an app; Control Center; the switcher.
3. Quick regression: music, silent switch, charging, Face ID padlock.
4. Collect the log archive (expect one `item-frame overflow off` line).

**Rollback:** reinstall 0.3.3 or 0.2.13, or create the `.disabled` kill switch and respring.

Result (2026-12-14): passed; M3 stability baseline (RESEARCH §8.40).

### 12.6 Install and test 0.3.5 (owner, M3 test 28)

Install, respring, then note the time of each step:

1. Start a timer, then tap the island: Clock should zoom out of the island (and back when you swipe
   home).
2. A short ordinary call (not an emergency number), outgoing and, if possible, incoming: does the call
   show in the island? Can you answer, hang up, mute and open the full call screen?
3. A third-party app with a Live Activity (delivery, sports, a timer app): start it. Compact, minimal and
   expanded views?
4. Quick regression: status bar, music, silent switch, charging, Face ID padlock, Maps, AirPods.
5. Collect the log archive.

**Rollback:** reinstall the 0.3.4 baseline (`diagnostics/release/baseline-0.3.4/`), or create the
`.disabled` kill switch and respring.

Result (2026-12-14): app zoom, status bar, Now Playing, system animations and Maps passed. Calls were
skipped. The third-party activity was suppressed by Apple while the same app's PiP window was open
(RESEARCH §8.41).

### 12.7 Test 29 (0.3.6)

Third-party Live Activities are deferred (RESEARCH §8.42). Install 0.3.6, respring, and note the time of
each step:

1. **Charging:** plug in once while unlocked on the Home Screen. Is the full percentage visible? Do the
   time and battery fade while the alert covers them, and come back after it?
2. **Call (ordinary number, never emergency):** call a number that answers (a friend, or a service line).
   While ringing and once connected: what does the island show (icon, timer, waveform)? Long-press it.
   Swipe home, then tap the island: does the full call screen come back? Check mute, speaker, keypad and
   hang up. Is the green pill around the time gone?
3. **Incoming call, if possible:** answer and hang up from the banner.
4. **Screen recording** (Control Center), **Personal Hotspot** with a device connected, and one
   **AirDrop** transfer: what does the island show?
5. Quick regression: status bar, timer, music, silent switch, Face ID, Maps, AirPods, app zoom.
6. Collect the log archive (it must cover steps 1–4).

**Rollback:** the `.disabled` kill switch and respring, or reinstall 0.3.5 or the 0.3.4 baseline. If the
call screen misbehaves during a call, hang up from the Phone app or the side button.

Result (2026-12-15): calls (ringing, connected, expanded view, status bar), screen recording, Personal
Hotspot and regression passed. Charging and AirDrop failed. In the expanded call view the speaker button
sits partly under the notch, with a round bite in it. Call controls and the incoming call were skipped. No
log archive yet (RESEARCH §8.43).

### 12.8 Test 30 (0.3.7)

Install 0.3.7 and respring. Steps 1 and 2 are needed. Do them in this order, before any other expanded
island, and note the time of each:

1. **Call (ordinary number, never emergency):** once connected, long-press the island to expand it. Take a
   screenshot of the expanded view. Try mute or speaker, then hang up. Does the green pill stay beside the
   island for the whole call?
2. **Charging:** plug in once while unlocked on the Home Screen, and take a screenshot. Is the full
   percentage visible? Do the time and battery fade and come back?
3. Quick regression: timer, music, Maps, AirPods, silent switch, Face ID, app zoom, screen recording.
4. Collect the archive from before the respring:
   `sudo /usr/bin/log collect --device --start '<time before the respring>' --output diagnostics/test30/test30.logarchive`

**Rollback:** the `.disabled` kill switch and respring, or reinstall 0.3.6 or the 0.3.4 baseline.

Result (2026-12-15): call layout, call pill, Maps, AirPods, timer, Now Playing and animations passed. The
charging digits are still clipped, and the expanded call's route button is still partly under the notch
(RESEARCH §8.44).

### 12.9 Test 31 (0.3.8, M3 release candidate)

Install 0.3.8 and respring. Note the time.

1. **Charging, first:** plug in once while unlocked on the Home Screen. No change is expected; this
   records the alert's layout.
2. Regression: timer, music, a short call (expand it), Maps, AirPods, silent switch, Face ID, app zoom,
   screen recording.
3. Collect the archive:
   `sudo /usr/bin/log collect --device --start '<time before the respring>' --output diagnostics/test31/test31.logarchive`

If everything still passes, 0.3.8 becomes the M3 baseline.

**Rollback:** the `.disabled` kill switch and respring, or reinstall 0.3.7 or the 0.3.4 baseline.

Result (2026-12-15): every step passed. 0.3.8 is the M3 baseline `m3-0.3.8-baseline`
(`diagnostics/release/baseline-0.3.8/`). Open items are in the ROADMAP backlog (RESEARCH §8.45).

## 13. M4

### 13.1 Test 32 (0.4.0, Settings pane)

Needs PreferenceLoader (`preferenceloader`; the package depends on it). Install 0.4.0 and respring. Note the time.

1. **Pane:** Settings shows DynamicNotch with its icon. Status reads **On**; Version reads 0.4.0. Check
   light and dark mode.
2. **Status bar, live:** start a timer. Turn Adaptive Positioning off: the time and icons go back to their
   stock places under the island. Turn it on again: they move aside. Plug in with Fade Covered Icons off: the
   icons stay visible under the alert.
3. **System activities:** turn Charging off and plug in: the stock notch charging alert. Same for Silent Mode
   with the switch. Turn both back on and check that they show in the island again. Face ID: turn it off,
   respring, lock and unlock: the stock lock animation.
4. **Live Activities:** turn Timers off and start a timer: no island. Same for Now Playing, Maps and AirPods.
   Turn them back on. Each applies when the activity next starts.
5. **Master switch:** turn Enabled off; Status reads "On Until Respring". Respring with the Respring button:
   stock notch phone, and Status reads "Off: Turned Off". Turn it on, respring: everything back.
6. **Kill switch:** create the `.disabled` file: Status reads "On Until Respring". Respring: stock, and
   "Off: Kill Switch". Delete it and respring.
7. **Reset to Defaults:** turn a few options off, then reset: every switch on.
8. Regression with every option on: call (expand it), music, Maps, AirPods, Face ID, app zoom, screen recording.
9. Collect the archive:
   `sudo /usr/bin/log collect --device --start '<time before the respring>' --output diagnostics/test32/test32.logarchive`

Look for `prefs:` lines, especially `prefs: file not readable`. That line in ClockAngel or Maps means its
sandbox cannot read the options; their switches would then do nothing.

**Rollback:** the `.disabled` kill switch and respring, or reinstall the 0.3.8 baseline
(`diagnostics/release/baseline-0.3.8/`).

Result (2026-12-15): every step passed: pane, both status-bar options, each activity toggle (Charging,
Silent Mode, Face ID, Timers, Now Playing, Maps, AirPods), master switch, Respring button, persistence,
kill switch, Reset to Defaults, regression. No log archive was collected.
