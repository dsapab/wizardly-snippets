# CHANGELOG

## 2026.12.12.02.18

- `docker.zsh`: `docker-compose` (with the hyphen) now routes like `docker compose`, except on the `docker` backend, where the real binary runs untouched
- When the Docker side handles Compose, the shim prefers the standalone `docker-compose` binary over the `docker compose` plugin, so Homebrew's `cliPluginsExtraDirs` step is optional

## 2026.12.12.02.15

- `docker.zsh`: on the `auto` and `container` backends, `docker compose` now goes to a running Docker daemon first, then `podman compose` if Podman is installed, then the plain Docker CLI. With Podman and no daemon, `auto` runs single containers on Apple container and Compose stacks on Podman

## 2026.12.12.02.03

- `docker.zsh` gets a `podman` backend: `DOCKER_BACKEND=podman` sends every `docker` command to the `podman` CLI, and `docker compose` to `podman compose`. The shim now loads when either Apple container or Podman is installed
- Correction to the previous entry: Podman does not register a `docker context`, so auto mode only sees it through `podman-mac-helper` (`/var/run/docker.sock`) or `DOCKER_HOST`

## 2026.12.12.01.48

- `docker.zsh` auto mode now finds the daemon the way the Docker CLI does: `DOCKER_HOST`, then the active `docker context`, then `/var/run/docker.sock`. Colima, Rancher Desktop and Podman now work, not just OrbStack and Docker Desktop
- Auto mode connects to the socket instead of only checking the file exists, so a stale socket left by a stopped daemon no longer counts

## 2026.12.12.01.32

- Rename `config.docker.zsh` to `docker.zsh` and source it from `.zshrc` like the other fixed files
- The shim is now opt-in: `DOCKER_BACKEND` defaults to `docker` (real Docker CLI), so set `DOCKER_BACKEND=auto` or `container` in `config.zsh` to use Apple container
- `config.example.zsh` shows the `DOCKER_BACKEND` setting, commented out
- If you installed the previous version, delete the leftover `~/.zsh/config.docker.zsh`. Nothing loads it any more

## 2026.08.24.21.52

- README: add screenshots showing the nerd-font and emoji prompt styles

## 2026.08.24.19.25

- Fix the last-command duration: truncate to whole seconds instead of printing raw floats (now `3s`, `1h2m5s`)
- README: note it runs on any zsh (macOS or Linux), and explain configuring your terminal to load the bundled font (iTerm2 recommended on macOS)

## 2026.08.24.01.58

- Add a persistent `~/.zsh/config.zsh` (from `config.example.zsh`) that the installer creates only if missing, so settings survive updates
- Add two settings: `ZSH_PROMPT_ICONS` (`nerd-font` default, `plain`, or `emoji`) and `ZSH_PROMPT_SHOW_HOST` (show `user@host`)
- Installer downloads and installs the bundled font only in `nerd-font` mode, and seeds the icon choice on first install

## 2026.08.24.01.23

- Add a self-built prompt font in `fonts/`: JetBrains Mono patched with only the seven Font Awesome icons the prompt uses (home, clock, calendar, laptop, git branch, apple, linux)
- Build it reproducibly from official pinned sources with FontForge via `build_font.py`, shipping both OFL licenses and a checksummed provenance record
- Remove the prebuilt Meslo font (ambiguous license) in favour of this OFL-only build

## 2026.08.23.14.31

- Add an OS-aware prompt icon (Apple on macOS, penguin on Linux) plus home, clock and calendar icons
- Show a success/failure status indicator on the right (green tick, or red cross with the exit code)

## 2026.08.23.14.01

- Prune old backups on install, keeping only the 10 most recent in `~/.zsh/backups`

## 2026.08.23.13.58

- Rename the directory from `linux-zsh-setup` to `zsh-setup` now that it runs on both macOS and Linux
- Update the installer and README fetch URLs to the new path

## 2026.08.23.13.39

- Detect GNU vs BSD `ls` so colors work on both Linux and macOS
- Source syntax-highlighting and autosuggestions from Homebrew or Linux paths, dropping the per-startup `brew --prefix` call
- Point `ofd` at `open` on macOS and `xdg-open` on Linux

## 2026.08.23.01.27

- Add framework-free native zsh setup replacing Oh My Zsh and Powerlevel9k
- Build the git prompt from zsh's built-in `vcs_info`, with no theme or plugins
- Split config into `core`, `prompt`, `aliases` and `security` modules under `~/.zsh`
- Auto-source `~/.zsh/*.local.zsh` for private, machine-specific config kept out of git
- Add `install.sh` to fetch and install the files with automatic backups
