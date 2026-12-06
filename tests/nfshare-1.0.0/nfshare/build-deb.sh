#!/usr/bin/env bash
# Build a .deb so users can:  sudo apt install ./nfshare_<ver>_all.deb
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
command -v dpkg-deb >/dev/null || { echo "dpkg-deb not found (run this on Debian/Ubuntu)"; exit 1; }

VER=$(grep -m1 '^NFSHARE_VERSION=' lib/common.sh | cut -d'"' -f2)
PKG="nfshare_${VER}_all"
OUT=dist; STAGE="$OUT/$PKG"
rm -rf "$STAGE"; mkdir -p "$STAGE/DEBIAN" "$STAGE/usr/lib/nfshare" "$STAGE/usr/bin"

cp -r bin lib "$STAGE/usr/lib/nfshare/"
if [[ -f "../../../web_ui/app.py" ]]; then
    mkdir -p "$STAGE/usr/lib/nfshare/web_ui"
    cp -r "../../../web_ui/app.py" "../../../web_ui/requirements.txt" "../../../web_ui/templates" "$STAGE/usr/lib/nfshare/web_ui/"
fi
find "$STAGE" -name __pycache__ -type d -prune -exec rm -rf {} +
chmod 755 "$STAGE/usr/lib/nfshare/bin/nfshare"
ln -s ../lib/nfshare/bin/nfshare "$STAGE/usr/bin/nfshare"

cat > "$STAGE/DEBIAN/control" <<CTL
Package: nfshare
Version: $VER
Section: net
Priority: optional
Architecture: all
Depends: bash (>= 4.4), python3, curl, coreutils, util-linux
Recommends: nfs-kernel-server, nfs-common, python3-flask
Suggests: ufw
Maintainer: nfshare maintainers <root@localhost>
Description: Share folders from the terminal over LAN (NFS/web) or the internet
 Pick a folder in the terminal and nfshare starts the server dynamically:
 NFS export for the LAN, a secret web link, or a public https link through a
 free Cloudflare quick tunnel. Others browse, download or mount it with the
 same tool.
CTL

chmod 755 "$STAGE/DEBIAN"
dpkg-deb --root-owner-group --build "$STAGE" "$OUT/$PKG.deb" >/dev/null
echo "Built $OUT/$PKG.deb"
echo "Install with:  sudo apt install ./$OUT/$PKG.deb"
