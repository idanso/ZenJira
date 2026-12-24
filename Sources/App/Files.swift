#if canImport(AppKit)
import CoreServices
import ImageIO
import Quartz
import SwiftUI
import UniformTypeIdentifiers

/// Loads files from Jira, a few at a time, and forgets them when nobody needs them any more.
@MainActor
final class Shelf: ObservableObject {
    enum Stage: Equatable { case loading, ready(URL), failed(String) }

    @Published private(set) var stages: [String: Stage] = [:]
    /// The ids that files have inside texts, by file.
    @Published private(set) var ids: [String: String] = [:]
    @Published private(set) var kept = 0
    let viewer = Viewer()

    var client: () -> JiraClient? = { nil }
    private let store: FileStore
    private var waiting: [(file: Issue.File, ahead: Bool)] = []
    private var running = 0
    private var after: [String: [(URL) -> Void]] = [:]
    /// Drawn pictures. macOS empties this by itself when memory gets short.
    private let drawn = NSCache<NSString, NSImage>()

    init(store: FileStore) {
        self.store = store
        drawn.totalCostLimit = 80_000_000
        sweep()
    }

    func sweep() {
        let store = store
        Task { @MainActor in
            kept = await Task.detached(priority: .utility) { store.sweep(); return store.size }.value
            stages = stages.filter { if case .ready(let url) = $0.value { return FileManager.default.fileExists(atPath: url.path) } else { return true } }
        }
    }
    func forget(_ files: [Issue.File]) {
        store.remove(files.map(\.id))
        for f in files { stages[f.id] = nil }
        waiting.removeAll { w in files.contains { $0.id == w.file.id } }
        sweep()
    }
    func clear() {
        store.clear()
        stages = [:]; ids = [:]; waiting = []; after = [:]; kept = 0
        drawn.removeAllObjects()
    }

    /// Called when an issue was read: loads its small files and finds out which file is which in the text.
    func prepare(_ issue: Issue) {
        if !ProcessInfo.processInfo.isLowPowerModeEnabled { for file in FileStore.inAdvance(issue.files) { want(file, ahead: true) } }
        let unclear = issue.unclear(ids: ids).prefix(20)
        guard !unclear.isEmpty, let client = client() else { return }
        Task { @MainActor in for file in unclear where ids[file.id] == nil { if let id = await client.mediaID(of: file.id) { ids[file.id] = id } } }
    }

    func want(_ file: Issue.File, ahead: Bool = false, then: ((URL) -> Void)? = nil) {
        if let url = store.find(file) {
            if stages[file.id] != .ready(url) { stages[file.id] = .ready(url) }
            then?(url)
            return
        }
        if let then { after[file.id, default: []].append(then) }
        if let i = waiting.firstIndex(where: { $0.file.id == file.id }) {
            if !ahead { waiting[i].ahead = false }
        } else if stages[file.id] != .loading {
            stages[file.id] = .loading
            waiting.append((file, ahead))
        }
        pump()
    }

    private func pump() {
        while running < 3, let i = waiting.firstIndex(where: { !$0.ahead }) ?? waiting.indices.first {
            let next = waiting.remove(at: i)
            guard let client = client() else { stages[next.file.id] = .failed("Jira isn't connected."); continue }
            running += 1
            let store = store
            Task { @MainActor in
                do {
                    let got = try await client.download(next.file.id, ahead: next.ahead)
                    let url = try await Task.detached { () -> URL in
                        var url = try store.keep(got.file, as: next.file)
                        // macOS then checks it like any download before it opens.
                        var values = URLResourceValues()
                        values.quarantineProperties = [kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload as String, kLSQuarantineAgentNameKey as String: "ZenJira"]
                        try? url.setResourceValues(values)
                        return url
                    }.value
                    if let id = got.mediaID { ids[next.file.id] = id }
                    stages[next.file.id] = .ready(url)
                    kept += next.file.size
                    for then in after.removeValue(forKey: next.file.id) ?? [] { then(url) }
                } catch {
                    after[next.file.id] = nil
                    // Nobody asked for it yet, so nobody has to hear about it. Looking at it tries again.
                    stages[next.file.id] = next.ahead ? nil : .failed(AppModel.message(error))
                }
                running -= 1
                pump()
            }
        }
        if running == 0, kept > store.limit { sweep() }
    }

    func picture(_ url: URL, _ id: String, _ pixels: Int) async -> NSImage? {
        let name = "\(id)-\(pixels)" as NSString
        if let image = drawn.object(forKey: name) { return image }
        // Drawn at the size that is needed, because a photo takes a hundred times its file size in memory.
        let made = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                  kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: pixels] as CFDictionary)
        }.value
        guard let made else { return nil }
        let image = NSImage(cgImage: made, size: NSSize(width: made.width, height: made.height))
        drawn.setObject(image, forKey: name, cost: made.bytesPerRow * made.height)
        return image
    }

    /// Shows a file large. The arrow keys go to the others that are here.
    func look(_ file: Issue.File, among all: [Issue.File]) {
        want(file) { [weak self] url in
            guard let self else { return }
            let stages = self.stages
            viewer.show(url, among: all.compactMap { if case .ready(let url) = stages[$0.id] { return url } else { return $0.id == file.id ? url : nil } })
        }
    }
    func open(_ file: Issue.File) { want(file) { NSWorkspace.shared.open($0) } }
    func save(_ file: Issue.File) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = FileStore.safe(file.name)
        panel.begin { [weak self] answer in
            guard answer == .OK, let target = panel.url else { return }
            Task { @MainActor in self?.want(file) { url in
                try? FileManager.default.removeItem(at: target)
                do { try FileManager.default.copyItem(at: url, to: target) } catch { NSAlert(error: error).runModal() }
            } }
        }
    }
    func copy(_ file: Issue.File) {
        want(file) { url in NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([url as NSURL]) }
    }
}

/// Shows files large in Quick Look, the viewer that also opens with the space bar in Finder.
final class Viewer: NSObject, QLPreviewPanelDataSource {
    private var urls: [URL] = []
    private var first = 0

    func show(_ url: URL, among all: [URL]) {
        urls = all
        first = all.firstIndex(of: url) ?? 0
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible, panel.dataSource === self { panel.reloadData(); panel.currentPreviewItemIndex = first } else { panel.makeKeyAndOrderFront(nil) }
    }
    func begin(_ panel: QLPreviewPanel) { panel.dataSource = self; panel.reloadData(); if !urls.isEmpty { panel.currentPreviewItemIndex = first } }
    func end(_ panel: QLPreviewPanel) { panel.dataSource = nil }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { urls.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! { urls.indices.contains(index) ? urls[index] as NSURL : nil }
}

/// The app's window. Quick Look asks it what to show.
final class MainWindow: NSWindow {
    var viewer: Viewer?
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { viewer != nil }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { viewer?.begin(panel) }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) { viewer?.end(panel) }
}

let without: String = ProcessInfo.processInfo.environment["ZJ"] ?? ""
private func size(_ bytes: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }

private struct FileMenu: View {
    var shelf: Shelf
    var file: Issue.File
    var body: some View {
        Button("Open") { shelf.open(file) }
        Button("Save As…") { shelf.save(file) }
        Button("Copy") { shelf.copy(file) }
    }
}

/// A picture or file at its place in a text.
struct MediaView: View {
    @ObservedObject var shelf: Shelf
    var issue: Issue
    var media: Document.Media

    var body: some View {
        if without.contains("m") { Text("picture") } else if let link = media.link {
            // Not loaded by itself: the other website would learn that the issue was opened.
            if let url = URL(string: link), ["https", "http"].contains(url.scheme ?? "") { Link(destination: url) { Label("Picture on \(url.host ?? "another website")", systemImage: "photo") } }
        } else if let file = issue.file(for: media, ids: shelf.ids) {
            if file.isPicture { Picture(shelf: shelf, issue: issue, file: file, media: media) } else { FileCard(shelf: shelf, issue: issue, file: file).frame(maxWidth: 460) }
        } else {
            Label(media.name.isEmpty ? "A file that isn't attached any more" : media.name, systemImage: "paperclip").foregroundStyle(.secondary)
        }
    }
}

private struct Picture: View {
    @ObservedObject var shelf: Shelf
    var issue: Issue
    var file: Issue.File
    var media: Document.Media
    @Local var image: NSImage?
    @Local var broken = false

    /// The size it has in Jira, but never taller than a window.
    private var space: CGSize {
        let w = media.width ?? image.map { Double($0.size.width) } ?? 480, h = media.height ?? image.map { Double($0.size.height) } ?? 270
        guard w > 0, h > 0 else { return CGSize(width: 480, height: 270) }
        let wide = min(media.shown ?? w, w), scale = min(1, 560 / (wide * h / w))
        return CGSize(width: wide * scale, height: wide * h / w * scale)
    }

    var body: some View {
        let stage = shelf.stages[file.id]
        Group {
            if without.contains("i") { Text("inline") } else if let image {
                Button { shelf.look(file, among: issue.files) } label: {
                    Image(nsImage: image).resizable().aspectRatio(space, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary))
                }
                .buttonStyle(.plain).frame(maxWidth: space.width, alignment: .leading)
                .pointerStyle(.zoomIn).help("\(file.name). Click to see it large").accessibilityLabel("Picture, \(file.name)")
                .contextMenu { FileMenu(shelf: shelf, file: file) }
            } else if broken { FileCard(shelf: shelf, issue: issue, file: file).frame(maxWidth: 460) }
            else if case .failed(let why) = stage {
                HStack(spacing: 10) { Label(file.name, systemImage: "photo").lineLimit(1); Text(why).foregroundStyle(Look.warn); Button("Try again") { shelf.want(file) }.buttonStyle(.quiet) }
            } else if stage == nil, file.size > FileStore.shown {
                Button("Show \(file.name), \(size(file.size))") { shelf.want(file) }.buttonStyle(.quiet)
            } else {
                // Keeps its place, so the text doesn't jump when the picture arrives.
                RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.5)).aspectRatio(space, contentMode: .fit).frame(maxWidth: space.width).overlay { ProgressView().controlSize(.small) }
            }
        }
        .onAppear { if file.size <= FileStore.shown { shelf.want(file) } }
        .task(id: stage) {
            guard case .ready(let url) = stage, image == nil else { return }
            image = await shelf.picture(url, file.id, 1800)
            broken = image == nil
        }
    }
}

/// macOS makes a new picture for every question, so each kind is asked for once.
@MainActor private enum Icons {
    private static var known: [String: NSImage] = [:]
    static func of(_ name: String) -> NSImage {
        let end = (name as NSString).pathExtension.lowercased()
        if without.contains("k"), let icon = known[end] { return icon }
        let icon = NSWorkspace.shared.icon(for: UTType(filenameExtension: end) ?? .data)
        known[end] = icon
        return icon
    }
}

private struct FileCard: View {
    @ObservedObject var shelf: Shelf
    var issue: Issue
    var file: Issue.File
    var body: some View {
        let stage = shelf.stages[file.id]
        Button { shelf.look(file, among: issue.files) } label: {
            HStack(spacing: 11) {
                if !without.contains("n") { Image(nsImage: Icons.of(file.name)).resizable().frame(width: 28, height: 28) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(file.name).lineLimit(1).truncationMode(without.contains("r") ? .tail : .middle)
                    if case .failed(let why) = stage { Text(why + " Click to try again.").font(.system(size: 12)).foregroundStyle(Look.warn).lineLimit(2) }
                    else { Text([size(file.size), file.who].filter { !$0.isEmpty }.joined(separator: ", ")).font(.system(size: 12)).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 4)
                if stage == .loading { ProgressView().controlSize(.small) }
            }
            .padding(.vertical, 7)
        }
        .modifier(TryStyle()).help("Look at \(file.name)")
        .contextMenu { if !without.contains("h") { FileMenu(shelf: shelf, file: file) } }
    }
}

private struct TryStyle: ViewModifier {
    func body(content: Content) -> some View {
        if without.contains("p") { AnyView(content.buttonStyle(.plain)) } else if without.contains("x") { AnyView(content.buttonStyle(RowButton()).textSelection(.disabled)) } else { AnyView(content.buttonStyle(RowButton())) }
    }
}

private struct Thumb: View {
    @ObservedObject var shelf: Shelf
    var issue: Issue
    var file: Issue.File
    @Local var image: NSImage?
    var body: some View {
        let stage = shelf.stages[file.id]
        Button { shelf.look(file, among: issue.files) } label: {
            VStack(alignment: .leading, spacing: 5) {
                Rectangle().fill(.quaternary.opacity(0.5)).frame(height: 92)
                    .overlay {
                        if let image { Image(nsImage: image).resizable().scaledToFill() }
                        else if stage == .loading { ProgressView().controlSize(.small) }
                        else { Image(systemName: "photo").font(.system(size: 20)).foregroundStyle(.secondary) }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary))
                Text(file.name).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("\(file.name), \(size(file.size))").accessibilityLabel("Picture, \(file.name)")
        .contextMenu { FileMenu(shelf: shelf, file: file) }
        .onAppear { if file.size <= FileStore.shown { shelf.want(file, ahead: true) } }
        .task(id: stage) { if case .ready(let url) = stage, image == nil { image = await shelf.picture(url, file.id, 400) } }
    }
}

/// Everything that is attached to an issue.
struct FilesView: View {
    @ObservedObject var model: AppModel
    var issue: Issue
    @Local var all = false
    @Local var picking = false

    var body: some View {
        let shown = all ? issue.files : Array(issue.files.prefix(12)), pictures = shown.filter(\.isPicture), others = shown.filter { !$0.isPicture }
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                if !issue.files.isEmpty { Text("Files").fontWeight(.semibold).accessibilityAddTraits(.isHeader); Text("\(issue.files.count)").foregroundStyle(.secondary); Spacer() }
                Button("Add files") { picking = true }.buttonStyle(.plain).foregroundStyle(.secondary)
                    .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true) { if case .success(let urls) = $0, !urls.isEmpty { model.attach(issue.key, urls) } }
            }
            if !pictures.isEmpty, !without.contains("t") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130, maximum: 190), spacing: 12)], alignment: .leading, spacing: 12) { ForEach(pictures) { Thumb(shelf: model.shelf, issue: issue, file: $0) } }
            }
            if !others.isEmpty, !without.contains("c") {
                if without.contains("v") { VStack(alignment: .leading, spacing: 2) { ForEach(others) { FileCard(shelf: model.shelf, issue: issue, file: $0) } }.frame(maxWidth: 560) } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 20)], alignment: .leading, spacing: 2) { ForEach(others) { FileCard(shelf: model.shelf, issue: issue, file: $0) } } }
            }
            if issue.files.count > 12 { Button(all ? "Show fewer" : "Show all \(issue.files.count)") { all.toggle() }.buttonStyle(.plain).foregroundStyle(Color.accentColor) }
        }
        .font(.system(size: 14))
    }
}

struct FilesRow: View {
    @ObservedObject var shelf: Shelf
    var body: some View {
        SettingRow(title: "Files from Jira", detail: "\(size(shelf.kept)) on this Mac. Deleted a week after you last looked at them, big ones after a day",
                   control: Button("Delete now") { shelf.clear() }.buttonStyle(.quiet).disabled(shelf.kept == 0))
            .onAppear { shelf.sweep() }
    }
}
#endif
