// @ts-check
"use strict";

/**
 * Antigravity Ambient Studio MCP App Stdio Server v2.4 (Zero External Dependencies).
 *
 * Implements SEP-1865 (`io.modelcontextprotocol/ui`) + Antigravity entrypoints
 * (`aux_pane` & `global`) and launches the native desktop overlay companion
 * (`AmbientOverlay.app` on macOS, `agy-ambient-overlay.exe` on Windows) directly
 * as a child of the Antigravity host process.
 */

const fs = require("fs");
const path = require("path");
const { spawn } = require("child_process");

const IS_WIN = process.platform === "win32";

function loadConfigModule() {
  const packaged = path.join(__dirname, "shared", "config.js");
  if (fs.existsSync(packaged)) {
    // eslint-disable-next-line global-require
    return require(packaged);
  }
  // eslint-disable-next-line global-require
  return require(path.join(__dirname, "..", "shared", "config.js"));
}

const Config = loadConfigModule();

const APP_RESOURCE_URI = "ui://agy-ambient/studio.html";
const APP_MIME_TYPE = "text/html;profile=mcp-app";
const SERVER_VERSION = "2.4.0";
const SUPPORTED_PROTOCOL_VERSIONS = new Set([
  "2025-11-25",
  "2025-06-18",
  "2025-03-26",
  "2024-11-05",
]);
const MAX_UPLOAD_BYTES = Config.MAX_BACKDROP_IMAGE_BYTES; // 6 MiB

/** @param {number} ms */
function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

/** @param {number} pid */
function isPidAlive(pid) {
  if (!Number.isInteger(pid) || pid <= 1) return false;
  try {
    process.kill(pid, 0);
    return true;
  } catch {
    return false;
  }
}

/**
 * Locate the compiled native desktop overlay executable for the active platform
 * (`AmbientOverlay.app` on macOS, `agy-ambient-overlay.exe` on Windows).
 * @param {string} [overridePath]
 */
function resolveOverlayTarget(overridePath) {
  if (IS_WIN) {
    const winCandidates = [
      overridePath,
      process.env.AGY_AMBIENT_OVERLAY_BIN,
      path.join(__dirname, "bin", "agy-ambient-overlay.exe"),
      path.join(__dirname, "..", "plugin", "bin", "agy-ambient-overlay.exe"),
    ].filter(Boolean);

    for (const c of winCandidates) {
      if (!c) continue;
      if (fs.existsSync(c)) {
        return { isAppBundle: false, bundlePath: null, executablePath: c, exists: true };
      }
    }

    return {
      isAppBundle: false,
      bundlePath: null,
      executablePath: path.join(__dirname, "bin", "agy-ambient-overlay.exe"),
      exists: false,
    };
  }

  const candidates = [
    overridePath,
    process.env.AGY_AMBIENT_OVERLAY_BIN,
    path.join(__dirname, "bin", "AmbientOverlay.app"),
    path.join(__dirname, "bin", "agy-ambient-overlay"),
    path.join(__dirname, "..", "plugin", "bin", "AmbientOverlay.app"),
  ].filter(Boolean);

  for (const c of candidates) {
    if (!c) continue;
    if (c.endsWith(".app")) {
      const execPath = path.join(c, "Contents", "MacOS", "agy-ambient-overlay");
      if (fs.existsSync(execPath)) {
        return { isAppBundle: true, bundlePath: c, executablePath: execPath, exists: true };
      }
    } else if (fs.existsSync(c)) {
      const isBundleExec = c.includes(".app/Contents/MacOS/");
      return {
        isAppBundle: isBundleExec,
        bundlePath: isBundleExec ? c.split(".app/Contents/MacOS/")[0] + ".app" : null,
        executablePath: c,
        exists: true,
      };
    }
  }

  const defaultBundle = path.join(__dirname, "bin", "AmbientOverlay.app");
  return {
    isAppBundle: true,
    bundlePath: defaultBundle,
    executablePath: path.join(defaultBundle, "Contents", "MacOS", "agy-ambient-overlay"),
    exists: false,
  };
}

/**
 * Create a testable Ambient Studio MCP Server instance.
 * @param {{ stateDir?: string, binaryPath?: string, uiHtmlPath?: string }} [opts]
 */
function createAmbientMcpServer(opts = {}) {
  const stateDir = opts.stateDir || Config.defaultStateDir();
  const targetOverride = opts.binaryPath;
  const uiHtmlPath = opts.uiHtmlPath
    || process.env.AGY_AMBIENT_UI_HTML
    || path.join(__dirname, "ui", "studio.html");

  function getTarget() {
    return resolveOverlayTarget(targetOverride);
  }

  function readOverlayStatus() {
    const target = getTarget();
    const paths = Config.getPaths(stateDir);
    let pid = 0;
    if (fs.existsSync(paths.pidPath)) {
      try {
        pid = parseInt(fs.readFileSync(paths.pidPath, "utf8").trim(), 10) || 0;
      } catch {
        pid = 0;
      }
    }
    const alive = isPidAlive(pid);

    /** @type {Record<string, any>} */
    let rawStatus = {};
    if (fs.existsSync(paths.statusPath)) {
      try {
        rawStatus = JSON.parse(fs.readFileSync(paths.statusPath, "utf8")) || {};
      } catch {
        rawStatus = {};
      }
    }

    // Only trust live status fields when the status payload comes from the currently alive PID!
    const statusMatchesLive = alive
      && rawStatus.running === true
      && Number(rawStatus.pid) === pid;

    return {
      running: alive,
      pid: alive ? pid : null,
      platform: process.platform,
      version: statusMatchesLive ? (rawStatus.version || SERVER_VERSION) : SERVER_VERSION,
      attached: statusMatchesLive ? Boolean(rawStatus.attached) : false,
      visible: statusMatchesLive ? Boolean(rawStatus.visible) : false,
      accessibilityGranted: statusMatchesLive
        ? (typeof rawStatus.accessibilityGranted === "boolean" ? rawStatus.accessibilityGranted : null)
        : null,
      pageMode: statusMatchesLive ? String(rawStatus.pageMode || "inactive") : (alive ? "starting" : "stopped"),
      geometrySource: statusMatchesLive ? String(rawStatus.geometrySource || "none") : "none",
      composerBounds: statusMatchesLive ? (rawStatus.composerBounds || null) : null,
      editableBounds: statusMatchesLive ? (rawStatus.editableBounds || null) : null,
      axSummary: statusMatchesLive ? String(rawStatus.axSummary || "") : (alive ? (IS_WIN ? "正在初始化 Windows UI Automation…" : "正在检测辅助功能状态…") : "悬浮伴侣未启动"),
      axDebugSample: statusMatchesLive && Array.isArray(rawStatus.axDebugSample) ? rawStatus.axDebugSample : [],
      reduceMotionActive: statusMatchesLive ? Boolean(rawStatus.reduceMotionActive) : false,
      windowBounds: statusMatchesLive ? (rawStatus.windowBounds || null) : null,
      binaryExists: target.exists,
      binaryPath: target.executablePath,
      bundlePath: target.bundlePath,
      isAppBundle: target.isAppBundle,
      updatedAt: statusMatchesLive ? (rawStatus.updatedAt || null) : null,
    };
  }

  /**
   * Write a one-shot command JSON into stateDir so the running overlay executes it.
   * @param {string} type
   * @param {Record<string, any>} [extra]
   */
  function writeOverlayCommand(type, extra = {}) {
    const paths = Config.getPaths(stateDir);
    Config.ensureStateDir(stateDir);
    Config.writeJsonAtomic(paths.commandPath, {
      id: `${Date.now()}-${Math.random().toString(16).slice(2, 8)}`,
      type,
      ...extra,
      createdAt: new Date().toISOString(),
    });
  }

  async function startOverlay(extraArgs = []) {
    const current = readOverlayStatus();
    if (current.running && extraArgs.length === 0) {
      return { ok: true, action: "start", alreadyRunning: true, overlay: current };
    }
    const target = getTarget();
    if (!target.exists) {
      return {
        ok: false,
        action: "start",
        error: `找不到原生悬浮层可执行文件：${target.executablePath}，请先运行安装脚本编译。`,
        overlay: current,
      };
    }

    Config.ensureStateDir(stateDir);
    Config.readConfig(stateDir);
    const paths = Config.getPaths(stateDir);

    let logFd = -1;
    try {
      logFd = fs.openSync(paths.logPath, "a", 0o600);
    } catch {
      logFd = -1;
    }

    let spawnError = null;
    let exitedEarlyCode = null;
    let childPid = 0;

    try {
      // Launch the native overlay executable directly with `detached: false` + `unref()`.
      // On macOS this preserves TCC Responsible Process inheritance from Antigravity.app;
      // on Windows `windowsHide: true` suppresses any console window flash.
      const child = spawn(target.executablePath, [`--state-dir=${stateDir}`, ...extraArgs], {
        detached: false,
        windowsHide: true,
        stdio: logFd >= 0 ? ["ignore", logFd, logFd] : "ignore",
        env: { ...process.env, AGY_AMBIENT_STATE_DIR: stateDir },
      });
      childPid = child.pid || 0;
      child.on("error", (err) => {
        spawnError = err;
      });
      child.on("exit", (code) => {
        exitedEarlyCode = code;
      });
      child.unref();
    } catch (err) {
      if (logFd >= 0) {
        try { fs.closeSync(logFd); } catch { /* ignore */ }
      }
      return {
        ok: false,
        action: "start",
        error: `启动原生悬浮层失败：${String(/** @type {Error} */ (err).message || err)}`,
        overlay: readOverlayStatus(),
      };
    }

    if (logFd >= 0) {
      try { fs.closeSync(logFd); } catch { /* ignore */ }
    }

    // Wait specifically for a fresh live status reported by `childPid` itself.
    const deadline = Date.now() + 2800;
    while (Date.now() < deadline) {
      if (spawnError) {
        return {
          ok: false,
          action: "start",
          error: `悬浮层启动异常：${String(spawnError.message || spawnError)}`,
          overlay: readOverlayStatus(),
        };
      }
      if (exitedEarlyCode !== null) {
        return {
          ok: false,
          action: "start",
          error: `悬浮层启动后提前退出（退出码 ${exitedEarlyCode}），请查看 overlay.log。`,
          overlay: readOverlayStatus(),
        };
      }
      await sleep(90);
      const st = readOverlayStatus();
      if (st.running && st.pid === childPid && st.updatedAt !== null) {
        return { ok: true, action: "start", alreadyRunning: false, overlay: st };
      }
    }

    const finalSt = readOverlayStatus();
    const ok = finalSt.running && (childPid === 0 || finalSt.pid === childPid);
    return {
      ok,
      action: "start",
      alreadyRunning: false,
      error: ok ? undefined : "悬浮层进程已触发但未及时上报最新状态，请查看 overlay.log。",
      overlay: finalSt,
    };
  }

  async function stopOverlay() {
    const paths = Config.getPaths(stateDir);
    const current = readOverlayStatus();
    if (!current.running || !current.pid) {
      if (fs.existsSync(paths.pidPath)) {
        try { fs.unlinkSync(paths.pidPath); } catch { /* ignore */ }
      }
      return { ok: true, action: "stop", alreadyStopped: true, overlay: readOverlayStatus() };
    }

    if (IS_WIN) {
      // Request clean shutdown via command.json first so Windows removes the tray icon gracefully.
      try {
        writeOverlayCommand("shutdown");
      } catch { /* ignore */ }
      const gracefulDeadline = Date.now() + 1100;
      while (Date.now() < gracefulDeadline) {
        await sleep(70);
        if (!isPidAlive(current.pid)) break;
      }
      if (isPidAlive(current.pid)) {
        try { process.kill(current.pid); } catch { /* ignore */ }
        const killDeadline = Date.now() + 700;
        while (Date.now() < killDeadline) {
          await sleep(70);
          if (!isPidAlive(current.pid)) break;
        }
      }
    } else {
      try {
        process.kill(current.pid, "SIGTERM");
      } catch { /* ignore */ }

      const deadline = Date.now() + 1400;
      while (Date.now() < deadline) {
        await sleep(70);
        if (!isPidAlive(current.pid)) break;
      }

      if (isPidAlive(current.pid)) {
        try { process.kill(current.pid, "SIGKILL"); } catch { /* ignore */ }
        await sleep(80);
      }
    }

    if (fs.existsSync(paths.pidPath)) {
      try { fs.unlinkSync(paths.pidPath); } catch { /* ignore */ }
    }

    const finalSt = readOverlayStatus();
    return { ok: !finalSt.running, action: "stop", alreadyStopped: false, overlay: finalSt };
  }

  async function requestAccessibility(openSettingsOnly = false) {
    let status = readOverlayStatus();
    if (!status.running) {
      const started = await startOverlay();
      if (!started.ok) {
        return {
          ok: false,
          action: openSettingsOnly ? "open_accessibility_settings" : "request_accessibility",
          error: started.error || "无法启动悬浮伴侣",
          overlay: started.overlay,
        };
      }
      status = started.overlay;
    }
    if (IS_WIN) {
      return {
        ok: true,
        action: openSettingsOnly ? "open_accessibility_settings" : "request_accessibility",
        note: "Windows UI Automation 无需额外系统隐私授权，启动伴侣后即自动生效。",
        overlay: readOverlayStatus(),
      };
    }
    writeOverlayCommand(openSettingsOnly ? "openAccessibilitySettings" : "requestAccessibility");
    await sleep(220);
    return {
      ok: true,
      action: openSettingsOnly ? "open_accessibility_settings" : "request_accessibility",
      overlay: readOverlayStatus(),
    };
  }

  function buildStatePayload(optsBuild = {}) {
    const config = Config.readConfig(stateDir);
    const overlay = readOverlayStatus();
    let backdropImage = null;

    if (optsBuild.includeBackdropData && config.standby && config.standby.customImagePath) {
      const loaded = Config.readBackdropImageAsDataUri(config.standby.customImagePath);
      if (loaded.ok && !loaded.cleared) {
        backdropImage = {
          path: loaded.path,
          filename: loaded.filename,
          mime: loaded.mime,
          bytes: loaded.bytes,
          dataUri: loaded.dataUri,
        };
      }
    }

    return {
      version: SERVER_VERSION,
      platform: process.platform,
      stateDir,
      config,
      overlay,
      presets: Config.PRESETS,
      backdropPresets: Config.BACKDROP_PRESETS,
      backdropImage,
      initialTab: optsBuild.initialTab || "studio",
    };
  }

  function summarizeState(payload) {
    const c = payload.config;
    const o = payload.overlay;
    const presetMeta = Config.PRESETS.find((p) => p.id === c.preset);
    const presetLabel = presetMeta ? `${presetMeta.name} (${presetMeta.id})` : c.preset;
    const scopeLabel = c.scope === "composer" ? "紧贴聊天输入框" : "柔和全窗";
    const statusLabel = o.running
      ? (o.visible ? `运行中（已锁定显示，PID ${o.pid}）` : `运行中（当前自动隐匿/待命，PID ${o.pid}）`)
      : "未启动";
    let axLabel;
    if (!o.running) {
      axLabel = IS_WIN ? "悬浮层未启动（启动后自动启用 Windows UIA 锁定）" : "悬浮层未启动（启动后实时检测）";
    } else if (o.accessibilityGranted === true) {
      axLabel = `${IS_WIN ? "Windows UIA 已就绪" : "已授权"}（页面态：${o.pageMode} · 几何源：${o.geometrySource}${o.axSummary ? ` · ${o.axSummary}` : ""}）`;
    } else if (o.accessibilityGranted === false) {
      axLabel = IS_WIN
        ? "UI Automation 初始化失败（请检查 overlay.log）"
        : "待授权（请在「系统设置 → 隐私与安全性 → 辅助功能」勾选 Antigravity）";
    } else {
      axLabel = "检测中…";
    }
    return [
      `Ambient Studio v${SERVER_VERSION} (${IS_WIN ? "Windows" : "macOS"})`,
      `悬浮特效层：${statusLabel} | 总开关：${c.enabled ? "开启" : "暂停"}`,
      `${IS_WIN ? "UI Automation 追踪" : "辅助功能追踪"}：${axLabel}`,
      `当前预设：${presetLabel} | 作用范围：${scopeLabel}`,
      `参数：密度 ${Math.round(c.density * 100)}% · 速度 ${Math.round(c.speed * 100)}% · 透明度 ${Math.round(c.opacity * 100)}% · 边框特效 ${c.borderEffect ? `${Math.round((c.borderEffectStrength ?? 0.78) * 100)}%` : "关"} · 光标微风 ${c.cursorBreeze ? "开" : "关"}`,
      `待机画布底图（原生独立页）：${c.standby.customImagePath ? path.basename(c.standby.customImagePath) : c.standby.backdropPreset} | 极简时钟：${c.standby.showClock ? "开" : "关"}`,
    ].join("\n");
  }

  function saveUploadedBackdrop(args) {
    const filename = String(args.filename || "backdrop.png");
    const mime = String(args.mime || "image/png").toLowerCase();
    const rawBase64 = String(args.base64 || "");

    /** @type {Record<string, string>} */
    const extByMime = {
      "image/png": ".png",
      "image/jpeg": ".jpg",
      "image/jpg": ".jpg",
      "image/webp": ".webp",
      "image/gif": ".gif",
      "image/avif": ".avif",
    };
    const ext = extByMime[mime] || path.extname(filename).toLowerCase();
    if (!Config.ALLOWED_IMAGE_EXTS.has(ext)) {
      return { ok: false, error: `不支持的图片类型：${mime || ext}` };
    }

    const stripped = rawBase64.replace(/^data:[^;]+;base64,/, "").trim();
    if (!stripped) {
      return { ok: false, error: "图片数据为空。" };
    }
    const buf = Buffer.from(stripped, "base64");
    if (buf.length === 0 || buf.length > MAX_UPLOAD_BYTES) {
      return {
        ok: false,
        error: `上传图片大小超出限制（${(buf.length / (1024 * 1024)).toFixed(2)} MiB，上限 6 MiB）。更大图片请使用本地路径导入。`,
      };
    }

    Config.ensureStateDir(stateDir);
    for (const oldExt of Config.ALLOWED_IMAGE_EXTS) {
      const candidate = path.join(stateDir, `custom-backdrop${oldExt}`);
      if (oldExt !== ext && fs.existsSync(candidate)) {
        try { fs.unlinkSync(candidate); } catch { /* ignore */ }
      }
    }
    const dest = path.join(stateDir, `custom-backdrop${ext}`);
    fs.writeFileSync(dest, buf, { mode: 0o600 });
    Config.updateConfig({
      standby: {
        customImagePath: dest,
      },
    }, stateDir);

    const payload = buildStatePayload({ includeBackdropData: true });
    return { ok: true, ...payload };
  }

  const tools = [
    {
      name: "open_ambient_studio",
      title: "Ambient Studio",
      description: "Open Antigravity Ambient Studio in the side panel or full-page view to customize strictly composer-bound particle effects (frost, sakura, fireflies, stardust), themed border effects, Accessibility lock-on, and the native full-page standby canvas. All arguments are optional.",
      inputSchema: {
        type: "object",
        properties: {
          tab: {
            type: "string",
            enum: ["studio", "standby"],
            description: "Initial view tab ('studio' for composer effects & border control panel, 'standby' for native full-page standby canvas).",
          },
        },
        additionalProperties: false,
      },
      _meta: {
        ui: { resourceUri: APP_RESOURCE_URI },
        "com.google.antigravity/ui": {
          entrypoints: [
            { type: "aux_pane", title: "Ambient Studio" },
            { type: "global", title: "Ambient Studio" },
          ],
        },
      },
    },
    {
      name: "ambient_get_state",
      title: "Get Ambient State",
      description: "Read current Ambient Studio configuration, presets catalog, live Accessibility tracking diagnostics (including verified card vs editable bounds), and live macOS overlay process status.",
      inputSchema: {
        type: "object",
        properties: {
          includeBackdropData: {
            type: "boolean",
            description: "When true, includes base64 data URI for any configured custom standby wallpaper.",
          },
        },
        additionalProperties: false,
      },
      _meta: {
        ui: { visibility: ["app", "model"] },
      },
    },
    {
      name: "ambient_set_effects",
      title: "Update Ambient Effects",
      description: "Update ambient particle preset, density, speed, opacity, themed composer border effects, cursor breeze, or native Standby Canvas backdrop settings. Particle & border changes sync live to the macOS native overlay.",
      inputSchema: {
        type: "object",
        properties: {
          enabled: { type: "boolean" },
          preset: { type: "string", enum: ["frost", "sakura", "firefly", "stardust"] },
          scope: { type: "string", enum: ["composer", "window"] },
          density: { type: "number", minimum: 0.1, maximum: 1.0 },
          speed: { type: "number", minimum: 0.15, maximum: 1.5 },
          opacity: { type: "number", minimum: 0.1, maximum: 1.0 },
          composerHeight: { type: "integer", minimum: 90, maximum: 420 },
          composerSidePad: { type: "integer", minimum: 0, maximum: 120 },
          sidebarInset: { type: "integer", minimum: 0, maximum: 520 },
          composerBottomMargin: { type: "integer", minimum: 0, maximum: 120 },
          frostGlow: { type: "number", minimum: 0.0, maximum: 1.0 },
          borderEffect: { type: "boolean", description: "Enable themed composer border effects (frozen frost rim, sakura petal pile-up, firefly perching, stardust orbital gleam)." },
          borderEffectStrength: { type: "number", minimum: 0.0, maximum: 1.0 },
          cursorBreeze: { type: "boolean" },
          breezeStrength: { type: "number", minimum: 0.0, maximum: 1.0 },
          reduceMotionRespect: { type: "boolean" },
          axStrictHide: { type: "boolean" },
          axHints: {
            type: "object",
            properties: {
              minComposerWidth: { type: "integer", minimum: 120, maximum: 600 },
              maxComposerHeight: { type: "integer", minimum: 140, maximum: 520 },
              welcomeCenterMinYRatio: { type: "number", minimum: 0.12, maximum: 0.55 },
              maxNodes: { type: "integer", minimum: 120, maximum: 1500 },
              composerKeywords: { type: "array", items: { type: "string" } },
              ignoreKeywords: { type: "array", items: { type: "string" } },
            },
            additionalProperties: false,
          },
          standby: {
            type: "object",
            properties: {
              backdropPreset: { type: "string", enum: ["aurora-night", "morning-mist", "washi-warm", "obsidian-star"] },
              customImagePath: { type: "string" },
              imageBlur: { type: "integer", minimum: 0, maximum: 36 },
              imageDim: { type: "number", minimum: 0.0, maximum: 0.8 },
              showClock: { type: "boolean" },
              showParticles: { type: "boolean" },
            },
            additionalProperties: false,
          },
          autoStartOverlay: {
            type: "boolean",
            description: "If true, starts the macOS native overlay companion automatically if not running.",
          },
        },
        additionalProperties: false,
      },
      _meta: {
        ui: { visibility: ["app", "model"] },
      },
    },
    {
      name: "ambient_control_overlay",
      title: "Control Desktop Overlay",
      description: "Start, stop, restart, inspect status, request macOS Accessibility permission, or open Accessibility settings for the composer-bound desktop overlay companion (macOS & Windows).",
      inputSchema: {
        type: "object",
        properties: {
          action: {
            type: "string",
            enum: [
              "start",
              "stop",
              "restart",
              "status",
              "request_accessibility",
              "open_accessibility_settings",
            ],
          },
        },
        required: ["action"],
        additionalProperties: false,
      },
      _meta: {
        ui: { visibility: ["app", "model"] },
      },
    },
    {
      name: "ambient_load_backdrop_image",
      title: "Set Standby Backdrop Image",
      description: "Validate and load a local PNG/JPG/WEBP/GIF/AVIF image path as the native Standby Canvas backdrop, or pass an empty string to clear it back to the generative preset.",
      inputSchema: {
        type: "object",
        properties: {
          path: {
            type: "string",
            description: "Local filesystem path (supports ~/) to an image file, or empty string to clear.",
          },
        },
        required: ["path"],
        additionalProperties: false,
      },
      _meta: {
        ui: { visibility: ["app", "model"] },
      },
    },
    {
      name: "ambient_save_backdrop_upload",
      title: "Save Uploaded Backdrop",
      description: "App-only helper to persist an image selected via the UI file picker into plugin state storage for the native full-page Standby Canvas.",
      inputSchema: {
        type: "object",
        properties: {
          filename: { type: "string" },
          mime: { type: "string" },
          base64: { type: "string" },
        },
        required: ["base64"],
        additionalProperties: false,
      },
      _meta: {
        ui: { visibility: ["app"] },
      },
    },
  ];

  const resources = [
    {
      uri: APP_RESOURCE_URI,
      name: "Ambient Studio UI",
      description: "Interactive Apple-style composer effects studio, Accessibility tracker diagnostics, and native full-page standby canvas.",
      mimeType: APP_MIME_TYPE,
      _meta: {
        ui: {
          prefersBorder: false,
        },
      },
    },
  ];

  function readAppHtml() {
    if (!fs.existsSync(uiHtmlPath)) {
      throw new Error(`UI HTML bundle missing at ${uiHtmlPath}`);
    }
    return fs.readFileSync(uiHtmlPath, "utf8");
  }

  /**
   * Handle a single JSON-RPC 2.0 request/notification.
   * @param {any} msg
   */
  async function handleMessage(msg) {
    if (!msg || typeof msg !== "object") return null;
    const { id, method, params } = msg;
    const isNotification = id === undefined || id === null;

    const ok = (result) => (isNotification ? null : { jsonrpc: "2.0", id, result });
    const err = (code, message) => (isNotification ? null : { jsonrpc: "2.0", id, error: { code, message } });

    try {
      switch (method) {
        case "initialize": {
          const requested = params && typeof params.protocolVersion === "string"
            ? params.protocolVersion
            : "2025-11-25";
          const protocolVersion = SUPPORTED_PROTOCOL_VERSIONS.has(requested)
            ? requested
            : "2025-11-25";
          return ok({
            protocolVersion,
            capabilities: {
              tools: { listChanged: false },
              resources: { subscribe: false, listChanged: false },
            },
            serverInfo: {
              name: "agy-ambient",
              version: SERVER_VERSION,
            },
          });
        }

        case "notifications/initialized":
        case "initialized":
          return null;

        case "ping":
          return ok({});

        case "tools/list":
          return ok({ tools });

        case "resources/list":
          return ok({ resources });

        case "resources/templates/list":
          return ok({ resourceTemplates: [] });

        case "resources/read": {
          const uri = params && typeof params.uri === "string" ? params.uri : "";
          if (uri !== APP_RESOURCE_URI) {
            return err(-32602, `Unknown resource URI: ${uri}`);
          }
          const html = readAppHtml();
          return ok({
            contents: [
              {
                uri: APP_RESOURCE_URI,
                mimeType: APP_MIME_TYPE,
                text: html,
                _meta: {
                  ui: {
                    prefersBorder: false,
                  },
                },
              },
            ],
          });
        }

        case "tools/call": {
          const toolName = params && typeof params.name === "string" ? params.name : "";
          const args = (params && params.arguments && typeof params.arguments === "object")
            ? params.arguments
            : {};

          if (toolName === "open_ambient_studio") {
            const tab = args.tab === "standby" ? "standby" : "studio";
            const payload = buildStatePayload({
              includeBackdropData: false,
              initialTab: tab,
            });
            return ok({
              content: [{ type: "text", text: summarizeState(payload) }],
              structuredContent: payload,
            });
          }

          if (toolName === "ambient_get_state") {
            const payload = buildStatePayload({
              includeBackdropData: args.includeBackdropData === true,
            });
            return ok({
              content: [{ type: "text", text: summarizeState(payload) }],
              structuredContent: payload,
            });
          }

          if (toolName === "ambient_set_effects") {
            const patch = { ...args };
            const shouldStart = patch.autoStartOverlay === true;
            delete patch.autoStartOverlay;
            Config.updateConfig(patch, stateDir);
            let startResult = null;
            if (shouldStart) {
              startResult = await startOverlay();
            }
            const payload = buildStatePayload({ includeBackdropData: false });
            const textLines = [summarizeState(payload)];
            if (startResult && !startResult.ok && startResult.error) {
              textLines.push(`提示：${startResult.error}`);
            }
            return ok({
              content: [{ type: "text", text: textLines.join("\n") }],
              structuredContent: {
                ...payload,
                overlayAction: startResult,
              },
            });
          }

          if (toolName === "ambient_control_overlay") {
            const action = String(args.action || "status");
            let actionRes;
            if (action === "start") {
              actionRes = await startOverlay();
            } else if (action === "stop") {
              actionRes = await stopOverlay();
            } else if (action === "restart") {
              await stopOverlay();
              actionRes = await startOverlay();
              actionRes.action = "restart";
            } else if (action === "request_accessibility") {
              actionRes = await requestAccessibility(false);
            } else if (action === "open_accessibility_settings") {
              actionRes = await requestAccessibility(true);
            } else {
              actionRes = { ok: true, action: "status", overlay: readOverlayStatus() };
            }
            const payload = buildStatePayload({ includeBackdropData: false });
            const msgText = actionRes.ok
              ? `悬浮层操作 (${action}) 完成。\n${summarizeState(payload)}`
              : `悬浮层操作 (${action}) 未成功：${actionRes.error || "未知原因"}`;
            return ok({
              content: [{ type: "text", text: msgText }],
              structuredContent: {
                ...payload,
                overlayAction: actionRes,
              },
            });
          }

          if (toolName === "ambient_load_backdrop_image") {
            const rawPath = String(args.path || "");
            const loaded = Config.readBackdropImageAsDataUri(rawPath);
            if (!loaded.ok) {
              return ok({
                isError: true,
                content: [{ type: "text", text: loaded.error || "加载图片失败" }],
                structuredContent: { ok: false, error: loaded.error },
              });
            }
            Config.updateConfig({
              standby: {
                customImagePath: loaded.cleared ? "" : loaded.path,
              },
            }, stateDir);
            const payload = buildStatePayload({ includeBackdropData: false });
            payload.backdropImage = loaded.cleared
              ? null
              : {
                  path: loaded.path,
                  filename: loaded.filename,
                  mime: loaded.mime,
                  bytes: loaded.bytes,
                  dataUri: loaded.dataUri,
                };
            return ok({
              content: [{
                type: "text",
                text: loaded.cleared
                  ? "已清除自定义待机画布底图，恢复使用内置氛围底图。"
                  : `已设置原生待机画布底图：${loaded.filename}（${loaded.path}）`,
              }],
              structuredContent: { ok: true, ...payload },
            });
          }

          if (toolName === "ambient_save_backdrop_upload") {
            const res = saveUploadedBackdrop(args);
            if (!res.ok) {
              return ok({
                isError: true,
                content: [{ type: "text", text: res.error || "保存图片失败" }],
                structuredContent: res,
              });
            }
            return ok({
              content: [{ type: "text", text: "已保存自定义底图至原生「待机画布」页面。" }],
              structuredContent: res,
            });
          }

          return err(-32601, `Unknown tool: ${toolName}`);
        }

        default:
          return err(-32601, `Method not found: ${method}`);
      }
    } catch (e) {
      return err(-32603, String(/** @type {Error} */ (e).message || e));
    }
  }

  return {
    stateDir,
    get binaryPath() { return getTarget().executablePath; },
    uiHtmlPath,
    tools,
    resources,
    handleMessage,
    readOverlayStatus,
    startOverlay,
    stopOverlay,
  };
}

/** Start stdio JSON-RPC 2.0 transport loop (supports both line-delimited & Content-Length framing). */
function startStdioServer() {
  const args = process.argv.slice(2);
  let stateDir;
  let binaryPath;
  for (const arg of args) {
    if (arg.startsWith("--state-dir=")) {
      stateDir = arg.slice("--state-dir=".length).trim() || undefined;
    } else if (arg.startsWith("--binary=")) {
      binaryPath = arg.slice("--binary=".length).trim() || undefined;
    }
  }

  const server = createAmbientMcpServer({ stateDir, binaryPath });
  let framingMode = "line";
  let rawBuffer = Buffer.alloc(0);

  function writeResponse(payload, mode) {
    const body = JSON.stringify(payload);
    if (mode === "lsp") {
      process.stdout.write(`Content-Length: ${Buffer.byteLength(body, "utf8")}\r\n\r\n${body}`);
    } else {
      process.stdout.write(`${body}\n`);
    }
  }

  function dispatch(parsed, mode) {
    if (Array.isArray(parsed)) {
      Promise.all(parsed.map((item) => server.handleMessage(item))).then((list) => {
        const out = list.filter(Boolean);
        if (out.length > 0) writeResponse(out, mode);
      }).catch(() => {});
      return;
    }
    Promise.resolve(server.handleMessage(parsed)).then((res) => {
      if (res) writeResponse(res, mode);
    }).catch(() => {});
  }

  function drain() {
    while (rawBuffer.length > 0) {
      const head = rawBuffer.subarray(0, Math.min(rawBuffer.length, 64)).toString("utf8");
      if (/^Content-Length:/i.test(head.trimStart())) {
        framingMode = "lsp";
        const sep = rawBuffer.indexOf("\r\n\r\n");
        const lfSep = sep < 0 ? rawBuffer.indexOf("\n\n") : -1;
        const headerEnd = sep >= 0 ? sep : lfSep;
        const sepLen = sep >= 0 ? 4 : 2;
        if (headerEnd < 0) return;
        const header = rawBuffer.subarray(0, headerEnd).toString("utf8");
        const m = header.match(/Content-Length:\s*(\d+)/i);
        if (!m) {
          rawBuffer = rawBuffer.subarray(headerEnd + sepLen);
          continue;
        }
        const contentLen = Number(m[1]);
        const total = headerEnd + sepLen + contentLen;
        if (rawBuffer.length < total) return;
        const text = rawBuffer.subarray(headerEnd + sepLen, total).toString("utf8");
        rawBuffer = rawBuffer.subarray(total);
        try { dispatch(JSON.parse(text), "lsp"); } catch { /* ignore */ }
        continue;
      }

      const nl = rawBuffer.indexOf(0x0a);
      if (nl < 0) return;
      const line = rawBuffer.subarray(0, nl).toString("utf8").trim();
      rawBuffer = rawBuffer.subarray(nl + 1);
      if (!line) continue;
      try { dispatch(JSON.parse(line), framingMode); } catch { /* ignore */ }
    }
  }

  process.stdin.on("data", (chunk) => {
    const buf = Buffer.isBuffer(chunk) ? chunk : Buffer.from(String(chunk), "utf8");
    rawBuffer = rawBuffer.length === 0 ? buf : Buffer.concat([rawBuffer, buf]);
    drain();
  });
  process.stdin.on("end", () => process.exit(0));
  process.stdin.on("close", () => process.exit(0));
  process.stdin.resume();
}

if (require.main === module) {
  startStdioServer();
}

module.exports = {
  APP_RESOURCE_URI,
  APP_MIME_TYPE,
  SERVER_VERSION,
  createAmbientMcpServer,
  resolveOverlayTarget,
};
