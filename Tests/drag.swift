// Drags with the mouse, for the picture run: swift drag.swift x1 y1 x2 y2, counted from the top left of the screen.
import CoreGraphics
import Foundation

let a = CommandLine.arguments.dropFirst().compactMap(Double.init)
let from = CGPoint(x: a[0], y: a[1]), to = CGPoint(x: a[2], y: a[3])
func send(_ type: CGEventType, _ p: CGPoint) {
    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
    usleep(25_000)
}
send(.mouseMoved, from); usleep(200_000)
send(.leftMouseDown, from); usleep(300_000)
for i in 1...30 { let t = Double(i) / 30; send(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)) }
usleep(500_000)
send(.leftMouseUp, to)
usleep(300_000)
