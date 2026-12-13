import AppKit
import CoreGraphics
import Foundation

struct TrackedWindowState: Equatable {
    let antigravityRunning: Bool
    let antigravityFrontmost: Bool
    let antigravityPID: pid_t?
    let targetFrame: NSRect?
    let windowNumber: Int?
}

final class AntigravityWindowTracker {
    private let targetBundleIds: Set<String> = [
        "com.google.antigravity",
        "com.google.antigravity.app",
    ]

    private var observers: [NSObjectProtocol] = []
    private var lastFrame: NSRect?
    private var onStateChange: ((TrackedWindowState) -> Void)?
    private var fastPollUntil: CFAbsoluteTime = 0
    private var pollTimer: Timer?
    private var lastReported: TrackedWindowState?

    func start(onStateChange: @escaping (TrackedWindowState) -> Void) {
        self.onStateChange = onStateChange
        let nc = NSWorkspace.shared.notificationCenter

        let watchedNames: [NSNotification.Name] = [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didDeactivateApplicationNotification,
            NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification,
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.activeSpaceDidChangeNotification,
        ]
        for name in watchedNames {
            let token = nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.fastPollUntil = CFAbsoluteTimeGetCurrent() + 1.5
                self?.refresh(forceEmit: true)
            }
            observers.append(token)
        }

        scheduleNextPoll(interval: 0.12)
        refresh(forceEmit: true)
    }

    func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        let nc = NSWorkspace.shared.notificationCenter
        for token in observers {
            nc.removeObserver(token)
        }
        observers.removeAll()
    }

    func currentSnapshot() -> TrackedWindowState {
        let runningApps = NSWorkspace.shared.runningApplications
        let agyApps = runningApps.filter { isAntigravityApp($0) }
        guard !agyApps.isEmpty else {
            return TrackedWindowState(
                antigravityRunning: false,
                antigravityFrontmost: false,
                antigravityPID: nil,
                targetFrame: nil,
                windowNumber: nil
            )
        }

        let frontApp = NSWorkspace.shared.frontmostApplication
        let isFront = frontApp.map { isAntigravityApp($0) } ?? false
        guard isFront, let activeAgy = frontApp, !activeAgy.isHidden else {
            return TrackedWindowState(
                antigravityRunning: true,
                antigravityFrontmost: false,
                antigravityPID: agyApps.first?.processIdentifier,
                targetFrame: nil,
                windowNumber: nil
            )
        }

        let pid = activeAgy.processIdentifier
        let matched = findMainWindow(forPID: pid)
        return TrackedWindowState(
            antigravityRunning: true,
            antigravityFrontmost: true,
            antigravityPID: pid,
            targetFrame: matched?.frame,
            windowNumber: matched?.windowNumber
        )
    }

    private func scheduleNextPoll(interval: TimeInterval) {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            let state = self.refresh(forceEmit: false)
            let now = CFAbsoluteTimeGetCurrent()
            let nextInterval: TimeInterval
            if !state.antigravityFrontmost {
                nextInterval = 0.65
            } else if now < self.fastPollUntil {
                nextInterval = 0.033 // ~30 Hz during live drag/resize
            } else {
                nextInterval = 0.16 // ~6 Hz settled tracking
            }
            self.scheduleNextPoll(interval: nextInterval)
        }
    }

    @discardableResult
    func refresh(forceEmit: Bool) -> TrackedWindowState {
        let state = currentSnapshot()
        if let f = state.targetFrame, let prev = lastFrame, f != prev {
            fastPollUntil = CFAbsoluteTimeGetCurrent() + 0.8
        }
        lastFrame = state.targetFrame

        if forceEmit || state != lastReported {
            lastReported = state
            onStateChange?(state)
        }
        return state
    }

    private func isAntigravityApp(_ app: NSRunningApplication) -> Bool {
        if let bid = app.bundleIdentifier?.lowercased(), targetBundleIds.contains(bid) {
            return true
        }
        if let name = app.localizedName?.lowercased(), name == "antigravity" {
            return true
        }
        return false
    }

    private func findMainWindow(forPID pid: pid_t) -> (frame: NSRect, windowNumber: Int)? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let rawList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }

        let primaryHeight = NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.height
            ?? NSScreen.main?.frame.height
            ?? 900.0

        var fallbackCandidate: (frame: NSRect, windowNumber: Int, area: CGFloat)?

        for info in rawList {
            let ownerPID = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? -1
            guard ownerPID == pid else { continue }

            let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            if layer != 0 { continue }

            let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
            if alpha <= 0.01 { continue }

            guard let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let cgRect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else {
                continue
            }
            if cgRect.width < 320 || cgRect.height < 220 { continue }

            let cocoaFrame = NSRect(
                x: cgRect.origin.x,
                y: primaryHeight - (cgRect.origin.y + cgRect.height),
                width: cgRect.width,
                height: cgRect.height
            )
            let winNum = (info[kCGWindowNumber as String] as? NSNumber)?.intValue ?? 0

            if cgRect.width >= 520 && cgRect.height >= 360 {
                return (cocoaFrame, winNum)
            }
            let area = cgRect.width * cgRect.height
            if fallbackCandidate == nil || area > fallbackCandidate!.area {
                fallbackCandidate = (cocoaFrame, winNum, area)
            }
        }

        if let fb = fallbackCandidate {
            return (fb.frame, fb.windowNumber)
        }
        return nil
    }
}
