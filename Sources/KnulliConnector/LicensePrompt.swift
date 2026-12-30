import AppKit
import SwiftUI
import KnulliCore

enum BundledLicense {
    static var text: String {
        if let url = Bundle.main.url(forResource: "LICENSE", withExtension: "txt"),
           let text = try? String(contentsOf: url, encoding: .utf8),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return text
        }
        #if DEBUG
        let local = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("LICENSE")
        return (try? String(contentsOf: local, encoding: .utf8)) ?? ""
        #else
        return ""
        #endif
    }
}

struct LicensePrompt: View {
    var model: AppModel

    private var license: String { BundledLicense.text }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Accept the license")
                .font(.title2.weight(.semibold))
                .foregroundStyle(Palette.text)
            Text("Unofficial Knulli Connector is a prototype. You use this app at your own risk. Opening a Knulli reflash link or installing a major update is also at your own risk. The app does not connect until you accept.")
                .font(.callout)
                .foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                Text(license.isEmpty ? "The license file could not be read. The app cannot be used." : license)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(Palette.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(16)
            }
            .background(Palette.panel)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Palette.border, lineWidth: 1)
            )
            if let error = model.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(Palette.danger)
            }
            HStack {
                Button("I do not accept") {
                    model.declineLicense()
                }
                .keyboardShortcut(.cancelAction)
                ShowConnectorHelp(compact: true)
                Spacer()
                Button("I accept") {
                    model.acceptLicense()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(license.isEmpty)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.background)
    }
}
