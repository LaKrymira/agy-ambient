#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DIST_DIR="${ROOT_DIR}/dist"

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
  for bin in "${candidates[@]}"; do
    if [[ -x "${bin}" ]]; then
      if "${bin}" -e 'process.exit(Number(process.versions.node.split(".")[0]) >= 18 ? 0 : 1)' 2>/dev/null; then
        echo "${bin}"
        return 0
      fi
    fi
  done
  echo "[agy-ambient] Error: Node.js >= 18 is required." >&2
  return 1
}

NODE_BIN="$(resolve_node_bin)"
VERSION="$("${NODE_BIN}" -e 'console.log(JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")).version)' "${ROOT_DIR}/plugin/plugin.json")"
ARCH="$(uname -m)"
PKG_NAME="agy-ambient-v${VERSION}-macos-${ARCH}"

STAGING_DIR="$(mktemp -d "${TMPDIR:-/tmp}/agy-ambient-pack.XXXXXX")"
VERIFY_DIR="$(mktemp -d "${TMPDIR:-/tmp}/agy-ambient-verify.XXXXXX")"
trap 'rm -rf "${STAGING_DIR}" "${VERIFY_DIR}"' EXIT

PKG_ROOT="${STAGING_DIR}/${PKG_NAME}"
PLUGIN_STAGE="${PKG_ROOT}/plugin"
STAGING_APP="${PLUGIN_STAGE}/bin/AmbientOverlay.app"

mkdir -p "${PLUGIN_STAGE}/bin" "${PLUGIN_STAGE}/shared" "${PLUGIN_STAGE}/ui" "${PLUGIN_STAGE}/assets" "${PLUGIN_STAGE}/skills/ambient-effects"

echo "[1/5] Building native macOS Swift overlay (${ARCH}) for release v${VERSION}..."
"${ROOT_DIR}/overlay/macos/build.sh" "${STAGING_APP}"

echo "[2/5] Running unit and MCP stdio integration tests against staged bundle..."
AGY_AMBIENT_TEST_BUNDLE="${STAGING_APP}" "${NODE_BIN}" --test "${ROOT_DIR}/tests/config.test.js" "${ROOT_DIR}/tests/server.test.js"

echo "[3/5] Assembling release bundle -> ${PKG_NAME}"
cp "${ROOT_DIR}/plugin/plugin.json" "${PLUGIN_STAGE}/plugin.json"
cp "${ROOT_DIR}/plugin/mcp_config.json" "${PLUGIN_STAGE}/mcp_config.json"
cp "${ROOT_DIR}/plugin/server.js" "${PLUGIN_STAGE}/server.js"
cp "${ROOT_DIR}/plugin/README.md" "${PLUGIN_STAGE}/README.md"
cp "${ROOT_DIR}/plugin/ui/studio.html" "${PLUGIN_STAGE}/ui/studio.html"
cp "${ROOT_DIR}/plugin/assets/logo.svg" "${PLUGIN_STAGE}/assets/logo.svg"
cp "${ROOT_DIR}/plugin/skills/ambient-effects/SKILL.md" "${PLUGIN_STAGE}/skills/ambient-effects/SKILL.md"
cp "${ROOT_DIR}/shared/config.js" "${PLUGIN_STAGE}/shared/config.js"

cp "${ROOT_DIR}/README.md" "${PKG_ROOT}/README.md"
cp "${ROOT_DIR}/LICENSE" "${PKG_ROOT}/LICENSE"
cp "${ROOT_DIR}/scripts/macos/uninstall.sh" "${PKG_ROOT}/uninstall.sh"
chmod 0755 "${PKG_ROOT}/uninstall.sh"

cat > "${PKG_ROOT}/install-release.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

PKG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_SRC="${PKG_DIR}/plugin"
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
  echo "[agy-ambient] Error: Node.js >= 18 is required (e.g. brew install node)." >&2
  return 1
}

NODE_BIN="$(resolve_node_bin)"
echo "[agy-ambient] Using Node.js: ${NODE_BIN} ($("${NODE_BIN}" --version))"

if [[ -f "${PID_FILE}" ]]; then
  OLD_PID="$(cat "${PID_FILE}" 2>/dev/null || true)"
  if [[ -n "${OLD_PID}" ]] && kill -0 "${OLD_PID}" 2>/dev/null; then
    echo "[agy-ambient] Stopping existing overlay instance (PID ${OLD_PID})..."
    kill -TERM "${OLD_PID}" 2>/dev/null || true
    sleep 0.35
  fi
fi

mkdir -p "${PLUGIN_DEST}"
rm -rf "${PLUGIN_DEST}/bin/AmbientOverlay.app" "${PLUGIN_DEST}/bin/agy-ambient-overlay"
ditto "${PLUGIN_SRC}" "${PLUGIN_DEST}"

# Clear macOS download quarantine xattr on the installed bundle if present
xattr -dr com.apple.quarantine "${PLUGIN_DEST}/bin/AmbientOverlay.app" 2>/dev/null || true
chmod 0755 "${PLUGIN_DEST}/bin/AmbientOverlay.app/Contents/MacOS/agy-ambient-overlay"

"${NODE_BIN}" -e '
  const fs = require("fs");
  const [cfgPath, nodeBin] = process.argv.slice(1);
  const cfg = JSON.parse(fs.readFileSync(cfgPath, "utf8"));
  if (cfg.mcpServers && cfg.mcpServers.ui) {
    cfg.mcpServers.ui.command = nodeBin;
  }
  fs.writeFileSync(cfgPath, JSON.stringify(cfg, null, 2) + "\n", "utf8");
' "${PLUGIN_DEST}/mcp_config.json" "${NODE_BIN}"

codesign --verify --deep --strict "${PLUGIN_DEST}/bin/AmbientOverlay.app"
"${PLUGIN_DEST}/bin/AmbientOverlay.app/Contents/MacOS/agy-ambient-overlay" --self-check
echo "[agy-ambient] Installed to ${PLUGIN_DEST}. Open Plugins -> Ambient Studio in Antigravity."
EOF
chmod 0755 "${PKG_ROOT}/install-release.sh"

echo "[4/5] Creating release archives in ${DIST_DIR}..."
mkdir -p "${DIST_DIR}"
TAR_OUT="${DIST_DIR}/${PKG_NAME}.tar.gz"
ZIP_OUT="${DIST_DIR}/${PKG_NAME}.zip"
SHA_OUT="${DIST_DIR}/SHA256SUMS.txt"

rm -f "${TAR_OUT}" "${ZIP_OUT}" "${SHA_OUT}"

COPYFILE_DISABLE=1 tar -C "${STAGING_DIR}" -czf "${TAR_OUT}" "${PKG_NAME}"
(cd "${STAGING_DIR}" && zip -qr -y -X "${ZIP_OUT}" "${PKG_NAME}")

(cd "${DIST_DIR}" && shasum -a 256 "${PKG_NAME}.tar.gz" "${PKG_NAME}.zip" > "${SHA_OUT}")

echo "[5/5] Smoke-testing extracted archives and verifying AmbientOverlay.app code signature..."
tar -C "${VERIFY_DIR}" -xzf "${TAR_OUT}"
codesign --verify --deep --strict "${VERIFY_DIR}/${PKG_NAME}/plugin/bin/AmbientOverlay.app"
"${VERIFY_DIR}/${PKG_NAME}/plugin/bin/AmbientOverlay.app/Contents/MacOS/agy-ambient-overlay" --self-check

rm -rf "${VERIFY_DIR:?}/${PKG_NAME}"
unzip -q "${ZIP_OUT}" -d "${VERIFY_DIR}"
codesign --verify --deep --strict "${VERIFY_DIR}/${PKG_NAME}/plugin/bin/AmbientOverlay.app"
"${VERIFY_DIR}/${PKG_NAME}/plugin/bin/AmbientOverlay.app/Contents/MacOS/agy-ambient-overlay" --self-check

echo "[agy-ambient] Packaged artifacts:"
ls -lh "${TAR_OUT}" "${ZIP_OUT}" "${SHA_OUT}"
cat "${SHA_OUT}"
