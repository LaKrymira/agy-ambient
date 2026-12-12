// @ts-check
"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { test } = require("node:test");
const Config = require("../shared/config");

test("normalizeConfig clamps v2 bounds, rejects invalid presets, and upgrades v1 configs", () => {
  const cfg = Config.normalizeConfig({
    preset: "unknown-preset",
    scope: "invalid",
    density: 9.5,
    speed: -3,
    opacity: 0.01,
    composerHeight: 9999,
    composerSidePad: 999,
    sidebarInset: -50,
    frostGlow: 3,
    borderEffect: false,
    borderEffectStrength: 4.2,
    axStrictHide: false,
    axHints: {
      minComposerWidth: 10,
      welcomeCenterMinYRatio: 0.99,
      maxNodes: 99999,
    },
    standby: {
      backdropPreset: "nonexistent",
      imageBlur: 999,
      imageDim: -1,
      welcomeBackdropEnabled: true,
      idleCurtainEnabled: true,
    },
  });

  assert.equal(cfg.version, 2);
  assert.equal(cfg.preset, "frost");
  assert.equal(cfg.scope, "composer");
  assert.equal(cfg.density, 1.0);
  assert.equal(cfg.speed, 0.15);
  assert.equal(cfg.opacity, 0.1);
  assert.equal(cfg.composerHeight, 420);
  assert.equal(cfg.composerSidePad, 120);
  assert.equal(cfg.sidebarInset, 0);
  assert.equal(cfg.frostGlow, 1.0);
  assert.equal(cfg.borderEffect, false);
  assert.equal(cfg.borderEffectStrength, 1.0);
  assert.equal(cfg.axStrictHide, false);
  assert.equal(cfg.axHints.minComposerWidth, 120);
  assert.equal(cfg.axHints.welcomeCenterMinYRatio, 0.55);
  assert.equal(cfg.axHints.maxNodes, 1500);
  assert.equal(cfg.standby.backdropPreset, "aurora-night");
  assert.equal(cfg.standby.imageBlur, 36);
  assert.equal(cfg.standby.imageDim, 0);
  assert.equal("welcomeBackdropEnabled" in cfg.standby, false);
  assert.equal("idleCurtainEnabled" in cfg.standby, false);
});

test("readConfig & updateConfig persist atomically across partial updates and v1/v2.2 migration", () => {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "agy-ambient-cfg-"));
  try {
    // Write a legacy config file with retired floating-backdrop keys to verify clean migration
    fs.writeFileSync(
      path.join(tmpDir, "config.json"),
      JSON.stringify({
        version: 1,
        preset: "sakura",
        density: 0.44,
        standby: { imageBlur: 14, welcomeBackdropEnabled: true, idleCurtainEnabled: true },
      }),
    );
    const migrated = Config.readConfig(tmpDir);
    assert.equal(migrated.version, 2);
    assert.equal(migrated.preset, "sakura");
    assert.equal(migrated.density, 0.44);
    assert.equal(migrated.axStrictHide, true);
    assert.equal(migrated.standby.imageBlur, 14);
    assert.equal("welcomeBackdropEnabled" in migrated.standby, false);
    assert.equal("idleCurtainEnabled" in migrated.standby, false);

    const updated = Config.updateConfig(
      {
        preset: "firefly",
        composerSidePad: 40,
        standby: { backdropPreset: "washi-warm", imageDim: 0.42 },
      },
      tmpDir,
    );
    assert.equal(updated.preset, "firefly");
    assert.equal(updated.composerSidePad, 40);
    assert.equal(updated.density, 0.44);
    assert.equal(updated.standby.backdropPreset, "washi-warm");
    assert.equal(updated.standby.imageDim, 0.42);
    assert.equal(updated.standby.showClock, true);

    const reloaded = Config.readConfig(tmpDir);
    assert.equal(reloaded.preset, "firefly");
    assert.equal(reloaded.standby.backdropPreset, "washi-warm");
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

test("readBackdropImageAsDataUri validates extensions and encodes valid PNG", () => {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "agy-ambient-img-"));
  try {
    const badFile = path.join(tmpDir, "secret.txt");
    fs.writeFileSync(badFile, "hello");
    const badRes = Config.readBackdropImageAsDataUri(badFile);
    assert.equal(badRes.ok, false);

    const pngBytes = Buffer.from(
      "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==",
      "base64",
    );
    const pngFile = path.join(tmpDir, "bg.png");
    fs.writeFileSync(pngFile, pngBytes);

    const okRes = Config.readBackdropImageAsDataUri(pngFile);
    assert.equal(okRes.ok, true);
    assert.equal(okRes.mime, "image/png");
    assert.match(okRes.dataUri, /^data:image\/png;base64,/);

    const cleared = Config.readBackdropImageAsDataUri("");
    assert.equal(cleared.ok, true);
    assert.equal(cleared.cleared, true);
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});
