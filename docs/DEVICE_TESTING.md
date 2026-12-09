# Supervised device testing and recovery

This procedure covers the **read-only M0 probe** (`com.aimeeaidanu.dynamicnotch.probe`).
Agents never run any step that touches the iPhone. The owner runs every device step,
or approves each one explicitly.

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
- [ ] Record the Dopamine version (Dopamine app → settings) and save the current
      package list: `dpkg -l > ~/dpkg-before.txt` (in NewTerm or over SSH).
- [ ] Battery above 50%, or connected to power.
- [ ] Know the hard reboot: press Volume Up, press Volume Down, then hold Side until the Apple logo appears.
- [ ] Know where Dopamine's **Tweak Injection** toggle is (Dopamine app → Settings).
- [ ] Recent backup of anything important on the device.
- [ ] Leave DynamicPeninsula installed and enabled. The probe records whether it is
      loaded. Do **not** disable or reconfigure it for this test.

## 2. Build and verify on the Mac

```sh
cd probe
rm -rf packages && gmake clean && gmake package FINALPACKAGE=1
../scripts/verify-package.sh packages/*.deb   # must print ALL CHECKS PASSED
```

To match a build to a reviewed commit, compare the **payload digests** printed by
`verify-package.sh` (dylib and filter plist) with the ones in the PR description. They are
reproducible across clean rebuilds of the same commit with the same toolchain, from any checkout
path (see TOOLCHAIN.md §Reproducibility). The `.deb` digest is **not** reproducible (tar
mtimes differ on every build), so it only identifies one particular file. Install the exact
`.deb` you verified.

## 3. Install (owner)

1. Copy the `.deb` to the phone using AirDrop → Filza, or `scp` if SSH is already set up and approved.
2. Install it with Filza/Sileo, or run `sudo dpkg -i com.aimeeaidanu.dynamicnotch.probe_0.0.1_iphoneos-arm64.deb`.
3. Respring with Sileo's Respring button or `killall -9 SpringBoard`. Alternatively,
   run a userspace reboot from the Dopamine app.
4. Unlock and wait **at least 10 seconds** on the Home Screen without doing anything.

Expected result: nothing visible changes. If SpringBoard crashes or resprings within
about a minute, go to §6. If no report appears, check Console for
`[DynamicNotchProbe] inactive: <reason>` (a target mismatch), `cannot write report` or
`DynamicNotchProbe unsuccessful` (the sentinel was kept; see §6).

## 4. Collect results (owner)

- Report: `/var/mobile/Library/Logs/DynamicNotch/probe-report.txt`. Share it from Filza or
  `scp` it to the Mac's `diagnostics/` folder, which is gitignored.
- Live log (optional): in Console.app on the Mac with the phone connected, filter on
  `subsystem:com.aimeeaidanu.dynamicnotch.probe`. Only status lines (run start, skip
  reasons, `[EXCEPTION]` names, `[FOREIGN]`/`[HOOKED?]` flags, the summary) are readable
  there. Everything else shows as `<private>`; the report is the full record.
- Look in the report for these values:
  - `completed=1`
  - the `Environment` section shows `iPhone14,7` / `20E252` / `16.4.1`
  - the `Candidate gate functions` / `Gate-consuming methods` sections and their `[found]` lines
  - `systemApertureWindowPresent=` (expected to be `0` on stock behavior)
- **Review the report before you share it** (§4.1).
- Never commit reports to git. `.gitignore` excludes `diagnostics/` and `probe-report*.txt`.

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

1. Run `sudo dpkg -r com.aimeeaidanu.dynamicnotch.probe`, or remove the package in Sileo.
2. Respring.
3. Optionally delete `/var/mobile/Library/Logs/DynamicNotch/`.
4. Check that `dpkg -l` matches `dpkg-before.txt`, apart from the probe line.

## 6. Recovery ladder

Stop at the first step that works.

| # | Symptom | Action |
| --- | --- | --- |
| 1a | One SpringBoard crash or respring during the probe | No emergency action needed. The `probe.inprogress` sentinel stays behind and every later launch skips the probe. Any `probe-report.txt` on disk is from an **earlier** run (its `run at` line predates the sentinel's date). Remove the package (§5) and send the crash log (`Settings → Privacy → Analytics Data → SpringBoard-*.ips`) together with the sentinel's timestamp. |
| 1b | No crash, but os_log says `unsuccessful` or `cannot create probe.done` | No emergency action needed. The sentinel stays, as in 1a. The report on disk is from **this** run if os_log says `reportWritten=1` (check its `completed=` line and any `[EXCEPTION]` lines) or `cannot create probe.done` (that line is logged only after the report was written). With `reportWritten=0` any report on disk is from an earlier run. No crash log is expected. Send the report and the os_log lines. |
| 2 | You want the probe to stay off without uninstalling | `touch /var/mobile/Library/Logs/DynamicNotch/probe.disabled`, then respring. |
| 3 | SpringBoard keeps crashing (it should not, because of the sentinel) | Dopamine app → disable **Tweak Injection** (writes `/var/jb/basebin/.safe_mode`) → userspace reboot → remove the package → re-enable Tweak Injection → userspace reboot. |
| 4 | Device drops into a "safe mode" respring loop | Dopamine's watchdog turns userspace panics into a userspace reboot in safe mode with tweaks off. Remove the package from Sileo/terminal there, then exit safe mode. |
| 5 | Device unusable or the UI is frozen | Hard reboot (Vol+, Vol−, hold Side). The phone boots **stock, not jailbroken**. Open Dopamine and jailbreak again. If injection crashes again, use step 3 before anything else loads. |

The sentinel is removed only when every section completed, no exception was caught, the
report was written and `probe.done` was created. After a crash, a caught exception, a
failed report write or a failed `probe.done` creation it stays. To re-arm the probe after you have looked at the cause, delete
it by hand: `rm /var/mobile/Library/Logs/DynamicNotch/probe.inprogress`.
To run it again after a successful run (e.g. after a tweak change), delete
`/var/mobile/Library/Logs/DynamicNotch/probe.done` and respring. Without that, later resprings only log
"already ran" to os_log and leave the existing report alone.

## 7. Clean-baseline run (separately approved; not part of PR #1)

The first run happens with DynamicPeninsula loaded, as §1 requires. Its hooks can change what
the probe sees, for example gate functions that return island values, extra windows or a
resized aperture. The probe marks code that is not Apple's: `[FOREIGN]` (the method
implementation lives outside Apple images) and `[HOOKED?]` (the first instructions branch to
non-Apple code). The loaded-image list names every tweak. Results from that run are labeled
**"with DynamicPeninsula"** in `docs/RESEARCH.md` until a clean baseline confirms them.

A clean baseline needs its own explicit owner approval, **after** the first run has been reviewed.
No agent does any of it. The options, from least to most invasive on the device:

| Option | What | Device change | Revert |
| --- | --- | --- | --- |
| A. Offline | Static analysis of the iOS 16.4.1 iPhone14,7 IPSW's dyld shared cache on the Mac. | None. | n/a. Needs approval to install an analysis tool and download about 6 GB. The cache is never committed. |
| B. Per-process injection exclusion | Use the owner's injection manager (for example Choicy) to stop **only DynamicPeninsula** from loading into SpringBoard for one respring, run the probe, then restore. | Temporary config change in another tweak's settings. | Restore the setting, respring, confirm DynamicPeninsula works. |
| C. Temporary removal | Remove DynamicPeninsula, run the probe, reinstall the same version. | Package removal. | Reinstall from the saved `.deb` / repo, compare `dpkg -l` with `dpkg-before.txt`. |

A is preferred because it touches nothing on the phone. It cannot show live state (windows,
geometry), so B may still be needed for that part. Clean-baseline evidence counts when the report shows
no DynamicPeninsula image, no `[FOREIGN]`/`[HOOKED?]` lines and `completed=1`.

## 8. Acceptance checklist (M0 probe run)

- [ ] No respring, crash or visual change was caused by the probe.
- [ ] Report exists and contains `completed=1`.
- [ ] Face ID unlock, notifications, Control Center and calls still behave normally.
- [ ] DynamicPeninsula behaves exactly as before.
- [ ] Probe removed afterwards, unless the owner chose to keep it, and the `dpkg -l` diff is clean.

## 9. Do not

- Edit MobileGestalt (`com.apple.MobileGestalt.plist`) or any cache, even temporarily.
- Disable, uninstall or reconfigure DynamicPeninsula or other tweaks for this test. The
  clean-baseline run (§7) is a separate, separately approved test.
- Run `gmake do` / `gmake install`. The repo blocks this unless `DN_ALLOW_DEVICE_INSTALL=1` is set,
  and agents must never set it.
- Share the raw report publicly without reviewing it.
