#!/usr/bin/env bash
# ==============================================================================
# tui_browser.sh : terminal folder picker + remote (web) share browser
# ==============================================================================

PICKED=""

# pick_folder [START_DIR]  -> sets PICKED, returns 1 if cancelled
pick_folder() {
    local cur hidden=0 page=0 per=15 cmd d i total pages items
    cur=$(cd "${1:-$PWD}" 2>/dev/null && pwd -P) || cur=$REAL_HOME
    while true; do
        local -a dirs=() fargs=(-mindepth 1 -maxdepth 1 -type d)
        (( hidden )) || fargs+=(! -name '.*')
        while IFS= read -r -d '' d; do dirs+=("${d##*/}"); done \
            < <(find "$cur" "${fargs[@]}" -print0 2>/dev/null | sort -z -f)
        total=${#dirs[@]}
        pages=$(( (total + per - 1) / per )); (( pages < 1 )) && pages=1
        (( page >= pages )) && page=$((pages-1)); (( page < 0 )) && page=0
        items=$(find "$cur" -mindepth 1 -maxdepth 1 2>/dev/null | wc -l)

        [[ -t 1 ]] && clear
        echo "${BOLD}${CYAN}== Pick a folder to share ==${NC}"
        echo "${BOLD}Current:${NC} $cur  ${DIM}($items items)${NC}"
        echo "${DIM}----------------------------------------------------------${NC}"
        for (( i=page*per; i<(page+1)*per && i<total; i++ )); do
            printf '  %3d) %s/\n' $((i+1)) "${dirs[i]}"
        done
        (( total == 0 )) && echo "  ${DIM}(no sub-folders)${NC}"
        (( pages > 1 )) && echo "  ${DIM}page $((page+1))/$pages  (n = next, p = previous)${NC}"
        echo "${DIM}----------------------------------------------------------${NC}"
        echo " ${GREEN}number${NC} open folder | ${GREEN}Enter / s${NC} SELECT this folder | ${GREEN}..${NC} up | ${GREEN}~${NC} home"
        echo " ${GREEN}/path${NC} jump to path | ${GREEN}h${NC} hidden: $( ((hidden)) && echo on || echo off ) | ${GREEN}q${NC} cancel"
        read -r -p "> " cmd || return 1

        case "$cmd" in
            ""|s|S|.) PICKED=$cur; return 0 ;;
            q|Q)      return 1 ;;
            ..|u)     cur=$(dirname "$cur"); page=0 ;;
            "~")      cur=$REAL_HOME; page=0 ;;
            h|H)      hidden=$((1-hidden)); page=0 ;;
            n|N)      page=$((page+1)) ;;
            p|P)      page=$((page-1)) ;;
            /*|"~/"*)
                cmd=${cmd/#\~/$REAL_HOME}
                if [[ -d $cmd ]]; then cur=$(cd "$cmd" && pwd -P); page=0
                else echo "Not a folder: $cmd"; sleep 1; fi ;;
            *)
                if [[ $cmd =~ ^[0-9]+$ ]] && (( cmd>=1 && cmd<=total )); then
                    cur=$(cd "$cur/${dirs[cmd-1]}" 2>/dev/null && pwd -P) || { echo "Cannot open."; sleep 1; }
                    page=0
                else echo "Unknown command."; sleep 1; fi ;;
        esac
    done
}

# --------------------------------------------------------- remote browsing ---
dl_url() { # url name
    local dest="$DOWNLOAD_DIR/${2//\//_}"
    mkdir -p "$DOWNLOAD_DIR"
    if curl -fL --progress-bar -o "$dest" "$1"; then ok "Saved: $dest"
    else rm -f "$dest"; err "Download failed."; return 1; fi
}

# remote_browse SHARE_URL   (the link printed by `nfs-share share`)
remote_browse() {
    local base=${1%%\?*}; base=${base%/}
    local relenc="" out="" line t s n i cmd arg mode="ro" shown
    local -a types sizes names
    command -v curl >/dev/null || { err "curl is required."; return 1; }

    while true; do
        if ! out=$(curl -fsS --max-time 30 "$base/${relenc:+$relenc/}?ls" 2>&1); then
            err "Cannot read $base  ($out)"; return 1
        fi
        types=(); sizes=(); names=(); mode=ro
        while IFS=$'\t' read -r t s n; do
            [[ -z $t ]] && continue
            if [[ $t == "#mode" ]]; then mode=$s; continue; fi
            types+=("$t"); sizes+=("$s"); names+=("$n")
        done <<<"$out"

        [[ -t 1 ]] && clear
        shown=$(urldec "/${relenc}")
        echo "${BOLD}${CYAN}== Remote share ==${NC}  ${DIM}($mode)${NC}"
        echo "${BOLD}Location:${NC} $shown"
        echo "${DIM}----------------------------------------------------------${NC}"
        for i in "${!names[@]}"; do
            if [[ ${types[i]} == d ]]; then
                printf '  %3d) %s/\n' $((i+1)) "$(urldec "${names[i]}")"
            else
                printf '  %3d) %-40s %10s\n' $((i+1)) "$(urldec "${names[i]}")" "$(human_size "${sizes[i]}")"
            fi
        done
        (( ${#names[@]} == 0 )) && echo "  ${DIM}(empty)${NC}"
        echo "${DIM}----------------------------------------------------------${NC}"
        echo " ${GREEN}number${NC} open folder / download file | ${GREEN}d N${NC} download (folders as .zip) | ${GREEN}z${NC} zip this folder"
        echo " ${GREEN}..${NC} up | ${GREEN}r${NC} refresh$( [[ $mode == rw ]] && echo " | ${GREEN}u FILE${NC} upload here") | ${GREEN}q${NC} quit   ${DIM}(downloads -> $DOWNLOAD_DIR)${NC}"
        read -r -p "> " cmd arg || return 0

        case "$cmd" in
            q|Q) return 0 ;;
            r|R|"") ;;
            ..|u)
                if [[ $cmd == u && $mode == rw && -n $arg ]]; then
                    arg=${arg/#\~/$REAL_HOME}
                    if [[ -f $arg ]]; then
                        curl -fsS -T "$arg" "$base/${relenc:+$relenc/}$(urlenc "$(basename "$arg")")" >/dev/null \
                            && ok "Uploaded $(basename "$arg")" || err "Upload failed."
                        pause
                    else err "File not found: $arg"; pause; fi
                elif [[ $cmd == .. ]]; then
                    [[ $relenc == */* ]] && relenc=${relenc%/*} || relenc=""
                fi ;;
            z|Z)
                n=$(urldec "${relenc##*/}"); [[ -z $n ]] && n=share
                dl_url "$base/${relenc:+$relenc/}?zip" "$n.zip"; pause ;;
            d|D)
                if [[ $arg =~ ^[0-9]+$ ]] && (( arg>=1 && arg<=${#names[@]} )); then
                    i=$((arg-1))
                    if [[ ${types[i]} == d ]]; then
                        dl_url "$base/${relenc:+$relenc/}${names[i]}/?zip" "$(urldec "${names[i]}").zip"
                    else
                        dl_url "$base/${relenc:+$relenc/}${names[i]}" "$(urldec "${names[i]}")"
                    fi
                    pause
                fi ;;
            *)
                if [[ $cmd =~ ^[0-9]+$ ]] && (( cmd>=1 && cmd<=${#names[@]} )); then
                    i=$((cmd-1))
                    if [[ ${types[i]} == d ]]; then relenc="${relenc:+$relenc/}${names[i]}"
                    else dl_url "$base/${relenc:+$relenc/}${names[i]}" "$(urldec "${names[i]}")"; pause; fi
                fi ;;
        esac
    done
}

# ----------------------------------------------------------------- connect ---
connect_menu() {
    local choice ip def_ip hosts=() sel i
    def_ip=$(lan_ip 2>/dev/null || true)
    echo "${BOLD}Connect to a share${NC}"
    echo "  1) I have a share link (http/https)"
    echo "  2) I know the server's IP (LAN, NFS mount)"
    echo "  3) Scan my LAN for NFS servers"
    read -r -p "Choose [1-3]: " choice || return 0
    case "$choice" in
        1) read -r -p "Paste link: " ip; [[ -n $ip ]] && remote_browse "$ip" ;;
        2) read -r -p "Server IP${def_ip:+ [$def_ip]}: " ip
           ip=${ip:-$def_ip}
           [[ -n $ip ]] && nfs_connect "$ip" ;;
        3) mapfile -t hosts < <(nfs_scan)
           if (( ${#hosts[@]} == 0 )); then info "No NFS servers found."; return 0; fi
           for i in "${!hosts[@]}"; do printf '  %2d) %s\n' $((i+1)) "${hosts[i]}"; done
           read -r -p "Connect to which? " sel || return 0
           [[ $sel =~ ^[0-9]+$ ]] && (( sel>=1 && sel<=${#hosts[@]} )) && nfs_connect "${hosts[sel-1]}" ;;
    esac
}

cmd_connect() {
    local target=${1:-}
    if [[ -z $target ]]; then connect_menu
    elif [[ $target =~ ^https?:// ]]; then remote_browse "$target"
    else nfs_connect "$target"; fi
}

# Non-interactive download: nfs-share get URL [DEST_DIR]   (URL ending in / = whole folder as zip)
cmd_get() {
    local url=${1:-} dest=${2:-$DOWNLOAD_DIR} name
    [[ -n $url ]] || die "Usage: nfs-share get URL [dest-dir]"
    mkdir -p "$dest"
    if [[ $url == */ ]]; then
        curl -fL --progress-bar -o "$dest/share.zip" "${url}?zip" && ok "Saved $dest/share.zip"
    else
        name=$(urldec "${url##*/}")
        curl -fL --progress-bar -o "$dest/$name" "$url" && ok "Saved $dest/$name"
    fi
}
