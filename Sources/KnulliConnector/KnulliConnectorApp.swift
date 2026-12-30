import AppKit
import SwiftUI
import KnulliCore

@main
struct KnulliConnectorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
    }

    var body: some Scene {
        Window("Unofficial Knulli Connector", id: "main") {
            RootView(model: AppModel.shared)
                .frame(minWidth: 1200, minHeight: 720)
                .knulliChrome()
                .background(Palette.background)
        }
        .defaultSize(width: 1380, height: 800)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .help) {
                ShowConnectorHelp()
                    .keyboardShortcut("/", modifiers: [.command, .shift])
            }
        }

        Window("Unofficial Knulli Connector Help", id: ConnectorHelp.windowID) {
            ConnectorHelp()
                .knulliChrome()
        }
        .defaultSize(width: 850, height: 570)
        .windowResizability(.contentMinSize)

        MenuBarExtra {
            StatusMenu()
        } label: {
            Image(nsImage: StatusArtwork.image)
        }
        .menuBarExtraStyle(.menu)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: url) {
            NSApp.applicationIconImage = icon
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !LicenseAcceptance.isAccepted()
    }

    func applicationWillTerminate(_ notification: Notification) {
        USBStayAwakeSession.shared.stopAndRelease()
    }
}

private struct StatusMenu: View {
    @Environment(\.openWindow) private var openWindow
    private var model = AppModel.shared

    var body: some View {
        Button("Open Unofficial Knulli Connector") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        if model.licenseAccepted {
            Text(model.statusMessage)
        } else {
            Text("Accept the license to use the app.")
        }
        if model.licenseAccepted, model.showFolderAccess {
            Button("Allow Folder Access") {
                model.openFolderAccessSettings()
            }
        }
        Divider()
        ShowConnectorHelp()
        Button("Quit Unofficial Knulli Connector") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}

@MainActor
private enum StatusArtwork {
    static let image: NSImage = {
        let loaded: NSImage
        if let url = Bundle.main.url(forResource: "MenuBarIcon", withExtension: "png"),
           let image = NSImage(contentsOf: url) {
            loaded = image
        } else {
            loaded = NSApp.applicationIconImage ?? NSImage(size: NSSize(width: 18, height: 18))
        }
        let canvas = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            loaded.draw(in: rect)
            return true
        }
        canvas.isTemplate = false
        return canvas
    }()
}
