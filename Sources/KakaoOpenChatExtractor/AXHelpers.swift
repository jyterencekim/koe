import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

enum AXErrorInfo: Error, CustomStringConvertible {
    case appNotRunning
    case accessibilityNotTrusted
    case windowNotFound(String)
    case actionFailed(String)
    case timeout(String)

    var description: String {
        switch self {
        case .appNotRunning: return "KakaoTalk (com.kakao.KakaoTalkMac) is not running."
        case .accessibilityNotTrusted: return "Accessibility permission is not granted (AXIsProcessTrusted() == false). Grant permission in System Settings > Privacy & Security > Accessibility."
        case .windowNotFound(let msg): return "Window not found: \(msg)"
        case .actionFailed(let msg): return "AX action failed: \(msg)"
        case .timeout(let msg): return "Timed out: \(msg)"
        }
    }
}

struct AXWindowInfo: Codable {
    var index: Int
    var title: String
    var subrole: String
    var identifier: String
    var x: Int
    var y: Int
    var width: Int
    var height: Int
    var childCount: Int
}

enum AXHelpers {
    static let kakaoBundleID = "com.kakao.KakaoTalkMac"

    static func isTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    static func findKakaoApp() -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first {
            $0.bundleIdentifier == kakaoBundleID
        }
    }

    static func makeAppElement(for app: NSRunningApplication) -> AXUIElement {
        let el = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(el, 3.0)
        return el
    }

    static func enableEnhancedAccessibility(on el: AXUIElement) {
        AXUIElementSetAttributeValue(el, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(el, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
    }

    static func rawAttr(_ el: AXUIElement, _ attr: String) -> AnyObject? {
        var value: AnyObject?
        let err = AXUIElementCopyAttributeValue(el, attr as CFString, &value)
        guard err == .success else { return nil }
        return value
    }

    static func strAttr(_ el: AXUIElement, _ attr: String) -> String? {
        guard let v = rawAttr(el, attr) else { return nil }
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        if let url = v as? URL { return url.absoluteString }
        return nil
    }

    static func doubleAttr(_ el: AXUIElement, _ attr: String) -> Double? {
        guard let v = rawAttr(el, attr) else { return nil }
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) }
        return nil
    }

    static func boolAttr(_ el: AXUIElement, _ attr: String) -> Bool? {
        guard let v = rawAttr(el, attr) else { return nil }
        if let n = v as? NSNumber { return n.boolValue }
        return nil
    }

    static func setAttr(_ el: AXUIElement, _ attr: String, value: CFTypeRef) -> AXError {
        AXUIElementSetAttributeValue(el, attr as CFString, value)
    }

    static func isAttrSettable(_ el: AXUIElement, _ attr: String) -> Bool {
        var settable = DarwinBoolean(false)
        let err = AXUIElementIsAttributeSettable(el, attr as CFString, &settable)
        return err == .success && settable.boolValue
    }

    static func role(_ el: AXUIElement) -> String {
        strAttr(el, kAXRoleAttribute) ?? ""
    }

    static func subrole(_ el: AXUIElement) -> String {
        strAttr(el, kAXSubroleAttribute) ?? ""
    }

    static func title(_ el: AXUIElement) -> String {
        strAttr(el, kAXTitleAttribute) ?? ""
    }

    static func valueString(_ el: AXUIElement) -> String {
        strAttr(el, kAXValueAttribute) ?? ""
    }

    static func desc(_ el: AXUIElement) -> String {
        strAttr(el, kAXDescriptionAttribute) ?? ""
    }

    static func help(_ el: AXUIElement) -> String {
        strAttr(el, kAXHelpAttribute) ?? ""
    }

    static func identifier(_ el: AXUIElement) -> String {
        strAttr(el, kAXIdentifierAttribute) ?? ""
    }

    static func children(_ el: AXUIElement) -> [AXUIElement] {
        (rawAttr(el, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }

    static func rows(_ el: AXUIElement) -> [AXUIElement] {
        (rawAttr(el, kAXRowsAttribute) as? [AXUIElement]) ?? []
    }

    static func visibleRows(_ el: AXUIElement) -> [AXUIElement] {
        (rawAttr(el, kAXVisibleRowsAttribute) as? [AXUIElement]) ?? []
    }

    static func windows(_ axApp: AXUIElement) -> [AXUIElement] {
        (rawAttr(axApp, kAXWindowsAttribute) as? [AXUIElement]) ?? []
    }

    static func frame(_ el: AXUIElement) -> CGRect {
        var p = CGPoint.zero
        var s = CGSize.zero
        if let pv = rawAttr(el, kAXPositionAttribute), CFGetTypeID(pv) == AXValueGetTypeID() {
            AXValueGetValue(pv as! AXValue, .cgPoint, &p)
        }
        if let sv = rawAttr(el, kAXSizeAttribute), CFGetTypeID(sv) == AXValueGetTypeID() {
            AXValueGetValue(sv as! AXValue, .cgSize, &s)
        }
        return CGRect(origin: p, size: s)
    }

    static func windowInfoList(_ axApp: AXUIElement) -> [AXWindowInfo] {
        windows(axApp).enumerated().map { idx, w in
            let f = frame(w)
            return AXWindowInfo(
                index: idx,
                title: title(w),
                subrole: subrole(w),
                identifier: identifier(w),
                x: Int(f.origin.x),
                y: Int(f.origin.y),
                width: Int(f.size.width),
                height: Int(f.size.height),
                childCount: children(w).count
            )
        }
    }

    static func findWindow(axApp: AXUIElement, room: String?, windowIndex: Int?) throws -> AXUIElement {
        let wins = windows(axApp)
        if let idx = windowIndex {
            guard idx >= 0 && idx < wins.count else {
                throw AXErrorInfo.windowNotFound("index \(idx) out of range (0..<\(wins.count))")
            }
            return wins[idx]
        }
        if let room = room, !room.isEmpty {
            if let exact = wins.first(where: { title($0) == room }) {
                return exact
            }
            if let contains = wins.first(where: { title($0).localizedCaseInsensitiveContains(room) }) {
                return contains
            }
            throw AXErrorInfo.windowNotFound("no window matching title '\(room)'")
        }
        // Default: first non-main, non-empty titled window
        if let chat = wins.first(where: {
            let t = title($0)
            return !t.isEmpty && t != "KakaoTalk"
        }) {
            return chat
        }
        guard let first = wins.first else {
            throw AXErrorInfo.windowNotFound("no KakaoTalk windows open")
        }
        return first
    }

    static func press(_ el: AXUIElement) -> AXError {
        AXUIElementPerformAction(el, kAXPressAction as CFString)
    }

    static func raise(_ el: AXUIElement) {
        _ = AXUIElementPerformAction(el, kAXRaiseAction as CFString)
    }

    static func actions(_ el: AXUIElement) -> [String] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(el, &names) == .success,
              let arr = names as? [String] else { return [] }
        return arr
    }

    static func findFirst(_ root: AXUIElement, maxDepth: Int = 12, maxNodes: Int = 2500, skipRoles: Set<String> = [], where predicate: (AXUIElement) -> Bool) -> AXUIElement? {
        var queue: [(AXUIElement, Int)] = [(root, 0)]
        var idx = 0
        var visited = 0
        while idx < queue.count && visited < maxNodes {
            let (el, depth) = queue[idx]
            idx += 1
            visited += 1
            if predicate(el) { return el }
            if depth >= maxDepth { continue }
            if depth > 0 && skipRoles.contains(role(el)) { continue }
            for c in children(el) {
                queue.append((c, depth + 1))
            }
        }
        return nil
    }

    static func findAll(_ root: AXUIElement, maxDepth: Int = 12, maxNodes: Int = 2500, where predicate: (AXUIElement) -> Bool) -> [AXUIElement] {
        var results: [AXUIElement] = []
        var visited = 0
        func dfs(_ el: AXUIElement, depth: Int) {
            if visited >= maxNodes { return }
            visited += 1
            if predicate(el) { results.append(el) }
            if depth >= maxDepth { return }
            for c in children(el) {
                dfs(c, depth: depth + 1)
                if visited >= maxNodes { return }
            }
        }
        dfs(root, depth: 0)
        return results
    }

    static func isSameElement(_ a: AXUIElement, _ b: AXUIElement) -> Bool {
        CFEqual(a, b)
    }

    static func findWindowID(pid: pid_t, frame targetFrame: CGRect) -> CGWindowID? {
        guard let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        var bestID: CGWindowID?
        var bestScore = CGFloat.greatestFiniteMagnitude
        for info in list {
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t, ownerPID == pid,
                  let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  let wid = info[kCGWindowNumber as String] as? CGWindowID else {
                continue
            }
            let diff = abs(bounds.origin.x - targetFrame.origin.x)
                + abs(bounds.origin.y - targetFrame.origin.y)
                + abs(bounds.size.width - targetFrame.size.width)
                + abs(bounds.size.height - targetFrame.size.height)
            if diff <= 8.0 && diff < bestScore {
                bestScore = diff
                bestID = wid
            }
        }
        return bestID
    }

    private static func tagWindowID(_ event: CGEvent, windowID: CGWindowID?) {
        if let wid = windowID {
            let wid64 = Int64(wid)
            // kCGMouseEventWindowUnderMousePointer (91) & kCGMouseEventWindowUnderMousePointerThatCanHandleThisEvent (92)
            if let f91 = CGEventField(rawValue: 91) { event.setIntegerValueField(f91, value: wid64) }
            if let f92 = CGEventField(rawValue: 92) { event.setIntegerValueField(f92, value: wid64) }
        }
    }

    /// Sends a mouse click directly to the target PID without moving the real hardware cursor or stealing focus.
    static func postClickToPid(_ pid: pid_t, windowID: CGWindowID?, at point: CGPoint) {
        guard let move = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left),
              let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
              let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left) else {
            return
        }
        down.setIntegerValueField(.mouseEventClickState, value: 1)
        up.setIntegerValueField(.mouseEventClickState, value: 1)
        for ev in [move, down, up] { tagWindowID(ev, windowID: windowID) }
        move.postToPid(pid)
        usleep(12_000)
        down.postToPid(pid)
        usleep(18_000)
        up.postToPid(pid)
    }

    /// Sends a double-click directly to the target PID without moving the real hardware cursor or stealing focus.
    static func postDoubleClickToPid(_ pid: pid_t, windowID: CGWindowID?, at point: CGPoint) {
        guard let move = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left),
              let down1 = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
              let up1 = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left),
              let down2 = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
              let up2 = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left) else {
            return
        }
        down1.setIntegerValueField(.mouseEventClickState, value: 1)
        up1.setIntegerValueField(.mouseEventClickState, value: 1)
        down2.setIntegerValueField(.mouseEventClickState, value: 2)
        up2.setIntegerValueField(.mouseEventClickState, value: 2)
        for ev in [move, down1, up1, down2, up2] { tagWindowID(ev, windowID: windowID) }
        move.postToPid(pid)
        usleep(12_000)
        down1.postToPid(pid)
        usleep(15_000)
        up1.postToPid(pid)
        usleep(30_000)
        down2.postToPid(pid)
        usleep(15_000)
        up2.postToPid(pid)
    }

    static func postKey(keyCode: CGKeyCode, flags: CGEventFlags = []) {
        guard let src = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: false) else {
            return
        }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        usleep(30_000)
        up.post(tap: .cghidEventTap)
    }

    static func postMouseClick(at point: CGPoint) {
        guard let src = CGEventSource(stateID: .hidSystemState),
              let move = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left),
              let down = CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
              let up = CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left) else {
            return
        }
        move.post(tap: .cghidEventTap)
        usleep(20_000)
        down.post(tap: .cghidEventTap)
        usleep(30_000)
        up.post(tap: .cghidEventTap)
    }

    static func postScroll(at point: CGPoint, deltaY: Int32) {
        guard let src = CGEventSource(stateID: .hidSystemState),
              let move = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left),
              let scroll = CGEvent(scrollWheelEvent2Source: src, units: .pixel, wheelCount: 1, wheel1: deltaY, wheel2: 0, wheel3: 0) else {
            return
        }
        scroll.location = point
        move.post(tap: .cghidEventTap)
        usleep(10_000)
        scroll.post(tap: .cghidEventTap)
    }

    static func dumpTree(
        _ el: AXUIElement,
        depth: Int = 0,
        maxDepth: Int = 10,
        count: inout Int,
        maxNodes: Int = 400,
        skipTableRowsAfter: Int? = nil,
        showActions: Bool = false
    ) {
        if depth > maxDepth || count >= maxNodes { return }
        count += 1
        let r = role(el)
        let sr = subrole(el)
        let id = identifier(el)
        let t = title(el)
        let d = desc(el)
        let h = help(el)
        let v = valueString(el)
        let f = frame(el)
        let ch = children(el)

        var parts: [String] = [r.isEmpty ? "?" : r]
        if !sr.isEmpty { parts.append("sub=\(sr)") }
        if !id.isEmpty { parts.append("id=\(id)") }
        if !t.isEmpty { parts.append("title=\(oneLine(t, 60))") }
        if !d.isEmpty { parts.append("desc=\(oneLine(d, 60))") }
        if !h.isEmpty { parts.append("help=\(oneLine(h, 60))") }
        if !v.isEmpty { parts.append("val=\(oneLine(v, 80))") }
        if showActions {
            let acts = actions(el)
            if !acts.isEmpty { parts.append("acts=[\(acts.joined(separator: ","))]") }
        }
        parts.append("ch=\(ch.count)")
        parts.append("(\(Int(f.origin.x)),\(Int(f.origin.y)),\(Int(f.size.width))x\(Int(f.size.height)))")

        print(String(repeating: "  ", count: depth) + parts.joined(separator: " | "))

        if r == "AXTable", let limit = skipTableRowsAfter {
            let totalRows = ch.count
            for (idx, c) in ch.prefix(limit).enumerated() {
                if count >= maxNodes { return }
                print(String(repeating: "  ", count: depth + 1) + "[child \(idx)/\(totalRows)]")
                dumpTree(c, depth: depth + 2, maxDepth: maxDepth, count: &count, maxNodes: maxNodes, skipTableRowsAfter: skipTableRowsAfter, showActions: showActions)
            }
            if totalRows > limit {
                print(String(repeating: "  ", count: depth + 1) + "... (\(totalRows - limit) more children in AXTable)")
            }
            return
        }

        for c in ch {
            if count >= maxNodes { return }
            dumpTree(c, depth: depth + 1, maxDepth: maxDepth, count: &count, maxNodes: maxNodes, skipTableRowsAfter: skipTableRowsAfter, showActions: showActions)
        }
    }

    static func oneLine(_ s: String, _ limit: Int) -> String {
        let cleaned = s.replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "\r", with: "")
        if cleaned.count <= limit { return cleaned }
        return String(cleaned.prefix(limit)) + "…"
    }

    static func waitUntil(timeout: TimeInterval, pollMs: UInt32 = 50, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            usleep(pollMs * 1000)
        }
        return condition()
    }
}
