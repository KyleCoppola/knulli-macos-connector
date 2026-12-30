import SwiftUI
import KnulliCore

struct SyncView: View {
    var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                section("Mac backup folder") {
                    HStack {
                        Text(model.syncSettings.macFolderPath.isEmpty ? "No folder selected" : model.syncSettings.macFolderPath)
                            .foregroundStyle(model.syncSettings.macFolderPath.isEmpty ? Palette.muted : Palette.text)
                            .lineLimit(2)
                        Spacer()
                        Button("Choose…", action: model.chooseSyncFolder)
                    }
                    Text("Sync copies missing files in both directions. Use a separate, empty backup folder for each handheld. Deletions are never mirrored.")
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                }

                section("Folders to include") {
                    Text(model.storageLayout.cardDetail)
                        .font(.caption)
                        .foregroundStyle(Palette.text)
                    Text(model.storageLayout.label)
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                    if model.syncSettings.includes(model.storageLayout.shareRoot) {
                        Text("User data covers the active share. Hidden files, SSH keys and connector state are excluded. Back up separate mounts individually.")
                            .font(.caption)
                            .foregroundStyle(Palette.muted)
                    }
                    ForEach(model.deviceShortcuts) { shortcut in
                        Toggle(isOn: includeBinding(for: shortcut.path)) {
                            Label(shortcut.title, systemImage: shortcut.symbol)
                        }
                        .toggleStyle(.switch)
                        .tint(Palette.accent)
                    }
                }

                section("When to sync") {
                    Toggle("Allow newer files to replace older copies", isOn: Binding(
                        get: { model.syncSettings.allowReplacements == true },
                        set: { model.syncSettings.allowReplacements = $0; model.persistSyncSettings() }
                    ))
                    .help("Allows replacements in both directions. Previous copies go into .knulli-versions on the Mac.")
                    Text("Off by default. If enabled, the previous file is saved under .knulli-versions in your Mac backup before replacement. Check both clocks first.")
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                    Picker("Trigger", selection: Binding(
                        get: { model.syncSettings.trigger },
                        set: { model.syncSettings.trigger = $0 }
                    )) {
                        ForEach(SyncTrigger.allCases) { trigger in
                            Text(trigger.title).tag(trigger)
                        }
                    }
                    .pickerStyle(.radioGroup)
                    .onChange(of: model.syncSettings.trigger) { _, _ in
                        model.persistSyncSettings()
                    }
                    Toggle("Use Wi‑Fi when the USB cable is unplugged", isOn: Binding(
                        get: { model.syncSettings.preferNetwork },
                        set: { model.syncSettings.preferNetwork = $0 }
                    ))
                        .onChange(of: model.syncSettings.preferNetwork) { _, _ in
                            model.persistSyncSettings()
                        }
                }

                .disabled(model.isBusy)

                section("Run") {
                    HStack {
                        Button("Sync now") {
                            Task { await model.runSync() }
                        }
                        .disabled(model.phase != .connected || model.isBusy || model.syncSettings.macFolderPath.isEmpty)
                        .help("Copies missing files in both directions. Choose an empty Mac folder for the first backup.")
                        Button("Cancel") {
                            model.cancelCurrentWork()
                        }
                        .disabled(!model.canCancelWork)
                        if model.isSyncing {
                            ProgressView().controlSize(.small)
                        }
                        Spacer()
                        if let summary = model.syncSummary {
                            Text(summary.label)
                                .font(.caption)
                                .foregroundStyle(Palette.muted)
                        }
                    }
                    Text("Held conflicts need review. Files with equal sizes and timestamps within two seconds are treated as unchanged. Keep games closed during sync.")
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                }

                section("OS restore point") {
                    if model.syncSettings.macFolderPath.isEmpty {
                        Text(OSRestoreLocation.missingFolderMessage)
                            .font(.caption)
                            .foregroundStyle(Palette.muted)
                        Button("Choose…", action: model.chooseSyncFolder)
                    } else {
                        Text(model.syncSettings.macFolderPath + "/" + model.osRestoreFolderName)
                            .font(.caption.monospaced())
                            .foregroundStyle(Palette.text)
                            .lineLimit(3)
                        Text("USB only. Leave the handheld at the menu. This copies the current boot image and available settings. Back up saves and games separately. Keep these settings private.")
                            .font(.caption)
                            .foregroundStyle(Palette.muted)
                        Button("Save OS restore point") {
                            Task { await model.saveOSRestorePoint() }
                        }
                        .disabled(model.phase != .connected || model.connectionKind != "USB" || model.isBusy)
                    }
                }

                section("OS update") {
                    Text("Check GitHub for KNULLI releases. This build can save an OS backup over USB. Installation and rollback are manual.")
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                    if !model.osUpdateSummary.isEmpty {
                        Text(model.osUpdateSummary)
                            .font(.caption)
                            .foregroundStyle(Palette.text)
                    }
                    if let offer = model.pendingOSUpdate {
                        Text(offer.assetName)
                            .font(.caption.monospaced())
                            .foregroundStyle(Palette.text)
                            .lineLimit(2)
                    }
                    if let tag = model.majorReflashTag {
                        Text(MajorUpdateGuide.advice(shareDevice: model.storageLayout.shareDevice))
                            .font(.caption)
                            .foregroundStyle(Palette.text)
                            .fixedSize(horizontal: false, vertical: true)
                        if let page = MajorUpdateGuide.releasePage(tag: tag) {
                            Link("Releases and instructions", destination: page)
                        }
                        Link("Major updates, further explanation", destination: MajorUpdateGuide.guide)
                    }
                    HStack {
                        Button("Check for OS update") {
                            Task { await model.checkForOSUpdate() }
                        }
                        .disabled(model.phase != .connected || model.connectionKind != "USB" || model.isBusy)
                        if let offer = model.pendingOSUpdate, let page = MajorUpdateGuide.releasePage(tag: offer.releaseTag) {
                            Link("View release notes", destination: page)
                        }
                    }
                }

                section("Wi-Fi pairing") {
                    Text("Enable SSH on the handheld and use the same trusted Wi-Fi network. Pair over USB before connecting wirelessly. Pair again if the address or SSH key changes.")
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                    HStack {
                        Button("Pair over USB") { model.showPairConfirm = true }
                            .disabled(model.phase != .connected || model.connectionKind != "USB" || model.isBusy)
                            .help("Review before granting this Mac administrator access over Wi-Fi.")
                        Button("Connect remotely") {
                            Task { await model.connectRemote() }
                        }
                        .disabled(model.phase == .starting || model.isBusy)
                    }
                    Text(model.agentStatus)
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                    if let ip = model.syncSettings.lastDeviceIP {
                        Text("Saved address \(ip)")
                            .font(.caption.monospaced())
                            .foregroundStyle(Palette.text)
                    }
                }
            }
            .padding(20)
        }
        .background(Palette.background)
    }

    private func includeBinding(for path: String) -> Binding<Bool> {
        Binding(
            get: { model.syncSettings.includes(path) },
            set: { _ in model.toggleSyncPath(path) }
        )
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
                .foregroundStyle(Palette.text)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.panel)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Palette.border, lineWidth: 1)
        )
    }
}
