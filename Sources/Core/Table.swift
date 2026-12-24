import Foundation

/// How a view looks as a table: the widths and orders that the person drags into place.
extension SavedView {
    /// No column gets narrower than this.
    static let least = 50.0
    /// What the title keeps, as long as the window is wide enough.
    private static func title(_ total: Double) -> Double { min(220, total * 0.4) }

    /// The width of each column, in order. The title takes what is left of `total`.
    func columnWidths(total: Double) -> [Double] {
        let want = columns.map { max(Self.least, widths[$0.rawValue] ?? $0.usual) }
        let sum = want.reduce(0, +), room = max(0, total - Self.title(total))
        return sum <= room || sum == 0 ? want : want.map { $0 * room / sum }
    }

    /// Moves the line in front of a column. What the column loses goes to the one before it, so the line stays under the mouse.
    static func dragLine(_ widths: [Double], before i: Int, by dx: Double, total: Double) -> [Double] {
        guard widths.indices.contains(i) else { return widths }
        var out = widths
        let before = i == 0 ? total - widths.reduce(0, +) - title(total) : widths[i - 1] - least
        let low = -max(0, before), high = max(0, widths[i] - least)
        let d = min(max(dx, low), high)
        if i > 0 { out[i - 1] += d }
        out[i] -= d
        return out
    }

    /// Where a column lands when it is dragged sideways.
    static func landing(_ widths: [Double], from i: Int, by dx: Double) -> Int {
        guard widths.indices.contains(i) else { return i }
        var x = 0.0, middles: [Double] = []
        for w in widths { middles.append(x + w / 2); x += w }
        // The edge that leads the way has to pass the middle of a neighbour.
        let edge = middles[i] + dx + (dx < 0 ? -1 : 1) * widths[i] / 2
        return dx < 0 ? middles[..<i].filter { $0 < edge }.count : i + middles[(i + 1)...].filter { $0 < edge }.count
    }

    mutating func keep(_ new: [Double]) {
        for (column, width) in zip(columns, new) { widths[column.rawValue] = width.rounded() }
    }
    mutating func move(_ column: Column, to place: Int) {
        guard let i = columns.firstIndex(of: column) else { return }
        columns.remove(at: i)
        columns.insert(column, at: min(max(0, place), columns.count))
    }
    mutating func show(_ column: Column, _ on: Bool) {
        if !on { columns.removeAll { $0 == column } } else if !columns.contains(column) { columns.append(column) }
    }

    /// Puts a group in the place of another. `shown` is every group on the page, from the top.
    mutating func moveGroup(_ name: String, to other: String, shown: [String]) {
        var names = shown
        guard name != other, let from = names.firstIndex(of: name), let to = names.firstIndex(of: other) else { return }
        names.insert(names.remove(at: from), at: to)
        // Groups that are empty right now keep their place for when they come back.
        groupOrder = names + groupOrder.filter { !names.contains($0) }
    }
    func inOrder(_ names: [String]) -> [String] {
        let known = groupOrder.filter(names.contains)
        return known + names.filter { !known.contains($0) }
    }

    func isOpen(_ section: Section) -> Bool { section.folded == flipped.contains(section.name) }
    mutating func flip(_ section: String) {
        if let i = flipped.firstIndex(of: section) { flipped.remove(at: i) } else { flipped.append(section) }
    }
}

extension SavedView.Column {
    var usual: Double {
        switch self {
        case .status: return 130
        case .assignee, .reporter: return 150
        case .due, .updated, .priority: return 95
        case .type: return 120
        case .feature: return 200
        case .key: return 130
        }
    }
}
