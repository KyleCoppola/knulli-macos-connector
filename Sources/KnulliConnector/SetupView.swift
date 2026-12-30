import SwiftUI
import KnulliCore

struct SetupView: View {
    let message: String
    let needsTools: Bool

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(Palette.accentSoft)
                    .frame(width: 72, height: 72)
                if needsTools {
                    Image(systemName: "wrench.and.screwdriver").font(.title)
                } else {
                    Image(systemName: "cable.connector.horizontal")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(Palette.accent)
                }
            }
            Text(needsTools ? "Install ADB" : "Connect your RG34XX")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Palette.text)
            Text(message)
                .foregroundStyle(Palette.muted)
                .multilineTextAlignment(.center)
            if needsTools {
                Link("Review Google’s terms and get Platform-Tools", destination: PlatformTools.setupURL)
                Text("Place the extracted platform-tools folder in ~/Library/Android/sdk/ and click Retry.")
                    .font(.callout).textSelection(.enabled)
            }
            VStack(alignment: .leading, spacing: 10) {
                step(number: "1", text: "On the handheld, press Start.")
                step(number: "2", text: "Open Device Settings → USB Mode → ADB.")
                step(number: "3", text: "Plug a data-capable USB-C cable into your Mac.")
                step(number: "4", text: "Keep the device awake while files copy. Do not use MTP.")
            }
            .padding(16)
            .frame(maxWidth: 460)
            .background(Palette.panelRaised)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text("KNULLI Gladiator II speaks ADB over USB. This app is a Finder-style front end for that connection.")
                .font(.caption)
                .foregroundStyle(Palette.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.panel)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Palette.border, lineWidth: 1)
        )
        .animation(.easeInOut(duration: Motion.fade), value: needsTools)
        .colorScheme(.dark)
        .foregroundStyle(Palette.text)
    }

    private func step(number: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number)
                .font(.caption.weight(.bold))
                .foregroundStyle(Palette.accent)
                .frame(width: 22, height: 22)
                .background(Palette.accentSoft)
                .clipShape(Circle())
            Text(text)
                .font(.callout)
                .foregroundStyle(Palette.text)
        }
    }
}
