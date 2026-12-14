# LocalBot

A lightweight personal AI chat bot for a Fedora Linux server. It talks to a
**local Ollama model** — nothing is sent to the cloud. Use it from a terminal
or from a small browser page on your Tailscale network.

The default model is **qwen2.5:7b** (Ollama’s Q4 build, about 4.7–5 GB on disk
and roughly 6–8 GB of RAM while it is loaded). That fits a 16 GB server and
leaves headroom for Fedora. After 5 minutes idle, Ollama unloads the model so
RAM is freed until the next chat.

## What you get

- `localbot chat` — streaming terminal chat
- a dependency-free web UI on port **8080** (bind `0.0.0.0`, changeable)
- systemd units so the bot and Ollama start at boot
- a weekly systemd timer for automatic updates (Ollama, model weights, optional app)
- a web UI with multiple chats, saved history, Markdown, a model picker, and dark mode
- a RAM helper (`localbot ram`) and an optional zram/oomd optimizer
- transfer scripts for an 8 GB Microsoft Surface (Windows or Linux, including a client mode that uses this server over Tailscale)
- an idempotent Fedora installer

The web page is a single static HTML file (no npm, no CDN). The Python
backend uses only the standard library.

## Install (on the Fedora server)

```bash
sudo ./install.sh
```

Optional overrides:

```bash
sudo LOCALBOT_MODEL=llama3.2:3b LOCALBOT_PORT=8080 ./install.sh
```

The script installs OS packages with `dnf`, installs Ollama (official script)
if needed, applies a low-impact Ollama systemd drop-in, pulls the model,
copies the app to `/opt/localbot`, writes `/etc/localbot/localbot.conf` only
if it does not already exist, enables `ollama`, `localbot`, and the weekly `localbot-update.timer`, and opens the
port in firewalld when firewalld is running.

To let a Surface (or other Tailscale client) use this server’s models, re-run with
Ollama shared on the tailnet:

```bash
sudo LOCALBOT_SHARE_OLLAMA=yes ./install.sh
```

That sets `OLLAMA_HOST=0.0.0.0:11434` and opens firewalld port 11434 (the
`tailscale` zone when it exists). Do not forward 11434 to the public internet.

Optional RAM optimizer (zram at half of RAM with zstd, plus systemd-oomd or
earlyoom). Opt-in on the server; the Surface Linux script turns it on by default:

```bash
sudo LOCALBOT_RAM_OPTIMIZE=yes ./install.sh
# or later: sudo /opt/localbot/scripts/ram-optimize.sh
```

Then, from any machine on your Tailscale network:

- Browser: `http://<server-tailscale-ip>:8080`
- Terminal on the server: `localbot chat`

Check that it is up: `localbot health` or `systemctl status localbot ollama`.

## Model choices

| Model         | Disk (approx.) | RAM while loaded (approx.) | Notes                          |
|---------------|----------------|----------------------------|--------------------------------|
| `qwen2.5:7b`  | 4.7–5 GB       | 6–8 GB                     | **Default.** Strong Q4 7B.     |
| `llama3.1:8b` | ~4.9 GB        | 7–9 GB                     | Similar quality, slightly heavier. |
| `llama3.2:3b` | ~2 GB          | 3–4 GB                     | Lighter fallback if 7B feels slow. |

To switch after install:

```bash
sudo ollama pull llama3.2:3b
sudoedit /etc/localbot/localbot.conf   # set LOCALBOT_MODEL=llama3.2:3b
sudo systemctl restart localbot
```

## Resource use

Figures are typical, not guarantees. They assume the default 7B Q4 model,
`LOCALBOT_NUM_CTX=4096`, and `LOCALBOT_NUM_THREAD=4`.

| Process        | Idle                         | During a reply              |
|----------------|------------------------------|-----------------------------|
| `localbot` (Python UI/CLI) | ~20–40 MB RAM, very little CPU | still under ~50 MB        |
| `ollama`       | ~50–150 MB after the model unloads (default 5 minutes idle) | ~6–8 GB RAM, up to the 80% CPU quota in the drop-in |
| Model on disk  | ~5 GB under `/usr/share/ollama` | —                          |

systemd limits (set by the installer):

- **localbot.service** — `MemoryMax=128M`, `CPUQuota=20%`, `Nice=10`
- **ollama** drop-in (`/etc/systemd/system/ollama.service.d/localbot.conf`) —
  `OLLAMA_KEEP_ALIVE=5m`, one model at a time, `MemoryHigh=8G`,
  `MemoryMax=10G`, `CPUQuota=80%`

The client (for example a browser on a Surface) only loads a small HTML
page; all inference stays on the server.

## Web UI

The browser app is a single static HTML file (no npm, no CDN) so it stays light
on an older 8 GB Surface. It includes:

- a sidebar of multiple conversations (new, rename, delete)
- history saved on the server under `/var/lib/localbot` (or `LOCALBOT_DATA_DIR`),
  with a localStorage fallback if the API is down
- dark mode that follows the system theme, with a toggle (Auto / Dark / Light)
- a small safe Markdown renderer (HTML is escaped first; links must be http(s) or mailto)
- fenced code blocks with a copy button
- a model picker filled from Ollama’s `/api/tags`
- a Stop button that aborts the in-flight reply
- a layout that collapses the sidebar on a phone or tablet

## Using LocalBot on a Microsoft Surface

The Surface is treated as a *client*. The recommended setup is **client mode**:
the Surface runs only the tiny web/CLI frontend and sends prompts to the Fedora
server’s Ollama over Tailscale, at `http://your-server.your-tailnet.ts.net:11434`.
That keeps the 8 GB machine from loading a 7B model.

On the Fedora server, once:

```bash
sudo LOCALBOT_SHARE_OLLAMA=yes ./install.sh
```

On a **Linux** Surface, copy the package and install:

```bash
# from the Fedora server (Linux Surface reachable over SSH/Tailscale):
./transfer/push-to-surface.sh user@surface --install --client

# or, already on the Surface with the unpacked tree:
bash transfer/install-surface.sh --client
```

On a **Windows** Surface, copy the folder over (USB, SMB, or a browser download
of `localbot.zip`) and in PowerShell, from the unpacked tree:

```powershell
powershell -ExecutionPolicy Bypass -File transfer\install-surface.ps1
# local mode instead (installs Ollama + llama3.2:3b):
powershell -ExecutionPolicy Bypass -File transfer\install-surface.ps1 -Local
```

Windows client mode is the default. The script installs Python with winget if
needed, writes `%LOCALAPPDATA%\LocalBot`, starts the app at logon with a
scheduled task, opens the browser, and registers a weekly auto-update task
(same idea as the Linux timer; client mode skips local model pulls).

`--local` / `-Local` is the fallback if the server is unreachable: it pulls
**llama3.2:3b** (~2 GB disk, ~3–4 GB RAM) and runs it on the Surface. Shorter
keep-alive (2m) and fewer threads are set automatically.

## RAM optimizer

`scripts/ram-optimize.sh` (Fedora or Debian/Ubuntu, needs root) is idempotent:

- enables **zram** at about 50% of RAM with **zstd**, but only if no zram
  device already exists (it will not overwrite an existing `zram-generator`
  config)
- writes `vm.swappiness=100` and `vm.vfs_cache_pressure=50` only when zram is
  in use (it will not raise swappiness if the only swap is on disk)
- enables **systemd-oomd**, or **earlyoom** if oomd is not available, so a
  runaway process is killed before the machine freezes
- never runs `drop_caches` and never installs a cache-dropping cron job

On the Fedora server this is **opt-in** (`LOCALBOT_RAM_OPTIMIZE=yes`). The
Surface Linux installer turns it on by default (`LOCALBOT_RAM_OPTIMIZE=no`
to skip). zram/oomd are Linux-only; the Windows script does not change swap.

Check use at any time, and unload a resident model immediately:

```bash
localbot ram
localbot ram --unload
```

Idle unload (`OLLAMA_KEEP_ALIVE`, default 5m on the server and in client mode,
2m in Surface local mode) still applies.

## Automatic updates

`install.sh` enables **localbot-update.timer**. The schedule is:

- `OnCalendar=Sun *-*-* 03:00:00` (Sunday 3:00 AM, server local time)
- `RandomizedDelaySec=6h` (the job is delayed by a random extra 0–6 hours)
- `Persistent=true` (a missed week is run on the next boot)
- The oneshot service uses idle CPU and I/O scheduling so it stays out of the way

Each run, in order:

1. Updates **Ollama** with the official install script, but only if GitHub reports a newer version than `ollama --version`.
2. Re-pulls the configured model (`LOCALBOT_MODEL`) so updated weights are fetched. Already-present layers are skipped.
3. Optionally updates the LocalBot app itself: only if `LOCALBOT_UPDATE_URL` is set in `/etc/localbot/localbot.conf`. The updater downloads the tarball, verifies it (SHA-256 when `LOCALBOT_UPDATE_SHA256` is set; always checks that the archive looks like a LocalBot tree and rejects path traversal), replaces `/opt/localbot`, reloads systemd units, and restarts `localbot`. If the URL is empty, this step is skipped.
4. Optionally runs `dnf upgrade --refresh -y`, but only if `LOCALBOT_AUTO_OS_UPDATES=yes`. This defaults to **no**. For unattended Fedora package updates, prefer [dnf-automatic](https://dnf.readthedocs.io/en/latest/automatic.html) instead of turning this on. LocalBot will not reboot the machine.

If a chat is easily detectable (an ESTABLISHED TCP connection on the web port or the Ollama port), the timer waits and retries, then **skips** the run rather than interrupting a reply. Logs go to journald:

```bash
journalctl -u localbot-update.service
systemctl list-timers localbot-update.timer
```

Manual runs (need root except for `--check`):

```bash
sudo localbot update --check          # show what would happen
sudo localbot update                  # run now; refuse if a chat is in progress
sudo localbot update --force          # run even mid-chat
sudo localbot update --skip-app --skip-os
```

To point the app at a tarball you host (same layout as this package):

```bash
# in /etc/localbot/localbot.conf
LOCALBOT_UPDATE_URL=https://example.com/localbot.tar.gz
LOCALBOT_UPDATE_SHA256=the_64_char_hex_digest
```

To disable automatic updates: `sudo systemctl disable --now localbot-update.timer`.

## Config

`/etc/localbot/localbot.conf` is a systemd environment file. Important keys:

- `LOCALBOT_MODEL`, `LOCALBOT_HOST`, `LOCALBOT_PORT`
- `LOCALBOT_OLLAMA_URL` (default `http://127.0.0.1:11434`)
- `LOCALBOT_KEEP_ALIVE` (default `5m` — also sent on each chat request)
- `LOCALBOT_NUM_THREAD`, `LOCALBOT_NUM_CTX`, `LOCALBOT_MAX_HISTORY`
- `LOCALBOT_SYSTEM_PROMPT`, `LOCALBOT_TITLE`
- `LOCALBOT_UPDATE_URL`, `LOCALBOT_UPDATE_SHA256` (optional app self-update)
- `LOCALBOT_AUTO_OS_UPDATES` (default `no`)
- `LOCALBOT_DATA_DIR` (chat history; default `/var/lib/localbot` on a system install)
- `LOCALBOT_CLIENT_MODE` (`yes` on a Surface client)

After edits: `sudo systemctl restart localbot`. If you change Ollama’s drop-in:
`sudo systemctl daemon-reload && sudo systemctl restart ollama`.

CLI extras: `localbot chat --once "hello"`, `/clear`, `/status`, `/quit`,
`sudo localbot update`, `localbot update --check`, `localbot ram`,
`localbot ram --unload`.

## Security

There is no login prompt. Bind the web UI on Tailscale (or localhost) and do
not forward port 8080 to the public internet. If you set
`LOCALBOT_SHARE_OLLAMA=yes`, treat port 11434 the same way — it should only be
reachable on your tailnet.

## Uninstall

```bash
sudo systemctl disable --now localbot localbot-update.timer
sudo rm -f /etc/systemd/system/localbot.service
sudo rm -f /etc/systemd/system/localbot-update.service /etc/systemd/system/localbot-update.timer
sudo rm -f /etc/systemd/system/ollama.service.d/localbot.conf
sudo systemctl daemon-reload
sudo rm -rf /opt/localbot /usr/local/bin/localbot
# optional: sudo rm -rf /etc/localbot
# Ollama and pulled models are left in place; remove them separately if you want.
```


## Source code

The source code in this repository is encrypted with [git-crypt](https://github.com/AGWA/git-crypt) so it cannot be copied or misused.
The README, documentation, screenshots and user-facing install scripts stay readable.
Access to the source is available on request: open an issue or contact the repository owner [@lildonny901](https://github.com/lildonny901).
Once you have a key file: `git clone <repo-url> && cd <repo> && git-crypt unlock /path/to/key`.

## License

Copyright (c) 2026 Donny Buford. All rights reserved. See [LICENSE](LICENSE).
