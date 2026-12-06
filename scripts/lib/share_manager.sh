#!/usr/bin/env bash
# ==============================================================================
# share_manager.sh : create / list / stop shares (state kept per-share)
# ==============================================================================

S_VARS=(S_ID S_PATH S_MODE S_NFS S_LAN S_NET S_CLIENTS S_PORT S_TOKEN S_URL_LAN S_URL_NET S_STARTED S_FW)

share_reset() { local v; for v in "${S_VARS[@]}"; do printf -v "$v" ''; done; }

share_save() {
    local v f="$SHARES_DIR/$S_ID.env"
    { for v in "${S_VARS[@]}"; do printf '%s=%q\n' "$v" "${!v}"; done; } >"$f"
    chmod 600 "$f"
}

share_load() {
    share_reset
    [[ -f "$SHARES_DIR/$1.env" ]] || return 1
    # shellcheck disable=SC1090
    source "$SHARES_DIR/$1.env"
}

share_ids() {
    local f
    for f in "$SHARES_DIR"/*.env; do
        [[ -e $f ]] && basename "$f" .env
    done
}

# share_status  (S_* loaded) -> running | partial | stopped
share_status() {
    local want=0 up=0
    if [[ $S_NFS == 1 ]]; then want=$((want+1)); nfs_export_active "$S_PATH" && up=$((up+1)); fi
    if [[ $S_LAN == 1 || $S_NET == 1 ]]; then
        want=$((want+1)); pid_alive_as "$RUN_DIR/$S_ID.http.pid" app.py && up=$((up+1))
    fi
    if [[ $S_NET == 1 ]]; then
        want=$((want+1)); pid_alive_as "$RUN_DIR/$S_ID.tun.pid" cloudflared && up=$((up+1))
    fi
    if (( up == want )); then echo running
    elif (( up == 0 )); then echo stopped
    else echo partial; fi
}

# share_run PATH MODE NFS LAN NET CLIENTS PORT
share_run() {
    local path=$1 mode=$2 w_nfs=$3 w_lan=$4 w_net=$5 clients=$6 port=$7
    [[ -d $path ]] || { err "Not a folder: $path"; return 1; }
    path=$(cd "$path" && pwd -P)
    case "$path" in
        /|/etc|/proc|/sys|/dev|/boot|/root|/bin|/sbin|/lib|/lib64|/usr|/var|/run)
            err "Refusing to share system folder: $path"; return 1 ;;
    esac
    [[ -r $path && -x $path ]] || { err "No permission to read $path"; return 1; }
    if [[ $path == "$REAL_HOME" ]]; then
        warn "That is your entire home folder (SSH keys, browser data, ...)."
        ask_yn "Really share all of it?" n || return 1
    fi
    if [[ $mode == rw ]] && (( w_net )); then
        warn "Read & WRITE over the internet: anyone with the link can upload files."
    fi

    share_reset
    S_ID=$(rand_hex 3); S_TOKEN=$(rand_hex 12); S_PATH=$path; S_MODE=$mode
    S_CLIENTS=${clients:-*}; S_PORT=$port; S_STARTED=$(date +%s)
    share_save   # saved early so a failed start can be rolled back by share_stop

    if (( w_nfs )); then
        info "Starting NFS export..."
        if nfs_ensure_server && nfs_export_add "$S_PATH" "$S_CLIENTS" "$S_MODE"; then
            S_NFS=1; fw_open 2049 111; share_save
        else
            share_stop "$S_ID" >/dev/null 2>&1; return 1
        fi
    fi

    if (( w_lan || w_net )); then
        info "Starting web server..."
        if ! web_start "$w_lan"; then share_stop "$S_ID" >/dev/null 2>&1; return 1; fi
        (( w_lan )) && fw_open "$S_PORT"
        share_save
    fi

    if (( w_net )); then
        if tunnel_start; then S_NET=1; share_save
        else share_stop "$S_ID" >/dev/null 2>&1; return 1; fi
    fi

    echo
    ok "Sharing started!"
    share_info
}

share_info() { # S_* loaded
    local ip st; ip=$(lan_ip); st=$(share_status)
    local col=$GREEN; [[ $st != running ]] && col=$YELLOW
    echo "${BOLD}Share ${CYAN}$S_ID${NC}  ${col}[$st]${NC}  ${BOLD}${S_MODE^^}${NC}"
    echo "  Folder   : $S_PATH"
    if [[ $S_NFS == 1 ]]; then
        echo "  ${BOLD}LAN (NFS)${NC}: $ip:$S_PATH   ${DIM}(allowed: $S_CLIENTS)${NC}"
        echo "     other Linux PC ->  ${GREEN}nfs-share connect $ip${NC}"
        echo "     or manually    ->  sudo mount -t nfs $ip:$S_PATH /mnt/x"
    fi
    if [[ $S_LAN == 1 ]]; then
        echo "  ${BOLD}LAN (web)${NC}: ${S_URL_LAN}"
        echo "     any device -> open the link in a browser, or  ${GREEN}nfs-share connect '${S_URL_LAN}'${NC}"
    fi
    if [[ $S_NET == 1 ]]; then
        echo "  ${BOLD}Internet${NC} : ${S_URL_NET}"
        echo "     anywhere   -> open the link, or  ${GREEN}nfs-share connect '${S_URL_NET}'${NC}"
        echo "     ${DIM}(HTTPS via Cloudflare; the secret link is the password - share it carefully)${NC}"
    fi
    echo "  Stop with: nfs-share stop $S_ID"
}

share_stop() {
    local id=$1
    share_load "$id" || { err "No such share: $id"; return 1; }
    kill_pidfile "$RUN_DIR/$id.tun.pid" cloudflared
    kill_pidfile "$RUN_DIR/$id.http.pid" app.py
    if [[ $S_NFS == 1 ]]; then nfs_export_remove "$S_PATH" "$S_CLIENTS" >/dev/null 2>&1 || true; fi
    fw_close
    rm -f "$SHARES_DIR/$id.env"
    ok "Stopped share $id ($S_PATH)"
}

share_stop_all() {
    local id n=0
    for id in $(share_ids); do share_stop "$id"; n=$((n+1)); done
    (( n )) || info "No active shares."
}

share_list() {
    local id n=0
    for id in $(share_ids); do
        share_load "$id" && { share_info; echo; n=$((n+1)); }
    done
    (( n )) || info "No active shares. Start one with:  nfs-share share"
}

share_count() { local n=0 id; for id in $(share_ids); do n=$((n+1)); done; echo "$n"; }

share_stop_menu() {
    local ids=() id i sel
    mapfile -t ids < <(share_ids)
    if (( ${#ids[@]} == 0 )); then info "No active shares."; return 0; fi
    echo "${BOLD}Active shares:${NC}"
    for i in "${!ids[@]}"; do
        share_load "${ids[i]}"
        printf '  %2d) %s  %s  (%s)\n' $((i+1)) "${ids[i]}" "$S_PATH" "$S_MODE"
    done
    echo "   a) stop all"
    read -r -p "Stop which? " sel || return 0
    if [[ $sel == a ]]; then share_stop_all
    elif [[ $sel =~ ^[0-9]+$ ]] && (( sel>=1 && sel<=${#ids[@]} )); then share_stop "${ids[sel-1]}"
    fi
}
