#!/usr/bin/env bash
set -euo pipefail

PLUGIN_DEST="${HOME}/.gemini/config/plugins/agy-ambient"
STATE_DIR="${HOME}/.gemini/antigravity/agy-ambient"
PID_FILE="${STATE_DIR}/overlay.pid"

if [[ -f "${PID_FILE}" ]]; then
  PID="$(cat "${PID_FILE}" 2>/dev/null || true)"
  if [[ -n "${PID}" ]] && kill -0 "${PID}" 2>/dev/null; then
    echo "[agy-ambient] Stopping running overlay (PID ${PID})..."
    kill -TERM "${PID}" 2>/dev/null || true
    sleep 0.3
  fi
  rm -f "${PID_FILE}"
fi

if [[ -d "${PLUGIN_DEST}" ]]; then
  rm -rf "${PLUGIN_DEST}"
  echo "[agy-ambient] Removed plugin directory: ${PLUGIN_DEST}"
else
  echo "[agy-ambient] Plugin directory not present: ${PLUGIN_DEST}"
fi

if [[ "${1:-}" == "--purge-state" ]] && [[ -d "${STATE_DIR}" ]]; then
  rm -rf "${STATE_DIR}"
  echo "[agy-ambient] Purged state directory: ${STATE_DIR}"
fi

echo "[agy-ambient] Uninstall complete."
