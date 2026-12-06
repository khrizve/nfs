# nfs-share

Share any folder from the terminal. Pick a folder and the server starts dynamically.

| Reach        | How                                    | Others use                                      |
|--------------|----------------------------------------|-------------------------------------------------|
| LAN (Linux)  | dynamic **NFS export**                 | `nfs-share connect <ip>` → real mount           |
| LAN (any OS) | secret-link **web share**              | browser, or `nfs-share connect <url>`           |
| Internet     | web share + free **Cloudflare tunnel** | same HTTPS link works from anywhere             |

> Cloudflare's free quick tunnels carry HTTP only, so NFS stays LAN-side and the internet path uses the HTTPS link. No Cloudflare account needed.

## Install
```bash
sudo apt install ./dist/nfs-share_1.0.0_all.deb   # Debian/Ubuntu (installs `nfs-share`)
# or any distro:
sudo ./scripts/install.sh --deps                # --prefix DIR, --uninstall also work
```
Build the `.deb` and `.tar.gz` into `dist/` yourself: `./scripts/build-deb.sh`
Run directly from the repo without installing: `./scripts/nfs_share.sh`

## Usage
```bash
nfs-share                                          # interactive menu
nfs-share share                                    # pick folder in terminal, answer 2 questions
nfs-share share ~/Documents --internet             # public HTTPS link
nfs-share share /srv/pics --rw --nfs --lan         # NFS + LAN web link, writable
nfs-share list | nfs-share stop <id|--all>
nfs-share connect <link|ip>                        # browse/download/upload, or NFS mount
nfs-share get <url>[/]                             # non-interactive download (trailing / = zip)
nfs-share mount <ip> [remote] [local] [--fstab]    # non-interactive direct NFS mount
nfs-share test                                     # 6-check localhost NFS self-test
nfs-share doctor | cleanup [--purge]
```
Folder picker keys: number = open, Enter/s = select, `..` up, `~` home, `/path` jump, `h` hidden, `n`/`p` page.

## Architecture (`scripts/`)
| File | Responsibility |
|------|----------------|
| `nfs_share.sh` | Main CLI dispatcher & interactive TUI menu |
| `lib/helpers.sh` | Logging, `sudo` privilege helpers, multi-distro package installer, LAN IP/CIDR & background PID utilities |
| `lib/nfs_engine.sh` | Dynamic `exportfs -o` shares, interactive & direct client mounts, `ufw` port tracking, LAN port-2049 scanner |
| `lib/web_tunnel.sh` | Launches `web_ui/app.py` in token-protected mode (`--lan`) + `cloudflared` quick tunnels (`--internet`) |
| `lib/share_manager.sh` | Tracks per-share state (`~/.local/state/nfs-share/shares/*.env`), status checks, and clean rollback/teardown |
| `lib/tui_browser.sh` | Interactive terminal folder picker + `curl`-based remote web share browser/downloader/uploader |
| `lib/test_suite.sh` | Automated 6-test NFS verification self-test (`127.0.0.1` dynamic shares) |
