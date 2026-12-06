#!/usr/bin/env bash
# nfshare installer:  sudo ./install.sh [--prefix /usr/local] [--deps] | --uninstall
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
DEST="$PREFIX/lib/nfshare"

if [[ $ACTION == uninstall ]]; then
    rm -rf "$DEST" "$PREFIX/bin/nfshare"
    echo "nfshare removed. (Per-user data in ~/.local/state/nfshare left untouched.)"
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
cp -r "$SRC/bin" "$SRC/lib" "$DEST/"
if [[ -f "$SRC/../../../web_ui/app.py" ]]; then
    mkdir -p "$DEST/web_ui"
    cp -r "$SRC/../../../web_ui/app.py" "$SRC/../../../web_ui/requirements.txt" "$SRC/../../../web_ui/templates" "$DEST/web_ui/"
    find "$DEST" -name __pycache__ -type d -prune -exec rm -rf {} +
fi
chmod 755 "$DEST/bin/nfshare"
chmod 644 "$DEST"/lib/*.sh
ln -sf "$DEST/bin/nfshare" "$PREFIX/bin/nfshare"

echo "Installed: $PREFIX/bin/nfshare"
echo "Run:  nfshare        (menu)   |   nfshare share ~/Documents --internet"
echo "Tip:  nfshare doctor  checks what is still missing (NFS packages, cloudflared)."
