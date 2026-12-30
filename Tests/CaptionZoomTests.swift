import Foundation

@main enum CaptionZoomTests {
    static func main() {
        precondition(CaptionZoom.shortcut("=", from: 1) == 1.1)
        precondition(CaptionZoom.shortcut("+", from: 1) == 1.1)
        precondition(CaptionZoom.shortcut("-", from: 1) == 0.9)
        precondition(CaptionZoom.shortcut("0", from: 1.4) == 1)
        precondition(CaptionZoom.shortcut("c", from: 1) == nil)
        precondition(CaptionZoom.snapped(1.23) == 1.2)
        precondition(CaptionZoom.snapped(0.05) == 0.7)
        precondition(CaptionZoom.snapped(4) == 1.5)
        precondition(CaptionZoom.bounded(.nan) == 1)
        for step in 7...15 {
            let scale = Double(step) / 10
            let up = CaptionZoom.shortcut("+", from: scale)!
            let down = CaptionZoom.shortcut("-", from: scale)!
            precondition(up == Double(min(15, step + 1)) / 10)
            precondition(down == Double(max(7, step - 1)) / 10)
        }
        print("Caption zoom, shortcut bounds and pinch rounding passed")
    }
}
