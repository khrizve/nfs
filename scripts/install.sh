#!/usr/bin/env bash
# nfs-share installer:  sudo ./install.sh [--prefix /usr/local] [--deps] | --uninstall
set -euo pipefail

PREFIX=/usr/local; ACTION=install; DEPS=0
while (( $# )); do
    case $1 in
        --prefix)    PREFIX=$2; shift ;;
        --deps)      DEPS=1 ;;
        --uninstall) ACTION=uninstall ;;
        -h|--help)   echo "Usage: sudo $0 [--prefix DIR] [--deps] [--uninstall]"; exit 0 ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
    shift
done

[[ $EUID -eq 0 ]] || exec sudo "$0" "$@"

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEST="$PREFIX/lib/nfs-share"

if [[ $ACTION == uninstall ]]; then
    rm -rf "$DEST" "$PREFIX/bin/nfs-share"
    echo "nfs-share removed. (Per-user data in ~/.local/state/nfs-share left untouched.)"
    exit 0
fi

if (( DEPS )); then
    echo "Installing dependencies (python3, curl, NFS server + client)..."
    if   command -v apt-get >/dev/null; then apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y python3 curl nfs-kernel-server nfs-common rpcbind
    elif command -v dnf     >/dev/null; then dnf install -y python3 curl nfs-utils rpcbind
    elif command -v yum     >/dev/null; then yum install -y python3 curl nfs-utils rpcbind
    elif command -v pacman  >/dev/null; then pacman -S --noconfirm --needed python curl nfs-utils
    else echo "Unknown package manager - install python3, curl, nfs packages manually."; fi
fi

rm -rf "$DEST"
mkdir -p "$DEST" "$PREFIX/bin"
cp "$SRC/nfs_share.sh" "$DEST/"
cp -r "$SRC/lib" "$DEST/"

for WEB_SRC in "$SRC/../web_ui" "$SRC/web_ui"; do
    if [[ -f "$WEB_SRC/app.py" ]]; then
        mkdir -p "$DEST/web_ui"
        cp -r "$WEB_SRC/app.py" "$WEB_SRC/requirements.txt" "$WEB_SRC/templates" "$DEST/web_ui/"
        find "$DEST" -name __pycache__ -type d -prune -exec rm -rf {} +
        break
    fi
done

chmod 755 "$DEST/nfs_share.sh"
chmod 644 "$DEST"/lib/*.sh
ln -sf "$DEST/nfs_share.sh" "$PREFIX/bin/nfs-share"

echo "Installed: $PREFIX/bin/nfs-share"
echo "Run:  nfs-share      (menu)   |   nfs-share share ~/Documents --internet"
echo "Tip:  nfs-share doctor  checks what is still missing (NFS packages, cloudflared)."
