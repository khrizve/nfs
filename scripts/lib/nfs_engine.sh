#!/usr/bin/env bash
# ==============================================================================
# nfs_engine.sh : Dynamic NFS server, client mounting, UFW firewall tracking,
#                 and LAN port-2049 discovery.
# ==============================================================================

# ------------------------------------------------------------------ server ---
nfs_ensure_server() {
    if ! have exportfs; then
        info "Installing NFS server packages..."
        pkg_install "nfs-kernel-server rpcbind" "nfs-utils rpcbind" "nfs-utils" || return 1
    fi
    have exportfs || { err "exportfs not found after install."; return 1; }
    need_root || return 1
    as_root systemctl start rpcbind 2>/dev/null || true
    if ! systemctl is-active --quiet nfs-server 2>/dev/null \
       && ! systemctl is-active --quiet nfs-kernel-server 2>/dev/null; then
        as_root systemctl start nfs-server 2>/dev/null \
            || as_root systemctl start nfs-kernel-server 2>/dev/null \
            || { err "Could not start the NFS server service."; return 1; }
    fi
}

# nfs_export_add PATH CLIENTS ro|rw
nfs_export_add() {
    local path=$1 clients=$2 mode=$3 opts uid gid
    uid=$(stat -c %u "$path"); gid=$(stat -c %g "$path")
    opts="$mode,sync,no_subtree_check"
    if [[ $uid == 0 ]]; then
        if [[ $mode == rw ]]; then
            warn "Folder is owned by root: clients will act as 'nobody' (65534)."
            warn "They can only write if the folder is world-writable."
            opts+=",all_squash,anonuid=65534,anongid=65534"
        else
            opts+=",root_squash"
        fi
    else
        # Map clients to the folder owner for both ro and rw so folders inside
        # 700 home directories are readable while kernel ro/rw enforces writes,
        # and client root can never act as server root.
        opts+=",all_squash,anonuid=$uid,anongid=$gid"
    fi
    as_root exportfs -o "$opts" "$clients:$path"
}

nfs_export_remove() { as_root exportfs -u "$2:$1"; }

nfs_export_active() {
    local p=${1// /\\040}
    grep -qF -- "$p" /var/lib/nfs/etab 2>/dev/null
}

# ---------------------------------------------------------------- firewall ---
fw_active() { have ufw && as_root ufw status 2>/dev/null | grep -q "Status: active"; }

# fw_open PORT...   (uses S_CLIENTS, appends to S_FW)
fw_open() {
    fw_active || return 0
    local from=$S_CLIENTS p
    [[ $from == "*" ]] && from=any
    for p in "$@"; do
        if as_root ufw allow from "$from" to any port "$p" proto tcp comment nfs-share >/dev/null 2>&1; then
            S_FW+="$p "
        fi
    done
}

fw_used_by_others() { # id clients port
    local id=$1 clients=$2 port=$3 o
    for o in $(share_ids); do
        [[ $o == "$id" ]] && continue
        if ( share_load "$o" && [[ $S_CLIENTS == "$clients" && " $S_FW " == *" $port "* ]] ); then
            return 0
        fi
    done
    return 1
}

fw_close() { # call with S_* loaded for the share being stopped
    [[ -z ${S_FW// } ]] && return 0
    local id=$S_ID clients=$S_CLIENTS fw=$S_FW from p
    from=$clients; [[ $from == "*" ]] && from=any
    for p in $fw; do
        fw_used_by_others "$id" "$clients" "$p" && continue
        as_root ufw delete allow from "$from" to any port "$p" proto tcp >/dev/null 2>&1 || true
    done
}

# ------------------------------------------------------------------ client ---
nfs_ensure_client() {
    have mount.nfs && return 0
    info "Installing NFS client packages..."
    pkg_install "nfs-common" "nfs-utils" "nfs-utils" || return 1
    have mount.nfs || { err "mount.nfs still missing."; return 1; }
}

# Interactive client connect: nfs_connect SERVER_IP[:REMOTE_PATH] [ACL]
nfs_connect() {
    local target=$1 preset_acl=${2:-*} ip preset_path="" exports=() acls=() sel path acl mount_ip name mp i
    if [[ $target == *:* && $target != \[* ]]; then
        ip=${target%%:*}
        preset_path=${target#*:}
    else
        ip=$target
    fi
    [[ -n $ip ]] || { err "Server IP required."; return 1; }
    nfs_ensure_client || return 1

    if [[ -n $preset_path ]]; then
        path=$preset_path
        acl=$preset_acl
    else
        info "Asking $ip for its shared folders..."
        while IFS=$'\t' read -r path acl; do
            [[ -n $path ]] || continue
            exports+=("$path")
            acls+=("${acl:-*}")
        done < <(showmount -e "$ip" 2>/dev/null | tail -n +2 | awk '{acl=$NF; $NF=""; sub(/[[:space:]]+$/, ""); print $0 "\t" acl}')

        if (( ${#exports[@]} == 0 )); then
            warn "Could not list exports (firewall/NFSv4-only server?). You can type the path by hand."
            read -r -p "Remote folder path (e.g. /home/bob/Docs): " path || return 1
            [[ -n $path ]] || return 1
            acl="*"
        else
            echo "${BOLD}Shared folders on $ip:${NC}"
            for i in "${!exports[@]}"; do
                printf '  %2d) %-42s %s\n' $((i+1)) "${exports[i]}" "${DIM}[allowed: ${acls[i]}]${NC}"
            done
            read -r -p "Pick one [1-${#exports[@]}] (q to cancel): " sel || return 1
            [[ $sel =~ ^[0-9]+$ ]] && (( sel>=1 && sel<=${#exports[@]} )) || { info "Cancelled."; return 1; }
            path=${exports[sel-1]}
            acl=${acls[sel-1]}
        fi
    fi

    mount_ip=$ip
    if [[ "$acl" == 127.* && "$ip" == "$(lan_ip 2>/dev/null)" ]]; then
        info "Share is restricted to $acl on this machine; mounting via 127.0.0.1..."
        mount_ip="127.0.0.1"
    fi

    name=$(basename "$path"); name=${name//[^a-zA-Z0-9._-]/_}
    mp="$MOUNT_BASE/${mount_ip//[:\/]/_}_${name}"
    mkdir -p "$mp"
    if mountpoint -q "$mp"; then ok "Already mounted at $mp"; return 0; fi
    need_root || { rmdir "$mp" 2>/dev/null || true; return 1; }
    info "Mounting $mount_ip:$path -> $mp"
    local opts="hard,nosuid,nodev,timeo=600"
    if as_root mount -t nfs -o "$opts" "$mount_ip:$path" "$mp" 2>/dev/null \
       || as_root mount -t nfs -o "$opts,vers=3" "$mount_ip:$path" "$mp"; then
        ok "Mounted! Open it with:  cd \"$mp\""
        ls -la "$mp" 2>/dev/null | head -n 15
    else
        rmdir "$mp" 2>/dev/null || true
        err "Mount failed. Check that the server is reachable and the share [allowed: $acl] permits your IP ($(lan_ip 2>/dev/null || echo unknown))."
        return 1
    fi
}

# Mount a locally hosted NFS export onto $MOUNT_BASE: nfs_mount_local_share PATH [CLIENTS]
nfs_mount_local_share() {
    local path=$1 clients=${2:-*} ip
    if [[ $clients == 127.* ]]; then
        ip="127.0.0.1"
    else
        ip=$(lan_ip 2>/dev/null)
        ip=${ip:-127.0.0.1}
    fi
    nfs_connect "${ip}:${path}" "$clients"
}

# Non-interactive mount (CLI & Web UI): nfs_mount_direct SERVER_IP [REMOTE_SHARE] [MOUNT_POINT] [--fstab|true]
nfs_mount_direct() {
    local server_ip="${1:-127.0.0.1}"
    local remote_share="${2:-/srv/nfs/general}"
    local mount_point="${3:-/mnt/nfs/general}"
    local fstab_flag="${4:-false}"
    local enable_fstab=0
    [[ "$fstab_flag" == "true" || "$fstab_flag" == "--fstab" ]] && enable_fstab=1

    need_root || return 1
    nfs_ensure_client || return 1

    info "Verifying NFS server exports at ${server_ip}..."
    if ! showmount -e "${server_ip}" >/dev/null 2>&1; then
        warn "showmount could not query ${server_ip}; checking RPC portmapper..."
        if ! rpcinfo -p "${server_ip}" >/dev/null 2>&1; then
            warn "rpcinfo could not reach ${server_ip} (attempting NFSv4 direct mount anyway)."
        fi
    else
        showmount -e "${server_ip}" || true
    fi

    as_root mkdir -p "${mount_point}"
    if mountpoint -q "${mount_point}"; then
        warn "${mount_point} is already mounted; remounting..."
        as_root umount -f -l "${mount_point}" 2>/dev/null || true
    fi

    info "Mounting ${server_ip}:${remote_share} -> ${mount_point}..."
    local opts="rw,sync,hard,nosuid,nodev,rsize=8192,wsize=8192,timeo=600"
    if ! as_root mount -t nfs -o "$opts" "${server_ip}:${remote_share}" "${mount_point}" 2>/dev/null \
       && ! as_root mount -t nfs -o "$opts,vers=3" "${server_ip}:${remote_share}" "${mount_point}"; then
        err "Failed to mount ${server_ip}:${remote_share} onto ${mount_point}."
        return 1
    fi

    if (( enable_fstab )); then
        info "Configuring persistent mount in /etc/fstab..."
        local ts entry
        ts=$(date +%Y%m%d_%H%M%S)
        as_root cp /etc/fstab "/etc/fstab.bak_${ts}"
        entry="${server_ip}:${remote_share}    ${mount_point}    nfs    ${opts},_netdev,nofail    0    0"
        as_root sed -i "\|[[:space:]]${mount_point}[[:space:]]|d" /etc/fstab 2>/dev/null || true
        printf '%s\n' "$entry" | as_root tee -a /etc/fstab >/dev/null
        ok "Added entry to /etc/fstab (backup: /etc/fstab.bak_${ts})."
    fi

    ok "Mounted ${server_ip}:${remote_share} -> ${mount_point}"
    df -hT "${mount_point}" || true
    ls -la "${mount_point}" | head -n 15 || true
}

# Managed mounts created by nfs-share (safe for automatic cleanup / unmount --all)
nfs_mounts() {
    local raw_mp
    while IFS= read -r raw_mp; do
        [[ -n $raw_mp ]] && printf '%b\n' "$raw_mp"
    done < <(awk -v b="$MOUNT_BASE/" '($3 ~ /^nfs4?$/ || index($2,b)==1) && (index($2,b)==1 || index($2,"/mnt/nfs/")==1) {print $2}' /proc/mounts)
}

# All active client NFS mounts on this system: prints "mountpoint\tsource"
nfs_all_mounts() {
    local raw_src raw_mp
    while IFS=$'\t' read -r raw_mp raw_src; do
        [[ -n $raw_mp ]] && printf '%b\t%b\n' "$raw_mp" "$raw_src"
    done < <(awk -v b="$MOUNT_BASE/" '$3 ~ /^nfs4?$/ || index($2,b)==1 {print $2 "\t" $1}' /proc/mounts)
}

nfs_mount_count() {
    local n=0 line
    while IFS= read -r line; do [[ -n $line ]] && n=$((n+1)); done < <(nfs_all_mounts)
    echo "$n"
}

nfs_unmount_one() {
    local mp=$1
    need_root || return 1
    if as_root umount "$mp" 2>/dev/null || as_root umount -l "$mp"; then
        [[ $mp == "$MOUNT_BASE/"* ]] && { rmdir "$mp" 2>/dev/null || true; }
        ok "Unmounted $mp"
    else
        err "Could not unmount $mp"
    fi
}

nfs_unmount_all() {
    local mp found=0
    while IFS= read -r mp; do
        [[ -n $mp ]] || continue
        found=1; nfs_unmount_one "$mp"
    done < <(nfs_mounts)
    (( found )) || info "No nfs-share mounts active."
    rmdir "$MOUNT_BASE" 2>/dev/null || true
}

nfs_unmount_menu() {
    local mounts=() sources=() mp src i sel
    while IFS=$'\t' read -r mp src; do
        [[ -n $mp ]] || continue
        mounts+=("$mp")
        sources+=("$src")
    done < <(nfs_all_mounts)

    if (( ${#mounts[@]} == 0 )); then
        info "No NFS shares are currently mounted on this PC (client-side)."
        [[ -t 0 ]] || return 0

        local h_ids=() h_paths=() h_modes=() h_clients=() id
        for id in $(share_ids); do
            if share_load "$id" && [[ $S_NFS == 1 ]]; then
                h_ids+=("$S_ID"); h_paths+=("$S_PATH"); h_modes+=("$S_MODE"); h_clients+=("$S_CLIENTS")
            fi
        done

        if (( ${#h_ids[@]} > 0 )); then
            echo
            echo "${DIM}Note: Option 1 exports a folder as an NFS server; it is not mounted locally until a client connects.${NC}"
            echo "${BOLD}Hosted NFS exports active on this PC:${NC}"
            for i in "${!h_ids[@]}"; do
                printf '  %2d) %s  %s\n' $((i+1)) "${h_paths[i]}" "${DIM}[${h_ids[i]}, ${h_modes[i]^^}, allowed: ${h_clients[i]}]${NC}"
            done
            echo "   c) Connect to another NFS server IP"
            read -r -p "Mount one locally into $MOUNT_BASE now? [1-${#h_ids[@]}/c, Enter=skip]: " sel || return 0
            if [[ $sel == [cC] ]]; then
                connect_menu
            elif [[ $sel =~ ^[0-9]+$ ]] && (( sel>=1 && sel<=${#h_ids[@]} )); then
                nfs_mount_local_share "${h_paths[sel-1]}" "${h_clients[sel-1]}"
            fi
        else
            if ask_yn "Connect & mount an NFS share now?" n; then
                connect_menu
            fi
        fi
        return 0
    fi

    echo "${BOLD}Mounted NFS shares:${NC}"
    for i in "${!mounts[@]}"; do
        printf '  %2d) %s  %s\n' $((i+1)) "${mounts[i]}" "${DIM}<- ${sources[i]}${NC}"
    done
    echo "   a) unmount all"
    read -r -p "Unmount which? " sel || return 0
    if [[ $sel == a ]]; then
        for mp in "${mounts[@]}"; do nfs_unmount_one "$mp"; done
        rmdir "$MOUNT_BASE" 2>/dev/null || true
    elif [[ $sel =~ ^[0-9]+$ ]] && (( sel>=1 && sel<=${#mounts[@]} )); then
        nfs_unmount_one "${mounts[sel-1]}"
    fi
}

# Scan the local subnet for NFS servers (port 2049); prints one IP per line
nfs_scan() {
    have python3 || { err "python3 needed for scanning"; return 1; }
    local cidr; cidr=$(lan_cidr) || { err "Could not detect your LAN."; return 1; }
    info "Scanning $cidr for NFS servers (port 2049)..." >&2
    python3 - "$cidr" "$(lan_ip)" <<'PY'
import ipaddress, socket, sys
from concurrent.futures import ThreadPoolExecutor
net = ipaddress.ip_network(sys.argv[1], strict=False)
me = sys.argv[2]
if net.prefixlen < 22:   # keep scans sane: use the /24 around us
    net = ipaddress.ip_network(me + "/24", strict=False)
def probe(h):
    h = str(h)
    s = socket.socket(); s.settimeout(0.4)
    try:
        s.connect((h, 2049)); return h
    except OSError:
        return None
    finally:
        s.close()
with ThreadPoolExecutor(128) as ex:
    for r in ex.map(probe, net.hosts()):
        if r: print(r)
PY
}
