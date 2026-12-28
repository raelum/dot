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

# 3. Bashrc
link_config "$DOTFILES_DIR/bash/.bashrc" "$HOME/.bashrc"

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

# 6. Pi Configuration & Skills
link_config "$DOTFILES_DIR/agents/AGENTS.md" "$HOME/.pi/agent/AGENTS.md"
link_config "$DOTFILES_DIR/agents/skills" "$HOME/.pi/agent/skills"
link_config "$DOTFILES_DIR/pi/APPEND_SYSTEM.md" "$HOME/.pi/agent/APPEND_SYSTEM.md"
link_config "$DOTFILES_DIR/pi/extensions/command-validator.ts" "$HOME/.pi/agent/extensions/command-validator.ts"
link_config "$DOTFILES_DIR/pi/extensions/collapsed-tools.ts" "$HOME/.pi/agent/extensions/collapsed-tools.ts"
# Seed default Pi settings on fresh installs without clobbering runtime changes
if [ ! -e "$HOME/.pi/agent/settings.json" ] && [ ! -L "$HOME/.pi/agent/settings.json" ]; then
    mkdir -p "$HOME/.pi/agent"
    printf '{\n  "hideThinkingBlock": true,\n  "tuiMode": "regular"\n}\n' > "$HOME/.pi/agent/settings.json"
fi

# 7. Global CLI Utilities
link_config "$DOTFILES_DIR/bin/prep" "${PREFIX:-/data/data/com.termux/files/usr}/bin/prep"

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
# Headed Browser (Termux Chromium + Termux:X11 + Openbox + Playwright for `hush web`)
# ==============================================================================
if command -v pkg >/dev/null 2>&1; then
    HUSH_X11_PKGS=()
    command -v chromium-browser >/dev/null 2>&1 || HUSH_X11_PKGS+=(chromium)
    command -v termux-x11 >/dev/null 2>&1 || HUSH_X11_PKGS+=(termux-x11-nightly)
    command -v Xvfb >/dev/null 2>&1 || HUSH_X11_PKGS+=(xorg-server-xvfb)
    HUSH_NO_REC_PKGS=()
    command -v openbox >/dev/null 2>&1 || HUSH_NO_REC_PKGS+=(openbox)
    [ -f "${PREFIX:-/data/data/com.termux/files/usr}/lib/node_modules/playwright-core/index.mjs" ] || HUSH_NO_REC_PKGS+=(playwright)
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
HUSH_INSTALL_DIR="${PREFIX:-/data/data/com.termux/files/usr}/lib/hush"

if [ ! -d "$HUSH_SRC" ] && command -v git >/dev/null 2>&1; then
    echo "==> Cloning hush..."
    git clone https://github.com/raelum/hush.git "$HUSH_SRC" || echo "    Warning: Failed to clone hush."
fi

if [ -f "$HUSH_SRC/bin/hush" ]; then
    echo "==> Installing hush CLI into $HUSH_INSTALL_DIR..."
    HUSH_STAGE="${HUSH_INSTALL_DIR}.stage.$$"
    HUSH_OLD="${HUSH_INSTALL_DIR}.old.$$"
    rm -rf "$HUSH_STAGE" "$HUSH_OLD"
    mkdir -p "$HUSH_STAGE"
    cp "$HUSH_SRC/package.json" "$HUSH_STAGE/"
    cp -r "$HUSH_SRC/bin" "$HUSH_SRC/src" "$HUSH_STAGE/"
    chmod +x "$HUSH_STAGE/bin/hush"
    if [ -e "$HUSH_INSTALL_DIR" ] || [ -L "$HUSH_INSTALL_DIR" ]; then
        mv "$HUSH_INSTALL_DIR" "$HUSH_OLD"
    fi
    if mv "$HUSH_STAGE" "$HUSH_INSTALL_DIR"; then
        rm -rf "$HUSH_OLD"
    else
        [ -e "$HUSH_OLD" ] && mv "$HUSH_OLD" "$HUSH_INSTALL_DIR" || true
        rm -rf "$HUSH_STAGE"
        exit 1
    fi
    link_config "$HUSH_INSTALL_DIR/bin/hush" "${PREFIX:-/data/data/com.termux/files/usr}/bin/hush"

    if [ -x "$HUSH_SRC/scripts/build-apk.sh" ] \
        && [ -f "${ANDROID_JAR:-$HOME/android-sdk/platforms/android-34/android.jar}" ] \
        && command -v rish >/dev/null 2>&1; then
        echo "==> Building and installing hush Android APK..."
        "$HUSH_SRC/scripts/build-apk.sh" --install || echo "    Warning: APK build/install skipped."
    fi
fi

echo "==> All dotfiles installed successfully!"
