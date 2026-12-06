# nfshare

Share any folder from the terminal. Pick it, and the server starts itself.

| Reach        | How                                   | Others use                          |
|--------------|---------------------------------------|-------------------------------------|
| LAN (Linux)  | dynamic **NFS export**                | `nfshare connect <ip>` → real mount |
| LAN (any OS) | secret-link **web share**             | browser, or `nfshare connect <url>` |
| Internet     | web share + free **Cloudflare tunnel**| same link works from anywhere       |

> Cloudflare's free quick tunnels carry HTTP only, so NFS stays LAN-side and the
> internet path is the https link. No Cloudflare account needed.

## Install
```bash
sudo apt install ./nfshare_1.0.0_all.deb     # Debian/Ubuntu (deps pulled automatically)
# or any distro:
sudo ./install.sh --deps                      # --prefix DIR, --uninstall also work
```
Build the .deb yourself: `./build-deb.sh`

## Use
```bash
nfshare                                  # interactive menu
nfshare share                            # pick folder in terminal, answer 2 questions
nfshare share ~/Documents --internet     # public https link
nfshare share /srv/pics --rw --nfs --lan # NFS + LAN web link, writable
nfshare list | nfshare stop <id|--all>
nfshare connect <link|ip>                # browse/download/upload, or NFS mount
nfshare get <url>[/]                     # non-interactive download (trailing / = zip)
nfshare selftest | doctor | cleanup
```
Folder picker keys: number = open, Enter/s = select, `..` up, `~` home, `/path` jump, `h` hidden, `n`/`p` page.

## Security notes
- Web/internet access control is the random 96-bit token in the link. Treat the link like a password.
- LAN web links are plain HTTP; internet links are HTTPS via Cloudflare.
- NFS has no passwords: restrict `--clients` to your subnet (default).
  rw NFS maps every client to the folder owner; client root is never server root.
- Symlinks pointing outside the shared folder are hidden and blocked.
- Quick tunnels have no uptime guarantee (Cloudflare terms apply).

## Mapping from the old lab scripts
| Old                | Now                                                         |
|--------------------|-------------------------------------------------------------|
| setup_server.sh    | `lib/nfs.sh` – per-folder dynamic `exportfs`, firewall rules tracked & removed |
| setup_client.sh    | `lib/nfs.sh` `nfs_connect` – list exports, mount under `~/nfshare-mounts` |
| nfs_manager.sh     | `bin/nfshare` menu                                          |
| test_suite.sh      | `nfshare selftest` (same 6 tests, throw-away folders)       |
| cleanup.sh         | `nfshare cleanup` (no longer touches fstab or `rm -rf /srv/nfs`) |



<!-- hello -->