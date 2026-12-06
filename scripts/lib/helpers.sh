#!/usr/bin/env bash
# ==============================================================================
# helpers.sh : shared logging, privilege, package, network & PID utilities (sourced by nfs_share.sh)
# ==============================================================================

NFS_SHARE_VERSION="1.0.0"
export PATH="$PATH:/usr/local/sbin:/usr/sbin:/sbin"   # exportfs/showmount live here on Debian

if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
    RED=$'\033[0;31m'; GREEN=$'\033[0;32m'; YELLOW=$'\033[1;33m'; BLUE=$'\033[0;34m'
    CYAN=$'\033[0;36m'; BOLD=$'\033[1m'; DIM=$'\033[2m'; NC=$'\033[0m'
else
    RED=''; GREEN=''; YELLOW=''; BLUE=''; CYAN=''; BOLD=''; DIM=''; NC=''
fi

info() { echo "${BLUE}[INFO]${NC} $*"; }
ok()   { echo "${GREEN}[ OK ]${NC} $*"; }
warn() { echo "${YELLOW}[WARN]${NC} $*" >&2; }
err()  { echo "${RED}[ERR ]${NC} $*" >&2; }
die()  { err "$*"; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

REAL_USER="$(id -un)"
REAL_HOME="${HOME:-$(getent passwd "$REAL_USER" | cut -d: -f6)}"

STATE_DIR="${NFS_SHARE_STATE:-${XDG_STATE_HOME:-$REAL_HOME/.local/state}/nfs-share}"
SHARES_DIR="$STATE_DIR/shares"
RUN_DIR="$STATE_DIR/run"
LOG_DIR="$STATE_DIR/logs"
MOUNT_BASE="${NFS_SHARE_MOUNTS:-$REAL_HOME/nfs-share-mounts}"
DOWNLOAD_DIR="${NFS_SHARE_DOWNLOADS:-$REAL_HOME/Downloads/nfs-share}"

ensure_dirs() { mkdir -p "$SHARES_DIR" "$RUN_DIR" "$LOG_DIR" "$STATE_DIR/bin"; }

# ---------- privilege helpers ----------
as_root() { if (( EUID == 0 )); then "$@"; else sudo "$@"; fi; }

need_root() {
    (( EUID == 0 )) && return 0
    have sudo || { err "Root access needed but 'sudo' is not installed."; return 1; }
    sudo -v || { err "sudo authentication failed."; return 1; }
}

# ---------- package install: pkg_install "apt pkgs" "rpm pkgs" "arch pkgs" ----------
pkg_install() {
    local apt_p=$1 rpm_p=$2 arch_p=$3
    need_root || return 1
    if have apt-get; then
        as_root apt-get update -qq || true
        as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y $apt_p
    elif have dnf; then
        as_root dnf install -y $rpm_p
    elif have yum; then
        as_root yum install -y $rpm_p
    elif have pacman; then
        as_root pacman -S --noconfirm --needed $arch_p
    else
        err "Unsupported package manager - please install manually: $apt_p"
        return 1
    fi
}

# ---------- small utilities ----------
rand_hex() { head -c "$1" /dev/urandom | od -An -tx1 | tr -d ' \n'; }

ask_yn() { # ask_yn "question" [y|n default]
    local p=$1 d=${2:-n} a hint="y/N"
    [[ $d == y ]] && hint="Y/n"
    read -r -p "$p [$hint] " a || a=""
    a=${a:-$d}
    [[ $a =~ ^[Yy] ]]
}

pause() { read -r -p "${DIM}Press Enter to continue...${NC}" _ || true; }

human_size() {
    awk -v b="${1:-0}" 'BEGIN{split("B KB MB GB TB",u," ");i=1;while(b>=1024&&i<5){b/=1024;i++}
        if(i==1)printf "%d %s",b,u[i]; else printf "%.1f %s",b,u[i]}'
}

urlenc() {
    local LC_ALL=C s=$1 i c out=""
    for (( i=0; i<${#s}; i++ )); do
        c=${s:i:1}
        case $c in
            [a-zA-Z0-9._~-]) out+=$c ;;
            *) out+=$(printf '%%%02X' "'$c") ;;
        esac
    done
    printf '%s' "$out"
}

urldec() { printf '%b' "${1//%/\\x}"; }

# ---------- networking ----------
lan_ip() {
    local addr
    addr=$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<NF;i++) if($i=="src"){print $(i+1);exit}}')
    [[ -z $addr ]] && addr=$(hostname -I 2>/dev/null | awk '{print $1}')
    printf '%s' "$addr"
}

lan_cidr() {
    local addr cidr
    addr=$(lan_ip); [[ -z $addr ]] && return 1
    cidr=$(ip -o -4 addr show 2>/dev/null | awk -v a="$addr" '{split($4,x,"/"); if(x[1]==a){print $4;exit}}')
    [[ -z $cidr ]] && return 1
    python3 -c 'import ipaddress,sys;print(ipaddress.ip_interface(sys.argv[1]).network)' "$cidr"
}

# port_free PORT -> success when nothing listens on it
port_free() { ! ( exec 3<>"/dev/tcp/127.0.0.1/$1" ) 2>/dev/null; }

find_port() { local p=${1:-8080}; while ! port_free "$p"; do p=$((p+1)); done; echo "$p"; }

# ---------- process helpers ----------
# spawn_detached PIDFILE LOGFILE cmd args...   (survives terminal close; pidfile = real pid)
spawn_detached() {
    local pidfile=$1 log=$2; shift 2
    rm -f "$pidfile"
    nohup setsid bash -c 'echo $$ >"$1"; shift; exec "$@"' _ "$pidfile" "$@" >"$log" 2>&1 </dev/null &
    disown 2>/dev/null || true
    local i
    for i in {1..40}; do [[ -s $pidfile ]] && return 0; sleep 0.05; done
    return 1
}

# pid_alive_as PIDFILE PATTERN -> pid exists and its cmdline matches (guards against PID reuse)
pid_alive_as() {
    local f=$1 pat=$2 pid
    [[ -s $f ]] || return 1
    pid=$(<"$f"); [[ $pid =~ ^[0-9]+$ ]] || return 1
    [[ -r /proc/$pid/cmdline ]] || return 1
    tr '\0' ' ' <"/proc/$pid/cmdline" | grep -q -- "$pat"
}

kill_pidfile() {
    local f=$1 pat=$2 pid i
    if pid_alive_as "$f" "$pat"; then
        pid=$(<"$f")
        kill "$pid" 2>/dev/null || true
        for i in {1..20}; do [[ -d /proc/$pid ]] || break; sleep 0.1; done
        [[ -d /proc/$pid ]] && kill -9 "$pid" 2>/dev/null || true
    fi
    rm -f "$f"
}
