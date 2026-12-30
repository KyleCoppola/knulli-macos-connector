import AppKit
import SwiftUI
import KnulliCore

struct RootView: View {
    var model: AppModel

    var body: some View {
        Group {
            if model.licenseAccepted {
                ConnectorWorkspace(model: model)
            } else {
                LicensePrompt(model: model)
            }
        }
        .background(Palette.background)
        .knulliChrome()
        .task {
            NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
            guard model.licenseAccepted else { return }
            await model.start()
        }
    }
}

// Separate layout from startup so documentation can render without connecting.
struct ConnectorWorkspace: View {
    var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            header
            if let activity = model.activity {
                activityBar(activity)
            }
            Divider().opacity(0.25)
            tabBar
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            Group {
                switch model.selectedTab {
                case .transfer:
                    TransferView(model: model)
                        .disabled(model.isSyncing)
                case .sync:
                    SyncView(model: model)
                }
            }
        }
        .background(Palette.background)
        .knulliChrome()
        .alert("Delete?", isPresented: Binding(
            get: { model.showDeleteConfirm },
            set: { model.showDeleteConfirm = $0 }
        )) {
            Button("Delete", role: .destructive) {
                Task { await model.confirmDelete() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(model.deleteExplanation)
        }
        .alert("New folder", isPresented: Binding(
            get: { model.showNewFolder },
            set: { model.showNewFolder = $0 }
        )) {
            TextField("Folder name", text: Binding(
                get: { model.newFolderName },
                set: { model.newFolderName = $0 }
            ))
            Button("Create") {
                Task { await model.createFolder() }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename", isPresented: Binding(
            get: { model.showRename },
            set: { model.showRename = $0 }
        )) {
            TextField("Name", text: Binding(
                get: { model.renameName },
                set: { model.renameName = $0 }
            ))
            Button("Rename") {
                Task { await model.commitRename() }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Pair this handheld over USB?", isPresented: Binding(
            get: { model.showPairConfirm },
            set: { model.showPairConfirm = $0 }
        )) {
            Button("Pair") { Task { await model.pairOverUSB() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Pairing adds this Mac’s public key to the handheld’s root SSH authorized_keys and saves the handheld’s host key on this Mac. This grants administrator access over Wi-Fi and replaces the previous pairing on this Mac.")
        }
        .alert("Allow folder access", isPresented: Binding(
            get: { model.showFolderAccess && Self.mainWindowIsOpen },
            set: { model.showFolderAccess = $0 }
        )) {
            Button("Open Files and Folders") {
                model.openFolderAccessSettings()
            }
            Button("Not Now", role: .cancel) {}
        } message: {
            Text(MacFolderAccess.deniedMessage)
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { model.lastError != nil && Self.mainWindowIsOpen },
            set: { if !$0 { model.lastError = nil } }
        ), presenting: model.lastError) { _ in
            Button("OK", role: .cancel) { model.lastError = nil }
        } message: { error in
            Text(error)
        }
    }

    private static var mainWindowIsOpen: Bool {
        NSApp.windows.contains { $0.isVisible && $0.title == "Unofficial Knulli Connector" }
    }

    private func activityBar(_ activity: ActivityState) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(activity.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.text)
                Spacer()
                if model.canCancelWork {
                    Button("Cancel") {
                        model.cancelCurrentWork()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                if !activity.percentLabel.isEmpty {
                    Text(activity.percentLabel)
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .foregroundStyle(Palette.text)
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            if let fraction = activity.fraction {
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
                    .tint(Palette.accent)
            }
            HStack {
                Text(activity.detail)
                    .lineLimit(2)
                Spacer()
                if !activity.countsLabel.isEmpty {
                    Text(activity.countsLabel)
                }
            }
            .font(.caption)
            .foregroundStyle(Palette.muted)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Palette.panel)
        .animation(.easeInOut(duration: Motion.fade), value: activity.detail)
    }

    private var tabBar: some View {
        HStack(spacing: 10) {
            ForEach(AppTab.allCases) { tab in
                Button {
                    model.selectedTab = tab
                } label: {
                    Text(tab.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(model.selectedTab == tab ? Palette.background : Palette.text)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(
                            model.selectedTab == tab ? Palette.accent : Palette.panelRaised,
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(model.selectedTab == tab ? Palette.accent : Palette.border, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(model.selectedTab == tab ? [.isSelected] : [])
            }
            Spacer()
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Unofficial Knulli Connector")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Palette.text)
                Text("RG34XX · Gladiator II · \(model.connectionKind)")
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
                if model.phase == .connected {
                    Text(model.storageLayout.cardDetail)
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            statusPill
            Button("Remote") {
                Task { await model.connectRemote() }
            }
            .disabled(model.phase == .starting || model.phase == .needsTools || model.isBusy)
            .help("Connect to the handheld previously paired over USB")
            Button("Shell") {
                model.openAdbShell()
            }
            .disabled(model.phase != .connected)
            .help("Open an administrator shell. Commands can change or delete files without confirmation.")
            Button("Retry") {
                Task { await model.start(force: true) }
            }
            .disabled(model.isBusy)
            ShowConnectorHelp(compact: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var statusPill: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
            Text(model.statusMessage)
                .font(.caption.weight(.medium))
                .foregroundStyle(Palette.text)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Palette.panelRaised)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(Palette.border, lineWidth: 1))
    }

    private var statusColor: Color {
        switch model.phase {
        case .connected: return Palette.success
        case .failed: return Palette.danger
        case .needsTools, .starting: return Palette.warning
        case .waitingForDevice: return Palette.accent
        }
    }
}

struct TransferView: View {
    var model: AppModel

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                folderRail(title: "Mac folders", shortcuts: model.macShortcuts, isRemote: false)
                macColumn
                transferButtons
                deviceColumn
                folderRail(title: "Device folders", shortcuts: model.deviceShortcuts, isRemote: true)
            }
            .padding(12)
            if !model.jobs.isEmpty {
                TransferPanel(jobs: model.jobs)
                    .padding(.horizontal, 12)
            }
            if let busy = model.busyAction ?? model.activeJob.map({ "\($0.percent)% · \($0.displayName)" }) {
                Text(busy)
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
                    .padding(.bottom, 8)
            }
        }
    }

    private var macColumn: some View {
        FilePaneView(
            title: "This Mac",
            subtitle: model.localPath.lastPathComponent,
            symbol: "laptopcomputer",
            pathLabel: model.localPath.path,
            entries: model.localEntries,
            selection: Binding(
                get: { model.localSelection },
                set: { model.localSelection = $0 }
            ),
            isRemote: false,
            isBusy: model.isRefreshingLocal,
            canPaste: model.canPaste,
            onOpen: { entry in
                if entry.isDirectory {
                    model.goLocal(to: URL(fileURLWithPath: entry.path))
                }
            },
            onUp: { model.goLocalUp() },
            onRefresh: { model.refreshLocal() },
            onChooseFolder: { model.chooseLocalFolder() },
            onNewFolder: { model.promptNewFolder(remote: false) },
            onRename: { model.promptRename(remote: false) },
            onDelete: { model.requestDeleteLocal() },
            onCopy: { model.copySelection(remote: false) },
            onCut: { model.cutSelection(remote: false) },
            onPaste: { Task { await model.paste(remote: false) } },
            onDropLocal: { urls, dest in model.dropLocalOnMac(urls, destination: dest) },
            onDropRemote: { paths, dest in model.dropRemoteOnMac(paths, destination: dest) }
        )
    }

    @ViewBuilder
    private var deviceColumn: some View {
        switch model.phase {
        case .connected:
            FilePaneView(
                title: model.deviceInfo?.friendlyBoard ?? "KNULLI",
                subtitle: model.deviceInfo?.summary ?? "Device",
                symbol: "gamecontroller.fill",
                pathLabel: model.remotePath,
                entries: model.remoteEntries,
                selection: Binding(
                    get: { model.remoteSelection },
                    set: { model.remoteSelection = $0 }
                ),
                isRemote: true,
                isBusy: model.isRefreshingRemote,
                canPaste: model.canPaste && model.phase == .connected,
                onOpen: { entry in
                    if entry.isDirectory {
                        model.goRemote(to: entry.path)
                    }
                },
                onUp: { model.goRemoteUp() },
                onRefresh: { Task { await model.refreshRemote() } },
                onChooseFolder: nil,
                onNewFolder: { model.promptNewFolder(remote: true) },
                onRename: { model.promptRename(remote: true) },
                onDelete: { model.requestDeleteRemote() },
                onCopy: { model.copySelection(remote: true) },
                onCut: { model.cutSelection(remote: true) },
                onPaste: { Task { await model.paste(remote: true) } },
                onDropLocal: { urls, dest in model.dropLocalOnDevice(urls, destination: dest) },
                onDropRemote: { paths, dest in model.dropRemoteOnDevice(paths, destination: dest) }
            )
        case .needsTools:
            SetupView(message: model.statusMessage, needsTools: true)
        case .starting, .waitingForDevice:
            SetupView(message: model.statusMessage, needsTools: false)
        case let .failed(message):
            SetupView(message: message, needsTools: false)
        }
    }

    private var transferButtons: some View {
        VStack(spacing: 10) {
            Spacer()
            Button {
                Task { await model.pushSelected() }
            } label: {
                Image(systemName: "arrow.right")
                    .frame(width: 28, height: 28)
            }
            .help("Copy selected Mac files to the device")
            .disabled(model.phase != .connected || model.localSelection.isEmpty)
            Button {
                Task { await model.pullSelected() }
            } label: {
                Image(systemName: "arrow.left")
                    .frame(width: 28, height: 28)
            }
            .help("Copy selected device files to the Mac")
            .disabled(model.phase != .connected || model.remoteSelection.isEmpty)
            if model.canCancelWork {
                Button("Cancel") {
                    model.cancelCurrentWork()
                }
                .help("Stop the current copy")
            }
            Spacer()
        }
        .buttonStyle(.bordered)
    }

    private func folderRail(title: String, shortcuts: [KnulliPaths.Shortcut], isRemote: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Palette.muted)
                .padding(.horizontal, 8)
                .padding(.top, 8)
            ForEach(shortcuts) { shortcut in
                HStack(spacing: 4) {
                    Button {
                        if isRemote {
                            model.goRemote(to: shortcut.path)
                        } else {
                            model.goLocal(to: URL(fileURLWithPath: shortcut.path))
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: shortcut.symbol)
                                .foregroundStyle(Palette.text)
                                .frame(width: 16)
                            Text(shortcut.title)
                                .foregroundStyle(Palette.text)
                                .lineLimit(1)
                            Spacer()
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(
                            highlight(for: shortcut, isRemote: isRemote) ? Palette.accentSoft : Color.clear,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(isRemote && model.phase != .connected)
                    if shortcut.removable {
                        Button {
                            model.removeMacFolder(shortcut.path)
                        } label: {
                            Image(systemName: "minus.circle")
                                .foregroundStyle(Palette.muted)
                        }
                        .buttonStyle(.plain)
                        .help("Remove from sidebar")
                    }
                }
            }
            if !isRemote {
                Button {
                    model.addMacFolder()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "plus")
                            .frame(width: 16)
                        Text("Add folder…")
                        Spacer()
                    }
                    .foregroundStyle(Palette.muted)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .help("Pin another Mac folder in the sidebar")
            }
            Spacer()
            if isRemote {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Storage")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Palette.muted)
                    Text(model.storageLayout.label)
                        .font(.caption2)
                        .foregroundStyle(Palette.text)
                        .lineLimit(3)
                    if let disk = model.deviceInfo?.disk {
                        ProgressView(value: Double(disk.capacityPercent), total: 100)
                            .tint(Palette.accent)
                        Text("\(ByteFormat.string(from: disk.availableBytes)) free")
                            .font(.caption2)
                            .foregroundStyle(Palette.muted)
                    }
                }
                .padding(8)
            }
        }
        .frame(width: 176)
        .background(Palette.background)
    }

    private func highlight(for shortcut: KnulliPaths.Shortcut, isRemote: Bool) -> Bool {
        if isRemote {
            return model.remotePath == shortcut.path
        }
        return model.localPath.path == shortcut.path
    }
}
