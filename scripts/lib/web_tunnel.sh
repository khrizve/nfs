#!/usr/bin/env bash
# ==============================================================================
# web_tunnel.sh : HTTP share server + free Cloudflare quick tunnel
# ==============================================================================

# Locate the existing web_ui/app.py (in-repo ../web_ui/app.py or packaged web_ui/app.py)
web_app_path() {
    local p
    if [[ -n ${NFS_SHARE_WEB_APP:-} && -f $NFS_SHARE_WEB_APP ]]; then
        readlink -f "$NFS_SHARE_WEB_APP" 2>/dev/null || echo "$NFS_SHARE_WEB_APP"
        return 0
    fi
    for p in "$NFS_SHARE_ROOT/../web_ui/app.py" "$NFS_SHARE_ROOT/web_ui/app.py"; do
        if [[ -f $p ]]; then
            readlink -f "$p" 2>/dev/null || echo "$p"
            return 0
        fi
    done
    return 1
}

# Locate a Python interpreter with Flask installed
web_python() {
    local app app_dir py
    app=$(web_app_path 2>/dev/null || true)
    app_dir=$(dirname "${app:-/nonexistent}")
    if [[ -n ${NFS_SHARE_PYTHON:-} && -x $NFS_SHARE_PYTHON ]]; then
        echo "$NFS_SHARE_PYTHON"; return 0
    fi
    for py in "$app_dir/../venv/bin/python3" "$NFS_SHARE_ROOT/../venv/bin/python3" "$NFS_SHARE_ROOT/venv/bin/python3" "$(command -v python3 2>/dev/null || true)"; do
        [[ -n $py && -x $py ]] || continue
        if "$py" -c "import flask" >/dev/null 2>&1; then
            echo "$py"; return 0
        fi
    done
    return 1
}

# web_start LAN(0|1)   uses S_ID S_PATH S_MODE S_TOKEN, sets S_PORT
web_start() {
    local lan=$1 bind=127.0.0.1 args i app py
    app=$(web_app_path) || { err "web_ui/app.py not found (expected ../web_ui/app.py)."; return 1; }
    py=$(web_python) || { err "Python 3 with Flask is required for web/internet sharing (run 'nfs-share doctor' or install python3-flask)."; return 1; }
    (( lan )) && bind=0.0.0.0
    if [[ -z $S_PORT ]]; then S_PORT=$(find_port 8080)
    elif ! port_free "$S_PORT"; then err "Port $S_PORT is already in use."; return 1; fi

    args=(--root "$S_PATH" --port "$S_PORT" --bind "$bind" --token "$S_TOKEN")
    [[ $S_MODE == rw ]] && args+=(--rw)

    spawn_detached "$RUN_DIR/$S_ID.http.pid" "$LOG_DIR/$S_ID.http.log" \
        "$py" "$app" "${args[@]}" || { err "Could not start web server."; return 1; }

    for i in {1..50}; do
        port_free "$S_PORT" || break
        pid_alive_as "$RUN_DIR/$S_ID.http.pid" "app.py" || break
        sleep 0.1
    done
    if port_free "$S_PORT"; then
        err "Web server failed to start:"; tail -n 10 "$LOG_DIR/$S_ID.http.log" >&2
        return 1
    fi
    if (( lan )); then
        S_LAN=1
        S_URL_LAN="http://$(lan_ip || true):$S_PORT/$S_TOKEN/"
        if [[ $S_URL_LAN == http://:* ]]; then S_URL_LAN="http://127.0.0.1:$S_PORT/$S_TOKEN/"; fi
    fi
    return 0
}

# ------------------------------------------------------------ cloudflared ---
cf_bin() {
    if have cloudflared; then command -v cloudflared
    elif [[ -x $STATE_DIR/bin/cloudflared ]]; then echo "$STATE_DIR/bin/cloudflared"
    else return 1; fi
}

cf_install() {
    local arch url
    have curl || { err "curl is required to download cloudflared."; return 1; }
    case "$(uname -m)" in
        x86_64|amd64)        arch=amd64 ;;
        aarch64|arm64)       arch=arm64 ;;
        armv7l|armv6l|arm*)  arch=arm ;;
        i?86)                arch=386 ;;
        *) err "Unsupported CPU: $(uname -m)"; return 1 ;;
    esac
    url="https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-$arch"
    mkdir -p "$STATE_DIR/bin"
    info "Downloading cloudflared (free Cloudflare tunnel client, no account needed)..."
    curl -fL --progress-bar -o "$STATE_DIR/bin/cloudflared.tmp" "$url" \
        && chmod +x "$STATE_DIR/bin/cloudflared.tmp" \
        && mv "$STATE_DIR/bin/cloudflared.tmp" "$STATE_DIR/bin/cloudflared" \
        || { rm -f "$STATE_DIR/bin/cloudflared.tmp"; err "Download failed."; return 1; }
    ok "cloudflared installed to $STATE_DIR/bin/cloudflared"
}

# tunnel_start   uses S_ID S_PORT S_TOKEN, sets S_URL_NET
tunnel_start() {
    local cf log url="" i
    cf=$(cf_bin) || { cf_install || return 1; cf=$(cf_bin) || return 1; }
    log="$LOG_DIR/$S_ID.tunnel.log"
    info "Opening Cloudflare quick tunnel (this takes a few seconds)..."
    spawn_detached "$RUN_DIR/$S_ID.tun.pid" "$log" \
        "$cf" tunnel --no-autoupdate --url "http://127.0.0.1:$S_PORT" || { err "Could not start cloudflared."; return 1; }
    for (( i=0; i<80; i++ )); do
        url=$(grep -oE 'https://[a-zA-Z0-9-]+\.trycloudflare\.com' "$log" 2>/dev/null | grep -v '^https://api\.' | head -n1)
        [[ -n $url ]] && break
        pid_alive_as "$RUN_DIR/$S_ID.tun.pid" cloudflared || break
        sleep 0.5
    done
    if [[ -z $url ]]; then
        err "No tunnel URL received. cloudflared said:"; tail -n 8 "$log" >&2
        warn "Needs outbound internet access. If ~/.cloudflared/config.yml exists, move it away (it breaks quick tunnels)."
        return 1
    fi
    sleep 2   # let DNS for the fresh hostname propagate
    S_URL_NET="$url/$S_TOKEN/"
}
