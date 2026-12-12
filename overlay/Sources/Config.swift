import Foundation

struct AxHintsConfig: Codable, Equatable {
    var minComposerWidth: Int = 220
    var maxComposerHeight: Int = 340
    var welcomeCenterMinYRatio: Double = 0.22
    var maxNodes: Int = 480
    var composerKeywords: [String] = [
        "ask", "message", "reply", "chat", "prompt", "anything", "composer",
        "输入", "提问", "发送", "对话",
    ]
    var ignoreKeywords: [String] = [
        "search", "filter", "find", "搜索", "筛选", "查找", "wallpaper", "本地图片路径",
    ]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AxHintsConfig()
        minComposerWidth = try c.decodeIfPresent(Int.self, forKey: .minComposerWidth) ?? d.minComposerWidth
        maxComposerHeight = try c.decodeIfPresent(Int.self, forKey: .maxComposerHeight) ?? d.maxComposerHeight
        welcomeCenterMinYRatio = try c.decodeIfPresent(Double.self, forKey: .welcomeCenterMinYRatio) ?? d.welcomeCenterMinYRatio
        maxNodes = try c.decodeIfPresent(Int.self, forKey: .maxNodes) ?? d.maxNodes
        composerKeywords = try c.decodeIfPresent([String].self, forKey: .composerKeywords) ?? d.composerKeywords
        ignoreKeywords = try c.decodeIfPresent([String].self, forKey: .ignoreKeywords) ?? d.ignoreKeywords
    }
}

struct StandbyConfig: Codable, Equatable {
    var backdropPreset: String = "aurora-night"
    var customImagePath: String = ""
    var imageBlur: Int = 10
    var imageDim: Double = 0.28
    var showClock: Bool = true
    var showParticles: Bool = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = StandbyConfig()
        backdropPreset = try c.decodeIfPresent(String.self, forKey: .backdropPreset) ?? d.backdropPreset
        customImagePath = try c.decodeIfPresent(String.self, forKey: .customImagePath) ?? d.customImagePath
        imageBlur = try c.decodeIfPresent(Int.self, forKey: .imageBlur) ?? d.imageBlur
        imageDim = try c.decodeIfPresent(Double.self, forKey: .imageDim) ?? d.imageDim
        showClock = try c.decodeIfPresent(Bool.self, forKey: .showClock) ?? d.showClock
        showParticles = try c.decodeIfPresent(Bool.self, forKey: .showParticles) ?? d.showParticles
    }
}

struct AmbientConfig: Codable, Equatable {
    var version: Int = 2
    var enabled: Bool = true
    var preset: String = "frost"
    var scope: String = "composer"
    var density: Double = 0.55
    var speed: Double = 0.48
    var opacity: Double = 0.72
    var composerHeight: Int = 170
    var composerSidePad: Int = 28
    var sidebarInset: Int = 260
    var composerBottomMargin: Int = 12
    var frostGlow: Double = 0.52
    var borderEffect: Bool = true
    var borderEffectStrength: Double = 0.78
    var cursorBreeze: Bool = true
    var breezeStrength: Double = 0.55
    var reduceMotionRespect: Bool = true
    var axStrictHide: Bool = true
    var axHints: AxHintsConfig = AxHintsConfig()
    var standby: StandbyConfig = StandbyConfig()
    var updatedAt: String = ""

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AmbientConfig()
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? d.version
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        preset = try c.decodeIfPresent(String.self, forKey: .preset) ?? d.preset
        scope = try c.decodeIfPresent(String.self, forKey: .scope) ?? d.scope
        density = try c.decodeIfPresent(Double.self, forKey: .density) ?? d.density
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? d.speed
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? d.opacity
        composerHeight = try c.decodeIfPresent(Int.self, forKey: .composerHeight) ?? d.composerHeight
        composerSidePad = try c.decodeIfPresent(Int.self, forKey: .composerSidePad) ?? d.composerSidePad
        sidebarInset = try c.decodeIfPresent(Int.self, forKey: .sidebarInset) ?? d.sidebarInset
        composerBottomMargin = try c.decodeIfPresent(Int.self, forKey: .composerBottomMargin) ?? d.composerBottomMargin
        frostGlow = try c.decodeIfPresent(Double.self, forKey: .frostGlow) ?? d.frostGlow
        borderEffect = try c.decodeIfPresent(Bool.self, forKey: .borderEffect) ?? d.borderEffect
        borderEffectStrength = try c.decodeIfPresent(Double.self, forKey: .borderEffectStrength) ?? d.borderEffectStrength
        cursorBreeze = try c.decodeIfPresent(Bool.self, forKey: .cursorBreeze) ?? d.cursorBreeze
        breezeStrength = try c.decodeIfPresent(Double.self, forKey: .breezeStrength) ?? d.breezeStrength
        reduceMotionRespect = try c.decodeIfPresent(Bool.self, forKey: .reduceMotionRespect) ?? d.reduceMotionRespect
        axStrictHide = try c.decodeIfPresent(Bool.self, forKey: .axStrictHide) ?? d.axStrictHide
        axHints = try c.decodeIfPresent(AxHintsConfig.self, forKey: .axHints) ?? d.axHints
        standby = try c.decodeIfPresent(StandbyConfig.self, forKey: .standby) ?? d.standby
        updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt) ?? d.updatedAt
    }

    static func clamped(_ raw: AmbientConfig) -> AmbientConfig {
        var c = raw
        c.version = 2
        let validPresets: Set<String> = ["frost", "sakura", "firefly", "stardust"]
        if !validPresets.contains(c.preset) { c.preset = "frost" }
        if c.scope != "composer" && c.scope != "window" { c.scope = "composer" }
        c.density = min(1.0, max(0.1, c.density))
        c.speed = min(1.5, max(0.15, c.speed))
        c.opacity = min(1.0, max(0.1, c.opacity))
        c.composerHeight = min(420, max(90, c.composerHeight))
        c.composerSidePad = min(120, max(0, c.composerSidePad))
        c.sidebarInset = min(520, max(0, c.sidebarInset))
        c.composerBottomMargin = min(120, max(0, c.composerBottomMargin))
        c.frostGlow = min(1.0, max(0.0, c.frostGlow))
        c.borderEffectStrength = min(1.0, max(0.0, c.borderEffectStrength))
        c.breezeStrength = min(1.0, max(0.0, c.breezeStrength))
        c.axHints.minComposerWidth = min(600, max(120, c.axHints.minComposerWidth))
        c.axHints.maxComposerHeight = min(520, max(140, c.axHints.maxComposerHeight))
        c.axHints.welcomeCenterMinYRatio = min(0.55, max(0.12, c.axHints.welcomeCenterMinYRatio))
        c.axHints.maxNodes = min(1500, max(120, c.axHints.maxNodes))
        c.standby.imageBlur = min(36, max(0, c.standby.imageBlur))
        c.standby.imageDim = min(0.8, max(0.0, c.standby.imageDim))
        return c
    }
}

struct WindowBoundsPayload: Codable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double
}

struct OverlayCommandPayload: Codable {
    var id: String?
    var type: String
}

struct OverlayStatusPayload: Codable {
    var running: Bool
    var pid: Int32
    var version: String
    var preset: String
    var scope: String
    var enabled: Bool
    var attached: Bool
    var visible: Bool
    var accessibilityGranted: Bool
    var pageMode: String
    var geometrySource: String
    var composerBounds: WindowBoundsPayload?
    var editableBounds: WindowBoundsPayload?
    var axSummary: String
    var axDebugSample: [String]
    var reduceMotionActive: Bool
    var windowBounds: WindowBoundsPayload?
    var updatedAt: String
}

final class StateStore {
    let stateDir: URL
    let configURL: URL
    let statusURL: URL
    let commandURL: URL
    let pidURL: URL

    private var dirFD: Int32 = -1
    private var dirSource: DispatchSourceFileSystemObject?
    private var pollTimer: Timer?
    private var lastConfigMTime: Date = .distantPast
    private var lastCommandId: String = ""
    private var onConfigChange: ((AmbientConfig) -> Void)?
    private var onCommand: ((OverlayCommandPayload) -> Void)?

    init(stateDirPath: String?) {
        let dirPath: String
        if let custom = stateDirPath, !custom.isEmpty {
            dirPath = (custom as NSString).expandingTildeInPath
        } else if let env = ProcessInfo.processInfo.environment["AGY_AMBIENT_STATE_DIR"], !env.isEmpty {
            dirPath = (env as NSString).expandingTildeInPath
        } else {
            dirPath = (NSHomeDirectory() as NSString).appendingPathComponent(".gemini/antigravity/agy-ambient")
        }
        self.stateDir = URL(fileURLWithPath: dirPath, isDirectory: true)
        self.configURL = stateDir.appendingPathComponent("config.json")
        self.statusURL = stateDir.appendingPathComponent("overlay.status.json")
        self.commandURL = stateDir.appendingPathComponent("command.json")
        self.pidURL = stateDir.appendingPathComponent("overlay.pid")

        try? FileManager.default.createDirectory(
            at: stateDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
    }

    deinit {
        stopWatching()
    }

    func readConfig() -> AmbientConfig {
        guard let data = try? Data(contentsOf: configURL) else {
            let defaults = AmbientConfig()
            writeConfig(defaults)
            return defaults
        }
        let decoder = JSONDecoder()
        if let parsed = try? decoder.decode(AmbientConfig.self, from: data) {
            return AmbientConfig.clamped(parsed)
        }
        return AmbientConfig()
    }

    func writeConfig(_ config: AmbientConfig) {
        var copy = AmbientConfig.clamped(config)
        copy.updatedAt = ISO8601DateFormatter().string(from: Date())
        writeAtomic(copy, to: configURL)
        lastConfigMTime = fileMTime(configURL) ?? Date()
    }

    func writeStatus(_ status: OverlayStatusPayload) {
        writeAtomic(status, to: statusURL)
    }

    func writePidFile() {
        let text = "\(ProcessInfo.processInfo.processIdentifier)\n"
        try? text.write(to: pidURL, atomically: true, encoding: .utf8)
    }

    func removePidFileIfOwned() {
        guard let raw = try? String(contentsOf: pidURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
              let savedPid = Int32(raw),
              savedPid == ProcessInfo.processInfo.processIdentifier else {
            return
        }
        try? FileManager.default.removeItem(at: pidURL)
    }

    func terminateExistingInstanceIfNeeded() {
        guard let raw = try? String(contentsOf: pidURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
              let existingPid = Int32(raw),
              existingPid > 1,
              existingPid != ProcessInfo.processInfo.processIdentifier else {
            return
        }
        if kill(existingPid, 0) == 0 {
            _ = kill(existingPid, SIGTERM)
            usleep(180_000)
        }
    }

    func startWatching(
        onChange: @escaping (AmbientConfig) -> Void,
        onCommand: @escaping (OverlayCommandPayload) -> Void
    ) {
        self.onConfigChange = onChange
        self.onCommand = onCommand
        self.lastConfigMTime = fileMTime(configURL) ?? .distantPast

        dirFD = open(stateDir.path, O_EVTONLY)
        if dirFD >= 0 {
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: dirFD,
                eventMask: [.write, .rename, .attrib, .extend],
                queue: .main
            )
            source.setEventHandler { [weak self] in
                self?.checkDirectoryChanges()
            }
            source.setCancelHandler { [weak self] in
                if let fd = self?.dirFD, fd >= 0 {
                    close(fd)
                    self?.dirFD = -1
                }
            }
            source.resume()
            self.dirSource = source
        }

        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
            self?.checkDirectoryChanges()
        }
        checkDirectoryChanges()
    }

    func stopWatching() {
        pollTimer?.invalidate()
        pollTimer = nil
        dirSource?.cancel()
        dirSource = nil
    }

    private func checkDirectoryChanges() {
        if let mtime = fileMTime(configURL), mtime > lastConfigMTime {
            lastConfigMTime = mtime
            let latest = readConfig()
            onConfigChange?(latest)
        }

        if FileManager.default.fileExists(atPath: commandURL.path),
           let data = try? Data(contentsOf: commandURL),
           let cmd = try? JSONDecoder().decode(OverlayCommandPayload.self, from: data) {
            try? FileManager.default.removeItem(at: commandURL)
            let cmdId = cmd.id ?? UUID().uuidString
            if cmdId != lastCommandId {
                lastCommandId = cmdId
                onCommand?(cmd)
            }
        }
    }

    private func fileMTime(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
    }

    private func writeAtomic<T: Encodable>(_ value: T, to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(value) else { return }
        let tmp = url.appendingPathExtension("tmp.\(ProcessInfo.processInfo.processIdentifier).\(UInt32.random(in: 1000...999999))")
        do {
            try data.write(to: tmp, options: .atomic)
            _ = rename(tmp.path, url.path)
        } catch {
            try? FileManager.default.removeItem(at: tmp)
        }
    }
}
