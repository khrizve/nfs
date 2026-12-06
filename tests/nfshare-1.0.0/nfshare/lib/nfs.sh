#!/usr/bin/env bash
# ==============================================================================
# nfshare - nfs.sh : NFS server + client logic
# Adapted from setup_server.sh / setup_client.sh. Differences:
#   * exports are added DYNAMICALLY (exportfs -o) for exactly the folder chosen,
#     so /etc/exports is never edited and nothing is left behind after "stop"
#   * firewall rules are tracked and removed again when the share stops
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
    if [[ $mode == rw ]]; then
        # every client acts as the folder owner -> writes just work, and root on
        # a client can never act as root on the server
        if [[ $uid == 0 ]]; then
            warn "Folder is owned by root: clients will act as 'nobody' (65534)."
            warn "They can only write if the folder is world-writable."
            uid=65534; gid=65534
        fi
        opts+=",all_squash,anonuid=$uid,anongid=$gid"
    else
        opts+=",root_squash"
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
        if as_root ufw allow from "$from" to any port "$p" proto tcp comment nfshare >/dev/null 2>&1; then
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

# nfs_connect SERVER_IP
nfs_connect() {
    local ip=$1 exports=() sel path name mp i
    nfs_ensure_client || return 1
    info "Asking $ip for its shared folders..."
    mapfile -t exports < <(showmount -e "$ip" 2>/dev/null | tail -n +2 | awk '{print $1}')
    if (( ${#exports[@]} == 0 )); then
        warn "Could not list exports (firewall/NFSv4-only server?). You can type the path by hand."
        read -r -p "Remote folder path (e.g. /home/bob/Docs): " path || return 1
        [[ -n $path ]] || return 1
    else
        echo "${BOLD}Shared folders on $ip:${NC}"
        for i in "${!exports[@]}"; do printf '  %2d) %s\n' $((i+1)) "${exports[i]}"; done
        read -r -p "Pick one [1-${#exports[@]}] (q to cancel): " sel || return 1
        [[ $sel =~ ^[0-9]+$ ]] && (( sel>=1 && sel<=${#exports[@]} )) || { info "Cancelled."; return 1; }
        path=${exports[sel-1]}
    fi
    name=$(basename "$path"); name=${name//[^a-zA-Z0-9._-]/_}
    mp="$MOUNT_BASE/${ip//[:\/]/_}_${name}"
    mkdir -p "$mp"
    if mountpoint -q "$mp"; then ok "Already mounted at $mp"; return 0; fi
    need_root || return 1
    info "Mounting $ip:$path -> $mp"
    local opts="hard,nosuid,nodev,timeo=600"
    if as_root mount -t nfs -o "$opts" "$ip:$path" "$mp" 2>/dev/null \
       || as_root mount -t nfs -o "$opts,vers=3" "$ip:$path" "$mp"; then
        ok "Mounted! Open it with:  cd \"$mp\""
        ls -la "$mp" 2>/dev/null | head -n 15
    else
        rmdir "$mp" 2>/dev/null || true
        err "Mount failed. Check that the server is reachable and the share allows your IP."
        return 1
    fi
}

nfs_mounts() { awk -v b="$MOUNT_BASE/" 'index($2,b)==1 {print $2}' /proc/mounts; }

nfs_unmount_one() {
    local mp=$1
    need_root || return 1
    if as_root umount "$mp" 2>/dev/null || as_root umount -l "$mp"; then
        rmdir "$mp" 2>/dev/null || true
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
    (( found )) || info "No nfshare mounts active."
    rmdir "$MOUNT_BASE" 2>/dev/null || true
}

nfs_unmount_menu() {
    local mounts=() i sel
    mapfile -t mounts < <(nfs_mounts)
    if (( ${#mounts[@]} == 0 )); then info "No nfshare mounts active."; return 0; fi
    echo "${BOLD}Mounted shares:${NC}"
    for i in "${!mounts[@]}"; do printf '  %2d) %s\n' $((i+1)) "${mounts[i]}"; done
    echo "   a) unmount all"
    read -r -p "Unmount which? " sel || return 0
    if [[ $sel == a ]]; then nfs_unmount_all
    elif [[ $sel =~ ^[0-9]+$ ]] && (( sel>=1 && sel<=${#mounts[@]} )); then nfs_unmount_one "${mounts[sel-1]}"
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
