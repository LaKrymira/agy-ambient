---
name: ambient-effects
description: Control Antigravity Ambient Studio v2.4 effects on macOS & Windows (frost/snow, sakura, fireflies, stardust), themed composer border effects, Accessibility/UIA composer lock-on, auto-hide on non-chat views, and the native full-page standby canvas. Use when the user asks to change, start, stop, or customize Antigravity client effects, snow, sakura, particles, or standby canvas wallpapers.
---

# Ambient Studio Skill (v2.4 · macOS & Windows)

Control the local **Ambient Studio** (`agy-ambient`) native desktop composer overlay (`AmbientOverlay.app` on macOS, `agy-ambient-overlay.exe` on Windows) and Antigravity MCP App using the `agy-ambient_ui` MCP tools.

## Available Tools

- `open_ambient_studio`: Opens the interactive **Ambient Studio** panel (`aux_pane` or `global` full-page view). Pass `{"tab": "standby"}` for the native full-page standby canvas (where custom wallpaper renders natively underneath clock & text) or `{}` for the composer effects control panel.
- `ambient_set_effects`: Updates particle preset (`frost`, `sakura`, `firefly`, `stardust`), scope (`composer` or `window`), `density` (`0.1`–`1.0`), `speed` (`0.15`–`1.5`), `opacity` (`0.1`–`1.0`), `borderEffect` (`boolean`: frozen ice rim / sakura petal pile-up / firefly perching / starlight orbital rim), `borderEffectStrength` (`0.0`–`1.0`), `axStrictHide` (`boolean`), `axHints` (hot-tunable Accessibility matcher hints), `frostGlow` (`0`–`1`), `cursorBreeze` (`boolean`), and native Standby Canvas settings (`standby.backdropPreset`, `standby.imageBlur`, `standby.imageDim`, `standby.showClock`, `standby.showParticles`). Set `autoStartOverlay: true` to ensure the macOS overlay starts immediately.
- `ambient_control_overlay`: Controls `AmbientOverlay.app`: `action` in `"start" | "stop" | "restart" | "status" | "request_accessibility" | "open_accessibility_settings"`.
- `ambient_load_backdrop_image`: Loads and persists a local image path (`PNG`/`JPG`/`WEBP`/`GIF`/`AVIF`, up to 6 MiB) for the native full-page Standby Canvas, or pass `""` to revert to the generative preset.
- `ambient_get_state`: Reads the current configuration, live Accessibility tracking diagnostics (`accessibilityGranted`, `pageMode`, `geometrySource`, `composerBounds`, `axSummary`), and overlay runtime state.

## Usage Guidelines

- When the user asks to switch to snow, sakura, fireflies, or stardust, call `ambient_set_effects` with the matching preset and `autoStartOverlay: true`.
- When the user asks to authorize Accessibility for pixel-accurate composer lock-on or auto-hide on non-chat views, call `ambient_control_overlay` with `{"action": "request_accessibility"}`.
- When the user asks to set a custom standby wallpaper, call `ambient_load_backdrop_image` and optionally open the native standby page via `open_ambient_studio` with `{"tab": "standby"}` (never float opaque backdrops over Antigravity chat text).
- Never modify `Antigravity.app` or system internals outside the `agy-ambient_ui` MCP tools.
