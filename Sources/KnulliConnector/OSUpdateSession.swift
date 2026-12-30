import Foundation
import KnulliCore

extension AppModel {
    func checkForOSUpdate() async {
        guard !isBusy else { return }
        guard phase == .connected, connectionKind == "USB" else {
            pendingOSUpdate = nil
            majorReflashTag = nil
            osUpdateSummary = "Plug in the USB cable. OS updates run over USB only."
            return
        }
        guard let board = deviceInfo?.board, !board.isEmpty else {
            pendingOSUpdate = nil
            majorReflashTag = nil
            osUpdateSummary = "The handheld board was not identified, so no OS image was chosen."
            return
        }
        let installed = deviceInfo?.version ?? ""
        busyAction = "Checking for a Knulli update…"
        defer { busyAction = nil }
        var assets: [PublishedAsset] = []
        for url in FirmwareCatalog.releaseListURLs {
            do {
                var request = URLRequest(url: url)
                request.setValue("KnulliConnector", forHTTPHeaderField: "User-Agent")
                request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { continue }
                assets.append(contentsOf: try FirmwareCatalog.publishedAssets(from: data))
            } catch {
                continue
            }
        }
        guard !assets.isEmpty else {
            pendingOSUpdate = nil
            majorReflashTag = nil
            osUpdateSummary = "The Knulli release list could not be read."
            return
        }
        let decision = FirmwareCatalog.decide(board: board, installedVersion: installed, assets: assets)
        osUpdateSummary = FirmwareCatalog.summary(decision, installedVersion: installed)
        if case let .minor(offer, _) = decision {
            pendingOSUpdate = offer
            majorReflashTag = nil
        } else if case let .reflashOnly(release) = decision {
            pendingOSUpdate = nil
            majorReflashTag = release
        } else {
            pendingOSUpdate = nil
            majorReflashTag = nil
        }
    }
}
