#!/usr/bin/env bash
# Idempotent LocalBot installer for Fedora Linux.
# Usage: sudo ./install.sh
# Optional env: LOCALBOT_MODEL, LOCALBOT_PORT, LOCALBOT_HOST,
#   LOCALBOT_SHARE_OLLAMA=yes  (listen on 0.0.0.0:11434 + firewalld, for Surface clients)
#   LOCALBOT_RAM_OPTIMIZE=yes  (opt-in zram + oomd; default no on the server)
set -euo pipefail

PREFIX=/opt/localbot
CONF_DIR=/etc/localbot
CONF_FILE="$CONF_DIR/localbot.conf"
SERVICE_DST=/etc/systemd/system/localbot.service
UPDATE_SERVICE_DST=/etc/systemd/system/localbot-update.service
UPDATE_TIMER_DST=/etc/systemd/system/localbot-update.timer
OLLAMA_DROPIN_DIR=/etc/systemd/system/ollama.service.d
OLLAMA_DROPIN="$OLLAMA_DROPIN_DIR/localbot.conf"
WRAPPER=/usr/local/bin/localbot
MODEL="${LOCALBOT_MODEL:-qwen2.5:7b}"
PORT="${LOCALBOT_PORT:-8080}"
HOST="${LOCALBOT_HOST:-0.0.0.0}"
SHARE_OLLAMA="${LOCALBOT_SHARE_OLLAMA:-no}"
RAM_OPTIMIZE="${LOCALBOT_RAM_OPTIMIZE:-no}"
DATA_DIR=/var/lib/localbot

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

log() { printf 'localbot-install: %s\n' "$*"; }
die() { printf 'localbot-install: error: %s\n' "$*" >&2; exit 1; }

if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
  die "run as root (sudo ./install.sh)"
fi

if [[ -f /etc/os-release ]]; then
  # shellcheck disable=SC1091
  . /etc/os-release
  case "${ID:-}:${ID_LIKE:-}" in
    fedora:*|*:*fedora*|*:*rhel*|*:*centos*) ;;
    *) log "warning: this installer targets Fedora (found ${PRETTY_NAME:-unknown})" ;;
  esac
fi

command -v dnf >/dev/null 2>&1 || die "dnf not found; this script is for Fedora"

log "installing OS packages (python3, curl, firewalld helper tools if needed)"
dnf install -y python3 curl >/dev/null

if ! command -v ollama >/dev/null 2>&1; then
  log "installing Ollama via the official installer"
  curl -fsSL https://ollama.com/install.sh | sh
else
  log "Ollama already installed ($(command -v ollama))"
fi

install -d -m 0755 "$OLLAMA_DROPIN_DIR"
install -m 0644 "$SCRIPT_DIR/systemd/ollama-localbot.conf" "$OLLAMA_DROPIN"
if [[ "$SHARE_OLLAMA" =~ ^(yes|YES|1|true)$ ]]; then
  log "sharing Ollama on 0.0.0.0:11434 (Tailscale clients can use this server's models)"
  install -m 0644 "$SCRIPT_DIR/systemd/ollama-share.conf" "$OLLAMA_DROPIN_DIR/share.conf"
else
  rm -f "$OLLAMA_DROPIN_DIR/share.conf"
fi
systemctl daemon-reload
systemctl enable --now ollama.service
if [[ "$SHARE_OLLAMA" =~ ^(yes|YES|1|true)$ ]]; then
  systemctl restart ollama.service
fi

log "waiting for Ollama to listen on 127.0.0.1:11434"
ok=0
for _ in $(seq 1 40); do
  if curl -sf --max-time 2 http://127.0.0.1:11434/api/tags >/dev/null 2>&1; then
    ok=1
    break
  fi
  sleep 1
done
[[ $ok -eq 1 ]] || die "Ollama did not become ready; check: systemctl status ollama"

log "pulling model ${MODEL} (safe to re-run; already-pulled layers are skipped)"
ollama pull "$MODEL"

if ! getent passwd localbot >/dev/null; then
  log "creating system user localbot"
  useradd --system --home-dir "$PREFIX" --shell /usr/sbin/nologin --comment "LocalBot" localbot
else
  log "system user localbot already exists"
fi

log "installing application to ${PREFIX}"
install -d -m 0755 "$PREFIX/localbot/web" "$PREFIX/systemd/user" "$PREFIX/scripts" "$PREFIX/transfer"
install -m 0644 "$SCRIPT_DIR/localbot/__init__.py" "$PREFIX/localbot/__init__.py"
install -m 0644 "$SCRIPT_DIR/localbot/__main__.py" "$PREFIX/localbot/__main__.py"
install -m 0644 "$SCRIPT_DIR/localbot/config.py" "$PREFIX/localbot/config.py"
install -m 0644 "$SCRIPT_DIR/localbot/ollama_client.py" "$PREFIX/localbot/ollama_client.py"
install -m 0644 "$SCRIPT_DIR/localbot/cli.py" "$PREFIX/localbot/cli.py"
install -m 0644 "$SCRIPT_DIR/localbot/server.py" "$PREFIX/localbot/server.py"
install -m 0644 "$SCRIPT_DIR/localbot/update.py" "$PREFIX/localbot/update.py"
install -m 0644 "$SCRIPT_DIR/localbot/store.py" "$PREFIX/localbot/store.py"
install -m 0644 "$SCRIPT_DIR/localbot/ram.py" "$PREFIX/localbot/ram.py"
install -m 0644 "$SCRIPT_DIR/localbot/markdown.py" "$PREFIX/localbot/markdown.py"
install -m 0644 "$SCRIPT_DIR/localbot/web/index.html" "$PREFIX/localbot/web/index.html"
install -m 0644 "$SCRIPT_DIR/systemd/localbot.service" "$PREFIX/systemd/localbot.service"
install -m 0644 "$SCRIPT_DIR/systemd/localbot-update.service" "$PREFIX/systemd/localbot-update.service"
install -m 0644 "$SCRIPT_DIR/systemd/localbot-update.timer" "$PREFIX/systemd/localbot-update.timer"
install -m 0644 "$SCRIPT_DIR/systemd/ollama-localbot.conf" "$PREFIX/systemd/ollama-localbot.conf"
install -m 0644 "$SCRIPT_DIR/systemd/ollama-share.conf" "$PREFIX/systemd/ollama-share.conf"
install -m 0644 "$SCRIPT_DIR/systemd/user/localbot.service" "$PREFIX/systemd/user/localbot.service"
install -m 0644 "$SCRIPT_DIR/systemd/user/localbot-update.service" "$PREFIX/systemd/user/localbot-update.service"
install -m 0644 "$SCRIPT_DIR/systemd/user/localbot-update.timer" "$PREFIX/systemd/user/localbot-update.timer"
install -m 0755 "$SCRIPT_DIR/scripts/ram-optimize.sh" "$PREFIX/scripts/ram-optimize.sh"
install -m 0755 "$SCRIPT_DIR/transfer/install-surface.sh" "$PREFIX/transfer/install-surface.sh"
install -m 0755 "$SCRIPT_DIR/transfer/push-to-surface.sh" "$PREFIX/transfer/push-to-surface.sh"
install -m 0644 "$SCRIPT_DIR/transfer/install-surface.ps1" "$PREFIX/transfer/install-surface.ps1"
install -m 0644 "$SCRIPT_DIR/localbot.conf.example" "$PREFIX/localbot.conf.example"
install -m 0644 "$SCRIPT_DIR/README.md" "$PREFIX/README.md"
# so "python3 -m localbot" can locate the package
touch "$PREFIX/localbot/__init__.py"
chown -R root:root "$PREFIX"
chmod -R go-w "$PREFIX"

log "creating data directory ${DATA_DIR}"
install -d -o localbot -g localbot -m 0750 "$DATA_DIR"

install -d -m 0755 "$CONF_DIR"
if [[ -f "$CONF_FILE" ]]; then
  log "keeping existing ${CONF_FILE}"
else
  log "writing ${CONF_FILE}"
  sed -e "s/^LOCALBOT_MODEL=.*/LOCALBOT_MODEL=${MODEL}/" \
      -e "s/^LOCALBOT_PORT=.*/LOCALBOT_PORT=${PORT}/" \
      -e "s/^LOCALBOT_HOST=.*/LOCALBOT_HOST=${HOST}/" \
      "$SCRIPT_DIR/localbot.conf.example" > "$CONF_FILE"
  chmod 0644 "$CONF_FILE"
fi

install -m 0644 "$SCRIPT_DIR/systemd/localbot.service" "$SERVICE_DST"
install -m 0644 "$SCRIPT_DIR/systemd/localbot-update.service" "$UPDATE_SERVICE_DST"
install -m 0644 "$SCRIPT_DIR/systemd/localbot-update.timer" "$UPDATE_TIMER_DST"

cat > "$WRAPPER" <<'WRAP'
#!/bin/sh
export PYTHONPATH=/opt/localbot
exec /usr/bin/python3 -m localbot "$@"
WRAP
chmod 0755 "$WRAPPER"

systemctl daemon-reload
systemctl enable --now localbot.service
systemctl enable --now localbot-update.timer

if command -v firewall-cmd >/dev/null 2>&1 && systemctl is-active --quiet firewalld; then
  log "opening firewalld TCP port ${PORT}"
  firewall-cmd --quiet --permanent --add-port="${PORT}/tcp"
  if [[ "$SHARE_OLLAMA" =~ ^(yes|YES|1|true)$ ]]; then
    log "opening firewalld TCP port 11434 for shared Ollama"
    if firewall-cmd --get-zones 2>/dev/null | tr ' ' '\n' | grep -qx tailscale; then
      firewall-cmd --quiet --permanent --zone=tailscale --add-port=11434/tcp
    else
      log "warning: no firewalld 'tailscale' zone; adding 11434/tcp to the default zone. Prefer exposing this only on Tailscale."
      firewall-cmd --quiet --permanent --add-port=11434/tcp
    fi
  fi
  firewall-cmd --quiet --reload
else
  log "firewalld is not active; skipped opening port ${PORT}"
fi

if [[ "$RAM_OPTIMIZE" =~ ^(yes|YES|1|true)$ ]]; then
  log "applying RAM optimizer (opt-in)"
  bash "$SCRIPT_DIR/scripts/ram-optimize.sh"
else
  log "RAM optimizer skipped (default). Enable with: sudo LOCALBOT_RAM_OPTIMIZE=yes ./install.sh"
  log "or later: sudo $PREFIX/scripts/ram-optimize.sh"
fi

# Point at a Tailscale address when one exists, otherwise a local IPv4.
hint="http://127.0.0.1:${PORT}"
if command -v tailscale >/dev/null 2>&1; then
  ts_ip="$(tailscale ip -4 2>/dev/null | head -n1 || true)"
  if [[ -n "$ts_ip" ]]; then
    hint="http://${ts_ip}:${PORT}"
  fi
fi

log "done."
log "web UI:  ${hint}  (also http://<this-host>:${PORT} on your Tailscale network)"
log "CLI:     localbot chat"
log "RAM:     localbot ram     /     localbot ram --unload"
log "update:  sudo localbot update     (or: sudo localbot update --check)"
log "Surface: see README (transfer/install-surface.sh or .ps1, or transfer/push-to-surface.sh)"
log "timer:   systemctl status localbot-update.timer   (weekly, randomized)"
log "logs:    journalctl -u localbot-update.service"
log "health:  localbot health   or   systemctl status localbot ollama"
log "config:  ${CONF_FILE}"
