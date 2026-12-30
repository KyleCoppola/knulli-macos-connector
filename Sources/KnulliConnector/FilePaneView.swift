import AppKit
import SwiftUI
import UniformTypeIdentifiers
import KnulliCore

struct FilePaneView: View {
    let title: String
    let subtitle: String
    let symbol: String
    let pathLabel: String
    let entries: [FileEntry]
    let selection: Binding<Set<String>>
    let isRemote: Bool
    let isBusy: Bool
    let canPaste: Bool
    let onOpen: (FileEntry) -> Void
    let onUp: () -> Void
    let onRefresh: () -> Void
    let onChooseFolder: (() -> Void)?
    let onNewFolder: () -> Void
    let onRename: () -> Void
    let onDelete: () -> Void
    let onCopy: () -> Void
    let onCut: () -> Void
    let onPaste: () -> Void
    let onDropLocal: ([URL], String?) -> Void
    let onDropRemote: ([String], String?) -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.35)
            list
            Divider().opacity(0.35)
            paneActions
        }
        .background(Palette.panel)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Palette.border, lineWidth: 1)
        )
        .colorScheme(.dark)
        .foregroundStyle(Palette.text)
        .onDrop(of: [UTType.fileURL, Self.dragType], isTargeted: nil) { providers in
            acceptDrop(providers, destination: nil)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                    .frame(width: 28, height: 28)
                    .background(Palette.accentSoft)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(Palette.text)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                    Text("\(entries.count) items")
                        .font(.caption2)
                        .foregroundStyle(Palette.muted)
                }
                Spacer()
                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                }
                Button(action: onUp) {
                    Image(systemName: "chevron.up")
                }
                .help("Go up")
                Button(action: onRefresh) {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Refresh")
                if let onChooseFolder {
                    Button(action: onChooseFolder) {
                        Image(systemName: "folder")
                    }
                    .help("Choose folder")
                }
            }
            Text(pathLabel)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(Palette.muted)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(12)
        .buttonStyle(.borderless)
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if entries.isEmpty && !isBusy {
                    Text("This folder is empty")
                        .font(.callout)
                        .foregroundStyle(Palette.muted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 36)
                }
                ForEach(entries) { entry in
                    row(for: entry)
                    Divider().opacity(0.12)
                }
            }
            .padding(.vertical, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contextMenu {
            Button("New Folder", action: onNewFolder)
            if canPaste {
                Button("Paste", action: onPaste)
            }
        }
    }

    private func row(for entry: FileEntry) -> some View {
        let selected = selection.wrappedValue.contains(entry.path)
        return HStack(spacing: 8) {
            Image(systemName: icon(for: entry))
                .foregroundStyle(entry.isDirectory ? Palette.accent : Palette.text)
                .frame(width: 16)
            Text(entry.name)
                .foregroundStyle(Palette.text)
                .lineLimit(1)
            if entry.isSymlink {
                Text("link")
                    .font(.caption2)
                    .foregroundStyle(Palette.muted)
            }
            Spacer()
            Text(entry.isDirectory ? "—" : ByteFormat.string(from: entry.size))
                .foregroundStyle(Palette.muted)
                .font(.caption)
            Text(entry.modified.map(Self.dateFormatter.string(from:)) ?? "—")
                .foregroundStyle(Palette.muted)
                .font(.caption)
                .frame(minWidth: 110, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? Palette.accentSoft : Color.clear)
        .contentShape(Rectangle())
        .gesture(
            TapGesture(count: 2).onEnded {
                onOpen(entry)
            }
        )
        .simultaneousGesture(
            TapGesture().onEnded {
                if NSEvent.modifierFlags.contains(.command) {
                    if selected {
                        selection.wrappedValue.remove(entry.path)
                    } else {
                        selection.wrappedValue.insert(entry.path)
                    }
                } else {
                    selection.wrappedValue = [entry.path]
                }
            }
        )
        .onDrag {
            if !selection.wrappedValue.contains(entry.path) {
                selection.wrappedValue = [entry.path]
            }
            return dragProvider(for: entry)
        }
        .onDrop(of: [UTType.fileURL, Self.dragType], isTargeted: nil) { providers in
            acceptDrop(providers, destination: entry.isDirectory ? entry.path : nil)
        }
        .contextMenu {
            menuItems(for: entry)
        }
    }

    private var paneActions: some View {
        HStack {
            Button("New Folder", action: onNewFolder)
            Button("Rename", action: onRename)
                .disabled(selection.wrappedValue.count != 1)
            Button("Delete", role: .destructive, action: onDelete)
                .disabled(selection.wrappedValue.isEmpty)
                .help(isRemote ? "Review before permanently deleting from the handheld, including folder contents." : "Review before moving these items to the Mac Trash.")
            Spacer()
        }
        .font(.caption)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func menuItems(for entry: FileEntry) -> some View {
        Button(entry.isDirectory ? "Open Folder" : "Select") {
            if entry.isDirectory {
                onOpen(entry)
            } else {
                selection.wrappedValue = [entry.path]
            }
        }
        Divider()
        Button("Copy") {
            selection.wrappedValue = [entry.path]
            onCopy()
        }
        Button("Cut") {
            selection.wrappedValue = [entry.path]
            onCut()
        }
        if canPaste {
            Button("Paste", action: onPaste)
        }
        Divider()
        Button("New Folder", action: onNewFolder)
        Button("Rename") {
            selection.wrappedValue = [entry.path]
            onRename()
        }
        Button("Delete", role: .destructive) {
            selection.wrappedValue = [entry.path]
            onDelete()
        }
    }

    // Only this process may send a list of paths. External apps must supply real file URLs.
    private static let dragType = UTType(exportedAs: "app.unofficial-knulli-connector.paths")

    private func dragProvider(for entry: FileEntry) -> NSItemProvider {
        let paths = selection.wrappedValue.contains(entry.path) ? Array(selection.wrappedValue) : [entry.path]
        if !isRemote, paths.count == 1 {
            return NSItemProvider(contentsOf: URL(fileURLWithPath: entry.path)) ?? NSItemProvider()
        }
        let provider = NSItemProvider()
        let payload = try? JSONEncoder().encode(DragPaths(remote: isRemote, paths: paths))
        provider.registerDataRepresentation(forTypeIdentifier: Self.dragType.identifier, visibility: .ownProcess) { completion in
            completion(payload, nil)
            return nil
        }
        return provider
    }

    private struct DragPaths: Codable, Sendable {
        let remote: Bool
        let paths: [String]
    }

    @discardableResult
    private func acceptDrop(_ providers: [NSItemProvider], destination: String?) -> Bool {
        var handled = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                handled = true
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    let url: URL? = {
                        if let data = item as? Data { return URL(dataRepresentation: data, relativeTo: nil) }
                        return item as? URL
                    }()
                    guard let url, url.isFileURL else { return }
                    DispatchQueue.main.async {
                        onDropLocal([url], destination)
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(Self.dragType.identifier) {
                handled = true
                provider.loadDataRepresentation(forTypeIdentifier: Self.dragType.identifier) { data, _ in
                    guard let data, let payload = try? JSONDecoder().decode(DragPaths.self, from: data) else { return }
                    DispatchQueue.main.async {
                        if payload.remote {
                            onDropRemote(payload.paths, destination)
                        } else {
                            onDropLocal(payload.paths.map { URL(fileURLWithPath: $0) }, destination)
                        }
                    }
                }
            }
        }
        return handled
    }

    private func icon(for entry: FileEntry) -> String {
        if entry.isDirectory { return "folder.fill" }
        let ext = (entry.name as NSString).pathExtension.lowercased()
        switch ext {
        case "zip", "7z", "rar": return "doc.zipper"
        case "png", "jpg", "jpeg", "gif", "webp": return "photo"
        case "mp3", "ogg", "wav", "flac": return "music.note"
        case "gba", "gbc", "gb", "nes", "sfc", "smc", "n64", "z64", "iso", "chd", "cue", "pbp", "nds", "3ds", "cia", "srm", "sav":
            return "gamecontroller"
        default: return "doc"
        }
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
}
