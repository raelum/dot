#!/data/data/com.termux/files/usr/bin/bash
# ==============================================================================
# Dotfiles Installer for Termux
# Re-links configs and bootstraps TPM + persistence fixes
# ==============================================================================
set -e

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TPM_DIR="$HOME/.tmux/plugins/tpm"

echo "==> Setting up symlinks from $DOTFILES_DIR to $HOME..."

# Helper: link source to destination with directory creation and backup
link_config() {
    local src="$1"
    local dst="$2"

    [ ! -e "$src" ] && return 0

    mkdir -p "$(dirname "$dst")"

    if [ -e "$dst" ] && [ ! -L "$dst" ]; then
        local backup="${dst}.backup.$(date +%s)"
        mv "$dst" "$backup"
        echo "    Backed up existing $dst to $backup"
    fi

    ln -sfn "$src" "$dst"
    echo "    Linked $dst -> $src"
}

# 1. Tmux
link_config "$DOTFILES_DIR/tmux/tmux.conf" "$HOME/.tmux.conf"
link_config "$DOTFILES_DIR/tmux/scripts" "$HOME/.tmux/scripts"

# 2. Neovim
link_config "$DOTFILES_DIR/nvim" "$HOME/.config/nvim"

# 3. Bashrc & Ripgrep
link_config "$DOTFILES_DIR/bash/.bashrc" "$HOME/.bashrc"
link_config "$DOTFILES_DIR/ripgrep/.ripgreprc" "$HOME/.ripgreprc"

# 4. Termux Properties
link_config "$DOTFILES_DIR/termux/termux.properties" "$HOME/.termux/termux.properties"
command -v termux-reload-settings >/dev/null 2>&1 && termux-reload-settings || true

# 5. Antigravity Configuration & Skills
link_config "$DOTFILES_DIR/agents/AGENTS.md" "$HOME/.gemini/config/AGENTS.md"
link_config "$DOTFILES_DIR/agents/skills" "$HOME/.gemini/config/skills"
link_config "$DOTFILES_DIR/agents/scripts" "$HOME/.gemini/config/scripts"
link_config "$DOTFILES_DIR/antigravity/hooks.json" "$HOME/.gemini/config/hooks.json"
# Clean up dangling symlink left after removing mcp_config.json
if [ -L "$HOME/.gemini/config/mcp_config.json" ] && [ ! -e "$HOME/.gemini/config/mcp_config.json" ]; then
    rm -f "$HOME/.gemini/config/mcp_config.json"
fi
# Enable shared-server mode in Antigravity CLI settings without clobbering existing keys
if command -v python3 >/dev/null 2>&1; then
    python3 - "$HOME/.gemini/antigravity-cli/settings.json" <<'PY' || echo "    Warning: Failed to update Antigravity settings.json." >&2
import contextlib
import json
import os
import sys
import tempfile

path = sys.argv[1]
cfg_dir = os.path.dirname(path)
os.umask(0o077)


def skip(reason):
    print(f"    Warning: Skipping {path} ({reason}); refusing to overwrite.", file=sys.stderr)
    sys.exit(0)


if os.path.islink(path):
    skip("is a symlink")

data = {}
if os.path.exists(path):
    try:
        with open(path, "r", encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError) as exc:
        skip(exc)
    if not isinstance(data, dict):
        skip(f"expected JSON object, got {type(data).__name__}")
    if data.get("sharedServer") == "attach":
        sys.exit(0)

os.makedirs(cfg_dir, mode=0o700, exist_ok=True)
data["sharedServer"] = "attach"
fd, tmp_path = tempfile.mkstemp(dir=cfg_dir, prefix=".settings.json.", suffix=".tmp")
try:
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=2)
        f.write("\n")
        f.flush()
        os.fsync(f.fileno())
    os.replace(tmp_path, path)
except BaseException:
    with contextlib.suppress(OSError):
        os.unlink(tmp_path)
    raise

print(f"    Enabled sharedServer=attach in {path}")
PY
fi

# 6. Pi Configuration & Skills
link_config "$DOTFILES_DIR/agents/AGENTS.md" "$HOME/.pi/agent/AGENTS.md"
link_config "$DOTFILES_DIR/agents/skills" "$HOME/.pi/agent/skills"
link_config "$DOTFILES_DIR/pi/APPEND_SYSTEM.md" "$HOME/.pi/agent/APPEND_SYSTEM.md"
link_config "$DOTFILES_DIR/pi/extensions/command-validator.ts" "$HOME/.pi/agent/extensions/command-validator.ts"
link_config "$DOTFILES_DIR/pi/extensions/collapsed-tools.ts" "$HOME/.pi/agent/extensions/collapsed-tools.ts"
link_config "$DOTFILES_DIR/pi/extensions/tmux-session.ts" "$HOME/.pi/agent/extensions/tmux-session.ts"
# Seed default Pi settings on fresh installs without clobbering runtime changes
if [ ! -e "$HOME/.pi/agent/settings.json" ] && [ ! -L "$HOME/.pi/agent/settings.json" ]; then
    mkdir -p "$HOME/.pi/agent"
    printf '{\n  "hideThinkingBlock": true,\n  "tuiMode": "regular"\n}\n' > "$HOME/.pi/agent/settings.json"
fi

# 7. Global CLI Utilities
link_config "$DOTFILES_DIR/bin/prep" "${PREFIX:-/data/data/com.termux/files/usr}/bin/prep"
link_config "$DOTFILES_DIR/bin/clip" "${PREFIX:-/data/data/com.termux/files/usr}/bin/clip"
link_config "$DOTFILES_DIR/bin/sync-r2" "${PREFIX:-/data/data/com.termux/files/usr}/bin/sync-r2"
link_config "$DOTFILES_DIR/bin/agy-server" "${PREFIX:-/data/data/com.termux/files/usr}/bin/agy-server"

# 8. Shared Android Sync Folder
if [ -d /sdcard ]; then
    if mkdir -p /sdcard/sync; then
        link_config "/sdcard/sync" "$HOME/sync"
    else
        echo "    Warning: Failed to create /sdcard/sync (run termux-setup-storage first)."
    fi
fi

# ==============================================================================
# Tmux Plugins
# ==============================================================================
echo "==> Checking Tmux Plugin Manager (TPM)..."
if [ ! -d "$TPM_DIR" ]; then
    echo "    Cloning TPM..."
    git clone https://github.com/tmux-plugins/tpm "$TPM_DIR"
fi

if command -v termux-fix-shebang >/dev/null 2>&1; then
    echo "==> Fixing TPM script shebangs for Termux..."
    termux-fix-shebang "$TPM_DIR/bin/"* "$TPM_DIR/scripts/"* "$TPM_DIR/tpm" 2>/dev/null || true
fi

# Plugins are listed in tmux.conf
echo "==> Installing Tmux plugins..."
"$TPM_DIR/bin/install_plugins"

echo "==> Applying Termux-specific fixes to Tmux plugins..."
if command -v termux-fix-shebang >/dev/null 2>&1; then
    find "$HOME/.tmux/plugins" -type f -exec termux-fix-shebang {} + 2>/dev/null || true
fi

# Fix /tmp permission bug in tmux-continuum
CONTINUUM_SAVE="$HOME/.tmux/plugins/tmux-continuum/scripts/continuum_save.sh"
if [ -f "$CONTINUUM_SAVE" ]; then
    sed -i 's|/tmp/tmux-continuum-|${TMPDIR:-/data/data/com.termux/files/usr/tmp}/tmux-continuum-|g' "$CONTINUUM_SAVE"
    echo "    Patched tmux-continuum lock directory path."
fi

# ==============================================================================
# Neovim Plugins
# ==============================================================================
echo "==> Installing Neovim plugins via lazy.nvim..."
nvim --headless "+Lazy! restore" +qa

# ==============================================================================
# Agent Skills Dependencies
# ==============================================================================
if [ -f "$DOTFILES_DIR/agents/skills/requirements.txt" ] && command -v pip >/dev/null 2>&1; then
    echo "==> Installing Python dependencies for agent skills..."
    pip install -q -r "$DOTFILES_DIR/agents/skills/requirements.txt" || echo "    Warning: Some Python dependencies failed to install."
fi

# ==============================================================================
# Pi Coding Agent
# ==============================================================================
if command -v npm >/dev/null 2>&1; then
    if ! command -v pi >/dev/null 2>&1; then
        echo "==> Installing @earendil-works/pi-coding-agent..."
        npm install -g --ignore-scripts @earendil-works/pi-coding-agent || echo "    Warning: Failed to install pi-coding-agent."
    fi
    if command -v pi >/dev/null 2>&1 && command -v termux-fix-shebang >/dev/null 2>&1; then
        termux-fix-shebang "$(command -v pi)" 2>/dev/null || true
    fi
    if command -v pi >/dev/null 2>&1; then
        pi_installed="$(pi list --no-approve 2>/dev/null || true)"
        for pi_pkg in npm:pi-subagents npm:pi-schedule-prompt; do
            if ! printf '%s\n' "$pi_installed" | grep -Eq "^[[:space:]]+${pi_pkg}([@[:space:]]|$)"; then
                echo "==> Installing ${pi_pkg}..."
                pi install "$pi_pkg" || echo "    Warning: Failed to install ${pi_pkg}."
            fi
        done
    fi
fi

# ==============================================================================
# Rclone (Cloudflare R2 Sync)
# ==============================================================================
if command -v pkg >/dev/null 2>&1 && ! command -v rclone >/dev/null 2>&1; then
    echo "==> Installing rclone..."
    pkg install -y rclone || echo "    Warning: Failed to install rclone."
fi
if command -v rclone >/dev/null 2>&1 && [ ! -f "$HOME/.config/rclone/rclone.conf" ]; then
    echo "    Note: Configure R2 remote in ~/.config/rclone/rclone.conf (remote: r2, bucket: sync)."
fi
if command -v rclone >/dev/null 2>&1 \
    && command -v termux-job-scheduler >/dev/null 2>&1 \
    && [ -x "${PREFIX:-/data/data/com.termux/files/usr}/bin/sync-r2" ]; then
    echo "==> Scheduling periodic R2 sync (every 15m, Wi-Fi only)..."
    timeout 5 termux-job-scheduler --job-id 42 \
        -s "${PREFIX:-/data/data/com.termux/files/usr}/bin/sync-r2" \
        --period-ms 900000 --network unmetered --battery-not-low true --persisted true \
        || echo "    Warning: Failed to register R2 sync job."
fi

# ==============================================================================
# Headed Browser (Termux Chromium + Termux:X11 + Openbox for `hush web`)
# ==============================================================================
if command -v pkg >/dev/null 2>&1; then
    HUSH_X11_PKGS=()
    command -v chromium-browser >/dev/null 2>&1 || HUSH_X11_PKGS+=(chromium)
    command -v termux-x11 >/dev/null 2>&1 || HUSH_X11_PKGS+=(termux-x11-nightly)
    HUSH_NO_REC_PKGS=()
    command -v openbox >/dev/null 2>&1 || HUSH_NO_REC_PKGS+=(openbox)
    if [ ${#HUSH_X11_PKGS[@]} -gt 0 ] || [ ${#HUSH_NO_REC_PKGS[@]} -gt 0 ]; then
        pkg install -y x11-repo
        apt-get update -y
    fi
    if [ ${#HUSH_X11_PKGS[@]} -gt 0 ]; then
        echo "==> Installing ${HUSH_X11_PKGS[*]} for hush web..."
        pkg install -y "${HUSH_X11_PKGS[@]}"
    fi
    if [ ${#HUSH_NO_REC_PKGS[@]} -gt 0 ]; then
        echo "==> Installing ${HUSH_NO_REC_PKGS[*]} (no recommends) for hush web..."
        apt-get install -y --no-install-recommends "${HUSH_NO_REC_PKGS[@]}"
    fi
    if [ "$(uname -m)" = "aarch64" ] \
        && [ ! -f "${PREFIX:-/data/data/com.termux/files/usr}/share/vulkan/icd.d/wrapper_icd.aarch64.json" ]; then
        echo "==> Installing pipetto-crypto-vulkan-icd-wrapper for hardware WebGL..."
        pkg install -y pipetto-crypto-vulkan-icd-wrapper || echo "    Warning: Vulkan ICD wrapper install skipped."
    fi
fi

# ==============================================================================
# Hush Termux Client & Android APK Vault/Proxy
# ==============================================================================
HUSH_SRC="$HOME/code/hush"

if [ ! -d "$HUSH_SRC" ] && command -v git >/dev/null 2>&1; then
    echo "==> Cloning hush..."
    git clone https://github.com/raelum/hush.git "$HUSH_SRC" || echo "    Warning: Failed to clone hush."
fi

if [ -f "$HUSH_SRC/bin/hush" ]; then
    echo "==> Linking hush CLI..."
    chmod +x "$HUSH_SRC/bin/hush"
    link_config "$HUSH_SRC/bin/hush" "${PREFIX:-/data/data/com.termux/files/usr}/bin/hush"

    if [ -x "$HUSH_SRC/scripts/build-apk.sh" ] \
        && [ -f "${ANDROID_JAR:-$HOME/android-sdk/platforms/android-34/android.jar}" ] \
        && command -v rish >/dev/null 2>&1; then
        echo "==> Building and installing hush Android APK..."
        "$HUSH_SRC/scripts/build-apk.sh" --install || echo "    Warning: APK build/install skipped."
    fi
fi

# ==============================================================================
# Ripgrep 15.2.0 (workaround for 16.0.0 --follow regression: BurntSushi/ripgrep#3655)
# ==============================================================================
RG_PIN_VERSION="15.2.0"
RG_PIN_SHA256="800b1e7206afe799dfb5a6901f23147cfaabe0e52210538100f61e86e1740915"
RG_BIN="${PREFIX:-/data/data/com.termux/files/usr}/bin/rg"

if [ "$(uname -m)" = "aarch64" ] \
    && [ "$("$RG_BIN" --version 2>/dev/null | awk 'NR==1 {print $2}')" != "$RG_PIN_VERSION" ] \
    && command -v curl >/dev/null 2>&1 \
    && command -v tar >/dev/null 2>&1 \
    && command -v sha256sum >/dev/null 2>&1; then
    echo "==> Installing ripgrep ${RG_PIN_VERSION} (static aarch64-musl)..."
    (
        RG_TMP="$(mktemp -d)"
        RG_STAGE="${RG_BIN}.tmp.$$"
        trap 'rm -rf "$RG_TMP" "$RG_STAGE"' EXIT
        RG_TAR="ripgrep-${RG_PIN_VERSION}-aarch64-unknown-linux-musl.tar.gz"
        RG_EXTRACTED="$RG_TMP/ripgrep-${RG_PIN_VERSION}-aarch64-unknown-linux-musl/rg"
        if curl -fsSL "https://github.com/BurntSushi/ripgrep/releases/download/${RG_PIN_VERSION}/${RG_TAR}" -o "$RG_TMP/$RG_TAR" \
            && printf '%s  %s\n' "$RG_PIN_SHA256" "$RG_TMP/$RG_TAR" | sha256sum -c - >/dev/null 2>&1 \
            && tar -xzf "$RG_TMP/$RG_TAR" -C "$RG_TMP" \
            && "$RG_EXTRACTED" --version >/dev/null 2>&1; then
            if command -v pkg >/dev/null 2>&1 \
                && command -v dpkg-query >/dev/null 2>&1 \
                && dpkg-query -W -f='${Status}\n' ripgrep 2>/dev/null | grep -q 'install ok installed'; then
                pkg uninstall -y ripgrep || echo "    Warning: Failed to uninstall Termux ripgrep package."
            fi
            mkdir -p "$(dirname "$RG_BIN")"
            cp "$RG_EXTRACTED" "$RG_STAGE"
            chmod 755 "$RG_STAGE"
            mv -f "$RG_STAGE" "$RG_BIN"
        else
            echo "    Warning: Failed to download/verify ripgrep ${RG_PIN_VERSION}."
        fi
    )
fi

# ==============================================================================
# Desk Virtual-Monorepo CLI
# ==============================================================================
DESK_SRC="$HOME/code/desk"

if [ ! -d "$DESK_SRC" ] && command -v git >/dev/null 2>&1; then
    echo "==> Cloning desk..."
    git clone https://github.com/raelum/desk.git "$DESK_SRC" || echo "    Warning: Failed to clone desk."
fi

if [ -x "$DESK_SRC/install.sh" ] && command -v pika >/dev/null 2>&1; then
    echo "==> Building and installing desk CLI..."
    "$DESK_SRC/install.sh" "${PREFIX:-/data/data/com.termux/files/usr}/bin/desk" || echo "    Warning: desk build/install skipped."
fi

echo "==> All dotfiles installed successfully!"
