import AppKit
import Foundation

final class OverlayAppController: NSObject, NSApplicationDelegate {
    private let version = "2.4.0"
    private let store: StateStore
    private let tracker = AntigravityWindowTracker()
    private let axTracker = AccessibilityTracker()
    private let standalonePreview: Bool

    private var config: AmbientConfig
    private var overlayWindow: NSWindow!
    private var canvasView: AmbientCanvasView!
    private var statusItem: NSStatusItem!
    private var frameTimer: Timer?
    private var axPollTimer: Timer?
    private var statusWriteTimer: Timer?
    private var sigTermSource: DispatchSourceSignal?
    private var sigIntSource: DispatchSourceSignal?

    private var latestTrack = TrackedWindowState(
        antigravityRunning: false,
        antigravityFrontmost: false,
        antigravityPID: nil,
        targetFrame: nil,
        windowNumber: nil
    )
    private var latestAX: AXTrackingSnapshot = .inactive
    private var probeGeneration: UInt64 = 0
    private var warmupRetryScheduledForGen: UInt64 = 0
    private var isOverlayShown = false
    private var lastOrderedRelativeTo: Int = 0

    // Menu items kept for live sync
    private var headerItem: NSMenuItem!
    private var axStatusItem: NSMenuItem!
    private var axGrantItem: NSMenuItem!
    private var enabledItem: NSMenuItem!
    private var presetItems: [String: NSMenuItem] = [:]
    private var scopeComposerItem: NSMenuItem!
    private var scopeWindowItem: NSMenuItem!
    private var borderEffectItem: NSMenuItem!
    private var breezeItem: NSMenuItem!

    init(stateDir: String?, standalonePreview: Bool) {
        self.store = StateStore(stateDirPath: stateDir)
        self.standalonePreview = standalonePreview
        self.config = store.readConfig()
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        store.terminateExistingInstanceIfNeeded()
        store.writePidFile()
        installSignalHandlers()

        setupOverlayWindow()
        setupStatusBarMenu()

        // Measure real initial Accessibility state immediately so status file is accurate from ms 0
        let initialTrusted = AccessibilityTracker.isTrusted(prompt: false)
        latestAX = AXTrackingSnapshot(
            generation: 0,
            accessibilityGranted: initialTrusted,
            pageMode: initialTrusted ? .inactive : .denied,
            geometrySource: .none,
            editableRect: nil,
            verifiedCardRect: nil,
            detectedSidebarX: nil,
            needsWarmupRetry: false,
            summary: initialTrusted ? "已授权 · 等待 Antigravity 激活" : "待授权：请在「辅助功能」中勾选 Antigravity",
            debugSample: [initialTrusted ? "ax=trusted" : "ax=not-trusted"]
        )
        canvasView.axSnapshot = latestAX
        syncMenuStates()

        store.startWatching(
            onChange: { [weak self] updated in
                guard let self = self else { return }
                self.config = updated
                self.canvasView.config = updated
                self.syncMenuStates()
                self.applyVisibilityAndBounds()
                self.publishStatus(running: true)
            },
            onCommand: { [weak self] cmd in
                self?.handleOverlayCommand(cmd)
            }
        )

        if standalonePreview {
            let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 120, y: 120, width: 1080, height: 720)
            let mockCard = CGRect(x: 240, y: 24, width: 640, height: 92)
            latestTrack = TrackedWindowState(
                antigravityRunning: true,
                antigravityFrontmost: true,
                antigravityPID: nil,
                targetFrame: screen,
                windowNumber: nil
            )
            latestAX = AXTrackingSnapshot(
                generation: 1,
                accessibilityGranted: true,
                pageMode: .activeChat,
                geometrySource: .card,
                editableRect: CGRect(x: 254, y: 66, width: 612, height: 40),
                verifiedCardRect: mockCard,
                detectedSidebarX: 200,
                needsWarmupRetry: false,
                summary: "独立预览模式",
                debugSample: []
            )
            canvasView.axSnapshot = latestAX
            applyVisibilityAndBounds()
        } else {
            tracker.start { [weak self] state in
                guard let self = self else { return }
                let targetChanged = state.antigravityFrontmost != self.latestTrack.antigravityFrontmost
                    || state.antigravityPID != self.latestTrack.antigravityPID
                    || state.windowNumber != self.latestTrack.windowNumber
                self.latestTrack = state

                if targetChanged {
                    self.probeGeneration &+= 1
                    self.axTracker.invalidateScanCache(clearHysteresis: true)
                }

                if state.antigravityFrontmost, let pid = state.antigravityPID {
                    self.axTracker.attachObserver(pid: pid) { [weak self] forceFull in
                        self?.triggerAXProbe(forceFullScan: forceFull, bumpGeneration: false)
                    }
                    self.triggerAXProbe(forceFullScan: true, bumpGeneration: false)
                } else {
                    self.axTracker.detachObserver()
                    let trusted = AccessibilityTracker.isTrusted(prompt: false)
                    self.latestAX = AXTrackingSnapshot(
                        generation: self.probeGeneration,
                        accessibilityGranted: trusted,
                        pageMode: trusted ? .inactive : .denied,
                        geometrySource: .none,
                        editableRect: nil,
                        verifiedCardRect: nil,
                        detectedSidebarX: nil,
                        needsWarmupRetry: false,
                        summary: trusted ? "已授权 · 等待 Antigravity 激活" : "待授权：请在「辅助功能」中勾选 Antigravity",
                        debugSample: []
                    )
                    self.canvasView.axSnapshot = self.latestAX
                }
                self.applyVisibilityAndBounds()
                self.publishStatus(running: true)
            }

            // Lightweight backup AX poll (~4.5 Hz when Antigravity is frontmost)
            axPollTimer = Timer.scheduledTimer(withTimeInterval: 0.22, repeats: true) { [weak self] _ in
                guard let self = self else { return }
                if self.latestTrack.antigravityFrontmost {
                    if let pid = self.latestTrack.antigravityPID {
                        self.axTracker.attachObserver(pid: pid) { [weak self] forceFull in
                            self?.triggerAXProbe(forceFullScan: forceFull, bumpGeneration: false)
                        }
                    }
                    self.triggerAXProbe(forceFullScan: false, bumpGeneration: false)
                } else {
                    let trusted = AccessibilityTracker.isTrusted(prompt: false)
                    if trusted != self.latestAX.accessibilityGranted {
                        self.latestAX = AXTrackingSnapshot(
                            generation: self.probeGeneration,
                            accessibilityGranted: trusted,
                            pageMode: trusted ? .inactive : .denied,
                            geometrySource: .none,
                            editableRect: nil,
                            verifiedCardRect: nil,
                            detectedSidebarX: nil,
                            needsWarmupRetry: false,
                            summary: trusted ? "已授权 · 等待 Antigravity 激活" : "待授权：请在「辅助功能」中勾选 Antigravity",
                            debugSample: []
                        )
                        self.canvasView.axSnapshot = self.latestAX
                        self.syncMenuStates()
                        self.publishStatus(running: true)
                    }
                }
            }
        }

        statusWriteTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.publishStatus(running: true)
        }
        publishStatus(running: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopRenderLoop()
        axPollTimer?.invalidate()
        axPollTimer = nil
        statusWriteTimer?.invalidate()
        statusWriteTimer = nil
        axTracker.detachObserver()
        tracker.stop()
        store.stopWatching()
        publishStatus(running: false)
        store.removePidFileIfOwned()
    }

    private func triggerAXProbe(forceFullScan: Bool, bumpGeneration: Bool) {
        if bumpGeneration {
            probeGeneration &+= 1
        }
        let gen = probeGeneration
        axTracker.probeAsync(
            generation: gen,
            pid: latestTrack.antigravityPID,
            windowNumber: latestTrack.windowNumber,
            windowFrame: latestTrack.targetFrame,
            antigravityFrontmost: latestTrack.antigravityFrontmost,
            hints: config.axHints,
            forceFullScan: forceFullScan
        ) { [weak self] snap in
            guard let self = self else { return }
            // Discard obsolete pre-switch completions
            guard snap.generation == self.probeGeneration else { return }

            let changed = snap != self.latestAX
            self.latestAX = snap
            self.canvasView.axSnapshot = snap

            if snap.needsWarmupRetry && self.warmupRetryScheduledForGen != gen {
                self.warmupRetryScheduledForGen = gen
                for delay in [0.11, 0.32] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                        guard let self = self,
                              self.probeGeneration == gen,
                              self.latestTrack.antigravityFrontmost,
                              self.latestAX.pageMode == .warmingUp else { return }
                        self.triggerAXProbe(forceFullScan: true, bumpGeneration: false)
                    }
                }
            }

            if changed {
                self.applyVisibilityAndBounds()
                self.publishStatus(running: true)
            }
        }
    }

    private func handleOverlayCommand(_ cmd: OverlayCommandPayload) {
        switch cmd.type {
        case "requestAccessibility":
            let granted = AccessibilityTracker.isTrusted(prompt: true)
            if !granted {
                AccessibilityTracker.openAccessibilitySettings()
            }
            triggerAXProbe(forceFullScan: true, bumpGeneration: true)
            publishStatus(running: true)

        case "openAccessibilitySettings":
            AccessibilityTracker.openAccessibilitySettings()
            publishStatus(running: true)

        default:
            break
        }
    }

    private func installSignalHandlers() {
        signal(SIGTERM, SIG_IGN)
        signal(SIGINT, SIG_IGN)

        let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        term.setEventHandler {
            NSApp.terminate(nil)
        }
        term.resume()
        self.sigTermSource = term

        let intr = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        intr.setEventHandler {
            NSApp.terminate(nil)
        }
        intr.resume()
        self.sigIntSource = intr
    }

    private func setupOverlayWindow() {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = false
        win.ignoresMouseEvents = true
        // WindowServer cgLayer = 1: strictly above normal document windows (layer 0) so clicking
        // inside Antigravity NEVER buries the overlay behind it, yet strictly below floating panels (3),
        // modal sheets (8), Dock (20), menu bar (24), context menus & IME candidate bars (101+).
        win.level = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue + 1)
        win.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        win.isReleasedWhenClosed = false
        win.alphaValue = 0

        let view = AmbientCanvasView(frame: win.contentView?.bounds ?? .zero)
        view.autoresizingMask = [.width, .height]
        view.config = config
        win.contentView = view

        self.overlayWindow = win
        self.canvasView = view
    }

    private func setupStatusBarMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            if let sym = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Ambient Studio") {
                sym.isTemplate = true
                button.image = sym
            } else {
                button.title = "✦"
            }
            button.toolTip = "Antigravity Ambient Studio"
        }

        let menu = NSMenu()

        headerItem = NSMenuItem(title: "Ambient Studio v2.4 · 等待 Antigravity", action: nil, keyEquivalent: "")
        headerItem.isEnabled = false
        menu.addItem(headerItem)

        axStatusItem = NSMenuItem(title: "辅助功能：检测中…", action: nil, keyEquivalent: "")
        axStatusItem.isEnabled = false
        menu.addItem(axStatusItem)

        axGrantItem = NSMenuItem(title: "前往辅助功能设置（勾选 Antigravity）…", action: #selector(requestAccessibilityPermission), keyEquivalent: "")
        axGrantItem.target = self
        menu.addItem(axGrantItem)
        menu.addItem(.separator())

        enabledItem = NSMenuItem(title: "开启悬浮特效", action: #selector(toggleEnabled), keyEquivalent: "")
        enabledItem.target = self
        menu.addItem(enabledItem)
        menu.addItem(.separator())

        let presets: [(String, String)] = [
            ("frost", "冬日霜雪 · 边框冰晶冻结"),
            ("sakura", "樱吹雪 · 樱瓣沿框堆积"),
            ("firefly", "夏夜萤火 · 流萤沿框停驻"),
            ("stardust", "极简星尘 · 星轨流光镶边"),
        ]
        for (id, title) in presets {
            let item = NSMenuItem(title: title, action: #selector(selectPreset(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = id
            menu.addItem(item)
            presetItems[id] = item
        }

        menu.addItem(.separator())

        scopeComposerItem = NSMenuItem(title: "作用范围：严格紧贴聊天输入框", action: #selector(selectComposerScope), keyEquivalent: "")
        scopeComposerItem.target = self
        menu.addItem(scopeComposerItem)

        scopeWindowItem = NSMenuItem(title: "作用范围：柔和全窗飘落", action: #selector(selectWindowScope), keyEquivalent: "")
        scopeWindowItem.target = self
        menu.addItem(scopeWindowItem)

        borderEffectItem = NSMenuItem(title: "输入框主题边框特效（冻结 / 花瓣堆积）", action: #selector(toggleBorderEffect), keyEquivalent: "")
        borderEffectItem.target = self
        menu.addItem(borderEffectItem)

        breezeItem = NSMenuItem(title: "光标微风扰动", action: #selector(toggleBreeze), keyEquivalent: "")
        breezeItem.target = self
        menu.addItem(breezeItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出悬浮特效伴侣", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    private func syncMenuStates() {
        enabledItem.state = config.enabled ? .on : .off
        for (id, item) in presetItems {
            item.state = (config.preset == id) ? .on : .off
        }
        scopeComposerItem.state = config.scope == "composer" ? .on : .off
        scopeWindowItem.state = config.scope == "window" ? .on : .off
        borderEffectItem.state = config.borderEffect ? .on : .off
        breezeItem.state = config.cursorBreeze ? .on : .off

        axGrantItem.isHidden = latestAX.accessibilityGranted
        axStatusItem.title = latestAX.accessibilityGranted
            ? "追踪：\(latestAX.summary)"
            : "待授权：请在「辅助功能」勾选 Antigravity"

        if !config.enabled {
            headerItem.title = "Ambient Studio · 已暂停"
        } else if isOverlayShown {
            headerItem.title = config.scope == "window"
                ? "Ambient Studio · 柔和全窗粒子运行中"
                : "Ambient Studio · 已精准锁定输入框"
        } else if latestTrack.antigravityFrontmost && !latestAX.accessibilityGranted {
            headerItem.title = "Ambient Studio · 待授辅助功能权限"
        } else if latestTrack.antigravityFrontmost && latestAX.pageMode == .noComposer {
            headerItem.title = "Ambient Studio · 非聊天页已自动隐匿"
        } else {
            headerItem.title = "Ambient Studio · 等待 Antigravity 激活"
        }
    }

    private func applyVisibilityAndBounds() {
        let hostActive = config.enabled
            && latestTrack.antigravityFrontmost
            && (latestTrack.targetFrame != nil)
            && (standalonePreview || (latestTrack.windowNumber ?? 0) > 0)

        let hasTrustedComposer = latestAX.accessibilityGranted
            && (latestAX.pageMode == .activeChat || latestAX.pageMode == .welcomeStandby)
            && (latestAX.anchorRect != nil)

        // Strict gating: in composer scope, ONLY show when we have a live trusted composer match.
        let allowedToRender: Bool = (config.scope == "window") ? true : hasTrustedComposer

        let shouldShow = hostActive && allowedToRender

        if shouldShow, let frame = latestTrack.targetFrame {
            if overlayWindow.frame != frame {
                overlayWindow.setFrame(frame, display: false)
            }
            if !isOverlayShown {
                isOverlayShown = true
                // Render a fresh frame before showing so stale previous-view frames never flash
                canvasView.stepFrame(hostVisible: true)
                canvasView.displayIfNeeded()
                orderAboveTargetWindow()
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.14
                    overlayWindow.animator().alphaValue = 1.0
                }
                startRenderLoop()
            } else if let winNum = latestTrack.windowNumber, winNum > 0, winNum != lastOrderedRelativeTo {
                orderAboveTargetWindow()
            }
        } else if isOverlayShown {
            isOverlayShown = false
            lastOrderedRelativeTo = 0
            stopRenderLoop()
            canvasView.clearOnLoss()
            overlayWindow.alphaValue = 0.0
            overlayWindow.orderOut(nil)
        }

        syncMenuStates()
    }

    private func orderAboveTargetWindow() {
        // Non-activating front order within cgLayer=1: keeps overlay above Antigravity's layer-0
        // window across clicks and typing without ever stealing keyboard focus.
        overlayWindow.orderFrontRegardless()
        lastOrderedRelativeTo = standalonePreview ? 0 : (latestTrack.windowNumber ?? 0)
    }

    private func startRenderLoop() {
        guard frameTimer == nil else { return }
        let fps: Double = (config.reduceMotionRespect && NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) ? 20.0 : 60.0
        let timer = Timer(timeInterval: 1.0 / fps, repeats: true) { [weak self] _ in
            guard let self = self, self.isOverlayShown else { return }
            self.canvasView.stepFrame(hostVisible: true)
        }
        RunLoop.main.add(timer, forMode: .common)
        frameTimer = timer
    }

    private func stopRenderLoop() {
        frameTimer?.invalidate()
        frameTimer = nil
    }

    private func publishStatus(running: Bool) {
        let boundsPayload: WindowBoundsPayload?
        if let f = latestTrack.targetFrame {
            boundsPayload = WindowBoundsPayload(
                x: Double(f.origin.x),
                y: Double(f.origin.y),
                width: Double(f.width),
                height: Double(f.height)
            )
        } else {
            boundsPayload = nil
        }

        let composerPayload: WindowBoundsPayload?
        if let c = latestAX.anchorRect {
            composerPayload = WindowBoundsPayload(
                x: Double(c.origin.x),
                y: Double(c.origin.y),
                width: Double(c.width),
                height: Double(c.height)
            )
        } else {
            composerPayload = nil
        }

        let editablePayload: WindowBoundsPayload?
        if let e = latestAX.editableRect {
            editablePayload = WindowBoundsPayload(
                x: Double(e.origin.x),
                y: Double(e.origin.y),
                width: Double(e.width),
                height: Double(e.height)
            )
        } else {
            editablePayload = nil
        }

        let payload = OverlayStatusPayload(
            running: running,
            pid: ProcessInfo.processInfo.processIdentifier,
            version: version,
            preset: config.preset,
            scope: config.scope,
            enabled: config.enabled,
            attached: latestTrack.targetFrame != nil,
            visible: running && isOverlayShown,
            accessibilityGranted: latestAX.accessibilityGranted,
            pageMode: latestAX.pageMode.rawValue,
            geometrySource: latestAX.geometrySource.rawValue,
            composerBounds: composerPayload,
            editableBounds: editablePayload,
            axSummary: latestAX.summary,
            axDebugSample: latestAX.debugSample,
            reduceMotionActive: canvasView?.reduceMotionActive ?? false,
            windowBounds: boundsPayload,
            updatedAt: ISO8601DateFormatter().string(from: Date())
        )
        store.writeStatus(payload)
    }

    private func commitConfigChange(_ mutate: (inout AmbientConfig) -> Void) {
        mutate(&config)
        config = AmbientConfig.clamped(config)
        store.writeConfig(config)
        canvasView.config = config
        applyVisibilityAndBounds()
        publishStatus(running: true)
    }

    @objc private func requestAccessibilityPermission() {
        let granted = AccessibilityTracker.isTrusted(prompt: true)
        if !granted {
            AccessibilityTracker.openAccessibilitySettings()
        }
        triggerAXProbe(forceFullScan: true, bumpGeneration: true)
        publishStatus(running: true)
    }

    @objc private func toggleEnabled() {
        commitConfigChange { $0.enabled.toggle() }
    }

    @objc private func selectPreset(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        commitConfigChange {
            $0.preset = id
            $0.enabled = true
        }
    }

    @objc private func selectComposerScope() {
        commitConfigChange { $0.scope = "composer" }
    }

    @objc private func selectWindowScope() {
        commitConfigChange { $0.scope = "window" }
    }

    @objc private func toggleBorderEffect() {
        commitConfigChange { $0.borderEffect.toggle() }
    }

    @objc private func toggleBreeze() {
        commitConfigChange { $0.cursorBreeze.toggle() }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

@main
struct AmbientOverlayEntry {
    static func main() {
        let cliArgs = CommandLine.arguments
        var argStateDir: String?
        var argStandalone = false
        var argSelfCheck = false
        var argDumpAx = false

        for arg in cliArgs.dropFirst() {
            if arg.hasPrefix("--state-dir=") {
                argStateDir = String(arg.dropFirst("--state-dir=".count))
            } else if arg == "--preview-standalone" {
                argStandalone = true
            } else if arg == "--self-check" {
                argSelfCheck = true
            } else if arg == "--dump-ax" {
                argDumpAx = true
            }
        }

        if argSelfCheck || argDumpAx {
            let store = StateStore(stateDirPath: argStateDir)
            let cfg = store.readConfig()
            let tracker = AntigravityWindowTracker()
            let snap = tracker.currentSnapshot()
            let trusted = AccessibilityTracker.isTrusted(prompt: false)

            var info: [String: Any] = [
                "ok": true,
                "version": "2.4.0",
                "preset": cfg.preset,
                "scope": cfg.scope,
                "accessibilityGranted": trusted,
                "antigravityRunning": snap.antigravityRunning,
                "antigravityFrontmost": snap.antigravityFrontmost,
                "hasWindowFrame": snap.targetFrame != nil,
            ]

            if argDumpAx, let pid = snap.antigravityPID, let frame = snap.targetFrame {
                let ax = AccessibilityTracker()
                let diag = ax.dumpDiagnosticsSync(pid: pid, windowNumber: snap.windowNumber, windowFrame: frame, hints: cfg.axHints)
                info["pageMode"] = diag.pageMode.rawValue
                info["geometrySource"] = diag.geometrySource.rawValue
                info["axSummary"] = diag.summary
                info["axDebugSample"] = diag.debugSample
                if let r = diag.anchorRect {
                    info["composerRect"] = [
                        "x": Int(r.origin.x), "y": Int(r.origin.y),
                        "width": Int(r.width), "height": Int(r.height),
                    ]
                }
                if let e = diag.editableRect {
                    info["editableRect"] = [
                        "x": Int(e.origin.x), "y": Int(e.origin.y),
                        "width": Int(e.width), "height": Int(e.height),
                    ]
                }
            }

            if let data = try? JSONSerialization.data(withJSONObject: info, options: [.sortedKeys]),
               let str = String(data: data, encoding: .utf8) {
                print(str)
            }
            exit(0)
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let controller = OverlayAppController(stateDir: argStateDir, standalonePreview: argStandalone)
        app.delegate = controller
        app.run()
    }
}
