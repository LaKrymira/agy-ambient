// @ts-check
"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawn } = require("node:child_process");
const { test } = require("node:test");

const IS_WIN = process.platform === "win32";
const ROOT = path.resolve(__dirname, "..");
const SERVER_PATH = path.join(ROOT, "plugin", "server.js");
const APP_TARGET_PATH = IS_WIN
  ? (process.env.AGY_AMBIENT_TEST_BIN
    || process.env.AGY_AMBIENT_TEST_BUNDLE
    || path.join(os.homedir(), ".gemini", "config", "plugins", "agy-ambient", "bin", "agy-ambient-overlay.exe"))
  : (process.env.AGY_AMBIENT_TEST_BUNDLE
    || path.join(os.homedir(), ".gemini", "config", "plugins", "agy-ambient", "bin", "AmbientOverlay.app"));
const APP_EXEC_PATH = IS_WIN
  ? APP_TARGET_PATH
  : path.join(APP_TARGET_PATH, "Contents", "MacOS", "agy-ambient-overlay");
const NODE_BIN = process.execPath;

/**
 * Spawn the real stdio MCP server and exchange JSON-RPC 2.0 line messages.
 * @param {string} stateDir
 */
function spawnMcpClient(stateDir) {
  const proc = spawn(NODE_BIN, ["--no-warnings", SERVER_PATH, `--state-dir=${stateDir}`, `--binary=${APP_TARGET_PATH}`], {
    stdio: ["pipe", "pipe", "pipe"],
  });

  let buf = "";
  let nextId = 1;
  /** @type {Map<number, { resolve: (v: any) => void, reject: (e: any) => void, timer: ReturnType<typeof setTimeout> }>} */
  const pending = new Map();

  proc.stdout.on("data", (chunk) => {
    buf += chunk.toString("utf8");
    let idx;
    while ((idx = buf.indexOf("\n")) >= 0) {
      const line = buf.slice(0, idx).trim();
      buf = buf.slice(idx + 1);
      if (!line) continue;
      const msg = JSON.parse(line);
      if (msg.id !== undefined && pending.has(msg.id)) {
        const w = pending.get(msg.id);
        pending.delete(msg.id);
        clearTimeout(w.timer);
        if (msg.error) w.reject(new Error(msg.error.message));
        else w.resolve(msg.result);
      }
    }
  });

  function request(method, params) {
    const id = nextId++;
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        if (!pending.has(id)) return;
        pending.delete(id);
        reject(new Error(`Timeout waiting for ${method}`));
      }, 12000);
      timer.unref();
      pending.set(id, { resolve, reject, timer });
      proc.stdin.write(`${JSON.stringify({ jsonrpc: "2.0", id, method, params: params || {} })}\n`);
    });
  }

  function close() {
    proc.stdin.end();
    return new Promise((resolve) => {
      const timer = setTimeout(() => {
        try { proc.kill("SIGTERM"); } catch { /* ignore */ }
        resolve();
      }, 1500);
      timer.unref();
      proc.once("exit", () => {
        clearTimeout(timer);
        resolve();
      });
    });
  }

  return { request, close };
}

test("MCP v2.4 stdio handshake, tools/list constraints, CSP-clean UI resource, and cross-platform composer overlay lifecycle", async () => {
  assert.ok(fs.existsSync(APP_EXEC_PATH), `Expected compiled overlay executable at ${APP_EXEC_PATH}`);

  const tmpState = fs.mkdtempSync(path.join(os.tmpdir(), "agy-ambient-mcp-v24-"));
  const client = spawnMcpClient(tmpState);

  try {
    const init = await client.request("initialize", {
      protocolVersion: "2025-11-25",
      capabilities: {},
      clientInfo: { name: "test-harness", version: "2.4.0" },
    });
    assert.equal(init.serverInfo.name, "agy-ambient");
    assert.equal(init.serverInfo.version, "2.4.0");
    assert.equal(Boolean(init.capabilities.resources), true);
    assert.equal(Boolean(init.capabilities.tools), true);

    const toolsRes = await client.request("tools/list");
    assert.equal(toolsRes.tools.length, 6);
    for (const tool of toolsRes.tools) {
      const fullName = `mcp_agy-ambient_ui_${tool.name}`;
      assert.ok(fullName.length <= 64, `Tool name too long: ${fullName} (${fullName.length})`);
      assert.match(fullName, /^[a-zA-Z0-9_-]{1,64}$/);
    }

    const controlTool = toolsRes.tools.find((t) => t.name === "ambient_control_overlay");
    assert.ok(controlTool);
    assert.equal(controlTool.inputSchema.properties.action.enum.includes("preview_backdrop"), false);

    const openTool = toolsRes.tools.find((t) => t.name === "open_ambient_studio");
    assert.ok(openTool);
    assert.equal(openTool._meta.ui.resourceUri, "ui://agy-ambient/studio.html");
    const entryTypes = openTool._meta["com.google.antigravity/ui"].entrypoints.map((e) => e.type);
    assert.deepEqual(entryTypes, ["aux_pane", "global"]);

    const resList = await client.request("resources/list");
    assert.equal(resList.resources.length, 1);
    assert.equal(resList.resources[0].mimeType, "text/html;profile=mcp-app");

    const resRead = await client.request("resources/read", { uri: "ui://agy-ambient/studio.html" });
    const html = resRead.contents[0].text;
    assert.ok(html.length > 12000);
    assert.equal(resRead.contents[0].mimeType, "text/html;profile=mcp-app");
    assert.doesNotMatch(html, /<script[^>]+src=/i);
    assert.doesNotMatch(html, /<link[^>]+href=["']https?:/i);
    assert.doesNotMatch(html, /preview_backdrop/);

    // Stopped state must NEVER report stale accessibilityGranted=false
    const opened = await client.request("tools/call", {
      name: "open_ambient_studio",
      arguments: {},
    });
    assert.equal(opened.structuredContent.version, "2.4.0");
    assert.equal(opened.structuredContent.platform, process.platform);
    assert.equal(opened.structuredContent.overlay.running, false);
    assert.equal(opened.structuredContent.overlay.accessibilityGranted, null);
    assert.equal(opened.structuredContent.overlay.pageMode, "stopped");
    assert.equal("welcomeBackdropActive" in opened.structuredContent.overlay, false);
    assert.equal("idleCurtainActive" in opened.structuredContent.overlay, false);
    assert.equal(opened.structuredContent.config.borderEffect, true);
    assert.equal(opened.structuredContent.config.borderEffectStrength, 0.78);

    // Update effects & native standby canvas settings
    const updated = await client.request("tools/call", {
      name: "ambient_set_effects",
      arguments: {
        preset: "sakura",
        density: 0.65,
        borderEffect: true,
        borderEffectStrength: 0.85,
        cursorBreeze: true,
        standby: {
          backdropPreset: "morning-mist",
          imageBlur: 12,
          imageDim: 0.3,
        },
      },
    });
    assert.equal(updated.structuredContent.config.preset, "sakura");
    assert.equal(updated.structuredContent.config.borderEffectStrength, 0.85);
    assert.equal(updated.structuredContent.config.standby.backdropPreset, "morning-mist");
    assert.equal(updated.structuredContent.config.standby.imageBlur, 12);

    // Upload backdrop image for native standby canvas
    const pngBase64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==";
    const uploaded = await client.request("tools/call", {
      name: "ambient_save_backdrop_upload",
      arguments: { filename: "sample.png", mime: "image/png", base64: `data:image/png;base64,${pngBase64}` },
    });
    assert.equal(uploaded.structuredContent.ok, true);
    assert.ok(uploaded.structuredContent.backdropImage.dataUri.startsWith("data:image/png;base64,"));

    // Clear backdrop image
    const cleared = await client.request("tools/call", {
      name: "ambient_load_backdrop_image",
      arguments: { path: "" },
    });
    assert.equal(cleared.structuredContent.ok, true);
    assert.equal(cleared.structuredContent.config.standby.customImagePath, "");

    // Mandatory direct-spawn native desktop overlay lifecycle check
    const started = await client.request("tools/call", {
      name: "ambient_control_overlay",
      arguments: { action: "start" },
    });
    assert.equal(started.structuredContent.overlayAction.ok, true);
    assert.equal(started.structuredContent.overlay.running, true);
    assert.equal(started.structuredContent.overlay.platform, process.platform);
    assert.equal(started.structuredContent.overlay.isAppBundle, !IS_WIN);
    assert.ok(Number.isInteger(started.structuredContent.overlay.pid));
    assert.equal(typeof started.structuredContent.overlay.accessibilityGranted, "boolean");
    assert.equal(typeof started.structuredContent.overlay.pageMode, "string");
    assert.equal(typeof started.structuredContent.overlay.geometrySource, "string");

    const status = await client.request("tools/call", {
      name: "ambient_control_overlay",
      arguments: { action: "status" },
    });
    assert.equal(status.structuredContent.overlay.running, true);

    const stopped = await client.request("tools/call", {
      name: "ambient_control_overlay",
      arguments: { action: "stop" },
    });
    assert.equal(stopped.structuredContent.overlayAction.ok, true);
    assert.equal(stopped.structuredContent.overlay.running, false);
    assert.equal(stopped.structuredContent.overlay.accessibilityGranted, null);
  } finally {
    try {
      await client.request("tools/call", {
        name: "ambient_control_overlay",
        arguments: { action: "stop" },
      });
    } catch { /* ignore */ }
    await client.close();
    fs.rmSync(tmpState, { recursive: true, force: true });
  }
});
