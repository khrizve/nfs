# nfs-share: Network File System (NFS) Lab Project

`nfs-share` is a complete NFS lab implementation that combines a Bash CLI/TUI, dynamic NFS exports, token-protected web shares, a Flask file-explorer Web UI, Cloudflare Quick Tunnels, a multi-node Docker demo, and an automated NFS verification suite.

It is designed for **Operating Systems Lab** curricula and for quickly sharing a folder between machines on a LAN or over the internet.

---

## What It Does

| Reach | Mechanism | How others connect |
| :--- | :--- | :--- |
| LAN, Linux | Dynamic **NFS export** | `nfs-share connect <server-ip>` or a normal `mount -t nfs` |
| LAN, any OS | Secret-link **Flask web share** | Browser, `curl`, or `nfs-share connect <url>` |
| Internet | Web share exposed through a free **Cloudflare Quick Tunnel** | The same HTTPS link from anywhere |

NFS is kept on the LAN because Cloudflare's free quick tunnels expose HTTP(S), not arbitrary TCP protocols. No Cloudflare account is required.

---

## Project Objectives & Learning Outcomes

1. **Distributed File Systems**: Understand how remote directories are exported, mounted, and accessed as native POSIX filesystems through the VFS, RPC, and XDR layers.
2. **Access Control**: Implement read-only (`ro`), read-write (`rw`), and subnet filtering (`--clients CIDR`) policies.
3. **Security Engineering**: Prevent privilege escalation by mapping client root away from server root using `root_squash` and `all_squash`, and protect web shares with secret URL tokens.
4. **Performance & Reliability**: Use synchronous writes, tuned read/write buffer sizes, and `hard` mounts with automatic NFSv4/NFSv3 fallback.
5. **Automation**: Drive the full lifecycle from a Bash CLI/TUI, a Flask Web UI, an installer, Debian packaging, and an automated 6-test verification suite.
6. **Multi-Node Simulation**: Demonstrate a 1-server, 2-client NFS network with Docker Compose on a single machine.

---

## Project Architecture & Directory Layout

```text
nfs/
├── dist/
│   ├── nfs-share_1.0.0_all.deb     # Prebuilt Debian/Ubuntu package
│   └── nfs-share-1.0.0.tar.gz      # Portable source & installer archive
├── scripts/
│   ├── nfs_share.sh                # Unified CLI & interactive TUI (installs as `nfs-share`)
│   ├── lib/
│   │   ├── helpers.sh              # Logging, privilege, package, network & PID utilities
│   │   ├── nfs_engine.sh           # Dynamic exports, client mounts, UFW & LAN scanner
│   │   ├── web_tunnel.sh           # Flask web share & Cloudflare Quick Tunnel
│   │   ├── share_manager.sh        # Per-share lifecycle & state management
│   │   ├── tui_browser.sh          # Terminal folder picker & remote curl web browser
│   │   └── test_suite.sh           # Automated 6-test localhost NFS self-test
│   ├── install.sh                  # Multi-distro installer
│   ├── build-deb.sh                # Builds .deb and .tar.gz packages into dist/
│   └── README.md                   # Developer/CLI reference for nfs-share
├── web_ui/
│   ├── app.py                      # Flask file explorer & NFS dashboard / share server
│   ├── requirements.txt            # Python dependency (Flask)
│   └── templates/index.html        # Browser dashboard & file explorer UI
├── demo/
│   ├── docker-compose.yml          # 1 server + 2 clients on 172.28.0.0/16
│   └── run_docker_demo.sh          # One-click multi-node demonstration
├── LAB_REPORT.md                   # Operating Systems Lab report
├── TWO_MACHINE_LAN_GUIDE.md        # Two physical machines / two VM walkthrough
└── README.md                       # This file
```

---

## Core Operating System Concepts

### 1. How NFS Works

NFS is a client/server application that lets a user view and modify files on a remote computer as though they were local.

- **RPC (Remote Procedure Call)**: NFS operations are encoded as RPC requests, with XDR providing machine-independent data representation.
- **rpcbind (port 111)**: Maps RPC program numbers to network addresses/ports.
- **nfsd (port 2049)**: Kernel daemon that services NFS requests.
- **mountd**: Handles initial mount requests and checks export permissions.
- **lockd / statd**: Provide file locking and crash-recovery support for NFSv3.

### 2. Dynamic Export Management

`nfs-share` does not require a permanent `/etc/exports` entry. When a share is started with `--nfs`, the tool:

1. Ensures `rpcbind` and the NFS server are available.
2. Reads the shared folder's owner UID/GID.
3. Registers the export on the fly with `exportfs -o`.
4. Opens the required UFW ports (`2049` and `111`) for the allowed clients, if UFW is active.
5. Removes the export and closes its firewall rules when the share is stopped.

```bash
./scripts/nfs_share.sh share ~/Downloads --rw --nfs --clients 192.168.1.0/24
```

### 3. Export Options Used by NFS

| Option | Function | Relevance |
| :--- | :--- | :--- |
| `ro` | Read-only | Clients can read; writes fail with `Read-only file system`. |
| `rw` | Read-write | Clients can create, modify, and delete files. |
| `sync` | Synchronous writes | The server commits data before acknowledging the request. |
| `async` | Asynchronous writes | Faster, but risks data loss or corruption after a crash. |
| `root_squash` | Maps client UID 0 to anonymous | Prevents client root from acting as server root. |
| `all_squash` | Maps every client UID/GID to an anonymous identity | Used by `nfs-share` for trusted-folder sharing. |
| `no_root_squash` | Keeps client UID 0 | Only suitable for trusted lab/demo environments. |
| `no_subtree_check` | Disables subtree checking | Avoids overhead when files inside an exported tree are renamed. |
| `anonuid` / `anongid` | Set the anonymous UID/GID | Controls the identity used with `root_squash` or `all_squash`. |

### 4. Actual Export & Identity Policy

`nfs-share` generates export options based on the folder owner and mode. The core logic is in `scripts/lib/nfs_engine.sh`.

| Folder owner | Mode | Generated identity options | Effect |
| :--- | :--- | :--- | :--- |
| `root` | `ro` | `root_squash` | Client root is mapped to `nobody`; normal reads still work. |
| `root` | `rw` | `all_squash,anonuid=65534,anongid=65534` | All clients act as `nobody:nogroup`; the folder must be world-writable for writes. |
| Non-root user | `ro` or `rw` | `all_squash,anonuid=<owner-uid>,anongid=<owner-gid>` | All remote clients act as the folder owner. |

The user-owned-folder mapping makes shares inside `700` home directories usable without changing permissions. It is convenient for trusted single-user sharing, but it is **not identity-preserving multi-user NFS**. NFS also has no password authentication, so restrict access with `--clients` whenever possible.

> The Docker demo uses `no_root_squash` for teaching convenience. The normal `nfs-share` export path applies the squashing policy above.

### 5. Client Mount Options

Interactive mounts created by `nfs-share connect` use:

```text
hard,nosuid,nodev,timeo=600
```

Non-interactive mounts created by `nfs-share mount` use:

```text
rw,sync,hard,nosuid,nodev,rsize=8192,wsize=8192,timeo=600
```

When `--fstab` is requested, the persistent entry adds `_netdev,nofail`. The mount helper first tries the system's default NFS version and falls back to NFSv3 if necessary.

- **`hard`**: I/O retries indefinitely if the server disappears, preventing silent application data loss.
- **`timeo=600`**: Sets a 60-second retransmission timeout (600 deciseconds).
- **`rsize` / `wsize`**: Set the read/write request size to 8 KB for predictable network behavior.
- **`nosuid` / `nodev`**: Prevent setuid binaries and device nodes on the share from affecting the client.
- **`_netdev`**: Delays boot-time mounting until networking is available.
- **`nofail`**: Allows boot to continue if the NFS server is unavailable.

### 6. Web Share Security

- `--lan` starts Flask bound to `0.0.0.0` and produces a link such as `http://<lan-ip>:<port>/<token>/`.
- `--internet` starts Flask bound to `127.0.0.1` and launches `cloudflared`, producing `https://<random>.trycloudflare.com/<token>/`.
- The random token is part of the URL and acts as the password. Requests without it are rejected.
- The token is redacted from web server logs.
- Read-only web shares reject uploads and file-modifying API calls; `--rw` is required for writes.
- LAN web links use plain HTTP. Use the Cloudflare tunnel when you need HTTPS.

---

## Installation

### Debian / Ubuntu package

```bash
sudo apt install ./dist/nfs-share_1.0.0_all.deb
nfs-share --version
```

### Any supported distribution

```bash
sudo ./scripts/install.sh --deps
```

`--deps` installs Python 3, `curl`, `rpcbind`, and the NFS server/client packages using `apt`, `dnf`, `yum`, or `pacman`. Use `--prefix DIR` to choose an install prefix or `--uninstall` to remove the tool.

### Run directly from the repository

```bash
./scripts/nfs_share.sh
```

### Check or install missing dependencies

```bash
nfs-share doctor
```

The doctor checks Python/Flask, `curl`, the NFS server/client, `cloudflared`, UFW, and the detected LAN address. It can install missing pieces when prompted.

### Build the packages

```bash
./scripts/build-deb.sh
```

This creates `dist/nfs-share_1.0.0_all.deb` and `dist/nfs-share-1.0.0.tar.gz` (requires `dpkg-deb`).

---

## Quick Start Guide

### Method 1: Interactive Terminal Menu

```bash
./scripts/nfs_share.sh
```

```text
=====================================================
   nfs-share 1.0.0  -  LAN (NFS/Web) & Internet Sharing
=====================================================
  1) Share a folder (NFS / LAN web / Cloudflare tunnel)
  2) Active shares (links & details)
  3) Stop a share
  4) Connect to a share (web link / LAN NFS server)
  5) Mounted shares / unmount
  6) Self-test NFS on this machine
  7) Doctor (check / install dependencies)
  8) Cleanup (stop all, unmount)
  q) Quit
```

### Method 2: Direct CLI Commands

#### Share a folder

```bash
# Public HTTPS link via a Cloudflare Quick Tunnel
./scripts/nfs_share.sh share ~/Documents --internet

# LAN NFS export plus a LAN web link, writable
./scripts/nfs_share.sh share ~/Downloads --rw --nfs --lan

# Everything: NFS + LAN web + internet tunnel
./scripts/nfs_share.sh share /srv/photos --rw --all
```

#### Share options

| Option | Meaning |
| :--- | :--- |
| `--ro` | Read-only (default) |
| `--rw` | Read and write |
| `--nfs` | Create a LAN NFS export |
| `--lan`, `--web` | Create a secret-token LAN web link |
| `--internet`, `--tunnel` | Create a public HTTPS link through Cloudflare |
| `--all` | Enable NFS, LAN web, and internet |
| `--clients CIDR` | Allowed LAN clients (default: detected local subnet, or `*` if detection fails) |
| `--port N` | Web server port (default: first free port from 8080) |
| `-y`, `--yes` | Skip interactive prompts |

When no share target is specified and the terminal is interactive, `nfs-share` opens a folder picker. Supported picker keys include numbers to open folders, `Enter`/`s` to select, `..` to go up, `~` for home, `/path` to jump, `h` for hidden files, and `n`/`p` to page.

#### Manage shares

```bash
./scripts/nfs_share.sh list
./scripts/nfs_share.sh stop <SHARE_ID>
./scripts/nfs_share.sh stop --all
```

#### Connect from another machine

```bash
# Browse a web share link, or scan/mount a LAN NFS server interactively
./scripts/nfs_share.sh connect <SERVER_IP_OR_LINK>

# Download a single file, or a whole folder as a ZIP when the URL ends with /
./scripts/nfs_share.sh get <URL> [DEST_DIR]

# Non-interactive NFS mount
sudo ./scripts/nfs_share.sh mount <SERVER_IP> /srv/nfs/general /mnt/nfs/general --fstab

# Unmount all nfs-share-managed mounts
./scripts/nfs_share.sh unmount --all
```

Interactive client mounts are placed under `~/nfs-share-mounts/`. Downloads default to `~/Downloads/nfs-share/`. Per-share state, PID files, and logs live under `~/.local/state/nfs-share/`.

#### Run the automated self-test

```bash
sudo ./scripts/nfs_share.sh test
```

#### Stop and clean up

```bash
./scripts/nfs_share.sh cleanup
# Also remove state, logs, and the downloaded cloudflared binary
./scripts/nfs_share.sh cleanup --purge
```

### Method 3: Two Physical Machines or Two VMs

On **Machine A (server)**:

```bash
./scripts/nfs_share.sh share ~/Downloads --rw --nfs --lan
```

On **Machine B (client)**:

```bash
./scripts/nfs_share.sh connect <SERVER_IP>
```

Select the exported folder from the menu. It is mounted automatically under `~/nfs-share-mounts/`.

See [TWO_MACHINE_LAN_GUIDE.md](TWO_MACHINE_LAN_GUIDE.md) for the full walkthrough.

### Method 4: Multi-Node Docker Simulation

Run a 1-server, 2-client NFS network on a single laptop:

```bash
cd demo
./run_docker_demo.sh
```

The demo:

- Creates a dedicated bridge network on `172.28.0.0/16`.
- Starts the server at `172.28.0.10` and clients at `172.28.0.20` and `172.28.0.30`.
- Creates `demo/server_data/public` and `demo/server_data/general`.
- Exports `public` read-only and `general` read-write.
- Mounts the shares on Client 1, writes a message from Client 1, then reads it from Client 2.
- Uses `no_root_squash` inside the containers for demo convenience.

Stop the demo when finished:

```bash
docker compose down
```

---

## Automated 6-Test Verification Suite

`sudo ./scripts/nfs_share.sh test` creates temporary read-only and read-write folders, exports them dynamically on `127.0.0.1`, mounts them over NFS, runs six checks, and cleans up automatically.

| Test | What it verifies |
| :--- | :--- |
| **Test 1** | Dynamic export registration and RPC mount |
| **Test 2** | Read-only policy enforcement (write must be denied) |
| **Test 3** | Read-write data integrity (write and read back byte-for-byte) |
| **Test 4** | Root squashing (client root must never become server root) |
| **Test 5** | Concurrency (5 parallel writers create 5 files successfully) |
| **Test 6** | Throughput and latency (16 MB sequential write and read with `dd`) |

The test requires root privileges and the NFS server/client packages. It does not use or modify permanent exports.

---

## Flask Web UI

The Web UI is used in two ways:

1. **Token-protected share mode**: started automatically by `nfs-share share --lan` or `--internet`.
2. **Standalone NFS dashboard**: run `web_ui/app.py` directly for a lab-style management interface.

```bash
python3 -m venv venv
./venv/bin/pip install -r web_ui/requirements.txt
./venv/bin/python web_ui/app.py
```

Then open `http://localhost:5000`.

The dashboard and share UI provide:

- NFS service status, active exports, current mounts, and disk usage.
- A Drive-style file explorer with search, file preview/read, upload, download, folder ZIP download, create folder, rename, and delete.
- Mount and unmount controls.
- Self-test and benchmark actions.
- Secret-token routing and token redaction in logs when running in share mode.

Run the standalone Web UI as root (or configure passwordless `sudo`) so that mount/unmount, test-suite, and benchmark actions can run; the app uses `sudo -n` when it is not already root.

---

## Viva Voce / Lab Evaluation Q&A

**Q1: What is the difference between NFSv3 and NFSv4?**

- **Answer**: NFSv3 is stateless, relies on separate RPC services (`mountd`, `lockd`, `statd`) across multiple ports, and depends heavily on `rpcbind`. NFSv4 is stateful, integrates mounting and locking into the protocol, uses TCP port 2049, supports pseudo-filesystems and stronger security such as Kerberos, and is easier to firewall.

**Q2: What is "root squashing" and why is it important?**

- **Answer**: Root squashing prevents a client's `root` user (`UID 0`) from acting as `root` on the server. With `root_squash`, UID 0 is mapped to `nobody` (`UID 65534`). Without it (`no_root_squash`), a compromised client could modify server files as root. In this project, user-owned shared folders use `all_squash` to map clients to the folder owner, while root-owned read-only folders use `root_squash` and root-owned read-write folders use `all_squash` to `nobody:nogroup`. In every case, client UID 0 never becomes server root. The Docker demo intentionally uses `no_root_squash` for convenience.

**Q3: What happens if an NFS server crashes when a client uses `hard` versus `soft` mounts?**

- **Answer**: With `hard`, client I/O retries indefinitely until the server recovers. Applications may hang, but no data is silently discarded. With `soft`, the client returns an I/O error after its timeout, which can cause application failure or data loss. This project uses `hard` mounts for reliability.

**Q4: Why is `sync` preferred over `async` in production file systems?**

- **Answer**: `sync` requires the server to commit data to stable storage before acknowledging the client, so a crash cannot erase an acknowledged write. `async` acknowledges before the data reaches disk, improving throughput at the cost of possible corruption or data loss after a crash.

**Q5: How are web shares protected?**

- **Answer**: Every web share is served under a random secret token in the URL path; requests without the token are rejected. The token is stripped before routing and redacted from logs. Read-only shares block writes and uploads, and internet shares use HTTPS through Cloudflare. Anyone who has the full link can access the share, so the link must be treated as a password.

---

## Troubleshooting

- Run `nfs-share doctor` first to check dependencies, Flask, NFS services, Cloudflare, and firewall status.
- If `showmount -e <server-ip>` fails, verify that the server is running, the client is in the allowed CIDR, and TCP/UDP ports `111` and `2049` are reachable.
- If a root-owned folder cannot be written through NFS, make it world-writable or share a user-owned folder instead; clients are mapped to `nobody`.
- Cloudflare Quick Tunnels require outbound internet access. If tunnel startup fails, move away any existing `~/.cloudflared/config.yml` that may interfere with quick tunnels.
- `nfs-share cleanup --purge` stops all shares, unmounts managed NFS mounts, and removes local state, logs, and the downloaded `cloudflared` binary.

---

## Additional Documentation

- [LAB_REPORT.md](LAB_REPORT.md) — full Operating Systems Lab report.
- [TWO_MACHINE_LAN_GUIDE.md](TWO_MACHINE_LAN_GUIDE.md) — two-machine LAN demonstration guide.
- [scripts/README.md](scripts/README.md) — CLI/developer reference for the `nfs-share` scripts.
