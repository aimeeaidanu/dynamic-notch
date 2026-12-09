# Supervised device testing and recovery

This procedure covers the **read-only M0 probe** (`com.aimeeaidanu.dynamicnotch.probe`).
Agents never run any step that touches the iPhone. The owner runs every device step,
or approves each one explicitly.

## 0. What the probe does and does not do

| Does | Does not |
| --- | --- |
| Loads into SpringBoard only (filter `com.apple.springboard`). | Install hooks, swizzle, or call setters. |
| Activates only on iPhone14,7 + iOS 16.4.1 (build 20E252) + `/var/jb`. Elsewhere it logs one line and stays inert. | Write MobileGestalt, preferences, or system files. |
| Waits until SpringBoard finishes launching, then 5 s more, then runs once on the main thread. It is one-shot: `probe.done` keeps later launches inert. | Run again after a crash. The sentinel prevents that. |
| Reads class/selector metadata, gate symbols (decoding instruction bytes without calling them), screen/scene/window geometry, and the dyld image list. | Talk to the network or any daemon. |
| Writes `/var/mobile/Library/Logs/DynamicNotch/probe-report.txt` (capped at 4 MB) and mirrors summaries to os_log. | Interfere with DynamicPeninsula. It only notes whether it is loaded. |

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
shasum -a 256 packages/*.deb                   # compare with the PR description
```

## 3. Install (owner)

1. Copy the `.deb` to the phone using AirDrop → Filza, or `scp` if SSH is already set up and approved.
2. Install it with Filza/Sileo, or run `sudo dpkg -i com.aimeeaidanu.dynamicnotch.probe_0.0.1_iphoneos-arm64.deb`.
3. Respring with Sileo's Respring button or `killall -9 SpringBoard`. Alternatively,
   run a userspace reboot from the Dopamine app.
4. Unlock and wait **at least 10 seconds** on the Home Screen without doing anything.

Expected result: nothing visible changes. If SpringBoard crashes or resprings within
about a minute, go to §6. If no report appears, check Console for
`[DynamicNotchProbe] inactive: <reason>` (for example, a target mismatch).

## 4. Collect results (owner)

- Report: `/var/mobile/Library/Logs/DynamicNotch/probe-report.txt`. Share it from Filza or
  `scp` it to the Mac's `diagnostics/` folder, which is gitignored.
- Live log (optional): in Console.app on the Mac with the phone connected, filter on
  `subsystem:com.aimeeaidanu.dynamicnotch.probe`.
- Look in the report for these values:
  - `completed=1`
  - the `Environment` section shows `iPhone14,7` / `20E252` / `16.4.1`
  - the `Gate symbols` / `[found]` lines
  - `systemApertureWindowPresent=` (expected to be `0` on stock behavior)
- **Review the report before you share it.** It contains the device build, the list of
  loaded tweaks and screen geometry. It contains no personal data by design, but check it anyway.
- Never commit reports to git. `.gitignore` excludes `diagnostics/` and `probe-report*.txt`.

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
| 1 | One SpringBoard crash or respring | No action needed. The `probe.inprogress` sentinel stays behind and every later launch skips the probe. Remove the package (§5) and send the crash log (`Settings → Privacy → Analytics Data → SpringBoard-*.ips`) together with the sentinel's timestamp. |
| 2 | You want the probe to stay off without uninstalling | `touch /var/mobile/Library/Logs/DynamicNotch/probe.disabled`, then respring. |
| 3 | SpringBoard keeps crashing (it should not, because of the sentinel) | Dopamine app → disable **Tweak Injection** (writes `/var/jb/basebin/.safe_mode`) → userspace reboot → remove the package → re-enable Tweak Injection → userspace reboot. |
| 4 | Device drops into a "safe mode" respring loop | Dopamine's watchdog turns userspace panics into a userspace reboot in safe mode with tweaks off. Remove the package from Sileo/terminal there, then exit safe mode. |
| 5 | Device unusable or the UI is frozen | Hard reboot (Vol+, Vol−, hold Side). The phone boots **stock, not jailbroken**. Open Dopamine and jailbreak again. If injection crashes again, use step 3 before anything else loads. |

To re-arm the probe after a crash, delete the sentinel by hand:
`rm /var/mobile/Library/Logs/DynamicNotch/probe.inprogress`.
To run it again after a successful run (e.g. after a tweak change), delete
`/var/mobile/Library/Logs/DynamicNotch/probe.done` and respring. Without that, later resprings only log
"already ran" to os_log and leave the existing report alone.

## 7. Acceptance checklist (M0 probe run)

- [ ] No respring, crash or visual change was caused by the probe.
- [ ] Report exists and contains `completed=1`.
- [ ] Face ID unlock, notifications, Control Center and calls still behave normally.
- [ ] DynamicPeninsula behaves exactly as before.
- [ ] Probe removed afterwards, unless the owner chose to keep it, and the `dpkg -l` diff is clean.

## 8. Do not

- Edit MobileGestalt (`com.apple.MobileGestalt.plist`) or any cache, even temporarily.
- Disable, uninstall or reconfigure DynamicPeninsula or other tweaks for this test.
- Run `gmake do` / `gmake install`. The repo blocks this unless `DN_ALLOW_DEVICE_INSTALL=1` is set,
  and agents must never set it.
- Share the raw report publicly without reviewing it.
