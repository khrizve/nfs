#!/usr/bin/env bash
# ==============================================================================
# nfs_share.sh (command: nfs-share)
# Unified CLI & interactive TUI to share any folder over LAN (NFS / Web) or the
# Internet (free Cloudflare Quick Tunnel).
# ==============================================================================
set -uo pipefail

SELF="$(readlink -f "${BASH_SOURCE[0]}")"
NFS_SHARE_ROOT="$(dirname "$SELF")"
NFS_SHARE_LIB="$NFS_SHARE_ROOT/lib"

# If invoked via "sudo nfs_share.sh ..." for user-scoped commands, drop back to
# the real user so state lives in ~/.local/state/nfs-share; sudo is called only where needed.
case "${1:-menu}" in
    mount|test|selftest) ;;
    *)
        if [[ $EUID -eq 0 && -n "${SUDO_USER:-}" && "$SUDO_USER" != root ]] && command -v runuser >/dev/null; then
            exec runuser -u "$SUDO_USER" -- env -u SUDO_USER -u SUDO_UID -u SUDO_GID -u SUDO_COMMAND \
                HOME="$(getent passwd "$SUDO_USER" | cut -d: -f6)" "$SELF" "$@"
        fi
        ;;
esac

for f in helpers nfs_engine web_tunnel share_manager tui_browser test_suite; do
    # shellcheck disable=SC1090
    source "$NFS_SHARE_LIB/$f.sh" || { echo "nfs-share: cannot load $f.sh" >&2; exit 1; }
done
ensure_dirs
share_reset

usage() {
    cat <<EOF
${BOLD}nfs-share $NFS_SHARE_VERSION${NC} - share folders from the terminal (LAN + internet)

${BOLD}Usage:${NC}
  nfs-share                              interactive menu
  nfs-share share [DIR] [opts]           share a folder (no DIR = pick in terminal)
  nfs-share list                         show active shares + how to reach them
  nfs-share stop [ID|--all]              stop an active share
  nfs-share connect [LINK|IP]            browse a web share link or mount a LAN NFS share
  nfs-share get URL [DEST]               download file (or folder as .zip if URL ends with /)
  nfs-share mount IP [REMOTE] [LOCAL] [--fstab]   non-interactive NFS mount
  nfs-share unmount [--all]              unmount nfs-share NFS mounts
  nfs-share test                         verify NFS works on this machine (needs sudo)
  nfs-share doctor                       check / install dependencies
  nfs-share cleanup [--purge]            stop everything, unmount, optionally delete state

${BOLD}share options:${NC}
  --ro | --rw            read-only (default) or read & write
  --nfs                  LAN: dynamic NFS export (mount as a real folder on Linux)
  --lan | --web          LAN: secret-token web link (browser / curl, any OS)
  --internet             Internet: public HTTPS link via free Cloudflare tunnel
  --all                  all of the above
  --clients CIDR         allowed LAN clients (default: your subnet)
  --port N               web port (default: first free from 8080)
  -y, --yes              don't ask interactive prompts

${BOLD}Examples:${NC}
  ./scripts/nfs_share.sh share ~/Documents --internet
  ./scripts/nfs_share.sh share /srv/photos --rw --nfs --lan
  ./scripts/nfs_share.sh connect https://something.trycloudflare.com/<token>/
  ./scripts/nfs_share.sh connect 192.168.1.20
EOF
}

# ------------------------------------------------------------------- share ---
cmd_share() {
    local dir="" mode="" nfs=0 lan=0 net=0 clients="" port="" yes=0 ans
    while (( $# )); do
        case $1 in
            --ro) mode=ro ;;  --rw) mode=rw ;;
            --nfs) nfs=1 ;;   --lan|--web) lan=1 ;;  --internet|--tunnel) net=1 ;;
            --all) nfs=1; lan=1; net=1 ;;
            --clients) clients=${2:-}; shift ;;
            --port) port=${2:-}; shift ;;
            -y|--yes) yes=1 ;;
            -h|--help) usage; return 0 ;;
            -*) err "Unknown option: $1"; return 1 ;;
            *) dir=$1 ;;
        esac
        shift
    done
    local interactive=0; [[ -t 0 && $yes == 0 ]] && interactive=1

    if [[ -z $dir ]]; then
        (( interactive )) || { err "Give a folder, e.g.  nfs-share share ~/Documents"; return 1; }
        pick_folder "$PWD" || { info "Cancelled."; return 1; }
        dir=$PICKED
    fi
    dir=${dir/#\~/$REAL_HOME}
    [[ -d $dir ]] || { err "Not a folder: $dir"; return 1; }

    if [[ -z $mode ]]; then
        if (( interactive )); then
            echo; echo "${BOLD}Sharing:${NC} $dir"
            echo "  1) Read-only   (safe default)"
            echo "  2) Read & write"
            read -r -p "Access [1-2, Enter=1]: " ans || ans=1
            [[ $ans == 2 ]] && mode=rw || mode=ro
        else mode=ro; fi
    fi

    if (( ! nfs && ! lan && ! net )); then
        if (( interactive )); then
            echo; echo "${BOLD}How should people reach it?${NC}"
            echo "  1) LAN - NFS export    (share via NFS so Linux PCs can mount it as a folder)"
            echo "  2) LAN - web link      (any device with a browser)"
            echo "  3) Internet - public link via Cloudflare tunnel (free, no account)"
            echo "  4) All of the above"
            read -r -p "Choose [1-4, Enter=2]: " ans || ans=2
            case "${ans:-2}" in 1) nfs=1 ;; 3) net=1 ;; 4) nfs=1; lan=1; net=1 ;; *) lan=1 ;; esac
        else lan=1; fi
    fi

    if (( nfs || lan )) && [[ -z $clients ]]; then
        local def; def=$(lan_cidr 2>/dev/null || true); def=${def:-*}
        if (( interactive )); then
            read -r -p "Allowed LAN clients (IP/subnet, * = anyone) [$def]: " clients || clients=""
        fi
        clients=${clients:-$def}
    fi
    clients=${clients:-*}

    if (( nfs )) && [[ $clients == "*" ]]; then
        warn "NFS has no passwords: '*' lets ANY machine that can reach you mount this folder."
        (( interactive )) && { ask_yn "Continue?" n || return 1; }
    fi

    share_run "$dir" "$mode" "$nfs" "$lan" "$net" "$clients" "$port" || return 1
    if (( interactive && nfs )); then
        echo
        if ask_yn "Also mount this NFS share locally on this PC now (into $MOUNT_BASE)?" n; then
            nfs_mount_local_share "$S_PATH" "$S_CLIENTS"
        fi
    fi
}

# ------------------------------------------------------------------ doctor ---
cmd_doctor() {
    local fix=0 need_flask=0 row
    row() { printf '  %-14s %s\n' "$1" "$2"; }
    echo "${BOLD}nfs-share environment${NC}"
    for c in bash python3 curl; do
        if have "$c"; then row "$c" "${GREEN}ok${NC}"; else row "$c" "${RED}missing${NC}"; fix=1; fi
    done
    if web_app_path >/dev/null && web_python >/dev/null; then
        row "web UI" "${GREEN}ok${NC} ($(web_app_path))"
    else
        row "web UI" "${YELLOW}Flask or web_ui/app.py not ready (needed for --lan/--internet)${NC}"
        need_flask=1
    fi
    if have exportfs; then row "NFS server" "${GREEN}ok${NC}"; else row "NFS server" "${YELLOW}not installed (needed for --nfs)${NC}"; fi
    if have mount.nfs; then row "NFS client" "${GREEN}ok${NC}"; else row "NFS client" "${YELLOW}not installed (needed to mount NFS)${NC}"; fi
    if cf_bin >/dev/null; then row "cloudflared" "${GREEN}ok${NC} ($(cf_bin))"; else row "cloudflared" "${YELLOW}not installed (needed for --internet)${NC}"; fi
    if fw_active 2>/dev/null; then row "ufw firewall" "active (ports managed per-share)"; else row "ufw firewall" "inactive / not installed"; fi
    row "LAN address" "$(lan_ip || echo unknown)  subnet: $(lan_cidr 2>/dev/null || echo unknown)"
    echo
    if ask_yn "Install anything missing now?" n; then
        (( fix )) && pkg_install "python3 curl" "python3 curl" "python curl"
        (( need_flask )) && pkg_install "python3-flask" "python3-flask" "python-flask"
        have exportfs   || nfs_ensure_server
        have mount.nfs  || nfs_ensure_client
        cf_bin >/dev/null || cf_install
    fi
}

# ----------------------------------------------------------------- cleanup ---
cmd_cleanup() {
    local purge=0
    [[ ${1:-} == --purge ]] && purge=1
    echo "${BOLD}${CYAN}== nfs-share cleanup ==${NC}"
    share_stop_all
    nfs_unmount_all
    if (( purge )); then
        rm -rf "$STATE_DIR"; ok "Removed $STATE_DIR (logs, downloaded cloudflared)."
    fi
    ok "Cleanup done."
}

# -------------------------------------------------------------------- menu ---
menu() {
    local c
    while true; do
        [[ -t 1 ]] && clear
        echo "${BOLD}${CYAN}=====================================================${NC}"
        echo "${BOLD}${CYAN}   nfs-share $NFS_SHARE_VERSION  -  LAN (NFS/Web) & Internet Sharing${NC}"
        echo "${BOLD}${CYAN}=====================================================${NC}"
        echo " ${DIM}host: $(hostname)  LAN: $(lan_ip || echo ?)  hosted shares: $(share_count)  mounted: $(nfs_mount_count)${NC}"
        echo
        echo "  ${GREEN}1)${NC} Share a folder (NFS / LAN web / Cloudflare tunnel)"
        echo "  ${GREEN}2)${NC} Active shares (links & details)"
        echo "  ${GREEN}3)${NC} Stop a share"
        echo "  ${GREEN}4)${NC} Connect to a share (web link / LAN NFS server)"
        echo "  ${GREEN}5)${NC} Mounted shares / unmount"
        echo "  ${GREEN}6)${NC} Self-test NFS on this machine"
        echo "  ${GREEN}7)${NC} Doctor (check / install dependencies)"
        echo "  ${YELLOW}8)${NC} Cleanup (stop all, unmount)"
        echo "  ${RED}q)${NC} Quit"
        echo
        read -r -p "Choose: " c || break
        case "$c" in
            1) cmd_share; pause ;;
            2) share_list; pause ;;
            3) share_stop_menu; pause ;;
            4) cmd_connect; pause ;;
            5) nfs_unmount_menu; pause ;;
            6) run_test_suite; pause ;;
            7) cmd_doctor; pause ;;
            8) cmd_cleanup; pause ;;
            q|Q) echo "Shares keep running in the background. Stop with: nfs-share stop --all"; break ;;
            *) ;;
        esac
    done
}

# ---------------------------------------------------------------- dispatch ---
main() {
    local cmd=${1:-menu}; (( $# )) && shift
    case "$cmd" in
        menu)               menu ;;
        share|s)            cmd_share "$@" ;;
        list|ls|status)     share_list ;;
        stop)               case "${1:-}" in
                                "")      share_stop_menu ;;
                                --all|all) share_stop_all ;;
                                *)       share_stop "$1" ;;
                            esac ;;
        connect|open|c)     cmd_connect "${1:-}" ;;
        get)                cmd_get "$@" ;;
        mount)              nfs_mount_direct "$@" ;;
        unmount|umount)     if [[ ${1:-} == --all ]]; then nfs_unmount_all; else nfs_unmount_menu; fi ;;
        selftest|test)      run_test_suite ;;
        doctor)             cmd_doctor ;;
        cleanup)            cmd_cleanup "$@" ;;
        version|--version|-v) echo "nfs-share $NFS_SHARE_VERSION" ;;
        help|--help|-h)     usage ;;
        *)                  err "Unknown command: $cmd"; usage; exit 1 ;;
    esac
}

main "$@"
