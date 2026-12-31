# QA and release checklist

## Reproducible checks

The Windows edition was added on December 31, 2026. Its [build and test guide](https://github.com/KyleCoppola/unofficial-knulli-connector/tree/main/windows) covers its .NET projects and synthetic fixtures. The Mac and Windows source archives have separate lists in `scripts/release-files.txt` and `windows/release-files.txt`. The archive audit checks their union against all eligible Git paths and compares every staged blob to the reviewed input. Both archives are verified and hashed. The Mac source archive also supports a standalone audit after extraction.

Run `python -I scripts/release-audit.py archive` from a reviewed checkout on either platform. The new Windows image is a rendering of the app with synthetic data. The Windows icon reuses PNG art from the original Mac icon. Keep the Windows build private until signing, clean-machine tests, disposable-media write and recovery checks and owner review are complete.

Run these commands from a clean copy of the source on macOS with Swift 6 and Python 3.9 or later.

```sh
./scripts/test.sh
./scripts/test-model.sh
./scripts/package-app.sh
./scripts/source-archive.sh
```

The first test command runs the custom Swift runner. It checks the local ADB version if installed. Hardware checks are opt-in. The second compiles the application model with a simulated transport and uses temporary Mac data with preference persistence disabled. GitHub Actions runs both test sets and checks the app and source package without publishing anything.

## Privacy and distribution checks

1. Review [the exact publication list](scripts/release-files.txt) before adding new files. The archive process reads only listed files, rejects links, checks the Git candidate paths and index when present, and uses fixed ZIP metadata. Run `python3 -I scripts/release-audit.py check` to scan the inputs. A failed check needs investigation. Never add an unfamiliar file or checksum just to pass the check.
2. Inspect the ZIP listing with `unzip -Z1 KnulliConnector-source.zip` and verify `shasum -a 256 -c SHA256SUMS` in its output folder. Build and test the extracted ZIP. The QA packaging script strips debug paths from a fresh executable, signs the app, then checks its seven files, resources, linked libraries and signature. A raw Swift build can include developer paths. Keep build directories, older apps, local settings, keys, device logs, backups and recovery folders private.
3. Review the actual diff, including asset changes. Checks for paths, addresses and credential formats cannot establish ownership or catch every private string. Verify any new dependency's license before distribution. The two icons come from [the project renderer](scripts/render-icon.swift). The two documentation images come from the app's own views with synthetic data. Run `./scripts/render-docs.sh` in a graphical Mac session to test Help and create new previews under `.build/`. Inspect the images and their metadata before deliberately updating approved hashes. System symbols are displayed by macOS. No font, symbol library, third-party logo or game art is bundled.
4. ADB is a separate installation subject to [Google's terms](https://developer.android.com/tools/releases/platform-tools). KNULLI and its components have [their own licenses](https://knulli.org/#licenses). The GitHub workflow references [actions/checkout](https://github.com/actions/checkout/commit/3d3c42e5aac5ba805825da76410c181273ba90b1) only during CI. No dependency source or executable is vendored.
5. Before creating a public commit, verify the author and committer names, email, branch names and entire history. Use a public-facing name and [GitHub's private commit email option](https://docs.github.com/en/account-and-profile/how-tos/email-preferences/setting-your-commit-email-address). A source ZIP has no Git history. An existing repository can retain private data in old commits. Share only the reviewed source, never the full workspace or dist folder.
6. Once a public project URL exists, set the optional `ConnectorPublicRepository` string in `packaging/Info.plist` to the public GitHub repository URL. Check the source and Issues links in Help. Leave it unset for private development. Never derive this value from a local Git remote.

## GitHub feedback

Enable Issues for the connector repository. Include the [three issue forms and chooser settings](.github/ISSUE_TEMPLATE/) on the default branch. Check that **Issues → New issue** offers bug reports, setup questions and feature requests. Confirm the privacy reminders appear before submission. GitHub can still show maintainers a blank issue option. See [GitHub’s issue template documentation](https://docs.github.com/en/communities/using-templates-to-encourage-useful-issues-and-pull-requests/configuring-issue-templates-for-your-repository).

Keep support replies public and free of identifying information. Never ask for raw logs or backup files. For security reports, [enable private vulnerability reporting](https://docs.github.com/en/code-security/how-tos/report-and-fix-vulnerabilities/report-privately) separately, then verify the reporting option on the Security tab.

## Optional checks with a populated RG34XX

Close the app first. These tests use the device only for read operations. They do not install keys, change settings, copy saves or invoke sync. They read board and firmware metadata, derive the public host key on the handheld, inspect file metadata, and download the board identifier into temporary Mac storage. A firmware without a supported SSH host key cannot complete the key check.

```sh
KNULLI_LIVE_USB=1 ./scripts/test.sh
# With USB disconnected, use the address and host key saved by Pair over USB.
KNULLI_LIVE_WIFI=1 ./scripts/test.sh
# Requires both USB and an already authorized Mac key on a trusted Wi-Fi network.
KNULLI_LIVE_USB=1 KNULLI_LIVE_WIFI=1 ./scripts/test.sh
```

Both Wi-Fi modes check the SHA-256 of the RG34XX board identifier, inspect save metadata, simulate a first backup and an identical repeat, then reconnect. With both flags set, the test obtains a temporary SSH host key through USB and compares the USB and SSH save inventories. A pass checks names, sizes and times. It cannot demonstrate that a save can be restored.

For a legacy installation with an authorized Mac key and saved address, the cable-free test alone accepts `KNULLI_TEST_PIN_FILE` pointing to a separate OpenSSH known-hosts file with a previously verified `knulli-usb-paired` entry. Only use a host key you have independently verified. The app ignores this test setting. Neither test changes the saved pairing.

## Before recommending a binary for everyday use

Use a spare card or disposable test handheld with synthetic files. Never use the only copy of a live save for a write test.

- [ ] On a fresh Mac profile, verify decline, acceptance, ADB setup, folder privacy prompts, menu-bar quit and relaunch.
- [ ] Open Help from the license screen, toolbar, menu bar and ⌘?. Verify ⌘F, all eight topics, keyboard navigation and the bundled license while offline.
- [ ] Test a clean SSH pairing, reconnect after reboot, changed address, rejection of a mismatched host key and coexistence with existing keys. Test the target card filesystem.
- [ ] Exercise USB and Wi-Fi uploads and downloads in both directions. Compare SHA-256 hashes. Include nested directories, Unicode, apostrophes, a large file and a zero-byte file.
- [ ] Verify cross-device Cut refuses to delete. Cancel Delete on both sides. Confirm only a disposable item, then verify Mac Trash and the exact device target.
- [ ] Check first and second syncs, each automatic trigger, automatic USB preference, clock skew, collisions, missing mounts, low space, cancellation, sleep and unplugging. Restore a previous version from Mac history and compare hashes.
- [ ] Verify OS backup completeness and compatibility on a spare setup. Do not treat a boot file as a flashable disk image.
- [ ] Verify macOS 14 and each advertised CPU architecture. Run the GitHub workflow on the final commit.
- [ ] Review the final diff and all staged paths for personal data, credentials and content rights. Confirm copyright ownership, third-party terms and the intended custom non-commercial terms.
- [ ] For public binary distribution, use a signing identity and bundle identifier you control, hardened runtime and timestamp, then notarize, staple and verify on a separate Mac. Follow [Apple’s notarization instructions](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution). The local ad-hoc signature does not complete those steps.
- [ ] Publish the exact corresponding source for each distributed build together with the license, notices, dated modifications and checksums. Keep ADB, firmware, personal settings and unrelated artwork out of the distribution.

## Changes for the source preview, December 30, 2026

This is a modified version of the private prototype. Cross-device Cut and implicit overwrite paths are blocked. Sync requires permission to replace older files and saves the prior copy on the Mac. Wi-Fi uses explicit USB pairing. The public source omits default-password login, network scanning, the inbound sync listener, helper injection and firmware writes. The license description now reflects its existing non-commercial restriction.

This revision adds searchable offline Help and synthetic screenshots, replaces identifying test examples, retries the read-only SSH connection check once on timeout and verifies release contents before distribution.
