import AppKit
import SwiftUI
import KnulliCore

struct ShowConnectorHelp: View {
    @Environment(\.openWindow) private var openWindow
    var compact = false

    var body: some View {
        if compact {
            Button(action: show) {
                Image(systemName: "questionmark.circle")
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open Connector Help")
            .help("Open offline help (⌘?)")
        } else {
            Button("Unofficial Knulli Connector Help", action: show)
        }
    }

    private func show() {
        openWindow(id: ConnectorHelp.windowID)
        NSApp.activate(ignoringOtherApps: true)
    }
}

// Self-contained guide. Opening it never starts the connector or reads device state.
struct HelpTopic: Identifiable {
    let id: String
    let symbol: String
    let title: String
    let summary: String
    let sections: [(String, String)]
    let caution: String?

    func matches(_ query: String) -> Bool {
        let terms = query.lowercased().filter { $0.isLetter || $0.isNumber }
        guard !terms.isEmpty else { return true }
        let fields = [title, summary, caution ?? ""] + sections.flatMap { [$0.0, $0.1] }
        return fields.contains {
            $0.lowercased().filter { $0.isLetter || $0.isNumber }.contains(terms)
        }
    }

    static let topics: [HelpTopic] = [
        HelpTopic(id: "usb", symbol: "cable.connector", title: "Getting started",
                  summary: "Connect one RG34XX running KNULLI Gladiator II to your Mac.",
                  sections: [
                    ("Install ADB on the Mac", "If prompted, open Google’s Platform-Tools page below. Review the terms and extract the Mac download. In Finder, use Go to Folder (⇧⌘G) to open ~/Library/. Create Android/sdk if needed, then place platform-tools inside sdk."),
                    ("Choose USB mode", "Close the game. On the handheld, press Start and choose Device Settings → USB Mode → ADB. Connect a data-capable USB cable and keep the handheld awake."),
                    ("Check the connection", "Accept the license if you agree, then click Retry. In File Transfer, check the storage shown on the right and open Saves. If you use two cards, confirm this is the folder you expect."),
                    ("Finish a session", "Wait for transfers to finish before unplugging. Closing the window leaves the connector running. Use the menu bar icon to reopen it or quit.")
                  ],
                  caution: "Keep an independent copy of important saves before making changes. Use ADB for this connector and leave MTP off."),
        HelpTopic(id: "wifi", symbol: "wifi", title: "Wi-Fi pairing",
                  summary: "Pair over USB once so the Mac can recognize your handheld on Wi-Fi.",
                  sections: [
                    ("Prepare both devices", "Connect by USB and join the same trusted Wi-Fi network. Check that SSH is available on the handheld. Allow Local Network access on the Mac if prompted."),
                    ("Review the pairing", "Open Backup / Sync → Wi-Fi pairing → Pair over USB. Confirm the handheld is yours. Pairing records its host key on the Mac and authorizes the Mac’s public key on the handheld."),
                    ("Connect wirelessly", "After verification, unplug USB and choose Remote. For automatic reconnection, enable Use Wi-Fi when the USB cable is unplugged. USB takes priority while idle."),
                    ("If the address or key changes", "Verify the handheld over USB before pairing again. If the key change is unexpected, stop and investigate. Replacing a pairing on the Mac does not revoke access on the old handheld.")
                  ],
                  caution: "Pairing grants this Mac administrator access over SSH. To revoke access, disable SSH where available and remove only this Mac’s matching authorized key on the handheld, including any legacy copy."),
        HelpTopic(id: "transfer", symbol: "arrow.left.arrow.right", title: "File transfers",
                  summary: "The left pane shows your Mac. The right pane shows the handheld.",
                  sections: [
                    ("Choose the destination first", "Open a folder on each side. Double-click a folder to enter it and use the up arrow to go back. Select one item or hold ⌘ to select several."),
                    ("Copy and verify", "Click ← to copy to your Mac or → to copy to the handheld. You can also drag between panes. Wait for Done and check the new files. If the name is taken, choose a different name or folder."),
                    ("Move or delete", "Use Cut only within one side. To move between sides, copy first and verify the result. Delete asks you to confirm the paths. Mac items go to Trash. A confirmed handheld deletion permanently removes the selected items and any folder contents."),
                    ("After adding games", "Refresh the game lists from Game Settings on the handheld. Keep your game library and backups private.")
                  ],
                  caution: "Shell opens Terminal with administrator access. A command entered there can bypass the app’s checks and delete files without a prompt."),
        HelpTopic(id: "backup", symbol: "externaldrive.badge.timemachine", title: "Backup & sync",
                  summary: "Start with a manual copy of your saves and check the result on your Mac.",
                  sections: [
                    ("Choose an empty folder", "Close games and other sync tools. In Backup / Sync, choose a new, empty Mac folder just for this handheld. Check the active storage and select only Saves for your first run."),
                    ("Run the first backup", "Choose Manual only and leave replacements off. Click Sync now. Keep the handheld awake. Check the counts for failed or held files, then inspect the saves folder on the Mac."),
                    ("Decide when to sync", "Choose “When the device connects” to sync on connection. “When either side changes” checks for changes while the app runs. The first check sets a baseline. Automatic sync stays active when you close the window."),
                    ("Review replacements", "“Allow newer files to replace older copies” applies to both sides. Check both clocks and free space first. Previous versions go to the Mac. See Recovery & conflicts to find them.")
                  ],
                  caution: "Sync copies missing files in both directions, even with replacements off. Deletions are not mirrored. A deleted file can return on the next sync."),
        HelpTopic(id: "recovery", symbol: "clock.arrow.circlepath", title: "Recovery & conflicts",
                  summary: "Protect both copies while you decide which save to keep.",
                  sections: [
                    ("Pause automatic sync", "Choose Manual only and turn replacements off. Close the game. Copy both versions to separate folders outside the sync folder before comparing them."),
                    ("Find an older copy", "Open your backup folder in Finder and press Command–Shift–Period to show hidden files. Look in .knulli-versions, then inside the run folder and the original subfolder. History exists only for sync replacements. It is never pruned automatically."),
                    ("Recover a version", "Copy a candidate out of history to a separate folder. Verify it with a spare card or test setup. Preserve the current files before restoring a verified copy. Manual transfers refuse to overwrite an existing name."),
                    ("Understand held files", "A size difference with close timestamps can hold a conflict. Equal sizes and timestamps within two seconds can hide content changes. Compare the actual files before choosing a version.")
                  ],
                  caution: "Keep an independent backup. History cannot undo a manual deletion or recover a file that was never copied."),
        HelpTopic(id: "os", symbol: "internaldrive", title: "OS restore points",
                  summary: "Save a copy of the running system’s boot image and available settings.",
                  sections: [
                    ("Prepare a USB connection", "Exit the game and stay at the handheld menu. Choose a Mac backup folder with enough free space."),
                    ("Save the restore point", "Under Backup / Sync → OS restore point, select Save OS restore point. Wait for completion. Review README.txt inside the new folder for the files captured."),
                    ("Check for updates", "Check for OS update contacts GitHub for KNULLI releases. Release links open in your browser. This preview cannot install firmware or roll back an update.")
                  ],
                  caution: "This is not a flashable card image. Back up saves and games separately. Settings may contain private credentials. Never publish the folder."),
        HelpTopic(id: "trouble", symbol: "wrench.and.screwdriver", title: "Troubleshooting",
                  summary: "If a transfer fails, check the original and the destination before trying again.",
                  sections: [
                    ("USB device missing", "Disconnect other handhelds, check ADB mode and try a different data cable. Confirm ADB is installed, wake the device and click Retry."),
                    ("Remote unavailable", "Check Wi-Fi, SSH and Local Network permission in System Settings → Privacy & Security. Wake the device and try Remote again. If the address changed, confirm its identity over USB."),
                    ("Folder access denied", "In System Settings → Privacy & Security → Files and Folders, allow the connector to use the selected folder, or choose another writable folder."),
                    ("Missing storage or incomplete copy", "Stop sync. Confirm the correct card is mounted and both sides have space. A cancelled upload can leave a hidden .knulli-partial- file. Keep the original intact while verifying the destination."),
                    ("Feedback on GitHub Issues", "In the connector’s GitHub repository, search Issues before choosing New issue. Choose Bug report, Setup or usage question or Feature request. Summarize errors using fictional examples. Keep security vulnerabilities out of public reports.")
                  ],
                  caution: "Issues and replies are public. Leave out contact details, usernames, filenames, paths, device identifiers, keys and attachments. The app never submits a report for you."),
        HelpTopic(id: "about", symbol: "info.circle", title: "About & license",
                  summary: "Unofficial Knulli Connector is an independent, source-available macOS project.",
                  sections: [
                    ("Credits", "Built by the Unofficial Knulli Connector contributors. The project is unaffiliated with KNULLI, Batocera and Anbernic. ADB is installed separately. SSH and SCP are provided by macOS."),
                    ("Privacy", "Preferences, sync records and SSH keys stay in the Mac’s Application Support folder. Do not share this folder. Opening this guide requires no network connection. External links open in your browser."),
                    ("Feedback", "Use GitHub Issues in the connector’s repository for questions, bug reports and suggestions. Reports are public. See Troubleshooting for privacy tips.")
                  ],
                  caution: nil)
    ]
}

struct ConnectorHelp: View {
    static let windowID = "connector-help"

    // Show a project link only when a public repository has been selected for this build.
    static func repository(_ value: String?) -> URL? {
        guard let value,
              value.range(of: #"^https://github\.com/[A-Za-z0-9-]+/[A-Za-z0-9_-][A-Za-z0-9._-]*$"#,
                          options: .regularExpression) != nil else { return nil }
        return URL(string: value)
    }

    static func issues(_ value: String?) -> URL? {
        repository(value)?.appendingPathComponent("issues")
    }

    @State private var query = ""
    @State private var selection: String
    @FocusState private var searching: Bool

    init(initialTopic: String = "usb") {
        _selection = State(initialValue: initialTopic)
    }

    var body: some View {
        let topics = HelpTopic.topics.filter { $0.matches(query) }
        let current = topics.first { $0.id == selection } ?? topics.first
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Connector Help")
                    .font(.title2.weight(.semibold))
                    .padding(.horizontal, 8)
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                    TextField("Search help", text: $query)
                        .textFieldStyle(.plain)
                        .focused($searching)
                        .onSubmit { if let current { selection = current.id } }
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                        .accessibilityLabel("Clear search")
                        .buttonStyle(.plain)
                    }
                }
                .foregroundStyle(Palette.muted)
                .padding(9)
                .background(Palette.panelRaised, in: RoundedRectangle(cornerRadius: 8))
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(topics) { item in
                            let active = current?.id == item.id
                            Button {
                                selection = item.id
                                searching = false
                            } label: {
                                HStack(spacing: 9) {
                                    Image(systemName: item.symbol)
                                        .frame(width: 19)
                                        .foregroundStyle(active ? Palette.accent : Palette.muted)
                                    Text(item.title)
                                        .fontWeight(active ? .semibold : .regular)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 10)
                                .background(active ? Palette.accentSoft : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(active ? [.isSelected] : [])
                        }
                    }
                }
                Button("Find a topic") { searching = true }
                    .keyboardShortcut("f", modifiers: .command)
                    .buttonStyle(.plain)
                    .font(.callout)
                    .foregroundStyle(Palette.muted)
                    .padding(.horizontal, 8)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 22)
            .frame(width: 222)
            .background(Palette.panel)
            Divider()
            if let current {
                article(current)
                    .id(current.id)
            } else {
                ContentUnavailableView {
                    Label("No matching topics", systemImage: "magnifyingglass")
                } description: {
                    Text("Try USB, Wi-Fi, saves or recovery.")
                } actions: {
                    Button("Show all topics") { query = "" }
                }
            }
        }
        .frame(minWidth: 750, minHeight: 505)
        .background(Palette.background)
        .knulliChrome()
    }

    private func article(_ topic: HelpTopic) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(topic.title)
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text(topic.summary)
                        .font(.title3)
                        .foregroundStyle(Palette.muted)
                }
                if let caution = topic.caution {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Palette.accent)
                        Text(caution)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(14)
                    .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: 10))
                }
                ForEach(topic.sections.indices, id: \.self) { index in
                    let section = topic.sections[index]
                    VStack(alignment: .leading, spacing: 5) {
                        Text(section.0)
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        Text(section.1)
                            .foregroundStyle(Palette.muted)
                    }
                }
                if topic.id == "usb" {
                    Link("Google SDK Platform-Tools ↗", destination: PlatformTools.setupURL)
                }
                if topic.id == "os" {
                    Link("KNULLI update guide ↗", destination: MajorUpdateGuide.guide)
                }
                let info = Bundle.main.infoDictionary
                let project = info?["ConnectorPublicRepository"] as? String
                if topic.id == "about" || topic.id == "trouble", let url = Self.issues(project) {
                    Link("Open GitHub Issues ↗", destination: url)
                }
                if topic.id == "about" {
                    let version = info?["CFBundleShortVersionString"] as? String ?? "Development"
                    let build = info?["CFBundleVersion"] as? String ?? "local"
                    Text("Version \(version) (\(build)) · Source preview")
                        .font(.headline)
                    if let url = Self.repository(project) {
                        Link("Connector source on GitHub ↗", destination: url)
                    }
                    Divider()
                    let license = BundledLicense.text
                    Text(license.isEmpty ? "The bundled license could not be read." : license)
                        .font(.system(.callout, design: .monospaced))
                }
            }
            .lineSpacing(3)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(28)
        }
    }
}
