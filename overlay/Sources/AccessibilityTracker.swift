import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

enum AntigravityPageMode: String, Equatable {
    case welcomeStandby
    case activeChat
    case noComposer
    case denied
    case warmingUp
    case inactive
}

enum ComposerGeometrySource: String, Equatable {
    case card
    case editable
    case none
}

struct AXTrackingSnapshot: Equatable {
    let generation: UInt64
    let accessibilityGranted: Bool
    let pageMode: AntigravityPageMode
    let geometrySource: ComposerGeometrySource
    let editableRect: CGRect?         // Window-local AppKit coords (y=0 bottom)
    let verifiedCardRect: CGRect?     // Measured enclosing composer card rect (no hardcoded guess)
    let detectedSidebarX: CGFloat?    // Window-local X of sidebar right edge
    let needsWarmupRetry: Bool
    let summary: String
    let debugSample: [String]

    var anchorRect: CGRect? { verifiedCardRect ?? editableRect }

    static let inactive = AXTrackingSnapshot(
        generation: 0,
        accessibilityGranted: false,
        pageMode: .inactive,
        geometrySource: .none,
        editableRect: nil,
        verifiedCardRect: nil,
        detectedSidebarX: nil,
        needsWarmupRetry: false,
        summary: "等待 Antigravity 激活",
        debugSample: []
    )
}

private struct ComposerCandidate {
    let element: AXUIElement
    let editableRect: CGRect
    let verifiedCardRect: CGRect?
    let score: Int
    let role: String
    let hintTag: String
    let cardNote: String
}

private struct PendingProbeRequest {
    let generation: UInt64
    let pid: pid_t?
    let windowNumber: Int?
    let windowFrame: NSRect?
    let antigravityFrontmost: Bool
    let primaryHeight: CGFloat
    let hints: AxHintsConfig
    let forceFullScan: Bool
    let completion: (AXTrackingSnapshot) -> Void
}

/// Zero-intrusion macOS Accessibility (`AXUIElement`) tracker for Antigravity's
/// chat composer & New Conversation standby page. Runs all IPC on a dedicated
/// serial queue with strict timeouts, generation coalescing, and warm-up retries.
final class AccessibilityTracker {
    private let axQueue = DispatchQueue(label: "com.agy-ambient.ax-tracker", qos: .userInteractive)
    private var manualAxEnabledPID: pid_t = 0
    private var lastManualAxRetry: CFAbsoluteTime = 0
    private var lastManualAxStatus: Int32 = -1
    private var cachedComposerElement: AXUIElement?
    private var cachedComposerPID: pid_t = 0
    private var cachedComposerWindowNumber: Int?
    private var cachedComposerMeta: (role: String, hintTag: String) = ("", "")
    private var lastFullScanAt: CFAbsoluteTime = 0
    private var lastGoodSnapshot: AXTrackingSnapshot?
    private var lastGoodAt: CFAbsoluteTime = 0
    private var latestGeneration: UInt64 = 0
    private var isScanning = false
    private var pendingRequest: PendingProbeRequest?

    // AXObserver attached on main run loop to trigger fast rescan on focus/layout changes
    private var observer: AXObserver?
    private var observedPID: pid_t = 0
    private var observedWindowElement: AXUIElement?
    private var lastLayoutNotifyAt: CFAbsoluteTime = 0
    private var onImmediateDirty: ((Bool) -> Void)?

    static func isTrusted(prompt: Bool = false) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func attachObserver(pid: pid_t, onDirty: @escaping (Bool) -> Void) {
        self.onImmediateDirty = onDirty
        guard AccessibilityTracker.isTrusted(prompt: false) else {
            detachObserver()
            return
        }
        if observedPID == pid && observer != nil { return }
        detachObserver()

        var newObserver: AXObserver?
        let callback: AXObserverCallback = { _, _, notification, refcon in
            guard let refcon = refcon else { return }
            let tracker = Unmanaged<AccessibilityTracker>.fromOpaque(refcon).takeUnretainedValue()
            let noteName = notification as String
            let isWindowSwitch = (noteName == kAXFocusedWindowChangedNotification
                || noteName == kAXMainWindowChangedNotification)

            // Throttle high-frequency layout bursts emitted on every keystroke while typing
            if noteName == kAXLayoutChangedNotification {
                let now = CFAbsoluteTimeGetCurrent()
                if (now - tracker.lastLayoutNotifyAt) < 0.09 {
                    return
                }
                tracker.lastLayoutNotifyAt = now
            }

            if isWindowSwitch {
                tracker.invalidateScanCache(clearHysteresis: false)
            }
            DispatchQueue.main.async {
                tracker.onImmediateDirty?(isWindowSwitch)
            }
        }

        let err = AXObserverCreate(pid, callback, &newObserver)
        guard err == .success, let obs = newObserver else { return }
        let appElem = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let notes: [String] = [
            kAXFocusedUIElementChangedNotification,
            kAXFocusedWindowChangedNotification,
            kAXMainWindowChangedNotification,
            kAXUIElementDestroyedNotification,
            kAXWindowResizedNotification,
            kAXWindowMovedNotification,
            kAXLayoutChangedNotification,
        ]
        for note in notes {
            _ = AXObserverAddNotification(obs, appElem, note as CFString, refcon)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        self.observer = obs
        self.observedPID = pid
        self.observedWindowElement = nil
    }

    func detachObserver() {
        if let obs = observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
            observer = nil
        }
        observedPID = 0
        observedWindowElement = nil
    }

    func invalidateScanCache(clearHysteresis: Bool) {
        axQueue.async { [weak self] in
            guard let self = self else { return }
            self.lastFullScanAt = 0
            if clearHysteresis {
                self.cachedComposerElement = nil
                self.lastGoodSnapshot = nil
                self.lastGoodAt = 0
            }
        }
    }

    /// Coalesced asynchronous AX probe with monotonic generation guard so obsolete
    /// pre-navigation results can never re-show a previous view's composer.
    func probeAsync(
        generation: UInt64,
        pid: pid_t?,
        windowNumber: Int?,
        windowFrame: NSRect?,
        antigravityFrontmost: Bool,
        hints: AxHintsConfig,
        forceFullScan: Bool = false,
        completion: @escaping (AXTrackingSnapshot) -> Void
    ) {
        let primaryHeight = NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.height
            ?? NSScreen.main?.frame.height
            ?? 900.0

        let req = PendingProbeRequest(
            generation: generation,
            pid: pid,
            windowNumber: windowNumber,
            windowFrame: windowFrame,
            antigravityFrontmost: antigravityFrontmost,
            primaryHeight: primaryHeight,
            hints: hints,
            forceFullScan: forceFullScan,
            completion: completion
        )

        axQueue.async { [weak self] in
            guard let self = self else { return }
            if generation > self.latestGeneration {
                self.latestGeneration = generation
            }
            if self.isScanning {
                self.pendingRequest = req
                return
            }
            self.runCoalescedLoop(initial: req)
        }
    }

    private func runCoalescedLoop(initial: PendingProbeRequest) {
        isScanning = true
        var current: PendingProbeRequest? = initial
        while let req = current {
            pendingRequest = nil
            // Skip stale request immediately if a newer generation has already arrived
            if req.generation < latestGeneration {
                current = pendingRequest
                continue
            }
            let snap = performProbeSync(req: req)
            if snap.generation >= latestGeneration {
                DispatchQueue.main.async {
                    req.completion(snap)
                }
            }
            current = pendingRequest
        }
        isScanning = false
    }

    /// Synchronous diagnostic probe (used by `--dump-ax` CLI flag).
    func dumpDiagnosticsSync(pid: pid_t, windowNumber: Int?, windowFrame: NSRect, hints: AxHintsConfig) -> AXTrackingSnapshot {
        let primaryHeight = NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.height
            ?? NSScreen.main?.frame.height
            ?? 900.0
        let req = PendingProbeRequest(
            generation: 1,
            pid: pid,
            windowNumber: windowNumber,
            windowFrame: windowFrame,
            antigravityFrontmost: true,
            primaryHeight: primaryHeight,
            hints: hints,
            forceFullScan: true,
            completion: { _ in }
        )
        return performProbeSync(req: req)
    }

    private func performProbeSync(req: PendingProbeRequest) -> AXTrackingSnapshot {
        let trusted = AccessibilityTracker.isTrusted(prompt: false)
        guard req.antigravityFrontmost, let pid = req.pid, let winFrame = req.windowFrame else {
            cachedComposerElement = nil
            lastGoodSnapshot = nil
            return AXTrackingSnapshot(
                generation: req.generation,
                accessibilityGranted: trusted,
                pageMode: .inactive,
                geometrySource: .none,
                editableRect: nil,
                verifiedCardRect: nil,
                detectedSidebarX: nil,
                needsWarmupRetry: false,
                summary: "等待 Antigravity 激活",
                debugSample: []
            )
        }

        guard trusted else {
            cachedComposerElement = nil
            lastGoodSnapshot = nil
            return AXTrackingSnapshot(
                generation: req.generation,
                accessibilityGranted: false,
                pageMode: .denied,
                geometrySource: .none,
                editableRect: nil,
                verifiedCardRect: nil,
                detectedSidebarX: nil,
                needsWarmupRetry: false,
                summary: "待授权：请在「隐私与安全性 → 辅助功能」勾选 Antigravity",
                debugSample: ["ax=not-trusted"]
            )
        }

        let appElem = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElem, 0.14)

        let now = CFAbsoluteTimeGetCurrent()
        if manualAxEnabledPID != pid || (now - lastManualAxRetry) > 4.0 {
            let err = AXUIElementSetAttributeValue(appElem, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            lastManualAxStatus = err.rawValue
            manualAxEnabledPID = pid
            lastManualAxRetry = now
        }

        // Check if focused window is a modal dialog/sheet covering main workspace
        if let focusedWin = axElementAttribute(appElem, kAXFocusedWindowAttribute) {
            let subrole = axStringAttribute(focusedWin, kAXSubroleAttribute) ?? ""
            if subrole == "AXDialog" || subrole == "AXSheet" || subrole == "AXSystemDialog" {
                cachedComposerElement = nil
                lastGoodSnapshot = nil
                return AXTrackingSnapshot(
                    generation: req.generation,
                    accessibilityGranted: true,
                    pageMode: .noComposer,
                    geometrySource: .none,
                    editableRect: nil,
                    verifiedCardRect: nil,
                    detectedSidebarX: nil,
                    needsWarmupRetry: false,
                    summary: "检测到弹窗/面板，特效已自动隐匿",
                    debugSample: ["focusedWin.subrole=\(subrole)"]
                )
            }
        }

        // Fast path: if cached composer element is still valid for the exact same PID & window,
        // passes full live candidate + multi-point occlusion validation, reuse it in O(1) even while typing.
        if !req.forceFullScan,
           cachedComposerPID == pid,
           cachedComposerWindowNumber == req.windowNumber,
           let cached = cachedComposerElement {
            if let verified = evaluateCandidate(cached, winFrame: winFrame, primaryHeight: req.primaryHeight, hints: req.hints),
               isComposerUnoccluded(candidate: verified, pid: pid, winFrame: winFrame, primaryHeight: req.primaryHeight) {
                let anchor = verified.verifiedCardRect ?? verified.editableRect
                let geomSource: ComposerGeometrySource = verified.verifiedCardRect != nil ? .card : .editable
                let mode = classifyPageMode(anchorRect: anchor, winFrame: winFrame, hints: req.hints)
                let snap = AXTrackingSnapshot(
                    generation: req.generation,
                    accessibilityGranted: true,
                    pageMode: mode.mode,
                    geometrySource: geomSource,
                    editableRect: verified.editableRect,
                    verifiedCardRect: verified.verifiedCardRect,
                    detectedSidebarX: mode.sidebarX,
                    needsWarmupRetry: false,
                    summary: formatSummary(mode: mode.mode, rect: anchor, source: geomSource),
                    debugSample: [
                        "fast-cache:\(cachedComposerMeta.role)@\(fmtRect(verified.editableRect))",
                        "geom=\(geomSource.rawValue)(\(verified.cardNote))",
                        "mode=\(mode.mode.rawValue)",
                    ]
                )
                lastGoodSnapshot = snap
                lastGoodAt = now
                return snap
            }
        }

        // Full bounded scan
        lastFullScanAt = now
        let scan = scanForComposer(
            appElem: appElem,
            pid: pid,
            winFrame: winFrame,
            primaryHeight: req.primaryHeight,
            hints: req.hints
        )

        if let best = scan.best {
            cachedComposerElement = best.element
            cachedComposerPID = pid
            cachedComposerWindowNumber = req.windowNumber
            cachedComposerMeta = (best.role, best.hintTag)

            let anchor = best.verifiedCardRect ?? best.editableRect
            let geomSource: ComposerGeometrySource = best.verifiedCardRect != nil ? .card : .editable
            let mode = classifyPageMode(anchorRect: anchor, winFrame: winFrame, hints: req.hints)
            var samples = scan.debugSample
            samples.append("picked:\(best.role)(s=\(best.score),\(best.hintTag))@\(fmtRect(best.editableRect))")
            samples.append("geom=\(geomSource.rawValue)(\(best.cardNote)) manualAx=\(lastManualAxStatus)")
            samples.append("mode=\(mode.mode.rawValue)")

            let snap = AXTrackingSnapshot(
                generation: req.generation,
                accessibilityGranted: true,
                pageMode: mode.mode,
                geometrySource: geomSource,
                editableRect: best.editableRect,
                verifiedCardRect: best.verifiedCardRect,
                detectedSidebarX: mode.sidebarX,
                needsWarmupRetry: false,
                summary: formatSummary(mode: mode.mode, rect: anchor, source: geomSource),
                debugSample: Array(samples.prefix(10))
            )
            lastGoodSnapshot = snap
            lastGoodAt = now
            return snap
        }

        // If Electron's web AX tree is still warming up (tiny visited count), hide effects cleanly
        // and request short off-main retries at ~110ms and ~320ms without flashing fallback.
        if scan.treeLikelyWarmingUp {
            cachedComposerElement = nil
            lastGoodSnapshot = nil
            return AXTrackingSnapshot(
                generation: req.generation,
                accessibilityGranted: true,
                pageMode: .warmingUp,
                geometrySource: .none,
                editableRect: nil,
                verifiedCardRect: nil,
                detectedSidebarX: nil,
                needsWarmupRetry: true,
                summary: "正在同步页面无障碍树…",
                debugSample: scan.debugSample + ["manualAx=\(lastManualAxStatus)", "warmingUp=true"]
            )
        }

        // Short 140ms hysteresis ONLY when not forced and same window had a valid composer moments ago
        if !req.forceFullScan,
           cachedComposerPID == pid,
           cachedComposerWindowNumber == req.windowNumber,
           let prev = lastGoodSnapshot,
           (prev.pageMode == .activeChat || prev.pageMode == .welcomeStandby),
           (now - lastGoodAt) < 0.14 {
            return AXTrackingSnapshot(
                generation: req.generation,
                accessibilityGranted: prev.accessibilityGranted,
                pageMode: prev.pageMode,
                geometrySource: prev.geometrySource,
                editableRect: prev.editableRect,
                verifiedCardRect: prev.verifiedCardRect,
                detectedSidebarX: prev.detectedSidebarX,
                needsWarmupRetry: false,
                summary: prev.summary,
                debugSample: prev.debugSample
            )
        }

        cachedComposerElement = nil
        lastGoodSnapshot = nil
        var samples = scan.debugSample
        samples.append("manualAx=\(lastManualAxStatus) mode=noComposer")
        return AXTrackingSnapshot(
            generation: req.generation,
            accessibilityGranted: true,
            pageMode: .noComposer,
            geometrySource: .none,
            editableRect: nil,
            verifiedCardRect: nil,
            detectedSidebarX: nil,
            needsWarmupRetry: false,
            summary: "当前界面无聊天输入框（特效已自动隐藏）",
            debugSample: Array(samples.prefix(10))
        )
    }

    // MARK: - Bounded Multi-Strategy Composer Discovery

    private func scanForComposer(
        appElem: AXUIElement,
        pid: pid_t,
        winFrame: NSRect,
        primaryHeight: CGFloat,
        hints: AxHintsConfig
    ) -> (best: ComposerCandidate?, treeLikelyWarmingUp: Bool, debugSample: [String]) {
        var candidates: [ComposerCandidate] = []
        var debugSample: [String] = []
        var seenRects: Set<String> = []

        func consider(_ elem: AXUIElement, source: String) {
            guard let cand = evaluateCandidate(elem, winFrame: winFrame, primaryHeight: primaryHeight, hints: hints) else {
                return
            }
            let key = "\(Int(cand.editableRect.origin.x / 6)):\(Int(cand.editableRect.origin.y / 6)):\(Int(cand.editableRect.width / 8))"
            guard !seenRects.contains(key) else { return }
            seenRects.insert(key)
            candidates.append(cand)
            if debugSample.count < 5 {
                debugSample.append("\(source):\(cand.role)(s=\(cand.score))@\(fmtRect(cand.editableRect))")
            }
        }

        // Strategy 1: Currently focused UI element and up to 4 ancestors (handles nested contenteditable nodes)
        if let focused = axElementAttribute(appElem, kAXFocusedUIElementAttribute) {
            var cur: AXUIElement? = focused
            for step in 0..<4 {
                guard let node = cur else { break }
                consider(node, source: step == 0 ? "focus" : "focusP\(step)")
                cur = axElementAttribute(node, kAXParentAttribute)
            }
        }

        // Strategy 2: O(1) hit-test grid across likely composer zones (bottom chat + center welcome + split pane)
        let probeNormPoints: [(CGFloat, CGFloat)] = [
            (0.56, 0.08), // Bottom-docked composer
            (0.42, 0.08), // Bottom composer when right side-pane is open
            (0.60, 0.14), // Multi-line bottom composer
            (0.56, 0.45), // Centered welcome/new-conversation composer
            (0.45, 0.48), // Centered welcome composer with side pane
            (0.56, 0.34), // Lower-middle welcome composer
        ]
        for (nx, ny) in probeNormPoints {
            let localX = winFrame.width * nx
            let localY = winFrame.height * ny
            let cgX = Float(winFrame.origin.x + localX)
            let cgY = Float(primaryHeight - (winFrame.origin.y + localY))
            var hit: AXUIElement?
            if AXUIElementCopyElementAtPosition(appElem, cgX, cgY, &hit) == .success, let h = hit {
                var cur: AXUIElement? = h
                for _ in 0..<4 {
                    guard let node = cur else { break }
                    consider(node, source: "hit")
                    cur = axElementAttribute(node, kAXParentAttribute)
                }
            }
        }

        // Strategy 3: Reverse-order bounded DFS from exact matched AXWindow
        var visited = 0
        var webAreasSeen = 0
        let rootWindow = findExactAXWindow(appElem: appElem, winFrame: winFrame, primaryHeight: primaryHeight)
        if let root = rootWindow {
            attachWindowObserverIfNeeded(root)
            var stack: [(AXUIElement, Int)] = [(root, 0)]
            while let (node, depth) = stack.popLast(), visited < hints.maxNodes {
                visited += 1
                let role = axStringAttribute(node, kAXRoleAttribute) ?? ""

                var nextDepth = depth
                if role == "AXWebArea" {
                    webAreasSeen += 1
                    if depth >= 1 {
                        let title = (axStringAttribute(node, kAXTitleAttribute) ?? "").lowercased()
                        let url = (axStringAttribute(node, "AXURL") ?? "").lowercased()
                        if title.contains("ambient studio")
                            || title.contains("codex")
                            || url.hasPrefix("ui://")
                            || url.hasPrefix("about:")
                            || url.hasPrefix("blob:")
                            || url.hasPrefix("data:") {
                            continue
                        }
                        if depth >= 2 { continue }
                    }
                    nextDepth = depth + 1
                }

                if role == "AXTextArea" || role == "AXTextField" || role == "AXGroup" {
                    consider(node, source: "dfs")
                }

                if candidates.contains(where: { $0.score >= 100 }) && visited > 95 {
                    break
                }

                if let children = axChildren(node), !children.isEmpty {
                    if children.count > 36 {
                        let tail = children.suffix(18)
                        let head = children.prefix(8)
                        for ch in head { stack.append((ch, nextDepth)) }
                        for ch in tail { stack.append((ch, nextDepth)) }
                    } else {
                        for ch in children {
                            stack.append((ch, nextDepth))
                        }
                    }
                }
            }
        }

        let treeWarmingUp = (rootWindow != nil && visited <= 12 && candidates.isEmpty)
        if debugSample.isEmpty {
            debugSample.append("visited=\(visited) webAreas=\(webAreasSeen) cands=0")
        }

        let sorted = candidates.sorted { $0.score > $1.score }
        for cand in sorted {
            if isComposerUnoccluded(candidate: cand, pid: pid, winFrame: winFrame, primaryHeight: primaryHeight) {
                return (cand, false, debugSample)
            }
        }
        return (nil, treeWarmingUp, debugSample)
    }

    private func attachWindowObserverIfNeeded(_ winElem: AXUIElement) {
        guard let obs = observer else { return }
        if let prev = observedWindowElement, CFEqual(prev, winElem) { return }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        _ = AXObserverAddNotification(obs, winElem, kAXLayoutChangedNotification as CFString, refcon)
        _ = AXObserverAddNotification(obs, winElem, kAXTitleChangedNotification as CFString, refcon)
        observedWindowElement = winElem
    }

    private func evaluateCandidate(
        _ elem: AXUIElement,
        winFrame: NSRect,
        primaryHeight: CGFloat,
        hints: AxHintsConfig
    ) -> ComposerCandidate? {
        let role = axStringAttribute(elem, kAXRoleAttribute) ?? ""
        guard role == "AXTextArea" || role == "AXTextField" || role == "AXGroup" else {
            return nil
        }
        if role == "AXSearchField" { return nil }

        if role == "AXGroup" {
            let roleDesc = (axStringAttribute(elem, kAXRoleDescriptionAttribute) ?? "").lowercased()
            let subrole = (axStringAttribute(elem, kAXSubroleAttribute) ?? "").lowercased()
            let editable = axBoolAttribute(elem, "AXEditable") ?? false
            if !editable && !roleDesc.contains("text") && !subrole.contains("textbox") {
                return nil
            }
        }

        if isInsideExcludedIframe(elem) {
            return nil
        }

        guard let localRect = axLocalFrame(elem, winFrame: winFrame, primaryHeight: primaryHeight),
              isRectPlausibleComposer(localRect, winSize: winFrame.size, hints: hints) else {
            return nil
        }

        let placeholder = (axStringAttribute(elem, kAXPlaceholderValueAttribute) ?? "").lowercased()
        let desc = (axStringAttribute(elem, kAXDescriptionAttribute) ?? "").lowercased()
        let title = (axStringAttribute(elem, kAXTitleAttribute) ?? "").lowercased()
        let domId = (axStringAttribute(elem, "AXDOMIdentifier") ?? "").lowercased()
        let domClasses = axStringArrayAttribute(elem, "AXDOMClassList").joined(separator: " ").lowercased()
        let meta = [placeholder, desc, title, domId, domClasses].joined(separator: " ")

        for bad in hints.ignoreKeywords {
            if !bad.isEmpty && meta.contains(bad.lowercased()) {
                return nil
            }
        }

        if meta.contains("monaco") || meta.contains("codemirror") || meta.contains("xterm") || meta.contains("terminal") {
            return nil
        }

        var matchedKeyword = false
        var hintTag = "ctx"
        for kw in hints.composerKeywords {
            if !kw.isEmpty && meta.contains(kw.lowercased()) {
                matchedKeyword = true
                hintTag = kw
                break
            }
        }

        // Measure enclosing composer card (strictly verified, zero hardcoded guessing)
        let cardCheck = measureVerifiedComposerCard(elem, baseLocalRect: localRect, winFrame: winFrame, primaryHeight: primaryHeight)

        // Require positive chat context: either matched composer keyword OR corroborated by composer toolbar controls
        // (e.g. Send / Attach / Model buttons inside the enclosing card). Single-line AXTextField always needs a keyword.
        if role == "AXTextField" && !matchedKeyword {
            return nil
        }
        if !matchedKeyword && !cardCheck.hasControls {
            return nil
        }

        var score = 0
        if role == "AXTextArea" {
            score += 55
        } else if role == "AXGroup" {
            score += 38
        } else {
            score += 15
        }
        if matchedKeyword { score += 45 }
        if cardCheck.hasControls { score += 28 }
        if axBoolAttribute(elem, kAXFocusedAttribute) == true { score += 16 }
        if localRect.minX >= 140 || localRect.width >= winFrame.width * 0.34 { score += 16 }
        if localRect.minY < winFrame.height * 0.68 { score += 12 }
        if localRect.height >= 32 { score += 8 }
        if localRect.width >= 340 { score += 8 }

        guard score >= 85 else { return nil }

        return ComposerCandidate(
            element: elem,
            editableRect: localRect,
            verifiedCardRect: cardCheck.cardRect,
            score: score,
            role: role,
            hintTag: hintTag,
            cardNote: cardCheck.note
        )
    }

    private func isRectPlausibleComposer(_ r: CGRect, winSize: CGSize, hints: AxHintsConfig) -> Bool {
        guard r.width >= CGFloat(hints.minComposerWidth),
              r.height >= 22,
              r.height <= CGFloat(hints.maxComposerHeight),
              r.width <= winSize.width * 0.96 else {
            return false
        }
        if r.maxX <= 20 || r.minX >= winSize.width - 20 { return false }
        if r.maxY <= 12 || r.minY >= winSize.height - 64 { return false }
        if r.maxY > winSize.height - 56 { return false }
        if r.maxX < winSize.width * 0.28 && r.width < 320 { return false }
        return true
    }

    private func isInsideExcludedIframe(_ elem: AXUIElement) -> Bool {
        var cur: AXUIElement? = elem
        var webAreaCount = 0
        for _ in 0..<18 {
            guard let node = cur else { break }
            let role = axStringAttribute(node, kAXRoleAttribute) ?? ""
            if role == "AXWebArea" {
                webAreaCount += 1
                let title = (axStringAttribute(node, kAXTitleAttribute) ?? "").lowercased()
                let url = (axStringAttribute(node, "AXURL") ?? "").lowercased()
                if title.contains("ambient studio")
                    || title.contains("codex")
                    || url.hasPrefix("ui://")
                    || url.hasPrefix("about:")
                    || url.hasPrefix("blob:")
                    || url.hasPrefix("data:") {
                    return true
                }
            }
            if role == "AXWindow" { break }
            cur = axElementAttribute(node, kAXParentAttribute)
        }
        return webAreaCount >= 2
    }

    /// Walks up to 7 ancestors to find the tight enclosing composer card corroborated by
    /// composer action buttons (`AXButton` / `AXPopUpButton` / `AXMenuButton`).
    /// Never fabricates arbitrary pixel padding when no card container is verified.
    private func measureVerifiedComposerCard(
        _ elem: AXUIElement,
        baseLocalRect: CGRect,
        winFrame: NSRect,
        primaryHeight: CGFloat
    ) -> (cardRect: CGRect?, hasControls: Bool, note: String) {
        var bestCard: CGRect?
        var foundControls = false
        var bestNote = "editable-only"
        var cur = axElementAttribute(elem, kAXParentAttribute)

        for level in 1...7 {
            guard let parent = cur else { break }
            let role = axStringAttribute(parent, kAXRoleAttribute) ?? ""
            if role == "AXWebArea" || role == "AXWindow" || role == "AXScrollArea" || role == "AXMain" {
                break
            }
            if let pr = axLocalFrame(parent, winFrame: winFrame, primaryHeight: primaryHeight) {
                if pr.height > 380 || pr.width > baseLocalRect.width + 150 || pr.width > winFrame.width * 0.88 {
                    break
                }
                let enclosesFullEditable = pr.minX <= baseLocalRect.minX + 2
                    && pr.maxX >= baseLocalRect.maxX - 2
                    && pr.minY <= baseLocalRect.minY + 2
                    && pr.maxY >= baseLocalRect.maxY - 2
                let maxAllowedH = min(380, max(baseLocalRect.height + 120, 148))
                if enclosesFullEditable
                    && pr.width <= baseLocalRect.width + 130
                    && pr.height <= maxAllowedH
                    && pr.minY >= 4 {
                    let ctrlCount = countComposerControls(in: parent, skipSubtree: elem, budget: 64)
                    if ctrlCount > 0 {
                        foundControls = true
                        bestCard = pr
                        bestNote = "L\(level):\(Int(pr.width))x\(Int(pr.height)):btn=\(ctrlCount)"
                    } else if bestCard == nil && (pr.height >= baseLocalRect.height + 16 || pr.width >= baseLocalRect.width + 14) {
                        bestCard = pr
                        bestNote = "L\(level):\(Int(pr.width))x\(Int(pr.height)):wrap"
                    }
                }
            }
            cur = axElementAttribute(parent, kAXParentAttribute)
        }

        return (bestCard, foundControls, bestNote)
    }

    private func countComposerControls(in root: AXUIElement, skipSubtree: AXUIElement, budget: Int) -> Int {
        var stack: [AXUIElement] = [root]
        var visited = 0
        var buttons = 0
        while let node = stack.popLast(), visited < budget {
            if CFEqual(node, skipSubtree) { continue }
            visited += 1
            let role = axStringAttribute(node, kAXRoleAttribute) ?? ""
            if role == "AXButton" || role == "AXPopUpButton" || role == "AXMenuButton" {
                buttons += 1
                if buttons >= 2 { return buttons }
            }
            if let ch = axChildren(node) {
                for c in ch.prefix(24) {
                    if !CFEqual(c, skipSubtree) {
                        stack.append(c)
                    }
                }
            }
        }
        return buttons
    }

    /// Multi-point occlusion verification: verifies that at least one distributed probe point
    /// across the composer card hits Antigravity's own PID outside excluded plugin iframes and
    /// matches/intersects the composer. Tolerates IME candidate bars or transient tooltips over one spot
    /// while immediately hiding when another app or non-chat view covers the composer.
    private func isComposerUnoccluded(
        candidate: ComposerCandidate,
        pid: pid_t,
        winFrame: NSRect,
        primaryHeight: CGFloat
    ) -> Bool {
        let r = candidate.editableRect
        let card = candidate.verifiedCardRect ?? r
        let expanded = card.insetBy(dx: -8, dy: -8)

        var probePoints: [CGPoint] = [
            CGPoint(x: r.midX, y: r.midY),
            CGPoint(x: r.minX + max(14, r.width * 0.14), y: r.midY),
            CGPoint(x: r.maxX - max(14, r.width * 0.14), y: r.midY),
        ]
        if let verifiedCard = candidate.verifiedCardRect, verifiedCard.height > r.height + 16 {
            probePoints.append(CGPoint(x: verifiedCard.minX + 26, y: verifiedCard.minY + 14))
            probePoints.append(CGPoint(x: verifiedCard.maxX - 26, y: verifiedCard.minY + 14))
        }

        let sysWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sysWide, 0.08)

        for pt in probePoints {
            let cgX = Float(winFrame.origin.x + pt.x)
            let cgY = Float(primaryHeight - (winFrame.origin.y + pt.y))
            var hit: AXUIElement?
            guard AXUIElementCopyElementAtPosition(sysWide, cgX, cgY, &hit) == .success, let h = hit else {
                continue
            }

            var hitPID: pid_t = 0
            guard AXUIElementGetPid(h, &hitPID) == .success, hitPID == pid else {
                continue
            }
            if isInsideExcludedIframe(h) {
                continue
            }

            if CFEqual(h, candidate.element) { return true }
            var cur: AXUIElement? = h
            for _ in 0..<6 {
                guard let n = cur else { break }
                if CFEqual(n, candidate.element) { return true }
                cur = axElementAttribute(n, kAXParentAttribute)
            }
            if let hitRect = axLocalFrame(h, winFrame: winFrame, primaryHeight: primaryHeight),
               hitRect.intersects(expanded) {
                return true
            }
        }
        return false
    }

    // MARK: - Lightweight Page Mode Classification (Zero Extra IPC)

    private func classifyPageMode(
        anchorRect: CGRect,
        winFrame: NSRect,
        hints: AxHintsConfig
    ) -> (mode: AntigravityPageMode, sidebarX: CGFloat?) {
        let estimatedSidebarX: CGFloat? = anchorRect.minX > 180
            ? min(280, max(0, anchorRect.minX - 24))
            : nil
        let yRatio = anchorRect.minY / max(winFrame.height, 1)
        let mode: AntigravityPageMode = yRatio >= CGFloat(hints.welcomeCenterMinYRatio) ? .welcomeStandby : .activeChat
        return (mode, estimatedSidebarX)
    }

    // MARK: - Low-level AX Helpers

    /// Match AXWindow against BOTH origin and size of the tracked CGWindow.
    private func findExactAXWindow(appElem: AXUIElement, winFrame: NSRect, primaryHeight: CGFloat) -> AXUIElement? {
        func matches(_ win: AXUIElement) -> Bool {
            guard let f = axGlobalAppKitFrame(win, primaryHeight: primaryHeight) else { return false }
            return abs(f.origin.x - winFrame.origin.x) <= 22
                && abs(f.origin.y - winFrame.origin.y) <= 22
                && abs(f.width - winFrame.width) <= 22
                && abs(f.height - winFrame.height) <= 22
        }

        if let focused = axElementAttribute(appElem, kAXFocusedWindowAttribute), matches(focused) {
            return focused
        }
        if let main = axElementAttribute(appElem, kAXMainWindowAttribute), matches(main) {
            return main
        }
        var rawWindows: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElem, kAXWindowsAttribute as CFString, &rawWindows) == .success,
           let arr = rawWindows as? [AXUIElement] {
            if let exact = arr.first(where: { matches($0) }) {
                return exact
            }
        }
        return nil
    }

    private func axElementAttribute(_ elem: AXUIElement, _ attr: String) -> AXUIElement? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(elem, attr as CFString, &raw) == .success, let val = raw else {
            return nil
        }
        if CFGetTypeID(val) == AXUIElementGetTypeID() {
            return unsafeBitCast(val, to: AXUIElement.self)
        }
        return nil
    }

    private func axChildren(_ elem: AXUIElement) -> [AXUIElement]? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(elem, kAXChildrenAttribute as CFString, &raw) == .success,
              let arr = raw as? [AXUIElement] else {
            return nil
        }
        return arr
    }

    private func axStringAttribute(_ elem: AXUIElement, _ attr: String) -> String? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(elem, attr as CFString, &raw) == .success,
              let val = raw else {
            return nil
        }
        if let str = val as? String { return str }
        if let url = val as? URL { return url.absoluteString }
        return nil
    }

    private func axStringArrayAttribute(_ elem: AXUIElement, _ attr: String) -> [String] {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(elem, attr as CFString, &raw) == .success,
              let arr = raw as? [String] else {
            return []
        }
        return arr
    }

    private func axBoolAttribute(_ elem: AXUIElement, _ attr: String) -> Bool? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(elem, attr as CFString, &raw) == .success,
              let num = raw as? NSNumber else {
            return nil
        }
        return num.boolValue
    }

    private func axGlobalAppKitFrame(_ elem: AXUIElement, primaryHeight: CGFloat) -> NSRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(elem, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(elem, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let pVal = posRef, let sVal = sizeRef,
              CFGetTypeID(pVal) == AXValueGetTypeID(),
              CFGetTypeID(sVal) == AXValueGetTypeID() else {
            return nil
        }
        var pt = CGPoint.zero
        var sz = CGSize.zero
        guard AXValueGetValue(unsafeBitCast(pVal, to: AXValue.self), .cgPoint, &pt),
              AXValueGetValue(unsafeBitCast(sVal, to: AXValue.self), .cgSize, &sz) else {
            return nil
        }
        guard sz.width.isFinite, sz.height.isFinite, pt.x.isFinite, pt.y.isFinite else {
            return nil
        }
        return NSRect(
            x: pt.x,
            y: primaryHeight - (pt.y + sz.height),
            width: sz.width,
            height: sz.height
        )
    }

    private func axLocalFrame(_ elem: AXUIElement, winFrame: NSRect, primaryHeight: CGFloat) -> CGRect? {
        guard let global = axGlobalAppKitFrame(elem, primaryHeight: primaryHeight) else {
            return nil
        }
        return CGRect(
            x: global.origin.x - winFrame.origin.x,
            y: global.origin.y - winFrame.origin.y,
            width: global.width,
            height: global.height
        )
    }

    private func fmtRect(_ r: CGRect) -> String {
        "(\(Int(r.origin.x)),\(Int(r.origin.y)),\(Int(r.width))x\(Int(r.height)))"
    }

    private func formatSummary(mode: AntigravityPageMode, rect: CGRect, source: ComposerGeometrySource) -> String {
        let sizeStr = "\(Int(rect.width))×\(Int(rect.height))"
        let srcLabel = source == .card ? "完整卡片" : "编辑区"
        switch mode {
        case .welcomeStandby:
            return "新对话空白页 · 已锁定\(srcLabel) (\(sizeStr))"
        case .activeChat:
            return "对话页 · 已锁定\(srcLabel) (\(sizeStr))"
        case .noComposer:
            return "当前界面无聊天输入框（特效已自动隐藏）"
        case .warmingUp:
            return "正在同步页面无障碍树…"
        case .denied:
            return "待授权：请在「辅助功能」中勾选 Antigravity"
        case .inactive:
            return "等待 Antigravity 激活"
        }
    }
}
