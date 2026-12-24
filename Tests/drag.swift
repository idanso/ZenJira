// Uses the mouse and keyboard, for the picture run. Places are counted from the top left of ZenJira's window.
//   drag x1 y1 x2 y2     drags
//   drag start           presses ⌘↩
import CoreGraphics
import Foundation

func send(_ event: CGEvent?) { event?.post(tap: .cghidEventTap); usleep(25_000) }

if CommandLine.arguments.last == "start" {
    for down in [true, false] {
        let key = CGEvent(keyboardEventSource: nil, virtualKey: 36, keyDown: down)
        key?.flags = .maskCommand
        send(key)
    }
    exit(0)
}
let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
let sizes = windows.filter { $0[kCGWindowOwnerName as String] as? String == "ZenJira" && $0[kCGWindowLayer as String] as? Int == 0 }
    .compactMap { ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }
guard let window = sizes.max(by: { $0.width * $0.height < $1.width * $1.height }) else { print("no ZenJira window"); exit(1) }
let a = CommandLine.arguments.dropFirst().compactMap(Double.init)
let from = CGPoint(x: window.minX + a[0], y: window.minY + a[1]), to = CGPoint(x: window.minX + a[2], y: window.minY + a[3])
func mouse(_ type: CGEventType, _ p: CGPoint) { send(CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)) }
mouse(.mouseMoved, from); usleep(200_000)
mouse(.leftMouseDown, from); usleep(300_000)
for i in 1...30 { let t = Double(i) / 30; mouse(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)) }
usleep(500_000)
mouse(.leftMouseUp, to)
usleep(300_000)
