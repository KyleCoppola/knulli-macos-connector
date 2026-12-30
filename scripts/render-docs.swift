import AppKit
import SwiftUI
import KnulliCore

// Render only SwiftUI content from a synthetic model. No desktop capture or file inventory.
@main @MainActor
struct DocumentationViews {
    static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.appearance = NSAppearance(named: .darkAqua)
        let model = AppModel(persistsSettings: false)
        model.phase = .connected
        model.localPath = URL(fileURLWithPath: "/Volumes/Example/Backups/saves")
        model.syncSettings.macFolderPath = "/Volumes/Example/Backups"
        model.remotePath = KnulliPaths.saves
        model.deviceInfo = DeviceInfo(serial: "DEMO", board: "rg34xx", version: "Gladiator II",
                                      disk: DiskUsage(filesystem: "demo", sizeBytes: 64_000_000_000, usedBytes: 24_000_000_000,
                                                      availableBytes: 40_000_000_000, capacityPercent: 38, mountPoint: "/userdata"))
        model.statusMessage = "Connected · RG34XX · Gladiator II · Single SD card · USB"
        func folders(_ names: [String], in root: String) -> [FileEntry] {
            names.enumerated().map { index, name in
                FileEntry(name: name, path: root + "/" + name, isDirectory: true,
                          modified: Date(timeIntervalSince1970: 1_735_732_800 + Double(index) * 3600))
            }
        }
        model.localEntries = folders(["gb", "gbc", "nes", "snes"], in: model.localPath.path)
        model.remoteEntries = folders(["gb", "gba", "gbc", "nes", "snes"], in: model.remotePath)
        model.remoteSelection = [model.remotePath + "/gba"]
        precondition(model.client == nil && !model.licenseAccepted && model.syncSettings.lastDeviceIP == nil)
        try render(ConnectorWorkspace(model: model), name: "transfer", width: 1280, height: 720)
        model.selectedTab = .sync
        try render(ConnectorWorkspace(model: model), name: "sync", width: 1280, height: 800)

        let topics = HelpTopic.topics
        precondition(Set(topics.map(\.id)).count == 8 && topics.count == 8)
        for (word, id) in [("wifi", "wifi"), ("ADB", "usb"), ("saves", "backup"), (".knulli-versions", "recovery"),
                           ("delete", "transfer"), ("OS restore", "os"), ("denied", "trouble"), ("license", "about"),
                           ("GitHub Issues", "about"), ("feature request", "trouble"), ("feedback", "trouble")] {
            precondition(topics.contains { $0.id == id && $0.matches(word) })
        }
        precondition(!topics.contains { $0.matches("xyzxyz") })
        precondition(ConnectorHelp.repository(nil) == nil)
        precondition(ConnectorHelp.repository("https://github.com/example/example") != nil)
        precondition(ConnectorHelp.repository("https://github.com/example/example?private=1") == nil)
        precondition(ConnectorHelp.repository("https://example.com/example/example") == nil)
        precondition(ConnectorHelp.issues(nil) == nil)
        precondition(ConnectorHelp.issues("https://github.com/example/example")?.absoluteString ==
                     "https://github.com/example/example/issues")
        precondition(ConnectorHelp.issues("https://github.com/example/example?data=private") == nil)
        precondition(ConnectorHelp.issues("https://github.com/example/example/issues/new") == nil)
        precondition(!BundledLicense.text.isEmpty)
        for topic in topics {
            try render(ConnectorHelp(initialTopic: topic.id), name: "help-" + topic.id, width: 900, height: 650)
        }
        print("Verified help search, license and eight topic views. Rendered transfer and sync with synthetic data.")
    }

    static func render<V: View>(_ content: V, name: String, width: CGFloat, height: CGFloat) throws {
        let bounds = NSRect(x: 0, y: 0, width: width, height: height)
        let host = NSHostingView(rootView: content.frame(width: width, height: height).knulliChrome())
        let window = NSWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        host.layoutSubtreeIfNeeded()
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width) * 2, pixelsHigh: Int(height) * 2,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = bounds.size
        host.cacheDisplay(in: bounds, to: rep)
        let output = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(name + ".png")
        guard let png = rep.representation(using: .png, properties: [:]), png.count > 30_000 else {
            throw CocoaError(.fileWriteUnknown)
        }
        try png.write(to: output, options: .withoutOverwriting)
    }
}
