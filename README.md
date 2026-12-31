# Unofficial Knulli Connector for macOS and Windows

*Only tested on RG34XX*

Choose your desktop edition. Both source previews are independent of KNULLI, Batocera and Anbernic and use the same [non-commercial license](LICENSE).

| Desktop | Get started | What you can do |
| --- | --- | --- |
| Windows 11 | [Windows build, setup and testing](https://github.com/KyleCoppola/unofficial-knulli-connector/tree/main/windows) | Browse in two panes, copy over USB or paired Wi-Fi, review two-way sync, create verified save ZIPs and save OS restore points |
| macOS 14+ | [Mac build and setup](#build-and-run) | Browse, transfer, pair over USB, sync using the menu bar and save OS restore points |

**Windows source preview, modified December 31, 2026.** This Windows port adapts the Mac interface and workflows. The original Swift app remains in `Sources/`. The Windows edition has its own build, tests and release list. USB pairing, verified save backup and Wi-Fi reads have been tested on an RG34XX. Test file writes and recovery on spare media before trusting either edition with irreplaceable data. No signed Windows download is provided.

## macOS guide

Browse an RG34XX from your Mac, copy files over USB or Wi-Fi, and keep a local copy of your saves. In **File Transfer**, your Mac is on the left and the handheld is on the right.

**Source preview** · Tested with the Anbernic RG34XX running KNULLI Gladiator II. This independent project is unaffiliated with KNULLI, Batocera and Anbernic.

![File Transfer with a sample folder selected on the handheld and the left arrow available to copy it to the Mac](docs/transfer.png)

[Build](#build-and-run) · [USB](#connect-over-usb) · [Wi-Fi](#pair-for-wi-fi) · [First backup](#make-your-first-save-backup) · [Recovery](#recover-an-older-copy) · [Help](#offline-help) · [Feedback](#feedback)

> [!IMPORTANT]
> Sync works in both directions. Missing files can copy **to the handheld**, even with replacements off. Start with a separate, empty Mac folder for each device and keep an independent backup. Live-device QA has covered reads. Write and restore testing on spare media is still pending.

## Build and run

Use macOS 14 or later, a Swift 6 toolchain with the macOS SDK, and Python 3.9 or later for release checks. The preview was built on Apple silicon. No external Swift packages or Python packages are required.

From a clean copy of this repository, run the following in Terminal.

```sh
./scripts/test.sh
./scripts/test-model.sh
./scripts/package-app.sh
```

Open the **new app path printed by the last command**. Each build gets its own folder under `dist/`. This is an ad-hoc signed local build for your Mac’s architecture. It has not been notarized. Developers can also run `./scripts/run.sh` from the project root.

## Connect over USB

1. Install Android Debug Bridge (ADB) separately. Review [Google’s Platform-Tools terms and download](https://developer.android.com/tools/releases/platform-tools). Extract the Mac download and put the `platform-tools` folder in `~/Library/Android/sdk/`. Create those folders if necessary. The connector also looks in common Homebrew locations, its previous installation and the process PATH.
2. Close your game. Press **Start → Device Settings → USB Mode → ADB** on the handheld. Connect one handheld using a data-capable USB cable. Keep it awake and leave MTP off. See [KNULLI’s USB guide](https://knulli.org/play/add-games/accessing-via-usb/).
3. Read the license and accept if you agree. Click **Retry** if you installed ADB after opening the app. Check the storage label and the **Saves** shortcut, especially on a two-card setup.

## Pair for Wi-Fi

1. Connect by USB, check [SSH on the handheld](https://knulli.org/configure/ssh/) and put both devices on the same trusted Wi-Fi network. Allow Local Network access if macOS asks.
2. Choose **Backup / Sync → Wi-Fi pairing → Pair over USB**. Confirm only for your own handheld. This records its public host key on your Mac and authorizes the Mac’s public key for **administrator access** on the handheld.
3. After verification, unplug USB and choose **Remote**. Automatic Wi-Fi reconnection is optional. USB takes priority when idle.

The connector uses macOS SSH and SCP with key authentication and requires SFTP support. It does not try passwords, scan the subnet or install a background helper. Pair again after an address change or a verified firmware reinstall. Investigate an unexpected host key change before pairing again. Some storage layouts cannot preserve SSH permissions after a reboot.

Pairing a different handheld leaves the existing authorization on the first device. To revoke access, disable SSH where available and remove only this Mac’s matching public key from the handheld’s authorized keys, including any legacy helper copy.

## Make your first save backup

1. Close games and other sync tools. Open **Backup / Sync** and choose an **empty** Mac folder dedicated to this handheld.
2. Select **Saves** only, choose **Manual only**, and leave **Allow newer files to replace older copies** off.
3. Click **Sync now**. Wait for completion, review any failed or held files, then inspect the new `saves` folder on the Mac. Check the files before relying on the backup.

Deleting one copy can cause it to return from the other side. Sync never mirrors deletions. If you enable replacements, the previous version is stored in the Mac backup first. Check both clocks and free space. Matching sizes and timestamps within two seconds can hide content changes. A size disagreement within that window holds the conflict for review.

**When either side changes** sets a baseline on the first poll. **When the device connects** runs a sync on connection. Closing the window leaves the app running in the menu bar. Choose **Quit Unofficial Knulli Connector** there to stop it.

Sync skips hidden paths, SSH state, legacy connector state and duplicate backup roots. Select separate mounts individually on split storage. Unsupported links, unavailable folders or ambiguous names can stop a folder sync.

## Recover an older copy

Switch to **Manual only**, disable replacements and close the game. Preserve both current versions outside the sync folder. In Finder, press **Command–Shift–Period** in your backup folder to show hidden files. Look under `.knulli-versions/` for the run folder and original subfolder. Copy a candidate elsewhere and verify it on spare media before restoring it. History covers sync replacements only and is never pruned automatically.

## Copy files and save OS settings

- Double-click to open a folder. Select files, then click **←** to copy to the Mac or **→** to copy to the handheld. You can also drag between panes. A name collision stops a manual copy. After adding games, refresh the game lists on the handheld.
- Cut works within one side. For a cross-device move, copy first and verify the result. **Delete** asks for approval. Mac items go to Trash. Confirmed handheld deletions are permanent and include the contents of selected folders.
- A cancelled upload may leave a hidden `.knulli-partial-*` item. Check the destination and verify the original before deciding how to handle it.
- **Shell** opens an administrator session in Terminal. Commands there bypass the app’s safeguards.
- **Save OS restore point** copies the current boot image and available settings over USB while the handheld menu is open. It excludes games and saves. Never flash the boot file as a card image. Installation and rollback are manual. See [KNULLI’s update guide](https://knulli.org/guides/major-updates/).

## Offline Help

Click **?** beside Retry, press **⌘?**, or choose **Help → Unofficial Knulli Connector Help**. Help also opens from the menu bar icon. Search the guide with **⌘F**. Setup, recovery, troubleshooting and the full license are available without a connection. External links open in a browser.

![Offline Connector Help with the first backup steps and a warning about two-way sync](docs/help.png)

Both screenshots show the app’s own views with synthetic data. No real handheld, library, account or desktop was captured.

| Problem | What to check |
| --- | --- |
| Device missing | ADB mode, one connected device, a data cable and **Retry** |
| Wi-Fi unavailable | Handheld awake, same network, SSH, Local Network permission and USB pairing |
| Folder access denied | macOS **System Settings → Privacy & Security → Files and Folders** |
| Storage changed | Stop sync and check that the expected card is mounted before reconnecting |

## Feedback

Search [GitHub Issues](https://github.com/KyleCoppola/unofficial-knulli-connector/issues) first. Under **New issue**, choose **Bug report**, **Setup or usage question** or **Feature request**. Include the app version from **Help → About & license** if relevant. If a transfer put data at risk, pause sync and preserve both copies. There is no need to repeat a risky operation.

**Issues, titles and replies are public.** Use fictional examples and summarize errors in your own words. Leave out contact details, usernames, filenames, paths, device identifiers, credentials and attachments. The connector never submits reports automatically.

For a suspected security vulnerability, use **Security → Report a vulnerability** if available. Otherwise, ask for a private reporting channel without describing the vulnerability publicly.

## Privacy and distribution

Settings, sync metadata and SSH keys live in `~/Library/Application Support/KnulliConnector/`. Keep this folder private. Direct copies and OS settings can contain passwords. Keep game lists, screenshots, logs and backups private too.

USB transfers may temporarily inhibit sleep. Sync can signal progress through the handheld lamp and menu notifications. The connector runs no inbound network listener. The optional OS release check contacts GitHub on request.

The source package contains the connector, tests, build tools, documentation and original project assets. It includes no ADB distribution, firmware, BIOS, game or save files. See the [reviewed file list](scripts/release-files.txt) and [QA and release checklist](RELEASE.md) for reproduction steps and limitations.

## License

This is source-available software under the [Unofficial Knulli Connector Non-Commercial License](LICENSE). Non-commercial use, modification and redistribution are permitted under its conditions. Redistributors must provide matching source, keep the notices and license, and prominently identify and date modifications. Third-party software, names and marks remain subject to their own terms.

This preview modifies the original private prototype. The [December 30, 2026 change notice](RELEASE.md#changes-for-the-source-preview-december-30-2026) records the differences.
