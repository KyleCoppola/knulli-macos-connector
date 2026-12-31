# Unofficial Knulli Connector for Windows

**Windows 1.0.0 Preview 1, modified December 31, 2026.** This edition adapts the [Mac connector](https://github.com/KyleCoppola/unofficial-knulli-connector) with a native Windows interface and a separate transfer engine. It builds on the Windows USB backup prototype. Independent of KNULLI, Batocera and Anbernic. Provided without warranty under the [non-commercial license](LICENSE.txt).

![Windows File Transfer with synthetic data and a handheld folder selected for copying](transfer.png)

**Start with a read-only save ZIP.** USB device detection, card selection, listing, file reads and checksum-verified save backup have been exercised on Windows 11 with an RG34XX. The screenshot uses synthetic folders. Pairing over USB preserved the existing authorizations on a test RG34XX. Wi-Fi reads and reconnect passed with strict SSH host verification. The save checksums read over Wi-Fi matched the USB backup. A simulated device also tested rejection of a changed host key. Test writes, OS restore points and recovery on spare media. Keep a separate, known-good backup.

## Portable preview

The target is Windows 11 x64 with .NET Framework 4.8 or later. For a portable ZIP, compare `Get-FileHash -Algorithm SHA256 .\Knulli-Connector-1.0.0-preview.1-Windows-x64.zip` with the accompanying `SHA256SUMS`. Extract to a new local folder. Read `START-HERE.txt` and the license. Run `KnulliConnector.exe` as a normal user. Keep Windows security enabled. A checksum checks file integrity. It does not identify the publisher. If Windows blocks this unsigned preview, stop and review the source before building it yourself.

## Build and run

Use Windows 11, .NET Framework 4.8 or later and [the .NET 10 SDK](https://dotnet.microsoft.com/download/dotnet/10.0). From the `windows` directory in the repository or extracted Windows source archive, run these commands in PowerShell.

```powershell
dotnet run --project .\tests\OfflineTests.csproj -c Release
dotnet build .\tests\OfflineTests.csproj -c Release -p:NativeTests=true --warnaserror
.\tests\bin\Release\net48\OfflineTests.exe
dotnet build .\KnulliConnector.csproj -c Release --warnaserror
.\bin\Release\net48\KnulliConnector.exe
```

The first restore uses [Microsoft's .NET Framework 4.8 reference assemblies 1.0.3](https://www.nuget.org/packages/Microsoft.NETFramework.ReferenceAssemblies.net48/1.0.3) from NuGet for compilation. The app restore verifies the version and content hash in `packages.lock.json`. Leave the EXE and EXE.config together. The app uses the installed Windows framework, fonts and symbols. The icon uses artwork from the original connector project. No installer, runtime, fonts, ADB, driver, third-party logo or handheld content is included.

Maintainers with a full, reviewed checkout and Python 3.9+ can run `python -I windows/package.py` from the repository root. The script checks the staged files, builds a fresh extracted source tree and writes two unsigned ZIPs and a checksum file in a new folder under `dist`. It never uploads anything. Run both test commands on the extracted source and inspect the finished ZIP separately. The Windows-only source ZIP can build the executable without the shared repository packaging tools.

## Connect and back up

1. Read the license on first launch. Download the complete [Google SDK Platform-Tools for Windows](https://developer.android.com/tools/releases/platform-tools) separately. Trust only the official executable and its accompanying libraries. ADB can start a local server and create keys.
2. Close games and other sync tools. Connect one awake handheld with a data cable and ADB mode already enabled. See [KNULLI USB setup](https://knulli.org/play/add-games/accessing-via-usb/). Choose **Choose adb.exe** and confirm. Use **Retry** to reconnect. A changed executable must be selected again. Decline unexpected trust prompts on live equipment.
3. Check the storage label and active path. The device folder icon switches between the active `/userdata` share and compatible direct mounts in `/media` and `/mnt`. Check split mounts individually. Custom paths and linked roots are unsupported.
4. Choose **Save ZIP** over USB, select the correct save directory, then **Preview**. Choose a short private local folder outside cloud sync and confirm. Duplicate mount aliases are collapsed. A preview row selection never limits the ZIP.
5. Keep the handheld awake. Every visible regular file in the chosen save folder is checked against SHA-256, followed by a second source inventory. A fresh ZIP name is finalized only after all checks pass. Extract into a new empty directory. Ignore incomplete `.partial` files and never send them with an issue.

The ZIP excludes hidden files, metadata and empty directories. Limits are 512 MiB per file, 16 MiB per inventory, 205 characters per archive path and five minutes per USB file or inventory request. The transfer protocol handles legacy terminal line endings using Base64. The device needs compatible shell utilities including find, stat, base64 and sha256sum. The file manager uses GNU find formatting and compatible move and timestamp tools. A running game can change files during any backup.

## File Transfer

- Double-click a folder to open it. Use the up and refresh buttons or shortcuts on either side. Use **Add folder** to save a PC shortcut. Right-click it to remove the shortcut.
- Select items and use **←** for a download or **→** for an upload. Drag between panes or use the context menu. Review the destination and copies. Name collisions stop manual copies. Files are staged and checked before final placement.
- **New folder**, **F2** and **Ctrl+X / Ctrl+V** work on one side. **Delete** asks first and moves items to hidden `.knulli-trash-` names in the same directory. To recover, verify the item and rename it to an unused name with a tool that shows hidden files. These items still use space.
- **Shell** opens an administrator session after a warning. Commands there bypass all file safeguards. Use **F1** for searchable offline help and license text.

## Backup / Sync

Choose a separate empty folder for each handheld and card. Select **Saves**, leave replacements off and choose **Manual only** for a first run. **Sync now** compares both sides. **Missing files can copy to the handheld.** Review all actions before confirming. Deletions are never mirrored.

Matching sizes and timestamps within two seconds are treated as unchanged. Different sizes within the same window are held. Allowing replacements saves the prior copy under `.knulli-versions` before copying. Disable monitoring, preserve both current versions and verify a candidate separately before recovery. History is never pruned automatically. Hidden files, SSH state, reserved names, unsupported links and ambiguous Windows names are skipped or blocked.

Connection and change triggers prepare a review. The first change poll sets a baseline. No automatic trigger approves a transfer. With a trigger active, closing the connected window leaves the app in the system tray. Choose **Quit** there to exit. A cancellation can leave completed copies and private staging files. Review them before retrying.

## Wi-Fi, OS and privacy

Pair only on a trusted network. Use Windows OpenSSH Client, enable [SSH on the handheld](https://knulli.org/configure/ssh/) and select **Pair over USB**. Enter the handheld's own IPv4 address and review the administrator access prompt. Pairing authorizes a new Windows public key and pins the device's Ed25519 host key over USB. **Remote** uses key authentication and strict host checking. Remote uploads require SFTP. Host key or address changes require a new review. Revocation requires removing the matching authorized key on the handheld. Keep Windows profiles, paths, pairing keys and preferences in `%LOCALAPPDATA%\KnulliConnector` private.

**Save OS restore point** reads the boot image and available settings over USB. Keep settings private. This is not a card image. Never flash it. **Check for OS update** looks for matching release assets on GitHub. Check board, variant, date and [KNULLI instructions](https://knulli.org/guides/major-updates/) yourself. Installation and rollback stay manual.

Tests run on generated fixtures, including a simulated USB process. No live device or network login is required. The [Windows publication list](release-files.txt) includes the corresponding sources and reviewed artwork. Keep credentials, paths, device identifiers, screenshots of personal data, logs, saves, staging files and backups out of Git and public reports.

## Troubleshooting and removal

- **No handheld** — Check the data cable, ADB mode and trusted Platform-Tools installation. Disconnect extra targets. Avoid unverified drivers. Selecting another ADB executable runs it with your Windows permissions.
- **Wi-Fi unavailable** — Check that SSH is enabled on a trusted network. After an address change, connect the same handheld by USB and use Pair over USB to review the new address. The current matching profile reuses its key. Stop and verify any changed host key independently.
- **Storage or transfer errors** — Stop other writers, verify the card and allow space for the staged copy and history. Keep original and partial files apart. Verify a recovery copy before trying again. A settings or system backup can contain network credentials.
- **Remove access** — In the matching `pair-…` folder, compare the type and full public key from `id_ed25519.pub` with the entry in the handheld administrator's `.ssh/authorized_keys`. Remove only that matching entry using a trusted administrative tool. Preserve other computers' entries. Verify that Remote can no longer connect. Keep the private key secret.
- **Upgrade or remove** — Choose Quit from the tray and preserve backups, hidden history and settings. Extract a new version separately. Removing the app folder leaves settings and device authorizations in place. Revoke access first if retiring this PC.

The app has no analytics or automatic firmware installation. The explicit OS release check contacts GitHub. ADB, Windows and OpenSSH can retain local state. For support, use [Issues](https://github.com/KyleCoppola/unofficial-knulli-connector/issues) with fictional examples. For security reports use **Security → Report a vulnerability** if available. Otherwise request a private channel without disclosing the problem publicly.
