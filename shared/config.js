// @ts-check
"use strict";

const fs = require("fs");
const os = require("os");
const path = require("path");

const SCHEMA_VERSION = 2;
const MAX_BACKDROP_IMAGE_BYTES = 6 * 1024 * 1024; // 6 MiB

const PRESETS = [
  {
    id: "frost",
    name: "冬日霜雪",
    subtitle: "Frost & Snow Dust",
    description: "三层景深微雪与输入框柔和冷霜薄雾，轻柔落底消融，克制不遮挡文字。",
    accentLight: "#5B8DEF",
    accentDark: "#93C5FD",
  },
  {
    id: "sakura",
    name: "樱吹雪",
    subtitle: "Sakura Drift",
    description: "低饱和淡绯与雾白花瓣，随自然侧风轻柔翻滚飘落，适配明暗双主题。",
    accentLight: "#D9779B",
    accentDark: "#F4B4CB",
  },
  {
    id: "firefly",
    name: "夏夜萤火",
    subtitle: "Midsummer Fireflies",
    description: "暖琥珀与月光金双层微光，异步呼吸缓升游曳，在深色界面下格外温润。",
    accentLight: "#C78B2E",
    accentDark: "#F5C97B",
  },
  {
    id: "stardust",
    name: "极简星尘",
    subtitle: "Minimal Stardust",
    description: "超细冷银微粒与克制十字星芒，贴合 macOS 原生极简质感，长时专注零疲劳。",
    accentLight: "#64748B",
    accentDark: "#CBD5E1",
  },
];

const BACKDROP_PRESETS = [
  {
    id: "aurora-night",
    name: "极光暗夜",
    subtitle: "Aurora Night",
    description: "深邃夜蓝与极柔和冰青极光层次，适合专注沉思与夜间待机。",
  },
  {
    id: "morning-mist",
    name: "晨雾微光",
    subtitle: "Morning Mist",
    description: "低饱和浅银与温润天光渐层，呈现柔和的清晨雾面空气感。",
  },
  {
    id: "washi-warm",
    name: "和纸暖光",
    subtitle: "Warm Washi",
    description: "柔和米白与淡琥珀光晕，宛如温润和纸上的午后窗影。",
  },
  {
    id: "obsidian-star",
    name: "深空微星",
    subtitle: "Obsidian Calm",
    description: "近纯黑曜石底色配极微弱深靛径向光晕，极低干扰与高对比度。",
  },
];

const VALID_PRESET_IDS = new Set(PRESETS.map((p) => p.id));
const VALID_BACKDROP_IDS = new Set(BACKDROP_PRESETS.map((b) => b.id));
const VALID_SCOPES = new Set(["composer", "window"]);
const ALLOWED_IMAGE_EXTS = new Set([".png", ".jpg", ".jpeg", ".webp", ".gif", ".avif"]);

const MIME_BY_EXT = {
  ".png": "image/png",
  ".jpg": "image/jpeg",
  ".jpeg": "image/jpeg",
  ".webp": "image/webp",
  ".gif": "image/gif",
  ".avif": "image/avif",
};

const DEFAULT_AX_HINTS = {
  minComposerWidth: 220,
  maxComposerHeight: 340,
  welcomeCenterMinYRatio: 0.22,
  maxNodes: 480,
  composerKeywords: [
    "ask",
    "message",
    "reply",
    "chat",
    "prompt",
    "anything",
    "composer",
    "输入",
    "提问",
    "发送",
    "对话",
  ],
  ignoreKeywords: [
    "search",
    "filter",
    "find",
    "搜索",
    "筛选",
    "查找",
    "wallpaper",
    "本地图片路径",
  ],
};

/** @returns {string} */
function defaultStateDir() {
  const envDir = process.env.AGY_AMBIENT_STATE_DIR;
  if (envDir && envDir.trim()) {
    return expandHome(envDir.trim());
  }
  return path.join(os.homedir(), ".gemini", "antigravity", "agy-ambient");
}

/** @param {string} rawPath */
function expandHome(rawPath) {
  if (!rawPath) return "";
  if (rawPath === "~") return os.homedir();
  if (rawPath.startsWith("~/") || rawPath.startsWith("~\\")) {
    return path.join(os.homedir(), rawPath.slice(2));
  }
  return rawPath;
}

/** @param {any} v @param {number} min @param {number} max @param {number} fallback */
function clampNumber(v, min, max, fallback) {
  const n = typeof v === "number" ? v : Number(v);
  if (!Number.isFinite(n)) return fallback;
  return Math.min(max, Math.max(min, n));
}

/** @param {any} v @param {number} min @param {number} max @param {number} fallback */
function clampInt(v, min, max, fallback) {
  return Math.round(clampNumber(v, min, max, fallback));
}

/** @param {any} list @param {string[]} fallback */
function sanitizeStringList(list, fallback) {
  if (!Array.isArray(list)) return [...fallback];
  const cleaned = list
    .map((item) => String(item || "").trim().toLowerCase())
    .filter((s) => s.length > 0 && s.length <= 48)
    .slice(0, 32);
  return cleaned.length > 0 ? cleaned : [...fallback];
}

/** @returns {Record<string, any>} */
function createDefaultConfig() {
  return {
    version: SCHEMA_VERSION,
    enabled: true,
    preset: "frost",
    scope: "composer",
    density: 0.55,
    speed: 0.48,
    opacity: 0.72,
    composerHeight: 170,
    composerSidePad: 28,
    sidebarInset: 260,
    composerBottomMargin: 12,
    frostGlow: 0.52,
    borderEffect: true,
    borderEffectStrength: 0.78,
    cursorBreeze: true,
    breezeStrength: 0.55,
    reduceMotionRespect: true,
    axStrictHide: true,
    axHints: {
      ...DEFAULT_AX_HINTS,
      composerKeywords: [...DEFAULT_AX_HINTS.composerKeywords],
      ignoreKeywords: [...DEFAULT_AX_HINTS.ignoreKeywords],
    },
    standby: {
      backdropPreset: "aurora-night",
      customImagePath: "",
      imageBlur: 10,
      imageDim: 0.28,
      showClock: true,
      showParticles: true,
    },
    updatedAt: new Date().toISOString(),
  };
}

/**
 * 校验并规范化配置对象（合并默认值与补丁，强制安全边界，兼容 v1 配置升级）。
 * @param {any} input
 * @param {any} [base]
 */
function normalizeConfig(input, base) {
  const defaults = createDefaultConfig();
  const prev = base && typeof base === "object" ? base : defaults;
  const src = input && typeof input === "object" ? input : {};
  const prevStandby = prev.standby && typeof prev.standby === "object" ? prev.standby : defaults.standby;
  const srcStandby = src.standby && typeof src.standby === "object" ? src.standby : {};
  const prevAx = prev.axHints && typeof prev.axHints === "object" ? prev.axHints : defaults.axHints;
  const srcAx = src.axHints && typeof src.axHints === "object" ? src.axHints : {};

  const presetRaw = typeof src.preset === "string" ? src.preset.trim().toLowerCase() : prev.preset;
  const preset = VALID_PRESET_IDS.has(presetRaw) ? presetRaw : defaults.preset;

  const scopeRaw = typeof src.scope === "string" ? src.scope.trim().toLowerCase() : prev.scope;
  const scope = VALID_SCOPES.has(scopeRaw) ? scopeRaw : defaults.scope;

  const backdropRaw = typeof srcStandby.backdropPreset === "string"
    ? srcStandby.backdropPreset.trim().toLowerCase()
    : prevStandby.backdropPreset;
  const backdropPreset = VALID_BACKDROP_IDS.has(backdropRaw)
    ? backdropRaw
    : defaults.standby.backdropPreset;

  let customImagePath = typeof srcStandby.customImagePath === "string"
    ? srcStandby.customImagePath.trim()
    : String(prevStandby.customImagePath || "");
  if (customImagePath) {
    const resolved = path.resolve(expandHome(customImagePath));
    const ext = path.extname(resolved).toLowerCase();
    customImagePath = ALLOWED_IMAGE_EXTS.has(ext) ? resolved : "";
  }

  return {
    version: SCHEMA_VERSION,
    enabled: src.enabled !== undefined ? Boolean(src.enabled) : Boolean(prev.enabled),
    preset,
    scope,
    density: Number(clampNumber(src.density !== undefined ? src.density : prev.density, 0.1, 1.0, defaults.density).toFixed(2)),
    speed: Number(clampNumber(src.speed !== undefined ? src.speed : prev.speed, 0.15, 1.5, defaults.speed).toFixed(2)),
    opacity: Number(clampNumber(src.opacity !== undefined ? src.opacity : prev.opacity, 0.1, 1.0, defaults.opacity).toFixed(2)),
    composerHeight: clampInt(src.composerHeight !== undefined ? src.composerHeight : prev.composerHeight, 90, 420, defaults.composerHeight),
    composerSidePad: clampInt(src.composerSidePad !== undefined ? src.composerSidePad : prev.composerSidePad, 0, 120, defaults.composerSidePad),
    sidebarInset: clampInt(src.sidebarInset !== undefined ? src.sidebarInset : prev.sidebarInset, 0, 520, defaults.sidebarInset),
    composerBottomMargin: clampInt(src.composerBottomMargin !== undefined ? src.composerBottomMargin : prev.composerBottomMargin, 0, 120, defaults.composerBottomMargin),
    frostGlow: Number(clampNumber(src.frostGlow !== undefined ? src.frostGlow : prev.frostGlow, 0.0, 1.0, defaults.frostGlow).toFixed(2)),
    borderEffect: src.borderEffect !== undefined ? Boolean(src.borderEffect) : (prev.borderEffect !== undefined ? Boolean(prev.borderEffect) : true),
    borderEffectStrength: Number(clampNumber(src.borderEffectStrength !== undefined ? src.borderEffectStrength : prev.borderEffectStrength, 0.0, 1.0, defaults.borderEffectStrength).toFixed(2)),
    cursorBreeze: src.cursorBreeze !== undefined ? Boolean(src.cursorBreeze) : Boolean(prev.cursorBreeze),
    breezeStrength: Number(clampNumber(src.breezeStrength !== undefined ? src.breezeStrength : prev.breezeStrength, 0.0, 1.0, defaults.breezeStrength).toFixed(2)),
    reduceMotionRespect: src.reduceMotionRespect !== undefined ? Boolean(src.reduceMotionRespect) : Boolean(prev.reduceMotionRespect),
    axStrictHide: src.axStrictHide !== undefined ? Boolean(src.axStrictHide) : (prev.axStrictHide !== undefined ? Boolean(prev.axStrictHide) : true),
    axHints: {
      minComposerWidth: clampInt(srcAx.minComposerWidth !== undefined ? srcAx.minComposerWidth : prevAx.minComposerWidth, 120, 600, DEFAULT_AX_HINTS.minComposerWidth),
      maxComposerHeight: clampInt(srcAx.maxComposerHeight !== undefined ? srcAx.maxComposerHeight : prevAx.maxComposerHeight, 140, 520, DEFAULT_AX_HINTS.maxComposerHeight),
      welcomeCenterMinYRatio: Number(clampNumber(srcAx.welcomeCenterMinYRatio !== undefined ? srcAx.welcomeCenterMinYRatio : prevAx.welcomeCenterMinYRatio, 0.12, 0.55, DEFAULT_AX_HINTS.welcomeCenterMinYRatio).toFixed(2)),
      maxNodes: clampInt(srcAx.maxNodes !== undefined ? srcAx.maxNodes : prevAx.maxNodes, 120, 1500, DEFAULT_AX_HINTS.maxNodes),
      composerKeywords: sanitizeStringList(srcAx.composerKeywords !== undefined ? srcAx.composerKeywords : prevAx.composerKeywords, DEFAULT_AX_HINTS.composerKeywords),
      ignoreKeywords: sanitizeStringList(srcAx.ignoreKeywords !== undefined ? srcAx.ignoreKeywords : prevAx.ignoreKeywords, DEFAULT_AX_HINTS.ignoreKeywords),
    },
    standby: {
      backdropPreset,
      customImagePath,
      imageBlur: clampInt(srcStandby.imageBlur !== undefined ? srcStandby.imageBlur : prevStandby.imageBlur, 0, 36, defaults.standby.imageBlur),
      imageDim: Number(clampNumber(srcStandby.imageDim !== undefined ? srcStandby.imageDim : prevStandby.imageDim, 0.0, 0.8, defaults.standby.imageDim).toFixed(2)),
      showClock: srcStandby.showClock !== undefined ? Boolean(srcStandby.showClock) : Boolean(prevStandby.showClock),
      showParticles: srcStandby.showParticles !== undefined ? Boolean(srcStandby.showParticles) : Boolean(prevStandby.showParticles),
    },
    updatedAt: new Date().toISOString(),
  };
}

/** @param {string} stateDir */
function getPaths(stateDir) {
  const dir = stateDir || defaultStateDir();
  return {
    stateDir: dir,
    configPath: path.join(dir, "config.json"),
    statusPath: path.join(dir, "overlay.status.json"),
    commandPath: path.join(dir, "command.json"),
    pidPath: path.join(dir, "overlay.pid"),
    logPath: path.join(dir, "overlay.log"),
  };
}

/** @param {string} stateDir */
function ensureStateDir(stateDir) {
  const dir = stateDir || defaultStateDir();
  fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  return dir;
}

/**
 * 原子写入 JSON 文件（.tmp → rename，0600 权限），避免 Swift 监听读到半截文件。
 * @param {string} filePath
 * @param {any} data
 */
function writeJsonAtomic(filePath, data) {
  const dir = path.dirname(filePath);
  fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  const tmpPath = `${filePath}.tmp.${process.pid}.${Math.random().toString(16).slice(2, 8)}`;
  const body = `${JSON.stringify(data, null, 2)}\n`;
  fs.writeFileSync(tmpPath, body, { encoding: "utf8", mode: 0o600 });
  for (let attempt = 0; attempt < 4; attempt += 1) {
    try {
      fs.renameSync(tmpPath, filePath);
      return;
    } catch (err) {
      const code = err && /** @type {any} */ (err).code;
      if (process.platform === "win32" && (code === "EPERM" || code === "EBUSY" || code === "EACCES") && attempt < 3) {
        const waitUntil = Date.now() + 12 * (attempt + 1);
        while (Date.now() < waitUntil) { /* brief spin for Windows file handle release */ }
        continue;
      }
      if (process.platform === "win32") {
        fs.copyFileSync(tmpPath, filePath);
        try { fs.unlinkSync(tmpPath); } catch { /* ignore */ }
        return;
      }
      try { fs.unlinkSync(tmpPath); } catch { /* ignore */ }
      throw err;
    }
  }
}

/** @param {string} [stateDir] */
function readConfig(stateDir) {
  const { configPath } = getPaths(stateDir);
  if (!fs.existsSync(configPath)) {
    const initial = createDefaultConfig();
    try {
      writeJsonAtomic(configPath, initial);
    } catch { /* ignore read-only test contexts */ }
    return initial;
  }
  try {
    const raw = JSON.parse(fs.readFileSync(configPath, "utf8"));
    return normalizeConfig(raw, createDefaultConfig());
  } catch {
    return createDefaultConfig();
  }
}

/**
 * 读取现有配置、应用补丁并原子落盘。
 * @param {any} patch
 * @param {string} [stateDir]
 */
function updateConfig(patch, stateDir) {
  const { configPath } = getPaths(stateDir);
  const current = readConfig(stateDir);
  const next = normalizeConfig(patch, current);
  writeJsonAtomic(configPath, next);
  return next;
}

/**
 * 安全加载本地图片为 data URI（供沙箱 MCP App 待机画布展示，限制扩展名与 6 MiB 体积）。
 * @param {string} rawPath
 */
function readBackdropImageAsDataUri(rawPath) {
  const trimmed = String(rawPath || "").trim();
  if (!trimmed) {
    return { ok: true, cleared: true, path: "", dataUri: "", bytes: 0 };
  }
  const resolved = path.resolve(expandHome(trimmed));
  const ext = path.extname(resolved).toLowerCase();
  if (!ALLOWED_IMAGE_EXTS.has(ext)) {
    return {
      ok: false,
      error: `不支持的图片格式 (${ext || "无扩展名"})，仅支持 PNG / JPG / WEBP / GIF / AVIF。`,
    };
  }
  if (!fs.existsSync(resolved)) {
    return { ok: false, error: `找不到本地图片文件：${resolved}` };
  }
  const stat = fs.statSync(resolved);
  if (!stat.isFile()) {
    return { ok: false, error: `指定路径不是常规文件：${resolved}` };
  }
  if (stat.size > MAX_BACKDROP_IMAGE_BYTES) {
    return {
      ok: false,
      error: `图片体积过大（${(stat.size / (1024 * 1024)).toFixed(2)} MiB），上限为 6 MiB。`,
    };
  }
  const mime = MIME_BY_EXT[ext] || "application/octet-stream";
  const base64 = fs.readFileSync(resolved).toString("base64");
  return {
    ok: true,
    cleared: false,
    path: resolved,
    filename: path.basename(resolved),
    mime,
    bytes: stat.size,
    dataUri: `data:${mime};base64,${base64}`,
  };
}

module.exports = {
  SCHEMA_VERSION,
  MAX_BACKDROP_IMAGE_BYTES,
  DEFAULT_AX_HINTS,
  PRESETS,
  BACKDROP_PRESETS,
  ALLOWED_IMAGE_EXTS,
  defaultStateDir,
  expandHome,
  createDefaultConfig,
  normalizeConfig,
  getPaths,
  ensureStateDir,
  writeJsonAtomic,
  readConfig,
  updateConfig,
  readBackdropImageAsDataUri,
};
