import AppKit
import ApplicationServices

struct PlayerWindow: Identifiable, Equatable {
    let id: CGWindowID
    let pid: pid_t
    let name: String
    let frame: CGRect // AppKit screen coordinates, in points
}

/// Keep the selected window in memory only. An adjustment is reversible
/// while the same window is still at the size and position we requested.
struct PlayerAdjustment {
    let original: PlayerWindow
    let height: CGFloat

    func matches(_ actual: PlayerWindow) -> Bool {
        actual.id == original.id && actual.pid == original.pid &&
        actual.frame.minX == original.frame.minX && actual.frame.width == original.frame.width &&
        actual.frame.maxY == original.frame.maxY && abs(actual.frame.height - height) <= 1
    }
}

@MainActor enum PlayerWindows {
    static func choices() -> [PlayerWindow] {
        windows().filter { $0.frame.width >= SubtitleLayout.minimum.width && $0.frame.height >= 200 }
    }

    static func current(_ window: PlayerWindow) -> PlayerWindow? {
        windows(id: window.id).first { $0.id == window.id && $0.pid == window.pid }
    }

    // Read app names and bounds only. Looking up a chosen ID also works after
    // the player has been resized below the picker's minimum size.
    private static func windows(id: CGWindowID? = nil) -> [PlayerWindow] {
        let options: CGWindowListOption = id == nil ? [.optionOnScreenOnly, .excludeDesktopElements] : .optionIncludingWindow
        guard let top = NSScreen.screens.first?.frame.maxY,
              let rows = CGWindowListCopyWindowInfo(options, id ?? kCGNullWindowID) as? [[String: Any]]
        else { return [] }

        return rows.compactMap { row in
            guard row[kCGWindowIsOnscreen as String] as? Bool == true,
                  row[kCGWindowLayer as String] as? Int == 0,
                  let alpha = row[kCGWindowAlpha as String] as? Double, alpha > 0,
                  let number = row[kCGWindowNumber as String] as? CGWindowID,
                  let pid = row[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
                  let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular,
                  app.isFinishedLaunching, let name = app.localizedName,
                  let bounds = row[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary), !rect.isEmpty
            else { return nil }
            // Quartz and Accessibility share a top-left origin on the primary
            // display, even if the player is on a different screen.
            let frame = CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height)
            return PlayerWindow(id: number, pid: pid, name: name, frame: frame)
        }
    }

    static var canResize: Bool { AXIsProcessTrusted() }

    static func requestAccess() {
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
    }

    // Public AX APIs do not link a window to its Quartz ID. Require one
    // matching frame in both lists and recheck the selected ID before writing.
    static func resize(_ window: PlayerWindow, toHeight height: CGFloat) -> Bool {
        guard height.isFinite, height > 0, canResize, let top = NSScreen.screens.first?.frame.maxY else { return false }
        let samePlace = windows().filter { $0.pid == window.pid && matches($0.frame, window.frame) }
        guard samePlace.count == 1, samePlace.first?.id == window.id else { return false }

        let app = AXUIElementCreateApplication(window.pid)
        var value: CFTypeRef?
        guard AXUIElementSetMessagingTimeout(app, 0.1) == .success,
              AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let elements = value as? [AXUIElement] else { return false }

        let expected = CGRect(x: window.frame.minX, y: top - window.frame.maxY,
                              width: window.frame.width, height: window.frame.height)
        let deadline = CACurrentMediaTime() + 0.4
        var target: AXUIElement?
        var size = CGSize.zero
        for element in elements {
            guard CACurrentMediaTime() < deadline,
                  AXUIElementSetMessagingTimeout(element, 0.1) == .success,
                  let frame = bounds(of: element) else { return false }
            guard matches(frame, expected) else { continue }
            guard target == nil else { return false }
            target = element
            size = CGSize(width: frame.width, height: height)
        }

        // Changing AXSize alone leaves the top-left corner in place. The app
        // may enforce its own minimum height, so the caller reads back bounds.
        var writable = DarwinBoolean(false)
        guard let target, isStandardWindow(target),
              AXUIElementIsAttributeSettable(target, kAXSizeAttribute as CFString, &writable) == .success,
              writable.boolValue, let newSize = AXValueCreate(.cgSize, &size),
              current(window)?.frame == window.frame else { return false }
        return AXUIElementSetAttributeValue(target, kAXSizeAttribute as CFString, newSize) == .success
    }

    private static func matches(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= 2 && abs(a.minY - b.minY) <= 2 &&
        abs(a.width - b.width) <= 2 && abs(a.height - b.height) <= 2
    }

    private static func attributes(_ names: [String], of element: AXUIElement) -> [AnyObject]? {
        var raw: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &raw) == .success,
              let values = raw as? [AnyObject], values.count == names.count else { return nil }
        return values
    }

    private static func bounds(of element: AXUIElement) -> CGRect? {
        var point = CGPoint.zero
        var size = CGSize.zero
        guard let pair = attributes([kAXPositionAttribute, kAXSizeAttribute], of: element),
              pair.allSatisfy({ CFGetTypeID($0) == AXValueGetTypeID() }),
              AXValueGetValue(pair[0] as! AXValue, .cgPoint, &point),
              AXValueGetValue(pair[1] as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }

    private static func isStandardWindow(_ element: AXUIElement) -> Bool {
        let names = [kAXSubroleAttribute, kAXMinimizedAttribute, "AXFullScreen"]
        guard let values = attributes(names, of: element) else { return false }
        return values[0] as? String == kAXStandardWindowSubrole &&
            values[1] as? Bool == false && values[2] as? Bool == false
    }
}
