import AppKit
import Foundation
import KnulliCore
import Observation
import SwiftUI

enum ConnectionPhase: Equatable {
    case starting
    case needsTools
    case waitingForDevice
    case connected
    case failed(String)
}

struct ActivityState: Equatable {
    var title: String
    var detail: String = ""
    var fraction: Double?
    var completed: Int = 0
    var total: Int = 0

    var percentLabel: String {
        guard let fraction else { return "" }
        return "\(Int((max(0, min(1, fraction)) * 100).rounded()))%"
    }

    var countsLabel: String {
        guard total > 0 else { return "" }
        return "\(min(completed, total)) of \(total)"
    }
}

enum AppTab: String, CaseIterable, Identifiable {
    case transfer
    case sync

    var id: String { rawValue }

    var title: String {
        switch self {
        case .transfer: return "File Transfer"
        case .sync: return "Backup / Sync"
        }
    }
}

enum ClipboardPayload: Equatable {
    case local(paths: [String], cut: Bool)
    case remote(entries: [FileEntry], cut: Bool)
}

@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()
    var phase: ConnectionPhase = .starting
    var statusMessage = "Starting…"
    var licenseAccepted: Bool
    var deviceInfo: DeviceInfo?
    var adbDevice: AdbDevice?
    var localPath: URL
    var remotePath = KnulliPaths.userdata
    var localEntries: [FileEntry] = []
    var remoteEntries: [FileEntry] = []
    var localSelection = Set<String>()
    var remoteSelection = Set<String>()
    var jobs: [TransferJob] = []
    var isRefreshingRemote = false
    var isRefreshingLocal = false
    var busyAction: String?
    var lastError: String?
    var showDeleteConfirm = false
    var pendingDeleteIsRemote = true
    private var pendingDelete: [FileEntry] = []
    var deleteExplanation: String {
        let action = pendingDeleteIsRemote
            ? "Permanently delete these items and all folder contents from the handheld? This cannot be undone."
            : "Move these items and all folder contents to the Mac Trash?"
        return action + "\n\n" + pendingDelete.map(\.path).joined(separator: "\n")
    }
    var newFolderName = ""
    var showNewFolder = false
    var newFolderIsRemote = true
    var renameName = ""
    var showRename = false
    var renameIsRemote = true
    var pathsHiddenByUserdata: [String]?
    var selectedTab: AppTab = .transfer
    var clipboard: ClipboardPayload?
    var syncSettings: SyncSettings
    var syncSummary: SyncRunSummary?
    var isSyncing = false
    var syncActivity: ActivityState?
    var osUpdateSummary = ""
    var pendingOSUpdate: FirmwareOffer?
    var majorReflashTag: String?
    var showFolderAccess = false
    var showPairConfirm = false
    var agentStatus = "Pair over USB to use Wi-Fi."
    var isBusy: Bool { isSyncing || transferTask != nil || busyAction != nil }
    var connectionKind = "USB"
    var storageLayout = StorageLayout.userdataDefault
    var macFolderSettings: MacFolderSettings

    var macShortcuts: [KnulliPaths.Shortcut] {
        MacFolders.shortcuts(extras: macFolderSettings.extra, backupFolderPath: syncSettings.macFolderPath)
    }

    var deviceShortcuts: [KnulliPaths.Shortcut] {
        storageLayout.shortcuts
    }

    var activeJob: TransferJob? {
        jobs.first(where: { $0.status == .running })
    }

    var canCancelWork: Bool {
        if isSyncing { return true }
        return jobs.contains { job in
            switch job.status {
            case .queued, .running: return true
            case .succeeded, .failed: return false
            }
        }
    }

    var canPaste: Bool { clipboard != nil }

    var activity: ActivityState? {
        if let syncActivity, isSyncing {
            return syncActivity
        }
        if let job = activeJob {
            return ActivityState(
                title: job.kind == .push ? "Copying to device" : "Copying to Mac",
                detail: job.currentFile ?? job.displayName,
                fraction: job.totalBytes == nil ? nil : job.fraction,
                completed: job.filesCompleted,
                total: job.filesTotal ?? 0
            )
        }
        if let busyAction {
            return ActivityState(title: busyAction, detail: statusMessage)
        }
        return nil
    }

    var client: (any DeviceTransport)?
    private var sshSession: SshClient?
    private var baseClient: AdbClient?
    private var pollTask: Task<Void, Never>?
    private var transferTask: Task<Void, Never>?
    private var changeWatchTask: Task<Void, Never>?
    private let files = LocalFileService()
    private var trackers: [UUID: TransferProgressTracker] = [:]
    private var lastTransportId: String?
    private var checkingConnection = false
    private var lastNetworkSearch = Date.distantPast
    private var watchInitialized = false
    private var lastLocalFingerprint = ""
    private var lastRemoteFingerprint = ""

    private let persistsSettings: Bool

    init(persistsSettings: Bool = true) {
        self.persistsSettings = persistsSettings
        licenseAccepted = persistsSettings && LicenseAcceptance.isAccepted()
        pathsHiddenByUserdata = persistsSettings ? HiddenSelectionStore.load() : nil
        syncSettings = persistsSettings ? SyncSettingsStore.load() : SyncSettings()
        macFolderSettings = persistsSettings ? MacFolderStore.load() : MacFolderSettings()
        localPath = LocalFileService().homeDirectory()
        normalizeUserdataSelection()
        if !licenseAccepted {
            statusMessage = "Accept the license to use the app."
        }
    }

    func acceptLicense() {
        do {
            try LicenseAcceptance.accept()
            licenseAccepted = true
            Task { await start() }
        } catch {
            lastError = error.localizedDescription
        }
    }

    func declineLicense() {
        licenseAccepted = false
        NSApp.terminate(nil)
    }

    func start(force: Bool = false) async {
        guard licenseAccepted else {
            statusMessage = "Accept the license to use the app."
            return
        }
        guard !isBusy, !checkingConnection, force || pollTask == nil else { return }
        pollTask?.cancel()
        pollTask = nil
        changeWatchTask?.cancel()
        resetConnection()
        phase = .starting
        statusMessage = "Looking for ADB…"
        do {
            guard let location = try PlatformTools().locateExisting() else {
                phase = .needsTools
                statusMessage = "Install Android SDK Platform-Tools, then click Retry."
                return
            }
            let adb = AdbClient(adbURL: location.adbURL, listTimeout: 6)
            try await adb.startServer()
            baseClient = adb
            phase = .waitingForDevice
            statusMessage = "Waiting for RG34XX over USB…"
            if hasPairing { agentStatus = "Paired over USB" }
            startPolling()
            refreshLocal()
        } catch {
            phase = .failed(error.localizedDescription)
            statusMessage = error.localizedDescription
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
        changeWatchTask?.cancel()
        changeWatchTask = nil
    }

    func goLocal(to url: URL) {
        localPath = url
        localSelection.removeAll()
        refreshLocal()
    }

    func goRemote(to path: String) {
        remotePath = RemotePath.normalize(path)
        remoteSelection.removeAll()
        Task { await refreshRemote() }
    }

    func goLocalUp() {
        goLocal(to: localPath.deletingLastPathComponent())
    }

    func goRemoteUp() {
        goRemote(to: RemotePath.parent(of: remotePath))
    }

    func refreshLocal() {
        let path = localPath
        let files = self.files
        isRefreshingLocal = true
        Task.detached(priority: .userInitiated) {
            let result = Result { try files.list(path: path) }
            await MainActor.run { [weak self] in
                guard let self, self.localPath == path else { return }
                self.isRefreshingLocal = false
                switch result {
                case let .success(entries):
                    self.localEntries = entries
                case let .failure(error):
                    self.lastError = error.localizedDescription
                    self.localEntries = []
                }
            }
        }
    }

    func refreshRemote() async {
        guard let adb = client else { return }
        let path = remotePath
        isRefreshingRemote = true
        defer { isRefreshingRemote = false }
        do {
            let result = try await adb.list(path: path)
            guard path == remotePath, client?.terminalCommand == adb.terminalCommand else { return }
            remoteEntries = result
        } catch {
            guard path == remotePath, client?.terminalCommand == adb.terminalCommand else { return }
            lastError = error.localizedDescription
            remoteEntries = []
        }
    }

    func chooseLocalFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = localPath
        panel.prompt = "Open"
        if panel.runModal() == .OK, let url = panel.url {
            goLocal(to: url)
        }
    }

    func revealLocalInFinder() {
        NSWorkspace.shared.open(localPath)
    }

    func pushSelected() async {
        let selected = localEntries.filter { localSelection.contains($0.path) }
        guard !selected.isEmpty else { return }
        enqueue(kind: .push, items: selected.map { URL(fileURLWithPath: $0.path) }, destination: remotePath)
    }

    func pushDropped(urls: [URL], destination: String? = nil) {
        enqueue(kind: .push, items: urls, destination: destination ?? remotePath)
    }

    func pullDropped(paths: [String], destination: URL? = nil) {
        let dest = destination ?? localPath
        let items = remoteEntries.filter { paths.contains($0.path) }
        guard items.count == paths.count else { return }
        enqueuePull(items: items, destination: dest)
    }

    func pullSelected() async {
        let selected = remoteEntries.filter { remoteSelection.contains($0.path) }
        guard !selected.isEmpty else { return }
        enqueuePull(items: selected, destination: localPath)
    }

    func requestDeleteRemote() {
        guard !isBusy else { return }
        pendingDelete = remoteEntries.filter { remoteSelection.contains($0.path) }
        guard !pendingDelete.isEmpty else { return }
        guard pendingDelete.allSatisfy({ storageLayout.allowsMutation($0.path) && !$0.isSymlink }) else {
            lastError = "Only items inside the active user storage can be deleted. Links and storage roots are protected."
            return
        }
        pendingDeleteIsRemote = true
        showDeleteConfirm = true
    }

    func requestDeleteLocal() {
        guard !isBusy else { return }
        pendingDelete = localEntries.filter { localSelection.contains($0.path) }
        guard !pendingDelete.isEmpty else { return }
        pendingDeleteIsRemote = false
        showDeleteConfirm = true
    }

    func confirmDelete() async {
        showDeleteConfirm = false
        guard !isBusy else { return }
        defer { pendingDelete = [] }
        if pendingDeleteIsRemote {
            await deleteRemoteSelection()
        } else {
            deleteLocalSelection()
        }
    }

    func promptNewFolder(remote: Bool) {
        newFolderIsRemote = remote
        newFolderName = ""
        showNewFolder = true
    }

    func createFolder() async {
        let name = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        showNewFolder = false
        guard !isBusy else { return }
        if let problem = FileNameRules.problem(with: name) {
            lastError = problem
            return
        }
        if newFolderIsRemote {
            guard let adb = client else { return }
            busyAction = "Creating folder…"
            defer { busyAction = nil }
            let path = RemotePath.join(remotePath, name)
            do {
                guard storageLayout.allowsMutation(path) else { throw ConnectorError.protectedPath(path) }
                try await adb.mkdir(path: path)
                await refreshRemote()
            } catch {
                lastError = error.localizedDescription
            }
        } else {
            do {
                try files.mkdir(at: localPath.appendingPathComponent(name))
                refreshLocal()
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    private func renameLocal(to name: String) {
        guard localSelection.count == 1, let path = localSelection.first else { return }
        let url = URL(fileURLWithPath: path)
        do {
            try files.rename(at: url, to: name)
            let destination = url.deletingLastPathComponent().appendingPathComponent(name)
            localSelection = [destination.path]
            refreshLocal()
        } catch let error as CocoaError where error.code == .fileWriteFileExists {
            lastError = "That name is already used."
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func renameRemote(to name: String) async {
        guard remoteSelection.count == 1, let path = remoteSelection.first else { return }
        let normalized = RemotePath.normalize(path)
        if !storageLayout.allowsMutation(normalized) {
            lastError = "That folder can't be renamed."
            return
        }
        let destination = RemotePath.join(RemotePath.parent(of: path), name)
        if destination == RemotePath.normalize(path) { return }
        guard let client else { return }
        busyAction = "Renaming…"
        defer { busyAction = nil }
        do {
            let exists = try await client.shell(RemoteFileProbe.existsCommand(for: destination), timeout: 8)
            if RemoteFileProbe.isPresent(exists.stdout) {
                lastError = "That name is already used."
                return
            }
            try await client.moveRemote(from: path, to: destination)
            remoteSelection = [destination]
            await refreshRemote()
        } catch {
            if WorkCancel.shared.matches(error) { return }
            lastError = error.localizedDescription
        }
    }

    func openAdbShell() {
        guard let command = client?.terminalCommand else { return }
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = """
        tell application "Terminal"
            activate
            do script "\(escaped)"
        end tell
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        try? process.run()
    }

    private func deleteRemoteSelection() async {
        guard let adb = client else { return }
        busyAction = "Deleting on device…"
        defer { busyAction = nil }
        let selected = pendingDelete
        guard selected.allSatisfy({ remoteEntries.contains($0) && storageLayout.allowsMutation($0.path) }) else { return }
        for entry in selected {
            do {
                try await adb.remove(path: entry.path, directory: entry.isDirectory)
            } catch {
                lastError = error.localizedDescription
            }
        }
        remoteSelection.removeAll()
        await refreshRemote()
        await refreshDeviceInfo()
    }

    private func deleteLocalSelection() {
        let selected = pendingDelete
        guard selected.allSatisfy(localEntries.contains) else { return }
        for entry in selected {
            do {
                try files.trash(at: URL(fileURLWithPath: entry.path))
            } catch {
                lastError = error.localizedDescription
            }
        }
        localSelection.removeAll()
        refreshLocal()
    }

    private func enqueue(kind: TransferKind, items: [URL], destination: String) {
        guard phase == .connected, !isSyncing, busyAction == nil || transferTask != nil else { return }
        for url in items {
            let dest = RemotePath.join(destination, url.lastPathComponent)
            guard storageLayout.allowsMutation(dest), FileNameRules.problem(with: url.lastPathComponent) == nil else {
                lastError = "Choose a folder inside the active KNULLI user storage."
                continue
            }
            let inventory = files.inventory(at: url)
            jobs.append(
                TransferJob(
                    kind: kind,
                    source: url.path,
                    destination: dest,
                    totalBytes: inventory.bytes,
                    currentFile: url.lastPathComponent,
                    filesTotal: inventory.count
                )
            )
            trackers[jobs[jobs.count - 1].id] = TransferProgressTracker(
                totalBytes: inventory.bytes,
                filesTotal: inventory.count,
                fileSizes: inventory.sizes
            )
        }
        startTransferLoop()
    }

    private func enqueuePull(items: [FileEntry], destination: URL) {
        guard phase == .connected, !isSyncing, busyAction == nil || transferTask != nil else { return }
        for entry in items {
            guard !entry.isSymlink, FileNameRules.problem(with: entry.name) == nil else {
                lastError = "Cannot copy links or invalid file names."
                continue
            }
            let dest = destination.appendingPathComponent(entry.name).path
            let total = entry.isDirectory ? nil : entry.size
            let count = entry.isDirectory ? nil : 1
            jobs.append(
                TransferJob(
                    kind: .pull,
                    source: entry.path,
                    destination: dest,
                    totalBytes: total,
                    currentFile: entry.name,
                    filesTotal: count
                )
            )
            trackers[jobs[jobs.count - 1].id] = TransferProgressTracker(
                totalBytes: total ?? 0,
                filesTotal: count ?? 0,
                fileSizes: [entry.name: total ?? 0]
            )
        }
        startTransferLoop()
    }

    private func startTransferLoop() {
        guard transferTask == nil, jobs.contains(where: { $0.status == .queued }) else { return }
        WorkCancel.shared.arm()
        keepHandheldAwakeWhileUSBConnected()
        transferTask = Task { [weak self] in
            await self?.runTransfers()
            WorkCancel.shared.disarm()
            self?.transferTask = nil
            self?.releaseUSBHold()
        }
    }

    private func runTransfers() async {
        while !WorkCancel.shared.shouldStop, let index = jobs.firstIndex(where: { $0.status == .queued }) {
            guard let adb = client else {
                jobs[index].status = .failed("Not connected.")
                continue
            }
            let jobID = jobs[index].id
            defer {
                busyAction = nil
                trackers.removeValue(forKey: jobID)
            }
            jobs[index].status = .running
            jobs[index].startedAt = Date()
            let kind = jobs[index].kind
            let source = jobs[index].source
            let destination = jobs[index].destination
            busyAction = kind == .push ? "Copying to device…" : "Copying to Mac…"
            let finalPull = URL(fileURLWithPath: destination)
            let stagedPull = kind == .pull ? try? MacFolderAccess.stagingFile(named: finalPull.lastPathComponent) : nil
            if kind == .pull, stagedPull == nil {
                jobs[index].status = .failed(MacFolderAccess.deniedMessage)
                noteFolderAccessDenied()
                continue
            }
            defer { if let stagedPull { MacFolderAccess.discard(stagedPull) } }

            let sizePoll = Task.detached { [weak self] in
                guard let stagedPull else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(400))
                    guard !Task.isCancelled, let self else { return }
                    let size = LocalFileService().fileSize(at: stagedPull)
                    await self.applyObservedBytes(size, to: jobID)
                }
            }

            do {
                let summary: (files: Int, bytes: Int64)
                if kind == .push {
                    summary = try await pushFromMac(
                        adb,
                        local: URL(fileURLWithPath: source),
                        remote: destination,
                        onProgress: { [weak self] progress in
                            Task { @MainActor in
                                self?.apply(progress, to: jobID)
                            }
                        }
                    )
                } else if let stagedPull {
                    if FileManager.default.fileExists(atPath: finalPull.path) { throw CocoaError(.fileWriteFileExists) }
                    summary = try await adb.pull(
                        remote: source,
                        local: stagedPull,
                        onProgress: { [weak self] progress in
                            Task { @MainActor in
                                self?.apply(progress, to: jobID)
                            }
                        }
                    )
                    if let expected = jobs[index].totalBytes, files.fileSize(at: stagedPull) != expected {
                        throw ConnectorError.adbFailed("The download size changed. Refresh the folder and try again.")
                    }
                    guard !WorkCancel.shared.shouldStop else { throw ConnectorError.cancelled }
                    try MacFolderAccess.install(staged: stagedPull, at: finalPull)
                } else {
                    throw FolderAccessError()
                }
                sizePoll.cancel()
                if let i = jobs.firstIndex(where: { $0.id == jobID }) {
                    jobs[i].status = .succeeded
                    jobs[i].bytesTransferred = max(jobs[i].bytesTransferred, summary.bytes)
                    if let total = jobs[i].totalBytes {
                        jobs[i].bytesTransferred = max(jobs[i].bytesTransferred, total)
                    }
                    jobs[i].filesCompleted = max(jobs[i].filesCompleted, summary.files)
                    jobs[i].currentFile = jobs[i].displayName
                }
            } catch {
                sizePoll.cancel()
                if WorkCancel.shared.matches(error) {
                    if let i = jobs.firstIndex(where: { $0.id == jobID }) {
                        jobs[i].status = .failed("Cancelled.")
                    }
                    statusMessage = "Transfer cancelled."
                    lastError = nil
                    break
                }
                if MacFolderAccess.isDenied(error) {
                    if let i = jobs.firstIndex(where: { $0.id == jobID }) {
                        jobs[i].status = .failed(MacFolderAccess.deniedMessage)
                    }
                    noteFolderAccessDenied()
                } else {
                    if let i = jobs.firstIndex(where: { $0.id == jobID }) {
                        jobs[i].status = .failed(error.localizedDescription)
                    }
                    lastError = error.localizedDescription
                }
            }
            refreshLocal()
            await refreshRemote()
            await refreshDeviceInfo()
        }
    }

    private func apply(_ progress: TransferProgress, to jobID: UUID) {
        guard var tracker = trackers[jobID],
              let index = jobs.firstIndex(where: { $0.id == jobID })
        else { return }
        tracker.apply(progress)
        trackers[jobID] = tracker
        write(tracker, to: index)
    }

    private func applyObservedBytes(_ bytes: Int64, to jobID: UUID) {
        guard var tracker = trackers[jobID],
              let index = jobs.firstIndex(where: { $0.id == jobID }),
              jobs[index].status == .running
        else { return }
        tracker.applyObservedBytes(bytes)
        trackers[jobID] = tracker
        write(tracker, to: index)
    }

    private func write(_ tracker: TransferProgressTracker, to index: Int) {
        jobs[index].bytesTransferred = tracker.bytesTransferred
        jobs[index].currentFile = tracker.currentFile ?? jobs[index].currentFile
        jobs[index].filesCompleted = tracker.filesCompleted
        jobs[index].bytesPerSecond = tracker.bytesPerSecond > 1 ? tracker.bytesPerSecond : jobs[index].bytesPerSecond
        if tracker.totalBytes > 0 {
            jobs[index].totalBytes = tracker.totalBytes
        }
    }

    func copySelection(remote: Bool) {
        setClipboard(remote: remote, cut: false)
    }

    func cutSelection(remote: Bool) {
        setClipboard(remote: remote, cut: true)
    }

    func paste(remote: Bool) async {
        guard let clipboard, !isBusy else { return }
        let crossCutMessage = "Cut only works within one device. Use Copy across devices, verify the copy, then choose Delete if you want to remove the original."
        switch clipboard {
        case let .local(paths, cut):
            if remote {
                guard !cut else { lastError = crossCutMessage; return }
                pushDropped(urls: paths.map { URL(fileURLWithPath: $0) }, destination: remotePath)
            } else {
                for path in paths {
                    let source = URL(fileURLWithPath: path)
                    let dest = localPath.appendingPathComponent(source.lastPathComponent)
                    do {
                        if cut {
                            try files.moveItem(from: source, to: dest)
                        } else {
                            try files.copyItem(from: source, to: dest)
                        }
                    } catch {
                        lastError = error.localizedDescription
                    }
                }
                if cut { self.clipboard = nil }
                refreshLocal()
            }
        case let .remote(entries, cut):
            if remote {
                guard let adb = client, phase == .connected else { return }
                busyAction = cut ? "Moving on device…" : "Copying on device…"
                defer { busyAction = nil }
                let base = remotePath
                for entry in entries {
                    let dest = RemotePath.join(base, entry.name)
                    do {
                        guard storageLayout.allowsMutation(entry.path), storageLayout.allowsMutation(dest) else {
                            throw ConnectorError.protectedPath(dest)
                        }
                        if cut {
                            try await adb.moveRemote(from: entry.path, to: dest)
                        } else {
                            try await adb.copyRemote(from: entry.path, to: dest)
                        }
                    } catch {
                        lastError = error.localizedDescription
                    }
                }
                if cut { self.clipboard = nil }
                await refreshRemote()
            } else {
                guard !cut else { lastError = crossCutMessage; return }
                enqueuePull(items: entries, destination: localPath)
            }
        }
    }

    func dropLocalOnDevice(_ urls: [URL], destination: String?) {
        pushDropped(urls: urls, destination: destination ?? remotePath)
    }

    func dropRemoteOnDevice(_ paths: [String], destination: String?) {
        Task { await pasteRemotePaths(paths, to: destination ?? remotePath) }
    }

    func dropLocalOnMac(_ urls: [URL], destination: String?) {
        let folder = destination.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? localPath
        for url in urls {
            let dest = folder.appendingPathComponent(url.lastPathComponent)
            do {
                try files.copyItem(from: url, to: dest)
            } catch {
                lastError = error.localizedDescription
            }
        }
        refreshLocal()
    }

    func dropRemoteOnMac(_ paths: [String], destination: String?) {
        let folder = destination.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? localPath
        pullDropped(paths: paths, destination: folder)
    }

    func toggleSyncPath(_ path: String) {
        guard !isBusy else { return }
        let result = SyncSelection.toggle(
            path: path,
            shareRoot: storageLayout.shareRoot,
            included: syncSettings.includedDevicePaths,
            hidden: pathsHiddenByUserdata
        )
        syncSettings.includedDevicePaths = result.included
        pathsHiddenByUserdata = result.hidden
        persistSyncSettings()
        if persistsSettings { HiddenSelectionStore.save(pathsHiddenByUserdata) }
    }

    func cancelCurrentWork() {
        guard canCancelWork else { return }
        WorkCancel.shared.cancel()
        for index in jobs.indices where jobs[index].status == .queued {
            trackers.removeValue(forKey: jobs[index].id)
            jobs[index].status = .failed("Cancelled.")
        }
        statusMessage = "Cancelled."
        lastError = nil
    }

    func promptRename(remote: Bool) {
        let selection = remote ? remoteSelection : localSelection
        guard selection.count == 1, let path = selection.first else { return }
        renameName = remote ? RemotePath.fileName(of: path) : URL(fileURLWithPath: path).lastPathComponent
        renameIsRemote = remote
        showRename = true
    }

    func commitRename() async {
        guard !isBusy else { return }
        let name = renameName.trimmingCharacters(in: .whitespacesAndNewlines)
        showRename = false
        if let problem = FileNameRules.problem(with: name) {
            lastError = problem
            return
        }
        if renameIsRemote {
            await renameRemote(to: name)
        } else {
            renameLocal(to: name)
        }
    }

    var osRestoreFolderName: String {
        OSRestoreLocation.folderName(
            device: deviceInfo?.friendlyBoard ?? "KNULLI",
            version: deviceInfo?.version ?? "unknown",
            date: Date()
        )
    }

    func saveOSRestorePoint() async {
        guard !isBusy else { return }
        isSyncing = true
        WorkCancel.shared.arm()
        defer {
            WorkCancel.shared.disarm()
            releaseUSBHold()
            isSyncing = false
            busyAction = nil
            syncActivity = nil
        }
        _ = await performOSRestorePoint()
    }

    func performOSRestorePoint() async -> URL? {
        guard let backup = syncSettings.macFolderURL else {
            lastError = OSRestoreLocation.missingFolderMessage
            return nil
        }
        guard phase == .connected, connectionKind == "USB", let client else {
            lastError = "Plug in the USB cable. An OS restore point is saved over USB only."
            return nil
        }
        busyAction = "Saving OS restore point…"
        keepHandheldAwakeWhileUSBConnected()
        var createdFolder: URL?
        do {
            try MacFolderAccess.prepare(backup)
            let menu = try await client.shell(
                "curl -s -o /dev/null -w '%{http_code}' --connect-timeout 2 --max-time 2 http://127.0.0.1:1234/runningGame || true",
                timeout: 6
            )
            let code = menu.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            guard code == "201" else {
                lastError = "Exit the game first. The menu has to be open so the restore point is not taken while a game is running."
                return nil
            }
            guard let firmware = await firstExistingRemote(OSRestoreLocation.firmwareCandidates, client: client) else {
                lastError = "The OS image was not found on the boot partition."
                return nil
            }
            let existing = Set(try FileManager.default.contentsOfDirectory(atPath: backup.path))
            let folderName = OSRestoreLocation.uniqueName(osRestoreFolderName, existing: existing)
            let folder = backup.appendingPathComponent(folderName, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            createdFolder = folder
            let firmwareURL = folder.appendingPathComponent("batocera")
            let stagedFirmware = try MacFolderAccess.stagingFile(named: "batocera")
            let remoteSize = await client.remoteByteSize(path: firmware) ?? 0
            syncActivity = ActivityState(title: "Saving OS restore point", detail: "Firmware", fraction: 0)
            let watch = Task { @MainActor in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(500))
                    let size = LocalFileService().fileSize(at: stagedFirmware)
                    let fraction = remoteSize > 0 ? min(1, Double(size) / Double(remoteSize)) : nil
                    self.syncActivity = ActivityState(
                        title: "Saving OS restore point",
                        detail: "Firmware",
                        fraction: fraction
                    )
                }
            }
            defer {
                watch.cancel()
                MacFolderAccess.discard(stagedFirmware)
            }
            _ = try await client.pull(remote: firmware, local: stagedFirmware)
            guard remoteSize > 0, files.fileSize(at: stagedFirmware) == remoteSize else {
                throw ConnectorError.adbFailed("The OS backup is incomplete. Check the USB connection and free space.")
            }
            try MacFolderAccess.install(staged: stagedFirmware, at: firmwareURL)
            for copy in OSRestoreLocation.settingsCopies {
                guard let remote = await firstExistingRemote(copy.paths, client: client) else { continue }
                syncActivity = ActivityState(title: "Saving OS restore point", detail: copy.fileName, fraction: nil)
                do {
                    _ = try await pullOntoMac(client, remote: remote, local: folder.appendingPathComponent(copy.fileName))
                } catch {
                    if WorkCancel.shared.matches(error) { throw error }
                    if OSRestoreLocation.isMissingFile(error.localizedDescription) { continue }
                    throw error
                }
            }
            let note = OSRestoreLocation.readme(
                device: deviceInfo?.friendlyBoard ?? "KNULLI",
                version: deviceInfo?.version ?? "unknown",
                firmwarePath: firmware
            )
            try note.write(to: folder.appendingPathComponent("README.txt"), atomically: true, encoding: .utf8)
            statusMessage = "OS restore point saved in \(folderName)"
            createdFolder = nil
            return folder
        } catch {
            if let createdFolder {
                let incomplete = createdFolder.deletingLastPathComponent()
                    .appendingPathComponent("Incomplete " + createdFolder.lastPathComponent)
                try? FileManager.default.moveItem(at: createdFolder, to: incomplete)
                statusMessage = "Incomplete OS backup. Check the Mac folder."
            }
            if WorkCancel.shared.matches(error) {
                statusMessage = "Cancelled."
                lastError = nil
                return nil
            }
            if deviceIsAsleep(error) {
                noteHandheldAsleep()
                return nil
            }
            if MacFolderAccess.isDenied(error) {
                noteFolderAccessDenied()
                return nil
            }
            lastError = error.localizedDescription
            return nil
        }
    }

    func firstExistingRemote(_ paths: [String], client: any DeviceTransport) async -> String? {
        for path in paths {
            guard let result = try? await client.shell(RemoteFileProbe.command(for: path), timeout: 8) else { continue }
            if RemoteFileProbe.isPresent(result.stdout) {
                return path
            }
        }
        return nil
    }

    func keepHandheldAwakeWhileUSBConnected() {
        guard connectionKind == "USB", let serial = adbDevice?.serial, let adbURL = baseClient?.adbURL else { return }
        USBStayAwakeSession.shared.start(adbURL: adbURL, serial: serial)
    }

    private func releaseUSBHold() {
        guard connectionKind == "USB", adbDevice != nil else { return }
        USBStayAwakeSession.shared.stopAndRelease()
    }

    func openFolderAccessSettings() {
        for url in MacFolderAccess.settingsURLs where NSWorkspace.shared.open(url) {
            return
        }
    }

    func rememberFolderAccess(_ url: URL) {
        do {
            try MacFolderAccess.prepare(url)
            showFolderAccess = false
        } catch {
            if MacFolderAccess.isDenied(error) {
                noteFolderAccessDenied()
            }
        }
    }

    func noteFolderAccessDenied() {
        lastError = nil
        showFolderAccess = true
        statusMessage = "Allow folder access for Unofficial Knulli Connector"
    }

    func pullOntoMac(
        _ client: any DeviceTransport,
        remote: String,
        local: URL,
        replacing expected: SyncFileMeta? = nil,
        expectedSize: Int64? = nil,
        onProgress: (@Sendable (TransferProgress) -> Void)? = nil
    ) async throws -> (files: Int, bytes: Int64) {
        let staged = try MacFolderAccess.stagingFile(named: local.lastPathComponent)
        defer { MacFolderAccess.discard(staged) }
        let summary = try await client.pull(remote: remote, local: staged, onProgress: onProgress)
        guard !WorkCancel.shared.shouldStop else { throw ConnectorError.cancelled }
        if let expectedSize, files.fileSize(at: staged) != expectedSize {
            throw ConnectorError.adbFailed("The device file size changed. Sync again.")
        }
        try MacFolderAccess.install(staged: staged, at: local, replacing: expected)
        return summary
    }

    func pushFromMac(
        _ client: any DeviceTransport,
        local: URL,
        remote: String,
        replacing expected: SyncFileMeta? = nil,
        onProgress: (@Sendable (TransferProgress) -> Void)? = nil
    ) async throws -> (files: Int, bytes: Int64) {
        let staged = try await Task.detached(priority: .userInitiated) {
            try MacFolderAccess.copyForReading(local)
        }.value
        defer { MacFolderAccess.discard(staged) }
        guard !WorkCancel.shared.shouldStop else { throw ConnectorError.cancelled }
        return try await client.upload(local: staged, to: remote, replacing: expected, onProgress: onProgress)
    }

    func chooseSyncFolder() {
        guard !isBusy else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Use Folder"
        if panel.runModal() == .OK, let url = panel.url {
            syncSettings.macFolderPath = url.path
            macFolderSettings = MacFolders.adding(
                macFolderSettings,
                url: url,
                symbol: "externaldrive.badge.timemachine"
            )
            persistSyncSettings()
            persistMacFolders()
            rememberFolderAccess(url)
        }
    }

    func addMacFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Add Folder"
        if panel.runModal() == .OK, let url = panel.url {
            macFolderSettings = MacFolders.adding(macFolderSettings, url: url)
            persistMacFolders()
            rememberFolderAccess(url)
            goLocal(to: url)
        }
    }

    func removeMacFolder(_ path: String) {
        macFolderSettings = MacFolders.removing(macFolderSettings, path: path)
        persistMacFolders()
    }

    func persistSyncSettings() {
        if persistsSettings { SyncSettingsStore.save(syncSettings) }
    }

    func persistMacFolders() {
        if persistsSettings { MacFolderStore.save(macFolderSettings) }
    }

    private func abandonSyncIfCancelled(summary: SyncRunSummary, toldDeviceToStayOn: Bool) async -> Bool {
        guard WorkCancel.shared.shouldStop else { return false }
        syncSummary = summary
        statusMessage = "Sync cancelled."
        lastError = nil
        toastQueue.cancelSync()
        if toldDeviceToStayOn {
            toastQueue.endSync(copied: 0, failed: true)
            WorkCancel.shared.beginBypass()
            defer { WorkCancel.shared.endBypass() }
            await flushHandheldToast(force: true)
            await stopSyncLamp(success: false)
        }
        return true
    }

    func runSync() async {
        guard phase == .connected, !isBusy else { return }
        guard let adb = client else { return }
        guard let backup = syncSettings.macFolderURL else {
            lastError = "Choose a Mac backup folder first."
            return
        }
        isSyncing = true
        WorkCancel.shared.arm()
        busyAction = "Syncing selected folders…"
        defer {
            WorkCancel.shared.disarm()
            releaseUSBHold()
            isSyncing = false
            busyAction = nil
            syncActivity = nil
        }
        keepHandheldAwakeWhileUSBConnected()
        do {
            try MacFolderAccess.prepare(backup)
            let current = StorageResolver.resolve(probe: try await adb.captureStorageProbe())
            guard current == storageLayout else {
                throw ConnectorError.adbFailed("Storage changed. Reconnect before syncing.")
            }
        } catch {
            if MacFolderAccess.isDenied(error) { noteFolderAccessDenied() }
            else { lastError = error.localizedDescription }
            return
        }
        var toldDeviceToStayOn = false
        var summary = SyncRunSummary(skipped: 0)
        var ledger = persistsSettings ? SyncLedgerStore.load() : SyncLedger()
        let settings = syncSettings
        let folders = storageLayout.remap(settings.includedDevicePaths)
        let history = ".knulli-versions/\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString)"
        guard !folders.isEmpty, folders.allSatisfy({ folder in deviceShortcuts.contains { $0.path == folder } }),
              Set(folders.map { RemotePath.fileName(of: $0).lowercased() }).count == folders.count else {
            lastError = "Select distinct device folders from the current storage layout."
            return
        }
        for folder in folders {
            if await abandonSyncIfCancelled(summary: summary, toldDeviceToStayOn: toldDeviceToStayOn) {
                return
            }
            let folderName = RemotePath.fileName(of: folder)
            syncActivity = ActivityState(
                title: "Listing \(folderName) on the device…",
                detail: folder
            )
            do {
                let localRoot = try MacFolderAccess.child(folderName, under: backup)
                let remoteItems = try await adb.listFilesRecursive(path: folder)
                try files.mkdir(at: localRoot)
                let localItems = try await Task.detached(priority: .userInitiated) {
                    try LocalFileService().syncInventory(at: localRoot)
                }.value
                try SyncPlanner.validateInventory(remoteItems)
                try SyncPlanner.validateInventory(localItems)
                let pairs = SyncPlanner.pairs(local: localItems, remote: remoteItems)
                let pairIndex = Dictionary(uniqueKeysWithValues: pairs.map { (SyncPlanner.syncKey($0.relativePath), $0) })
                try SyncPlanner.validateInventory(pairs.compactMap { $0.local ?? $0.remote })
                let ledgerKey = backup.path + "\0" + folder
                var records = ledger.folders[ledgerKey] ?? [:]
                let plan = SyncPlanner.plan(pairs: pairs, ledger: records)
                summary.skipped += plan.skippedUnchanged
                let confirmed = await confirmSameSizeCopies(
                    actions: plan.actions,
                    pairs: pairs,
                    folder: folder,
                    folderName: folderName,
                    localRoot: localRoot,
                    adb: adb,
                    records: &records
                )
                summary.skipped += confirmed.skipped
                ledger.folders[ledgerKey] = records
                let actions = confirmed.actions.filter { action in
                    guard let pair = pairIndex[SyncPlanner.syncKey(action.relativePath)] else { return false }
                    return SyncPlanner.permitsCopy(pair, allowReplacements: settings.allowReplacements == true)
                }
                summary.held += confirmed.actions.count - actions.count
                if actions.isEmpty {
                    syncActivity = ActivityState(
                        title: "Nothing to copy in \(folderName)",
                        detail: remoteItems.isEmpty
                            ? "No files found at \(folder)"
                            : "\(summary.skipped) files already match"
                    )
                    if remoteItems.isEmpty, folder == storageLayout.savesPath || folder.hasSuffix("/saves") {
                        lastError = "No save files found at \(folder). Reconnect so the app can target the SD card KNULLI is using."
                    }
                    continue
                }
                let total = actions.count
                if !toldDeviceToStayOn {
                    toastQueue.beginSync()
                    await flushHandheldToast(force: true)
                    await startSyncLamp()
                    toldDeviceToStayOn = true
                }
                for (index, action) in actions.enumerated() {
                    if await abandonSyncIfCancelled(summary: summary, toldDeviceToStayOn: toldDeviceToStayOn) {
                        return
                    }
                    if action.relativePath.hasPrefix("/")
                        || action.relativePath.split(separator: "/").contains("..")
                        || RemotePath.echoesContainer(action.relativePath, containerName: folderName) {
                        summary.skipped += 1
                        continue
                    }
                    let remotePath = RemotePath.join(folder, action.relativePath)
                    let name = RemotePath.fileName(of: action.relativePath)
                    let direction = action.direction == .toMac ? "Mac" : "device"
                    let step = index + 1
                    if step == 1 || step == total || step.isMultiple(of: 8) {
                        await flushHandheldToast()
                    }
                    syncActivity = ActivityState(
                        title: "Syncing \(folderName)",
                        detail: "Copying \(name) → \(direction)",
                        fraction: Double(index) / Double(total),
                        completed: index,
                        total: total
                    )
                    let key = SyncPlanner.syncKey(action.relativePath)
                    guard let pair = pairIndex[key], storageLayout.allowsMutation(remotePath) else {
                        summary.failed += 1
                        lastError = "The target is outside active storage."
                        break
                    }
                    do {
                        let localURL = try MacFolderAccess.child(action.relativePath, under: localRoot)
                        if let local = pair.local {
                            try MacFolderAccess.verify(localURL, matches: local)
                        }
                        if let remote = pair.remote, pair.local != nil {
                            let previous = try MacFolderAccess.child("\(history)/\(folderName)/\(action.relativePath)", under: backup)
                            try files.mkdir(at: previous.deletingLastPathComponent())
                            try await adb.checkDestination(remotePath, replacing: remote)
                            if action.direction == .toMac {
                                try files.copyItem(from: localURL, to: previous)
                            } else {
                                _ = try await pullOntoMac(adb, remote: remotePath, local: previous, expectedSize: remote.size)
                                files.setModificationDate(remote.modified, at: previous)
                            }
                        }
                        switch action.direction {
                        case .toMac:
                            if action.reason == .remoteNewer, await !isRemoteFileStable(adb: adb, path: remotePath) {
                                summary.held += 1
                                continue
                            }
                            _ = try await pullOntoMac(adb, remote: remotePath, local: localURL,
                                                       replacing: pair.local, expectedSize: action.bytes)
                            if let remoteModified = pair.remote?.modified {
                                files.setModificationDate(remoteModified, at: localURL)
                            }
                            summary.copiedToMac += 1
                        case .toDevice:
                            if let local = pair.local { try MacFolderAccess.verify(localURL, matches: local) }
                            _ = try await pushFromMac(adb, local: localURL, remote: remotePath, replacing: pair.remote)
                            summary.copiedToDevice += 1
                        }
                        // Pre-transfer metadata is stale. Only cache pairs confirmed equal by content.
                        records.removeValue(forKey: key)
                    } catch {
                        if await abandonSyncIfCancelled(summary: summary, toldDeviceToStayOn: toldDeviceToStayOn) {
                            return
                        }
                        if deviceIsAsleep(error) {
                            toastQueue.cancelSync()
                            await stopSyncLamp(success: false)
                            noteHandheldAsleep()
                            return
                        }
                        if MacFolderAccess.isDenied(error) {
                            toastQueue.endSync(copied: summary.copiedToMac + summary.copiedToDevice, failed: true)
                            await flushHandheldToast(force: true)
                            await stopSyncLamp(success: false)
                            noteFolderAccessDenied()
                            return
                        }
                        summary.failed += 1
                        lastError = error.localizedDescription
                    }
                }
                ledger.folders[ledgerKey] = records
            } catch {
                if await abandonSyncIfCancelled(summary: summary, toldDeviceToStayOn: toldDeviceToStayOn) {
                    return
                }
                if deviceIsAsleep(error) {
                    toastQueue.cancelSync()
                    await stopSyncLamp(success: false)
                    noteHandheldAsleep()
                    return
                }
                summary.failed += 1
                lastError = error.localizedDescription
            }
        }
        if await abandonSyncIfCancelled(summary: summary, toldDeviceToStayOn: toldDeviceToStayOn) { return }
        if persistsSettings { SyncLedgerStore.save(ledger) }
        syncSummary = summary
        persistSyncSettings()
        refreshLocal()
        await refreshRemote()
        if toldDeviceToStayOn {
            let copied = summary.copiedToMac + summary.copiedToDevice
            toastQueue.endSync(copied: copied, failed: summary.failed > 0 || summary.held > 0)
            await flushHandheldToast(force: true)
            await stopSyncLamp(success: summary.failed == 0 && summary.held == 0)
        }
    }

    private var toastQueue = DeviceAgent.HandheldToastQueue()
    private var lastToastFlush = Date.distantPast
    private var syncLampOn = false

    private func startSyncLamp() async {
        guard !syncLampOn, let client else { return }
        syncLampOn = true
        _ = try? await client.shell(DeviceAgent.ledCommand(.working), timeout: 4)
    }

    private func stopSyncLamp(success: Bool) async {
        guard syncLampOn, let client else { return }
        syncLampOn = false
        let lamp: DeviceAgent.SyncLamp = success ? .finished : .restore
        _ = try? await client.shell(DeviceAgent.ledCommand(lamp), timeout: success ? 6 : 3)
    }

    private func flushHandheldToast(force: Bool = false) async {
        guard let client, let message = toastQueue.pendingMessage(), toastQueue.shouldPost() else { return }
        if !force, Date().timeIntervalSince(lastToastFlush) < 3 { return }
        lastToastFlush = Date()
        let result = try? await client.shell(DeviceAgent.toastCommand(message: message), timeout: 4)
        if result?.stdout.contains("shown") == true {
            toastQueue.markPosted()
        }
    }

    private func confirmSameSizeCopies(
        actions: [SyncAction],
        pairs: [SyncPair],
        folder: String,
        folderName: String,
        localRoot: URL,
        adb: any DeviceTransport,
        records: inout [String: SyncLedgerEntry]
    ) async -> (actions: [SyncAction], skipped: Int) {
        let pairByKey = Dictionary(pairs.map { (SyncPlanner.syncKey($0.relativePath), $0) }, uniquingKeysWith: { _, latest in latest })
        let suspects = actions.filter { action in
            guard let pair = pairByKey[SyncPlanner.syncKey(action.relativePath)] else { return false }
            return SyncPlanner.sameSizeClockMismatch(pair)
        }
        guard !suspects.isEmpty else { return (actions, 0) }
        syncActivity = ActivityState(
            title: "Checking \(folderName)",
            detail: "Comparing \(suspects.count) same-size files so unchanged saves are skipped"
        )
        let remoteHashes = (try? await adb.checksums(path: folder)) ?? [:]
        guard !remoteHashes.isEmpty else { return (actions, 0) }
        var skipKeys = Set<String>()
        var skipped = 0
        for action in suspects {
            let key = SyncPlanner.syncKey(action.relativePath)
            guard let pair = pairByKey[key], let local = pair.local, let remote = pair.remote else { continue }
            guard let remoteHash = remoteHashes[key] else { continue }
            guard let localURL = try? MacFolderAccess.child(pair.relativePath, under: localRoot) else { continue }
            guard let localHash = files.md5(at: localURL), localHash == remoteHash else { continue }
            records[key] = SyncLedgerEntry(local: local, remote: remote)
            skipKeys.insert(key)
            skipped += 1
        }
        let kept = actions.filter { !skipKeys.contains(SyncPlanner.syncKey($0.relativePath)) }
        return (kept, skipped)
    }

    private var hasPairing: Bool {
        guard syncSettings.agentInstalled, let pin = try? SshIdentity.knownHostsURL() else { return false }
        return FileManager.default.fileExists(atPath: pin.path)
    }

    func pairOverUSB() async {
        guard !isBusy, phase == .connected, connectionKind == "USB",
              let adb = client as? AdbClient, let serial = adb.serial else { return }
        busyAction = "Pairing over USB…"
        defer { busyAction = nil }
        do {
            try await adb.verifyHandheld()
            guard let ip = DeviceAgent.chooseLanIP(device: await adb.interfaceAddresses(), mac: HostNetwork.interfaces()) else {
                throw ConnectorError.adbFailed("Put both devices on the same Wi-Fi network, enable SSH, and pair again.")
            }
            let output = try await adb.checkedShell(SshIdentity.hostKeyCommand, timeout: 10)
            let hostKey = try SshIdentity.publicKey(in: output)
            let command = try SshIdentity.authorizeCommand(publicKey: SshIdentity.publicKeyLine())
            _ = try await adb.checkedShell(command, timeout: 12)
            try Data("knulli-usb-paired \(hostKey)\n".utf8).write(to: SshIdentity.knownHostsURL(), options: .atomic)
            syncSettings.agentInstalled = true
            syncSettings.lastDeviceIP = ip
            syncSettings.lastSerial = serial
            persistSyncSettings()
            let ssh = try SshClient(host: ip)
            guard await ssh.canUseKey() else {
                throw ConnectorError.adbFailed("Key saved, but SSH did not accept it. Check SSH service and key permissions. USB is still available.")
            }
            agentStatus = "Paired · \(ip)"
            statusMessage = "Wi-Fi verified. Unplug USB and choose Remote."
        } catch {
            lastError = error.localizedDescription
            agentStatus = "Wi-Fi pairing could not be verified."
        }
    }

    func connectRemote() async {
        guard licenseAccepted, !isBusy, !checkingConnection, phase != .starting else { return }
        guard phase != .connected else {
            statusMessage = "Already connected over \(connectionKind)."
            return
        }
        guard hasPairing, let ip = syncSettings.lastDeviceIP, Self.ipIsOnThisMacNetwork(ip) else {
            lastError = "Connect via USB first. Choose Pair over USB in Backup / Sync while both devices are on the same Wi-Fi."
            return
        }
        checkingConnection = true
        defer { checkingConnection = false }
        await connectSSH(ip, manual: true)
    }

    private func connectSSH(_ ip: String, manual: Bool) async {
        guard hasPairing, Self.ipIsOnThisMacNetwork(ip) else { return }
        statusMessage = "Checking the paired handheld…"
        do {
            let ssh = try SshClient(host: ip)
            try await ssh.verifyConnection()
            guard !Task.isCancelled, !isBusy, manual || syncSettings.preferNetwork else { return }
            try await bind(ssh, device: nil)
            sshSession = ssh
        } catch {
            statusMessage = "Wi-Fi unavailable. Check SSH or pair again over USB."
            if manual { lastError = statusMessage }
        }
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.pollOnce()
                try? await Task.sleep(for: .seconds(2))
            }
        }
        startChangeWatch()
    }

    private func startChangeWatch() {
        changeWatchTask?.cancel()
        changeWatchTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(8))
                await self?.watchForSyncChanges()
            }
        }
    }

    private func resetConnection() {
        USBStayAwakeSession.shared.stopLocal()
        phase = .waitingForDevice
        client = nil
        sshSession = nil
        adbDevice = nil
        lastTransportId = nil
        remoteEntries = []
        remoteSelection.removeAll()
        if case .remote = clipboard { clipboard = nil }
        deviceInfo = nil
        pendingOSUpdate = nil
        majorReflashTag = nil
        osUpdateSummary = ""
        watchInitialized = false
        showDeleteConfirm = false
        pendingDelete = []
        showPairConfirm = false
        showRename = false
        showNewFolder = false
    }

    private func pollOnce() async {
        guard !checkingConnection, !isBusy, let base = baseClient else { return }
        checkingConnection = true
        defer { checkingConnection = false }
        if phase == .connected { await flushHandheldToast() }
        do {
            let devices = try await base.devices()
            guard !Task.isCancelled, !isBusy else { return }
            let candidates = devices.filter { !$0.isNetwork && $0.isReady && AdbDevice.isLikelyKnulli(product: $0.product, model: $0.model) }
            if candidates.count > 1 {
                resetConnection()
                statusMessage = "Connect only one KNULLI handheld at a time."
                return
            }
            if let ready = candidates.first {
                if phase == .connected, adbDevice?.serial == ready.serial, lastTransportId == ready.transportId { return }
                resetConnection()
                let usb = base.targeting(serial: ready.serial)
                try await usb.verifyHandheld()
                try await bind(usb, device: ready)
                return
            }
            if let sshSession, await sshSession.canUseKey() { return }
            guard !Task.isCancelled, !isBusy else { return }
            if client != nil { resetConnection() }
            statusMessage = "Waiting for the handheld"
            if syncSettings.preferNetwork, let ip = syncSettings.lastDeviceIP,
               Date().timeIntervalSince(lastNetworkSearch) > 10 {
                lastNetworkSearch = Date()
                await connectSSH(ip, manual: false)
            }
        } catch {
            guard !isBusy, !Task.isCancelled else { return }
            resetConnection()
            statusMessage = "Could not verify a KNULLI handheld. Check USB Mode and reconnect."
        }
    }

    private func bind(_ transport: any DeviceTransport, device: AdbDevice?) async throws {
        let probe = try await transport.captureStorageProbe()
        let layout = StorageResolver.resolve(probe: probe)
        guard !Task.isCancelled, !isBusy else { throw CancellationError() }
        resetConnection()
        client = transport
        adbDevice = device
        lastTransportId = device?.transportId
        storageLayout = layout
        connectionKind = device == nil ? "Wi-Fi" : "USB"
        remotePath = layout.shareRoot
        applyStorageLayout()
        await refreshDeviceInfo()
        await refreshRemote()
        phase = .connected
        if syncSettings.trigger == .onConnect, syncSettings.macFolderURL != nil {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(1.5))
                guard let self, self.client?.terminalCommand == transport.terminalCommand,
                      self.syncSettings.trigger == .onConnect else { return }
                await self.runSync()
            }
        }
    }

    func noteHandheldAsleep() {
        resetConnection()
        statusMessage = "Handheld disconnected or asleep."
    }

    func deviceIsAsleep(_ error: Error) -> Bool {
        AdbLink.isDeviceMissing(error.localizedDescription)
    }

    private func applyStorageLayout() {
        remotePath = storageLayout.relocate(remotePath)
        let remapped = storageLayout.remap(syncSettings.includedDevicePaths)
        if remapped != syncSettings.includedDevicePaths {
            syncSettings.includedDevicePaths = remapped
            persistSyncSettings()
        }
        if let hidden = pathsHiddenByUserdata {
            let remappedHidden = storageLayout.remap(hidden)
            if remappedHidden != hidden {
                pathsHiddenByUserdata = remappedHidden
                if persistsSettings { HiddenSelectionStore.save(remappedHidden) }
            }
        }
        normalizeUserdataSelection()
        statusMessage = "Connected · \(storageLayout.cardKind) · \(storageLayout.label)"
    }

    private func normalizeUserdataSelection() {
        let share = RemotePath.normalize(storageLayout.shareRoot)
        let included = syncSettings.includedDevicePaths
        let hasShare = included.contains { RemotePath.normalize($0) == share }
        let others = included.filter { RemotePath.normalize($0) != share }
        guard hasShare, !others.isEmpty, pathsHiddenByUserdata == nil else { return }
        pathsHiddenByUserdata = others
        syncSettings.includedDevicePaths = [share]
        persistSyncSettings()
        if persistsSettings { HiddenSelectionStore.save(pathsHiddenByUserdata) }
    }

    private func refreshDeviceInfo() async {
        guard let adb = client else { return }
        var info = try? await adb.probe()
        if let disk = try? await adb.diskUsage(path: storageLayout.shareRoot) {
            if let current = info {
                info = DeviceInfo(
                    serial: current.serial,
                    board: current.board,
                    version: current.version,
                    hostname: current.hostname,
                    disk: disk
                )
            }
        }
        deviceInfo = info
        if let info = deviceInfo {
            statusMessage = "Connected · \(info.summary) · \(storageLayout.cardKind) · \(connectionKind)"
        }
    }

    private func watchForSyncChanges() async {
        guard syncSettings.trigger == .onChange, phase == .connected, !isBusy else { return }
        let localPrint = syncSettings.includedDevicePaths
            .compactMap { syncSettings.localRoot(for: $0) }
            .flatMap { (try? files.syncInventory(at: $0)) ?? [] }
            .map { "\($0.relativePath):\($0.size):\($0.modified.timeIntervalSince1970)" }
            .sorted()
            .joined(separator: "|")
        var remotePrint = lastRemoteFingerprint
        if let adb = client {
            var parts: [String] = []
            for folder in storageLayout.remap(syncSettings.includedDevicePaths) {
                do {
                    let items = try await adb.listFilesRecursive(path: folder)
                    parts.append(contentsOf: items.map { "\($0.relativePath):\($0.size):\($0.modified.timeIntervalSince1970)" })
                } catch {
                    if deviceIsAsleep(error) {
                        noteHandheldAsleep()
                    }
                    return
                }
            }
            remotePrint = parts.sorted().joined(separator: "|")
        }
        guard !isBusy, syncSettings.trigger == .onChange, phase == .connected else { return }
        if !watchInitialized {
            watchInitialized = true
            lastLocalFingerprint = localPrint
            lastRemoteFingerprint = remotePrint
            return
        }
        if localPrint != lastLocalFingerprint || remotePrint != lastRemoteFingerprint {
            lastLocalFingerprint = localPrint
            lastRemoteFingerprint = remotePrint
            await runSync()
        }
    }

    private func setClipboard(remote: Bool, cut: Bool) {
        if remote {
            let selected = remoteEntries.filter { remoteSelection.contains($0.path) }
            clipboard = .remote(entries: selected, cut: cut)
        } else {
            clipboard = .local(paths: Array(localSelection), cut: cut)
            if !cut {
                let urls = localSelection.map { URL(fileURLWithPath: $0) as NSURL }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects(urls)
            }
        }
    }

    private func pasteRemotePaths(_ paths: [String], to destination: String) async {
        guard let adb = client, !isBusy else { return }
        busyAction = "Copying on device…"
        defer { busyAction = nil }
        for path in paths {
            guard remoteEntries.contains(where: { $0.path == path }), storageLayout.allowsMutation(path) else { continue }
            let dest = RemotePath.join(destination, RemotePath.fileName(of: path))
            do {
                guard storageLayout.allowsMutation(dest) else { throw ConnectorError.protectedPath(dest) }
                try await adb.copyRemote(from: path, to: dest)
            } catch {
                lastError = error.localizedDescription
            }
        }
        await refreshRemote()
    }

    private func isRemoteFileStable(adb: any DeviceTransport, path: String) async -> Bool {
        let first = await adb.remoteByteSize(path: path)
        try? await Task.sleep(for: .seconds(2))
        let second = await adb.remoteByteSize(path: path)
        return first != nil && first == second
    }

    private static func ipIsOnThisMacNetwork(_ ip: String) -> Bool {
        guard DeviceAgent.isIPv4(ip) else { return false }
        let device = InterfaceAddress(name: "wlan0", address: ip, prefix: 32)
        return HostNetwork.interfaces().contains { DeviceAgent.isUsefulInterface($0) && $0.address != ip && DeviceAgent.sharesSubnet(device, $0) }
    }

}
