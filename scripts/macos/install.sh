#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PLUGIN_DEST="${HOME}/.gemini/config/plugins/agy-ambient"
STATE_DIR="${HOME}/.gemini/antigravity/agy-ambient"
PID_FILE="${STATE_DIR}/overlay.pid"

resolve_node_bin() {
  local candidates=()
  if [[ -n "${NODE_BIN:-}" ]]; then
    candidates+=("${NODE_BIN}")
  fi
  if command -v node >/dev/null 2>&1; then
    candidates+=("$(command -v node)")
  fi
  candidates+=(
    "${HOME}/.local/node/bin/node"
    "/opt/homebrew/bin/node"
    "/usr/local/bin/node"
    "${HOME}/.volta/bin/node"
    "${HOME}/.fnm/current/bin/node"
  )
  shopt -s nullglob
  local nvm_bins=("${HOME}"/.nvm/versions/node/*/bin/node)
  shopt -u nullglob
  if (( ${#nvm_bins[@]} > 0 )); then
    # Prefer the newest nvm-installed Node binary
    for (( idx=${#nvm_bins[@]}-1; idx>=0; idx-- )); do
      candidates+=("${nvm_bins[$idx]}")
    done
  fi

  for bin in "${candidates[@]}"; do
    if [[ -x "${bin}" ]]; then
      if "${bin}" -e 'process.exit(Number(process.versions.node.split(".")[0]) >= 18 ? 0 : 1)' 2>/dev/null; then
        echo "${bin}"
        return 0
      fi
    fi
  done

  echo "[agy-ambient] Error: Node.js >= 18 is required but was not found." >&2
  echo "[agy-ambient] Install Node.js (e.g. brew install node) or pass NODE_BIN=/path/to/node ./scripts/install.sh" >&2
  return 1
}

if ! command -v swiftc >/dev/null 2>&1; then
  echo "[agy-ambient] Error: swiftc not found. Install Xcode Command Line Tools via: xcode-select --install" >&2
  exit 1
fi

NODE_BIN="$(resolve_node_bin)"
echo "[agy-ambient] Using Node.js: ${NODE_BIN} ($("${NODE_BIN}" --version))"

STAGING_DIR="$(mktemp -d "${TMPDIR:-/tmp}/agy-ambient-stage.XXXXXX")"
STAGING_APP="${STAGING_DIR}/AmbientOverlay.app"
trap 'rm -rf "${STAGING_DIR}"' EXIT

echo "[1/4] Building native macOS Swift overlay in temporary staging..."
"${ROOT_DIR}/overlay/macos/build.sh" "${STAGING_APP}"

echo "[2/4] Running unit and MCP stdio integration tests against staged bundle..."
AGY_AMBIENT_TEST_BUNDLE="${STAGING_APP}" "${NODE_BIN}" --test "${ROOT_DIR}/tests/config.test.js" "${ROOT_DIR}/tests/server.test.js"

# Stop any prior overlay instance before replacing the canonical installed app bundle
if [[ -f "${PID_FILE}" ]]; then
  OLD_PID="$(cat "${PID_FILE}" 2>/dev/null || true)"
  if [[ -n "${OLD_PID}" ]] && kill -0 "${OLD_PID}" 2>/dev/null; then
    echo "[agy-ambient] Stopping existing overlay instance (PID ${OLD_PID})..."
    kill -TERM "${OLD_PID}" 2>/dev/null || true
    sleep 0.35
  fi
fi

# Retire any stale duplicate workspace bundle so only the canonical installed copy exists
rm -rf "${ROOT_DIR}/plugin/bin/AmbientOverlay.app" "${ROOT_DIR}/plugin/bin/agy-ambient-overlay"

echo "[3/4] Deploying canonical plugin bundle -> ${PLUGIN_DEST}"
mkdir -p "${PLUGIN_DEST}/bin" "${PLUGIN_DEST}/shared" "${PLUGIN_DEST}/ui" "${PLUGIN_DEST}/assets" "${PLUGIN_DEST}/skills/ambient-effects"

cp "${ROOT_DIR}/plugin/plugin.json" "${PLUGIN_DEST}/plugin.json"
cp "${ROOT_DIR}/plugin/server.js" "${PLUGIN_DEST}/server.js"
cp "${ROOT_DIR}/plugin/README.md" "${PLUGIN_DEST}/README.md"
cp "${ROOT_DIR}/plugin/ui/studio.html" "${PLUGIN_DEST}/ui/studio.html"
cp "${ROOT_DIR}/plugin/assets/logo.svg" "${PLUGIN_DEST}/assets/logo.svg"
cp "${ROOT_DIR}/plugin/skills/ambient-effects/SKILL.md" "${PLUGIN_DEST}/skills/ambient-effects/SKILL.md"
cp "${ROOT_DIR}/shared/config.js" "${PLUGIN_DEST}/shared/config.js"

# Write deployed mcp_config.json with the resolved absolute Node.js binary path so
# GUI launches of Antigravity.app always find Node regardless of login shell PATH.
"${NODE_BIN}" -e '
  const fs = require("fs");
  const [srcPath, destPath, nodeBin] = process.argv.slice(1);
  const cfg = JSON.parse(fs.readFileSync(srcPath, "utf8"));
  if (cfg.mcpServers && cfg.mcpServers.ui) {
    cfg.mcpServers.ui.command = nodeBin;
  }
  fs.writeFileSync(destPath, JSON.stringify(cfg, null, 2) + "\n", "utf8");
' "${ROOT_DIR}/plugin/mcp_config.json" "${PLUGIN_DEST}/mcp_config.json" "${NODE_BIN}"

rm -f "${PLUGIN_DEST}/bin/agy-ambient-overlay"
rm -rf "${PLUGIN_DEST}/bin/AmbientOverlay.app"
ditto "${STAGING_APP}" "${PLUGIN_DEST}/bin/AmbientOverlay.app"
chmod 0755 "${PLUGIN_DEST}/bin/AmbientOverlay.app/Contents/MacOS/agy-ambient-overlay"
codesign --verify --deep --strict "${PLUGIN_DEST}/bin/AmbientOverlay.app"

echo "[4/4] Verifying deployed canonical bundle self-check..."
"${PLUGIN_DEST}/bin/AmbientOverlay.app/Contents/MacOS/agy-ambient-overlay" --self-check

echo "[agy-ambient] Deployment complete: ${PLUGIN_DEST}"
