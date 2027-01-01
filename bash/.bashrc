# Jellyfin requires dotnet
export DOTNET_ROOT="/data/data/com.termux/files/usr/lib/dotnet"

# Android SDK (lets Gradle build inside desk checkouts without local.properties)
export ANDROID_HOME="$HOME/android-sdk"

# Ripgrep config (follows read-only symlinked repos from a desk root)
if [ -f "$HOME/.ripgreprc" ]; then
    export RIPGREP_CONFIG_PATH="$HOME/.ripgreprc"
fi

# Desk virtual-monorepo state (synced to R2) and interactive shell wrapper
export DESK_META_DIR="$HOME/sync/desk"
if [[ $- == *i* ]] && type -P desk >/dev/null 2>&1; then
    eval "$(command desk init bash)"
fi

# Print url to local jellyfin server
jellyfin-url() {
    local ip
    ip=$(ifconfig 2>/dev/null | awk '/inet / && !/127\.0\.0\.1/ {print $2}' | head -n 1)
    echo "========================================="
    echo " Local:   http://localhost:8096"
    if [ -n "$ip" ]; then
        echo " Network: http://${ip}:8096"
    else
        echo " Network: Not connected to Wi-Fi"
    fi
    echo "========================================="
}

# Update max phantom processes via rish, start agy-server, and attach to tmux on startup
if [[ -z $TMUX && $- == *i* ]]; then
    if ! rish -c 'device_config put activity_manager max_phantom_processes 2147483647' >/dev/null 2>&1; then
        echo -e "\033[1;31m[!] Shizuku is not running; aborting tmux to protect background processes.\033[0m"
        echo -e "\033[0;33m    Start Shizuku, then run 'exec bash' to retry.\033[0m"
        return 1 2>/dev/null || true
    fi
    if command -v agy-server >/dev/null 2>&1 && command -v agy >/dev/null 2>&1; then
        if ! timeout 20 agy-server start </dev/null >/dev/null 2>&1; then
            echo -e "\033[0;33m[!] Failed to start agy-server; continuing to tmux (run 'agy-server status' to inspect).\033[0m" >&2
        fi
    fi
    tmux new-session -A
fi
