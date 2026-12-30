import Foundation
import KnulliCore

@main
enum ModelTests {
    @MainActor
    static func main() async throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: temp) }

        let model = AppModel(persistsSettings: false)
        model.phase = .connected
        model.licenseAccepted = true
        model.localPath = temp
        model.remotePath = "/userdata/saves"
        let testPath = "/userdata/saves/test.srm"
        let remote = FileEntry(name: "test.srm", path: testPath, isDirectory: false, size: 6)
        model.remoteEntries = [remote]
        let local = temp.appendingPathComponent("test.srm")
        try Data("local".utf8).write(to: local)

        let runner = MockProcessRunner { _, args in
            if args.first == "pull" {
                precondition(args[1] == testPath)
                try Data("device".utf8).write(to: URL(fileURLWithPath: args[2]))
                return ProcessResult(exitCode: 0, stdout: "1 file pulled", stderr: "")
            }
            precondition(args.first == "shell", "unexpected write or device access")
            let cmd = args.last!
            precondition(!cmd.contains("rm -r") && !cmd.contains("rm --"), "unexpected deletion")
            var output = ""
            if cmd.contains("===CANDIDATES===") {
                output = "===BOOT===\nsharedevice=INTERNAL\n===CANDIDATES===\nCAND|/userdata| saves+ roms+\n"
            } else if cmd.contains("stat -c '%Y %s %n'") {
                output = "1700000000 6 \(testPath)\n"
            } else if cmd.contains("stat -c %s") {
                output = "6\n"
            }
            if let marker = cmd.range(of: #"KNUL_OK_[A-F0-9-]+"#, options: .regularExpression) {
                output += "\n" + cmd[marker] + "\n"
            }
            return ProcessResult(exitCode: 0, stdout: output, stderr: "")
        }
        model.client = AdbClient(adbURL: temp.appendingPathComponent("fake-adb"), runner: runner)
        model.clipboard = .local(paths: [local.path], cut: true)
        await model.paste(remote: true)
        precondition(model.jobs.isEmpty && FileManager.default.fileExists(atPath: local.path))
        model.clipboard = .remote(entries: [remote], cut: true)
        await model.paste(remote: false)
        precondition(model.jobs.isEmpty && model.lastError != nil)
        print("ok   cross-device Cut preserves both sources")

        model.remoteSelection = [testPath]
        model.requestDeleteRemote()
        precondition(model.showDeleteConfirm && model.deleteExplanation.contains(testPath))
        model.showDeleteConfirm = false
        model.remoteEntries = [FileEntry(name: "userdata", path: "/userdata", isDirectory: true)]
        model.remoteSelection = ["/userdata"]
        model.requestDeleteRemote()
        precondition(!model.showDeleteConfirm)
        print("ok   Delete confirms exact item and blocks share root")

        model.lastError = nil
        model.syncSettings = SyncSettings(macFolderPath: temp.path)
        await model.runSync()
        let save = temp.appendingPathComponent("saves/test.srm")
        let downloaded = try Data(contentsOf: save)
        precondition(downloaded == Data("device".utf8) && model.syncSummary?.copiedToMac == 1)
        print("ok   first backup installs staged download")
        await model.runSync()
        precondition(model.syncSummary?.skipped == 1 && model.syncSummary?.failed == 0)
        print("ok   second backup skips unchanged save")
        try Data("old".utf8).write(to: save)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1600000000)], ofItemAtPath: save.path)
        await model.runSync()
        let held = try Data(contentsOf: save)
        precondition(held == Data("old".utf8) && model.syncSummary?.held == 1)
        print("ok   unapproved replacement held")
        model.syncSettings.allowReplacements = true
        await model.runSync()
        let replaced = try Data(contentsOf: save)
        precondition(replaced == downloaded && model.syncSummary?.copiedToMac == 1)
        let history = temp.appendingPathComponent(".knulli-versions")
        let runs = try FileManager.default.contentsOfDirectory(at: history, includingPropertiesForKeys: nil)
        let previous = try Data(contentsOf: runs[0].appendingPathComponent("saves/test.srm"))
        precondition(previous == held)
        print("ok   approved replacement preserves the old copy in history")
    }
}
