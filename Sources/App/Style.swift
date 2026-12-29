#if canImport(AppKit)
import AppKit
import SwiftUI

/// A view's own memory. SwiftUI's @State needs a part of Xcode that Apple's command line tools don't have
/// (from the macOS 27 SDK on), and this app has to build with only those tools.
@propertyWrapper
struct Local<Value>: DynamicProperty {
    final class Box: ObservableObject {
        @Published var value: Value
        init(_ value: Value) { self.value = value }
    }
    @StateObject private var box: Box
    init(wrappedValue: @autoclosure @escaping () -> Value) { _box = StateObject(wrappedValue: Box(wrappedValue())) }
    var wrappedValue: Value { get { box.value } nonmutating set { box.value = newValue } }
    var projectedValue: Binding<Value> { Binding(get: { box.value }, set: { box.value = $0 }) }
}

enum Look {
    private static func color(_ light: UInt32, _ dark: UInt32) -> Color {
        func ns(_ v: UInt32) -> NSColor { NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1) }
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? ns(dark) : ns(light) })
    }
    static let ask = color(0xFFF1D6, 0x40341A)
    static let good = color(0x1C7A3D, 0x62D08A)
    static let warn = color(0x8F4C00, 0xFFB454)
    static let bad = color(0xBF2A22, 0xFF8A80)
    static let quiet = color(0xC3C8D1, 0x6A707B)
    static let pane = color(0xF6F7F9, 0x25272B)
    static let card = color(0xF3F4F7, 0x2F3238)
    static let mine = color(0xE6EFFE, 0x22314A)
    static let mineEdge = color(0xBBD3FB, 0x35507C)
    static let me = color(0x0A62D8, 0x0A62D8)
    /// For the circles of other people, with white letters on them.
    static let people = [0x7A3FC4, 0x1B7A4B, 0xA84E00, 0xB0306A, 0x0B7280, 0x566070, 0xB3352D, 0x7A5230].map { color($0, $0) }
    static let back = color(0xFFFFFF, 0x1E1F22)
    static let bar = color(0xECEEF2, 0x2B2D32)

    static func dot(_ s: IssueSummary, _ agent: AgentStatus?, _ settings: Settings) -> Color {
        switch agent?.state {
        case .needsYou: return warn
        case .working: return good
        default: break
        }
        if s.isDone(settings) { return good }
        return s.category == .doing ? .accentColor : quiet
    }
}

struct Dot: View {
    var color: Color
    var body: some View { Circle().fill(color).frame(width: 9, height: 9).accessibilityHidden(true) }
}

/// The app's buttons: rounded like the ones in macOS, filled for the main action.
struct Pill: ButtonStyle {
    enum Kind { case main, quiet, bare }
    var kind = Kind.quiet
    var height: CGFloat = 32
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: kind == .main ? .semibold : .medium))
            .padding(.horizontal, kind == .bare ? 6 : height / 2)
            .frame(minHeight: height)
            .foregroundStyle(kind == .main ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .background(kind == .main ? AnyShapeStyle(Color.accentColor) : kind == .quiet ? AnyShapeStyle(.quaternary.opacity(0.8)) : AnyShapeStyle(.clear), in: Capsule())
            .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.7 : 1)
            .contentShape(Capsule())
    }
}
extension ButtonStyle where Self == Pill {
    static var main: Pill { Pill(kind: .main) }
    static var quiet: Pill { Pill(kind: .quiet) }
    static var bare: Pill { Pill(kind: .bare) }
}

/// A whole row that can be clicked.
struct RowButton: ButtonStyle {
    var inset: CGFloat = 8
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, inset: inset) }
    private struct Face: View {
        var configuration: ButtonStyleConfiguration
        var inset: CGFloat
        @Local var over = false
        var body: some View {
            configuration.label
                .padding(.horizontal, inset)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .background(over || configuration.isPressed ? AnyShapeStyle(.quaternary.opacity(configuration.isPressed ? 0.9 : 0.5)) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 9))
                .onHover { over = $0 }
        }
    }
}

/// Places its parts in lines, like words.
struct Flow: Layout {
    var gap: CGFloat = 8
    /// Between the lines, when it differs.
    var lineGap: CGFloat?
    private func lines(_ width: CGFloat, _ views: Subviews) -> [(range: Range<Int>, height: CGFloat)] {
        var out: [(Range<Int>, CGFloat)] = [], start = 0, x: CGFloat = 0, height: CGFloat = 0
        for (i, v) in views.enumerated() {
            let size = v.sizeThatFits(.init(width: width, height: nil))
            if i > start, x + size.width > width { out.append((start..<i, height)); start = i; x = 0; height = 0 }
            x += size.width + gap
            height = max(height, size.height)
        }
        if start < views.count { out.append((start..<views.count, height)) }
        return out
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 10_000, all = lines(width, subviews)
        let widest = all.map { l in l.range.reduce(CGFloat(l.range.count - 1) * gap) { $0 + subviews[$1].sizeThatFits(.init(width: width, height: nil)).width } }.max() ?? 0
        return CGSize(width: min(widest, width), height: all.reduce(CGFloat(max(0, all.count - 1)) * (lineGap ?? gap)) { $0 + $1.height })
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in lines(bounds.width, subviews) {
            var x = bounds.minX
            for i in line.range {
                let size = subviews[i].sizeThatFits(.init(width: bounds.width, height: nil))
                subviews[i].place(at: CGPoint(x: x, y: y + (line.height - size.height) / 2), proposal: .init(size))
                x += size.width + gap
            }
            y += line.height + (lineGap ?? gap)
        }
    }
}

/// Places cells in columns that share the width by what they need.
struct Columns: Layout {
    var count: Int
    func makeCache(subviews: Subviews) -> [Double] {
        var widest = Array(repeating: 0.0, count: count)
        for (i, v) in subviews.enumerated() { widest[i % count] = max(widest[i % count], Double(v.sizeThatFits(.unspecified).width)) }
        return widest
    }
    func updateCache(_ cache: inout [Double], subviews: Subviews) { cache = makeCache(subviews: subviews) }
    private func measure(_ width: CGFloat, _ views: Subviews, _ natural: [Double]) -> (widths: [CGFloat], heights: [CGFloat]) {
        let widths = tableWidths(natural, total: Double(width)).map { CGFloat($0) }
        let heights = stride(from: 0, to: views.count, by: count).map { row in
            (row..<min(row + count, views.count)).map { views[$0].sizeThatFits(.init(width: widths[$0 - row], height: nil)).height }.max() ?? 0
        }
        return (widths, heights)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout [Double]) -> CGSize {
        let natural = CGFloat(cache.reduce(0, +)), asked = proposal.width ?? natural
        let width = asked.isFinite ? max(asked, 120) : natural
        return CGSize(width: width, height: measure(width, subviews, cache).heights.reduce(0, +))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout [Double]) {
        let (widths, heights) = measure(bounds.width, subviews, cache)
        var y = bounds.minY
        for (row, height) in heights.enumerated() {
            var x = bounds.minX
            for column in 0..<count where row * count + column < subviews.count {
                subviews[row * count + column].place(at: CGPoint(x: x, y: y), proposal: .init(width: widths[column], height: height))
                x += widths[column]
            }
            y += height
        }
    }
}

private struct TableText: View {
    var rows: [[[Document.Inline]]]
    var body: some View {
        let count = max(1, rows.first?.count ?? 1), cells = rows.flatMap { $0 }
        Columns(count: count) {
            ForEach(cells.indices, id: \.self) { i in
                Text(RichText.styled(cells[i])).fontWeight(i < count ? .semibold : .regular)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(i < count ? AnyShapeStyle(.quaternary.opacity(0.5)) : AnyShapeStyle(.clear))
                    .overlay(alignment: .bottom) { if i < cells.count - count { Rectangle().fill(.quaternary).frame(height: 1) } }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary))
    }
}

/// Jira's text with its formatting.
struct RichText: View {
    var document: Document
    /// Draws the pictures and files. Without it only their names are shown.
    var media: ((Document.Media) -> AnyView)?
    var body: some View { Blocks(blocks: document.blocks, media: media) }

    private struct Blocks: View {
        var blocks: [Document.Block]
        var media: ((Document.Media) -> AnyView)?
        var body: some View {
            VStack(alignment: .leading, spacing: 9) { ForEach(blocks.indices, id: \.self) { one(blocks[$0]) } }
        }
        // AnyView, because lists and quotes hold blocks again.
        private func one(_ block: Document.Block) -> AnyView {
            switch block {
            case .paragraph(let i): return AnyView(Text(RichText.styled(i)).fixedSize(horizontal: false, vertical: true))
            case .heading(let level, let i):
                return AnyView(Text(RichText.styled(i)).font(.system(size: level == 1 ? 19 : level == 2 ? 17 : 15, weight: .semibold)).padding(.top, 4))
            case .list(let ordered, let items):
                return AnyView(VStack(alignment: .leading, spacing: 5) {
                    ForEach(items.indices, id: \.self) { n in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(ordered ? "\(n + 1)." : "•").foregroundStyle(.secondary).frame(minWidth: 14, alignment: .trailing)
                            Blocks(blocks: items[n], media: media)
                        }
                    }
                })
            case .code(_, let text):
                return AnyView(ScrollView(.horizontal) { Text(text).font(.system(size: 12, design: .monospaced)).padding(12) }
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10)))
            case .quote(let inside):
                return AnyView(Blocks(blocks: inside, media: media).foregroundStyle(.secondary).padding(.leading, 14)
                    .overlay(alignment: .leading) { Capsule().fill(.quaternary).frame(width: 3) })
            case .rule: return AnyView(Divider())
            case .table(let rows): return AnyView(TableText(rows: rows))
            case .media(let all):
                return AnyView(VStack(alignment: .leading, spacing: 8) { ForEach(all.indices, id: \.self) { n in
                    if let media { media(all[n]) } else { Label(all[n].name.isEmpty ? "Picture" : all[n].name, systemImage: "paperclip").foregroundStyle(.secondary) }
                } })
            case .other(let text): return AnyView(Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true))
            }
        }
    }

    static func styled(_ inlines: [Document.Inline]) -> AttributedString {
        inlines.reduce(into: AttributedString()) { out, i in
            var s = AttributedString(i.text)
            var intent: InlinePresentationIntent = []
            if i.marks.contains(.strong) { intent.insert(.stronglyEmphasized) }
            if i.marks.contains(.em) { intent.insert(.emphasized) }
            if i.marks.contains(.code) { intent.insert(.code) }
            if i.marks.contains(.strike) { intent.insert(.strikethrough) }
            if !intent.isEmpty { s.inlinePresentationIntent = intent }
            if i.marks.contains(.underline) { s.underlineStyle = .single }
            if let link = i.link, let url = URL(string: link), ["https", "http", "mailto"].contains(url.scheme ?? "") { s.link = url }
            if i.mention != nil { s.foregroundColor = .accentColor }
            out += s
        }
    }
}

/// A search field that has the cursor at once and passes on the arrow keys.
struct KeyField: NSViewRepresentable {
    var placeholder: String
    @Binding var text: String
    var size: CGFloat = 13
    var focus = true
    var move: (Int) -> Void = { _ in }
    var enter: (_ command: Bool) -> Void = { _ in }
    var cancel: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: size)
        field.placeholderString = placeholder
        field.delegate = context.coordinator
        field.lineBreakMode = .byTruncatingTail
        field.cell?.usesSingleLineMode = true
        if focus { DispatchQueue.main.async { field.window?.makeFirstResponder(field) } }
        return field
    }
    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: KeyField
        init(_ parent: KeyField) { self.parent = parent }
        func controlTextDidChange(_ n: Notification) { if let f = n.object as? NSTextField { parent.text = f.stringValue } }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.moveUp(_:)): parent.move(-1)
            case #selector(NSResponder.moveDown(_:)): parent.move(1)
            case #selector(NSResponder.insertNewline(_:)): parent.enter(NSEvent.modifierFlags.contains(.command))
            case #selector(NSResponder.cancelOperation(_:)): parent.cancel()
            default:
                // ⌘Return arrives as "no such command".
                if NSApp.currentEvent?.keyCode == 36 { parent.enter(true); return true }
                return false
            }
            return true
        }
    }
}

/// A plain rounded box for typing.
struct Box<Content: View>: View {
    var padding: CGFloat = 10
    @ViewBuilder var content: Content
    var body: some View {
        content.padding(.horizontal, padding + 2).padding(.vertical, padding - 2)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 11))
    }
}

/// A place to write that grows with the text. Return starts a new line, unless `send` is given: then ⇧ or ⌥ does that.
/// SwiftUI's own text field ends the typing at Return.
struct Writing: View {
    var placeholder: String
    @Binding var text: String
    var lines = 1
    var most: CGFloat = 220
    var send: (() -> Void)?

    var body: some View {
        // The hidden text gives the size. A text editor has none of its own.
        Text(text.isEmpty || text.hasSuffix("\n") ? text + " " : text).lineLimit(lines...).opacity(0).accessibilityHidden(true)
            .padding(.horizontal, 5).frame(maxWidth: .infinity, alignment: .leading)
            .frame(maxHeight: most, alignment: .top).fixedSize(horizontal: false, vertical: true)
            .overlay(alignment: .topLeading) { if text.isEmpty { Text(placeholder).foregroundStyle(.secondary).lineLimit(1).padding(.leading, 5).allowsHitTesting(false).accessibilityHidden(true) } }
            .overlay {
                TextEditor(text: $text).scrollContentBackground(.hidden).scrollIndicators(.never)
                    .onKeyPress(keys: [.return], phases: .down) { press in
                        guard let send, press.modifiers.isDisjoint(with: [.shift, .option, .command]) else { return .ignored }
                        send()
                        return .handled
                    }
                    .accessibilityLabel(placeholder)
            }
    }
}

/// Puts the cursor at the end of the text box next to it, once.
struct Cursor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { [weak view] in
            var place = view?.superview
            while let here = place {
                if let box = Self.box(in: here, near: view) {
                    view?.window?.makeFirstResponder(box)
                    box.setSelectedRange(NSRange(location: (box.string as NSString).length, length: 0))
                    return
                }
                place = here.superview
            }
        }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}

    /// The page holds more than one text box, so only one in the same place counts.
    private static func box(in view: NSView, near mark: NSView?) -> NSTextView? {
        guard let mark else { return nil }
        let spot = mark.convert(mark.bounds, to: nil)
        for child in view.subviews {
            if let text = child as? NSTextView, text.isEditable, text.convert(text.bounds, to: nil).intersects(spot) { return text }
            if let found = box(in: child, near: mark) { return found }
        }
        return nil
    }
}

struct ToastView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        if let toast = model.toast {
            HStack(spacing: 14) {
                Text(toast.text).fixedSize(horizontal: false, vertical: true)
                if toast.undo { Button("Undo") { model.undo() }.buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(Color.accentColor) }
            }
            .padding(.horizontal, 18).padding(.vertical, 11)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.quaternary))
            .shadow(color: .black.opacity(0.18), radius: 16, y: 6)
            .padding(20)
            .transition(.opacity)
        }
    }
}
#endif
