# Xiaomi Notification Manager

Missing messages when your phone is locked? This tool checks notification settings and helps keep Google Play services and selected apps running in the background.

## Supported phones

We aim to support **all Xiaomi phones running HyperOS China ROM**. The full repair workflow has been reported working on the **Xiaomi 15 Pro** and **Xiaomi 15 Ultra**.

- **Xiaomi 15 Pro** — Tested on model 2410DPN6CC with HyperOS OS4.0.5.0.XOBCNXM and Android 17.
- **Xiaomi 15 Ultra** — The user reported a successful repair. Automated tests also cover repair and restore with simulated ADB responses.

For other models, choose **1 · Check Device Status**. The repair requires Google Play services and access to Xiaomi’s background whitelist and Greezer GMS limiter. Availability varies by firmware. Repairs apply to your main profile. You can also check cloned apps.

## Start the app

[Open the setup guide](https://heamvisal.github.io/xiaomi-china-rom-notify-fix-with-adb/) for launch instructions and a short menu guide.

- **Ubuntu 24.04** — Open a terminal in the project folder and run `./xiaomi-notify-ubuntu`. If ADB is missing, choose **1** to set it up.
- **Windows 64-bit** — Double-click `xiaomi-notify-windows.exe`. If ADB is missing, choose **1** to set it up. The app uses Windows PowerShell, included with Windows 10 and 11. ADB is the only extra tool you need.

### First launch without ADB

Press **1** to extract ADB and scan for your phone. The app downloads Platform Tools 37.0.3 from Google if needed, shows progress and speed, and keeps the ZIP beside the launcher. It verifies the SHA-256 checksum before extraction. Press **2** or **Enter** to rescan only, or **0** to quit.

For offline setup, put the matching ZIP beside the launcher before starting. Keep its original filename. Choose the [Windows ZIP](https://dl.google.com/android/repository/platform-tools_r37.0.3-win.zip) or the [Linux ZIP](https://dl.google.com/android/repository/platform-tools_r37.0.3-linux.zip) from [Google's Platform Tools downloads](https://developer.android.com/tools/releases/platform-tools).

The app uses the local `platform-tools/` folder. Git ignores the downloaded ZIP and extracted files. Ubuntu uses `unzip` for extraction and `curl` for downloads.

## Connect your phone

1. Open **Settings → About phone** and tap **OS version** repeatedly until Developer options are enabled.
2. Go to **Settings → Additional settings → Developer options** and turn on **USB debugging**.
3. Connect one phone with a USB data cable. Unlock it and tap **Allow** when asked.
4. If the app is waiting for your phone, press **Enter** to scan again.

If Android denies permission during repair, go back to **Developer options**. Turn on **USB debugging (Security settings)** if available, then retry.

## Fix notifications

1. Choose **3 · Fix Notifications**, then **3 · Select Applications Manually**.
2. Press **Enter** to list apps. Type the numbers of the apps you want, separated by spaces. Google Play services is included automatically.
3. Review the changes. Type **y** to apply them. The app saves a backup before changing settings.
4. Wait for the summary, then unplug your phone.

**What gets backed up?** Only the Xiaomi whitelist and Google Play services limiter setting. Your gallery, files and messages stay on the phone. The app saves the backup automatically on your computer and prints the folder path. Both versions save backups in the `backup/` folder beside the launcher. Automatic backups and saved app selections go in a subfolder for each phone.

The repair turns off Xiaomi's limit on Google Play services and adds your chosen apps to Xiaomi's background whitelist. Protecting more apps can increase battery use.

**After restarting your phone**, reconnect it and choose **3 → 1 · Quick Repair** to reuse your last selection.

## Save or apply a named backup

1. Choose **4 · Backup Settings → 1 · Generate Backup of Current Settings**. The app saves it automatically with the local date and time, such as `Backup 2026-12-24 18-30-45`. If that name already exists, enter a different name or press **Enter** to cancel.
2. Choose **4 → 2 · Apply Backup**. Pick a number from the list of names and last updated dates. Press **Enter** without a number to cancel.
3. Review the changes and type **y** to apply. This replaces the entire Xiaomi whitelist and restores the saved Google Play services limiter. The app saves the current settings first so you can undo the change under **3 → 4**.

The app shows the exact folder on both screens. Named backups are `.xnb` files directly in the **backup** folder. To use one on another computer, copy the file into that computer's **backup** folder for the same phone and firmware. The app checks the file before applying it.

## Check results or undo a repair

- **1 · Check Device Status** shows your phone's settings. Choose advanced details to see both whitelists.
- **2 · Check Application Notifications** lets you type an app name or row number for details. Choose the real-message test to check delivery while your phone is locked.
- **Blocked** means you should check that app’s notification settings on your phone. **Runtime pending** means the app couldn't verify current background protection.
- **3 → 4 · Restore Previous Configuration** lets you choose a backup and review the proposed changes before confirming.

Both versions use your operating system’s built-in tools. ADB is the only extra program required. The manager works offline after setup. It needs no root access or extra phone app.

### Building the Windows EXE from source

On Ubuntu x86-64, run `./windows/build.sh` with GCC, GNU binutils and iconv installed. The EXE includes the PowerShell script and app list. Rebuild it after editing `apps.json`.
