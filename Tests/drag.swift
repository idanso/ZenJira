// Uses the mouse and keyboard, for the picture run. Places are counted from the top left of ZenJira's window.
//   drag x1 y1 x2 y2     drags
//   drag click x y       clicks quickly, which leaves a menu open
//   drag pick x y        clicks in the small list that is open, counted from its own top left
//   drag start           presses ⌘↩
//   drag close           presses esc
//   drag full            presses ⇧⌘F
//   drag type a/b        types a, Return, b
//   drag scroll 9        turns the wheel, in lines (up below zero), with the mouse over the page or at an x
import CoreGraphics
import Foundation

func send(_ event: CGEvent?) { event?.post(tap: .cghidEventTap); usleep(25_000) }

let word = CommandLine.arguments[1]
if word == "full" {
    for down in [true, false] { let key = CGEvent(keyboardEventSource: nil, virtualKey: 3, keyDown: down); key?.flags = [.maskCommand, .maskShift]; send(key) }
    exit(0)
}
if word == "type" {
    for c in CommandLine.arguments[2] {
        for down in [true, false] {
            let key = CGEvent(keyboardEventSource: nil, virtualKey: c == "/" ? 36 : 0, keyDown: down)
            key?.flags = []
            if c != "/" { var units = Array(String(c).utf16); key?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: &units) }
            send(key)
        }
        usleep(40_000)
    }
    exit(0)
}
if word == "start" || word == "close" {
    for down in [true, false] {
        let key = CGEvent(keyboardEventSource: nil, virtualKey: word == "start" ? 36 : 53, keyDown: down)
        if word == "start" { key?.flags = .maskCommand }
        send(key)
    }
    exit(0)
}
let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
let sizes = windows.filter { $0[kCGWindowOwnerName as String] as? String == "ZenJira" && $0[kCGWindowLayer as String] as? Int == 0 }
    .compactMap { ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }
guard let window = sizes.max(by: { $0.width * $0.height < $1.width * $1.height }) else { print("no ZenJira window"); exit(1) }
let a = CommandLine.arguments.dropFirst().compactMap(Double.init)
func mouse(_ type: CGEventType, _ p: CGPoint) { send(CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)) }
if word == "click" || word == "pick" {
    var on = window
    if word == "pick" {
        let all = windows.filter { $0[kCGWindowOwnerName as String] as? String == "ZenJira" }.compactMap { ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }
        guard let list = all.first(where: { (200...420).contains($0.width) && (80...420).contains($0.height) }) else { print("no list is open", all); exit(1) }
        on = list
    }
    let p = CGPoint(x: on.minX + a[0], y: on.minY + a[1])
    mouse(.mouseMoved, p); usleep(200_000); mouse(.leftMouseDown, p); mouse(.leftMouseUp, p)
    exit(0)
}
let from = word == "scroll" ? .zero : CGPoint(x: window.minX + a[0], y: window.minY + a[1]), to = word == "scroll" ? .zero : CGPoint(x: window.minX + a[2], y: window.minY + a[3])
if word == "scroll" {
    mouse(.mouseMoved, CGPoint(x: window.minX + (a.count > 1 ? a[1] : 300), y: window.minY + 200)); usleep(200_000)
    for _ in 0..<Int(abs(a[0])) {
        let turn = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: a[0] < 0 ? 5 : -5, wheel2: 0, wheel3: 0)
        turn?.flags = []      // ⇧⌘F can still count as held, and with ⇧ the wheel goes sideways
        send(turn)
    }
    exit(0)
}
mouse(.mouseMoved, from); usleep(200_000)
mouse(.leftMouseDown, from); usleep(300_000)
for i in 1...30 { let t = Double(i) / 30; mouse(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)) }
usleep(500_000)
mouse(.leftMouseUp, to)
usleep(300_000)
