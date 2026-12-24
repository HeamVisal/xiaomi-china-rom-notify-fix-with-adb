# Xiaomi Notification Manager

Offline USB tool for Ubuntu 24.04. Requires Python 3.10+ and Android Debug Bridge (adb). Uses the Python standard library and Android shell tools. The manager installs nothing on your phone and does not run in the background.

## Start

Installing missing Ubuntu packages may require internet access or a local package cache. All application operations are offline. Run as your normal Ubuntu user.

```sh
cd /home/super/Downloads/FixNotic15Pro
./xiaomi-notify-ubuntu
```

The launcher checks dependencies, offers to install missing packages with apt and starts the menu. If the phone is missing, follow the USB guide and press Enter to rescan. Android USB debugging must be enabled. Connect one phone with a data cable, unlock it and accept its USB authorization prompt. Disconnect other Android devices and emulators. Use `adb devices -l` to check authorization. No wireless debugging is needed. The standard local ADB server may remain available after exit. The manager needs no resident process.

## Commands

| Command | Operation |
| --- | --- |
| `./xiaomi-notify-ubuntu --status` | Device and notification configuration |
| `./xiaomi-notify-ubuntu --status --advanced` | Include detailed whitelists and power information |
| `./xiaomi-notify-ubuntu --apps` | Installed app and profile summary |
| `./xiaomi-notify-ubuntu --apps --advanced` | Detailed checks for each detected app |
| `./xiaomi-notify-ubuntu --backup` | Save a standalone local snapshot |
| `./xiaomi-notify-ubuntu --dry-run` | Preview Quick Repair |
| `./xiaomi-notify-ubuntu --fix-all --dry-run` | Preview the installed catalog |
| `./xiaomi-notify-ubuntu --fix` | Quick Repair with confirmation |
| `./xiaomi-notify-ubuntu --fix-all` | Repair the installed catalog with confirmation |
| `./xiaomi-notify-ubuntu --restore --dry-run` | Preview latest rollback |
| `./xiaomi-notify-ubuntu --restore` | Restore using the latest backup |
| `./xiaomi-notify-ubuntu --restore --snapshot FILENAME` | Select a backup by its filename |
| `./xiaomi-notify-ubuntu --help` | All CLI options |

Use `--yes` to skip confirmation for an explicit repair or restore. Device writes require a single verified USB phone, model 2410DPN6CC, haotian, OS4.0.5.0.XOBCNXM, Android 17, SDK 37, readable boot ID and foreground user 0. Diagnostic scans can run on other builds. Unknown output, missing commands, restricted shell permissions or a different build can limit support. Do not bypass these checks.

## Daily use

1. On first use, review `./xiaomi-notify-ubuntu --dry-run`. Option 3 then 3 lets you choose installed packages. Search by name or package substring, or press Enter to list all. Select numbers or exact installed IDs. Google Play services is always included.
2. After reboot, connect USB and run `./xiaomi-notify-ubuntu --fix --yes`.
3. Check the read-back results and any pending items, then unplug. Repeat after another reboot or if status shows a change. Protecting many apps may increase battery use.

Quick Repair starts with the installed messaging packages listed under `quick` in apps.json. Every verified repair, including Repair All, saves its installed selection as the new Quick Repair list for this device. Restore leaves that preference in place. Make a new manual selection to change it. To expand the catalog add an exact package ID and display name to the `apps` object. Jobplify candidates are identified by package substring for inspection only. Verify the ID before adding it. Jobify Cambodia is separate.

## What a repair does

* Reads the Xiaomi Greezer GMS limiter flag. If enabled, sends `dumpsys greezer IM GMS disable` and checks for a false flag. This targets Google's limiter only.
* Reads the user 0 system setting MILLET_NO_RESTRICT_APP and appends missing packages with shell quoting. Existing entries, spacing, order and pre-existing duplicates are retained. Each new package is added once. An absent key is distinct from an empty string.
* Checks the stored value and limiter again, then looks for runtime NO_RESTRICT_APP evidence. An active exemption can outlast a stored entry or disappear on reboot. The manager cannot keep it active after disconnect.
* Repair lists apps for manual review at the end. Manage notification permissions and channels on your phone. App permissions, channels, Autostart, data limits, Doze, system services and global power controls are never changed by the manager. Other profiles, including XSpace 999, are diagnostic only. The limiter is a device service flag and may have device-wide effects.

A successful exit from a repair means the requested settings were verified or you declined the operation. Runtime activation, app-specific restrictions and delivery are separate. A nonzero exit indicates an error or interruption. A disconnected phone can retain a partial change.

## Restore and data

The first automatic backup remains available. For an explicit baseline across several operations run `--backup` before your first repair. Local files live in `~/.local/state/xiaomi-notify/<serial-hash>-0/`. Keep the folder together, including the small write markers. It contains timestamps in UTC, serial, user, firmware, boot ID, exact original and intended settings, and separate app selection records. SHA-256 checks detect accidental file changes. Keep this private directory under your control.

Each device change starts with an exclusive timestamped file, disk flush and verified read-back. The manager serializes its own writes and checks for conflicting changes. Android provides no atomic transaction across these two settings. Avoid simultaneous edits. If interrupted, reconnect, check status and preview restore. Option 3 then 4 lists backup files. An automatic backup rolls back that operation. A standalone snapshot reverses subsequent manager operations in reverse order. Restore itself is backed up. Repeating restore on the newest backup can undo a previous restore.

If the list still matches the applied value, restore uses the original exact value or deletes an originally absent key. Otherwise it reverses managed membership differences while preserving unrelated entries. A later change to the very same package or flag is indistinguishable from the manager's own change. Interrupted commands may have reached Android. Review the preview carefully. Restoring an originally enabled limiter requires Xiaomi to accept the inverse `IM GMS enable` command. Failed read-back stops the operation. The manager cannot roll back changes made manually in Android settings.

## Reading results and testing delivery

Option 2 shows each installed profile separately. Use + to inspect additional installed packages. Select a number for details and the optional real-message test. Record the baseline, disconnect USB, lock the phone, receive a real message from another device, reconnect and press Enter. The comparison stays in memory. Record whether you saw the alert while locked.

Ready means the app appears enabled, permission allowed, stored and runtime protection found and no current freeze detected, with no detected warning taking priority. Review means key evidence is unavailable. Warning indicates a possible restriction. Blocked indicates a disabled app or a detected notification block. A muted channel may be intentional.

Recent logs can rotate or be unavailable. An FCM receipt hint is distinct from an Android enqueue attempt. Neither proves that the notification was visible. Apps may use other transports. Package-only evidence is ignored when profile attribution is ambiguous. Absence of a runtime marker is unknown. Freeze counters require recognizable units. A zero delta during one interval cannot predict future delivery. Shell output formats vary across Xiaomi and Google builds. Unsupported diagnostics stay unknown. Notification and GCM reports are filtered on Android to extract metadata. No notification bodies, messages or tokens are saved. No analytics or uploads.

## Tests

```sh
python3 -B -m unittest discover -s tests -v
```

The CLI tests prepend a simulated adb executable to the subprocess path and use private temporary homes. They do not connect to real devices. Keep tests/ out of your normal PATH. Set NO_COLOR=1 for plain text. Ctrl+C cancels an operation and may leave a partially applied repair.

### Advanced whitelist view

Option 1 with advanced details shows the configured apps and additional packages found in either whitelist for user 0. Have means a matching entry was found, including system, system-excidle or user entries in the Doze column. Missing means the installed app has no matching entry. Not Installed refers to user 0 only. Unknown means the corresponding list could not be read reliably. Unrecognized apps use their package ID. These entries describe list membership only.

In option 2, type the number in the first column and press Enter to inspect a row. You can also enter an exact app name or package ID. When multiple profiles match, pick the row marked Main or Clone. Use + to check another installed app for this session. Press Enter at the app list to return to the main menu. Viewing details makes no changes.

## Windows x64

Double-click xiaomi-notify-windows.exe. This build uses Python 3.10+ with python.exe on PATH. Place the full Android platform-tools folder beside the executable or make adb.exe available on PATH. The default Android SDK location is also checked. The app catalog is embedded. To rebuild after editing apps.json, run python build_windows.py using Python with pip installed.
