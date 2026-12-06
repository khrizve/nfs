#!/usr/bin/env bash
# Build nfs-share_<ver>_all.deb and nfs-share-<ver>.tar.gz into dist/
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
command -v dpkg-deb >/dev/null || { echo "dpkg-deb not found (run this on Debian/Ubuntu)"; exit 1; }

VER=$(grep -m1 '^NFS_SHARE_VERSION=' lib/helpers.sh | cut -d'"' -f2)
PKG="nfs-share_${VER}_all"
if [[ -d "../web_ui" || -d "../.git" ]]; then
    OUT="../dist"
else
    OUT="dist"
fi
mkdir -p "$OUT"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT

DEB_STAGE="$STAGE/$PKG"
TAR_STAGE="$STAGE/tar/nfs-share"
mkdir -p "$DEB_STAGE/DEBIAN" "$DEB_STAGE/usr/lib/nfs-share" "$DEB_STAGE/usr/bin"
mkdir -p "$TAR_STAGE"

cp nfs_share.sh "$DEB_STAGE/usr/lib/nfs-share/"
cp -r lib "$DEB_STAGE/usr/lib/nfs-share/"
cp -r nfs_share.sh lib install.sh build-deb.sh README.md "$TAR_STAGE/"

for WEB_SRC in "../web_ui" "./web_ui"; do
    if [[ -f "$WEB_SRC/app.py" ]]; then
        mkdir -p "$DEB_STAGE/usr/lib/nfs-share/web_ui" "$TAR_STAGE/web_ui"
        cp -r "$WEB_SRC/app.py" "$WEB_SRC/requirements.txt" "$WEB_SRC/templates" "$DEB_STAGE/usr/lib/nfs-share/web_ui/"
        cp -r "$WEB_SRC/app.py" "$WEB_SRC/requirements.txt" "$WEB_SRC/templates" "$TAR_STAGE/web_ui/"
        break
    fi
done

find "$STAGE" -name __pycache__ -type d -prune -exec rm -rf {} +
chmod 755 "$DEB_STAGE/usr/lib/nfs-share/nfs_share.sh" "$TAR_STAGE/nfs_share.sh" "$TAR_STAGE/install.sh" "$TAR_STAGE/build-deb.sh"
chmod 644 "$DEB_STAGE"/usr/lib/nfs-share/lib/*.sh "$TAR_STAGE"/lib/*.sh
ln -s ../lib/nfs-share/nfs_share.sh "$DEB_STAGE/usr/bin/nfs-share"

cat > "$DEB_STAGE/DEBIAN/control" <<CTL
Package: nfs-share
Version: $VER
Section: net
Priority: optional
Architecture: all
Depends: bash (>= 4.4), python3, curl, coreutils, util-linux
Recommends: nfs-kernel-server, nfs-common, python3-flask
Suggests: ufw
Maintainer: nfs-share maintainers <root@localhost>
Description: Share folders from the terminal over LAN (NFS/web) or the internet
 Pick a folder in the terminal and nfs-share starts the server dynamically:
 NFS export for the LAN, a secret web link, or a public https link through a
 free Cloudflare quick tunnel. Others browse, download or mount it with the
 same tool.
CTL

chmod 755 "$DEB_STAGE/DEBIAN"
dpkg-deb --root-owner-group --build "$DEB_STAGE" "$OUT/$PKG.deb" >/dev/null
tar -C "$STAGE/tar" --owner=0 --group=0 -czf "$OUT/nfs-share-${VER}.tar.gz" nfs-share

OUT_ABS=$(cd "$OUT" && pwd)
echo "Built $OUT_ABS/$PKG.deb"
echo "Built $OUT_ABS/nfs-share-${VER}.tar.gz"
echo "Install with:  sudo apt install $OUT_ABS/$PKG.deb"
