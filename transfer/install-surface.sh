#!/usr/bin/env bash
# Install LocalBot on a Linux client (for example an 8 GB Microsoft Surface).
# Run from the unpacked package:  bash transfer/install-surface.sh
#
# Recommended (uses the Fedora server's model over Tailscale, no local GPU/RAM hit):
#   bash transfer/install-surface.sh --client
#
# Local mode (pulls llama3.2:3b and runs it on this machine):
#   bash transfer/install-surface.sh --local
#
# Optional env:
#   LOCALBOT_OLLAMA_URL  (default in client mode: http://your-server.your-tailnet.ts.net:11434)
#   LOCALBOT_MODEL       (client: qwen2.5:7b on the server; local: llama3.2:3b)
#   LOCALBOT_PORT        (default 8080)
#   LOCALBOT_RAM_OPTIMIZE  (default yes; set to no to skip zram/oomd)
#   LOCALBOT_UPDATE_URL / LOCALBOT_UPDATE_SHA256  (optional app self-update)
set -euo pipefail

CLIENT=1
if [[ "${1:-}" == "--local" ]]; then
  CLIENT=0
elif [[ "${1:-}" == "--client" || -z "${1:-}" ]]; then
  CLIENT=1
elif [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  sed -n '2,18p' "$0"
  exit 0
fi
if [[ "${LOCALBOT_CLIENT_MODE:-}" == "no" || "${LOCALBOT_CLIENT_MODE:-}" == "0" ]]; then
  CLIENT=0
fi

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
PREFIX="${LOCALBOT_PREFIX:-$HOME/.local/share/localbot}"
CONF_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/localbot"
CONF_FILE="$CONF_DIR/localbot.conf"
DATA_DIR="${LOCALBOT_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/localbot}"
PORT="${LOCALBOT_PORT:-8080}"
REMOTE_DEFAULT="http://your-server.your-tailnet.ts.net:11434"
RAM_OPTIMIZE="${LOCALBOT_RAM_OPTIMIZE:-yes}"

log() { printf 'localbot-surface: %s\n' "$*"; }
die() { printf 'localbot-surface: error: %s\n' "$*" >&2; exit 1; }

if [[ "$CLIENT" -eq 1 ]]; then
  OLLAMA_URL="${LOCALBOT_OLLAMA_URL:-$REMOTE_DEFAULT}"
  MODEL="${LOCALBOT_MODEL:-qwen2.5:7b}"
  log "client mode: this machine will not run a model; it will talk to $OLLAMA_URL"
  log "the Fedora server must have been installed with LOCALBOT_SHARE_OLLAMA=yes"
else
  OLLAMA_URL="${LOCALBOT_OLLAMA_URL:-http://127.0.0.1:11434}"
  MODEL="${LOCALBOT_MODEL:-llama3.2:3b}"
  log "local mode: will run $MODEL on this machine (plan on ~3–4 GB RAM while loaded)"
fi

# Python
if ! command -v python3 >/dev/null 2>&1; then
  log "Python 3 is missing; trying to install it"
  if command -v apt-get >/dev/null 2>&1; then
    sudo apt-get update -y
    sudo apt-get install -y python3
  elif command -v dnf >/dev/null 2>&1; then
    sudo dnf install -y python3
  else
    die "python3 is not installed and no apt-get/dnf is available"
  fi
fi

# Local Ollama only when we are not a thin client.
if [[ "$CLIENT" -eq 0 ]]; then
  if ! command -v ollama >/dev/null 2>&1; then
    log "installing Ollama via the official installer"
    curl -fsSL https://ollama.com/install.sh | sh
  fi
  if command -v systemctl >/dev/null 2>&1; then
    sudo systemctl enable --now ollama.service 2>/dev/null || true
  fi
  log "pulling $MODEL"
  ollama pull "$MODEL"
fi

log "installing the app to $PREFIX"
mkdir -p "$PREFIX/localbot/web" "$PREFIX/systemd/user" "$PREFIX/scripts" "$PREFIX/transfer" "$DATA_DIR" "$CONF_DIR"
# Copy the package tree (skip caches).
python3 - "$ROOT" "$PREFIX" <<'PY'
import shutil, sys
from pathlib import Path
src, dest = Path(sys.argv[1]), Path(sys.argv[2])
skip = {"__pycache__", ".git", ".venv", "venv"}
def copy(s: Path, d: Path) -> None:
    if s.name in skip or s.suffix in {".pyc", ".pyo"}:
        return
    if s.is_dir():
        d.mkdir(parents=True, exist_ok=True)
        for c in s.iterdir():
            copy(c, d / c.name)
    else:
        d.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(s, d)
for child in src.iterdir():
    copy(child, dest / child.name)
PY

if [[ ! -f "$CONF_FILE" ]]; then
  log "writing $CONF_FILE"
  cat > "$CONF_FILE" <<CONF
LOCALBOT_MODEL=${MODEL}
LOCALBOT_HOST=127.0.0.1
LOCALBOT_PORT=${PORT}
LOCALBOT_OLLAMA_URL=${OLLAMA_URL}
LOCALBOT_CLIENT_MODE=$([ "$CLIENT" -eq 1 ] && echo yes || echo no)
LOCALBOT_DATA_DIR=${DATA_DIR}
LOCALBOT_KEEP_ALIVE=$([ "$CLIENT" -eq 1 ] && echo 5m || echo 2m)
LOCALBOT_NUM_THREAD=$([ "$CLIENT" -eq 1 ] && echo 4 || echo 2)
LOCALBOT_NUM_CTX=$([ "$CLIENT" -eq 1 ] && echo 4096 || echo 2048)
LOCALBOT_AUTO_OS_UPDATES=no
LOCALBOT_UPDATE_URL=${LOCALBOT_UPDATE_URL:-}
LOCALBOT_UPDATE_SHA256=${LOCALBOT_UPDATE_SHA256:-}
CONF
else
  log "keeping existing $CONF_FILE"
fi

mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/localbot" <<WRAP
#!/bin/sh
export PYTHONPATH=${PREFIX}
exec python3 -m localbot "\$@"
WRAP
chmod +x "$HOME/.local/bin/localbot"

if command -v systemctl >/dev/null 2>&1; then
  UNIT_DIR="$HOME/.config/systemd/user"
  mkdir -p "$UNIT_DIR"
  cp "$ROOT/systemd/user/localbot.service" "$UNIT_DIR/localbot.service"
  cp "$ROOT/systemd/user/localbot-update.service" "$UNIT_DIR/localbot-update.service"
  cp "$ROOT/systemd/user/localbot-update.timer" "$UNIT_DIR/localbot-update.timer"
  # Point PYTHONPATH / WorkingDirectory at this prefix if it is not the default.
  if [[ "$PREFIX" != "$HOME/.local/share/localbot" ]]; then
    sed -i "s|%h/.local/share/localbot|${PREFIX}|g" "$UNIT_DIR/localbot.service" "$UNIT_DIR/localbot-update.service"
  fi
  systemctl --user daemon-reload
  systemctl --user enable --now localbot.service
  systemctl --user enable --now localbot-update.timer
  if command -v loginctl >/dev/null 2>&1; then
    loginctl enable-linger "$USER" 2>/dev/null || true
  fi
  log "user systemd units enabled (start at login, weekly auto-update)"
else
  log "systemctl --user is not available; start the bot with: $HOME/.local/bin/localbot serve"
fi

if [[ "${RAM_OPTIMIZE}" =~ ^(yes|YES|1|true)$ ]]; then
  if [[ "${EUID:-$(id -u)}" -eq 0 ]]; then
    bash "$ROOT/scripts/ram-optimize.sh"
  elif command -v sudo >/dev/null 2>&1; then
    log "applying the RAM optimizer (zram + oomd/earlyoom); sudo will prompt"
    sudo bash "$ROOT/scripts/ram-optimize.sh" || log "RAM optimizer skipped (sudo failed)"
  else
    log "skipping RAM optimizer (no sudo). Run later: sudo bash $ROOT/scripts/ram-optimize.sh"
  fi
else
  log "RAM optimizer skipped (LOCALBOT_RAM_OPTIMIZE=${RAM_OPTIMIZE})"
fi

URL="http://127.0.0.1:${PORT}"
log "waiting for $URL"
ok=0
for _ in $(seq 1 30); do
  if python3 -c "import urllib.request; urllib.request.urlopen('$URL/api/health', timeout=1)" 2>/dev/null; then
    ok=1
    break
  fi
  sleep 0.4
done

if command -v xdg-open >/dev/null 2>&1; then
  xdg-open "$URL" >/dev/null 2>&1 || true
elif command -v sensible-browser >/dev/null 2>&1; then
  sensible-browser "$URL" >/dev/null 2>&1 || true
fi

log "done."
log "web UI:  $URL"
log "CLI:     $HOME/.local/bin/localbot chat    (add ~/.local/bin to PATH if needed)"
log "RAM:     localbot ram     /     localbot ram --unload"
log "update:  localbot update --check"
log "config:  $CONF_FILE"
if [[ "$CLIENT" -eq 1 && "$ok" -eq 0 ]]; then
  log "the UI may still be starting, or the server Ollama at $OLLAMA_URL is not reachable."
  log "on the Fedora server run: sudo LOCALBOT_SHARE_OLLAMA=yes ./install.sh"
fi
