# Network File System (NFS) Lab Project

A complete, production-ready implementation of a **Network File System (NFS)** client-server infrastructure with bash automation, access control policies, security hardening (root squashing), performance tuning, and an automated verification test suite.

Designed specifically for **Operating Systems Lab** curricula.

---

## 📌 Project Objectives & Learning Outcomes

1. **Distributed File Systems**: Understand how remote directories are exported, mounted, and treated as native POSIX filesystems.
2. **Access Control & Permissions**: Implement multi-tier directory sharing with Read-Only (`ro`), Read-Write (`rw`), and subnet filtering (`CIDR` access control).
3. **Security Engineering**: Prevent privilege escalation via **Root Squashing** (`root_squash` mapping client UID 0 to `nobody:nogroup`).
4. **Performance Tuning & Reliability**: Configure network mount buffers (`rsize`, `wsize`), synchronization (`sync`), and recovery mechanisms (`hard,intr`).
5. **Bash Script Automation**: Automate full-lifecycle configuration, health checks, benchmarking, and cleanup.

---

## 📂 Project Architecture & Directory Layout

```
NFS/
├── config/
│   └── exports.template        # Reference /etc/exports template with detailed option documentation
├── dist/
│   ├── nfs-share_1.0.0_all.deb # Prebuilt Debian/Ubuntu package for nfs-share
│   └── nfs-share-1.0.0.tar.gz  # Portable nfs-share source & installer archive
├── scripts/
│   ├── nfs_share.sh            # Unified CLI & interactive TUI (installs as `nfs-share`)
│   ├── lib/
│   │   ├── helpers.sh          # Shared logging, privilege, package, network & PID utilities
│   │   ├── nfs_engine.sh       # Dynamic NFS server, client mounting, UFW & LAN scanner
│   │   ├── web_tunnel.sh       # Token-protected Flask web share & Cloudflare Quick Tunnel
│   │   ├── share_manager.sh    # Per-share lifecycle & state management
│   │   ├── tui_browser.sh      # Terminal folder picker & remote curl web browser
│   │   └── test_suite.sh       # Automated 6-step verification self-test
│   ├── install.sh              # Multi-distro installer
│   └── build-deb.sh            # Builds .deb and .tar.gz packages into dist/
├── web_ui/
│   ├── app.py                  # Token-protected nfs-share Flask HTTP file server & Web Explorer
│   └── templates/index.html    # Browser dashboard & file explorer UI
├── demo/
│   ├── docker-compose.yml      # Multi-node simulation (1 Server + 2 Clients on virtual subnet)
│   └── run_docker_demo.sh      # One-click automated container test
└── README.md                   # Complete lab report and documentation
```

---

## 🧠 Core Operating System Concepts

### 1. How NFS Works
NFS is a client/server application that lets a computer user view and optionally store and update files on a remote computer as though they were in the user's own computer.
- **RPC (Remote Procedure Call)**: NFS relies on RPC to facilitate communication between client and server.
- **rpcbind**: Maps RPC program numbers to IP/port numbers (default: port 111).
- **nfsd**: The kernel module daemon that services NFS requests (port 2049).
- **mountd**: Handles the initial mount requests from clients.

### 2. Export Configuration Options (`/etc/exports`)

| Option | Function | Why It Matters for OS Lab |
| :--- | :--- | :--- |
| `ro` | Read-only | Clients can only read; writes return `Read-only file system` error. |
| `rw` | Read-write | Allows clients to create, modify, and delete files. |
| `sync` | Synchronous writes | Changes committed to disk before replying. Safe against server crashes. |
| `async` | Asynchronous writes | Reply sent before disk write. High speed, but risks file corruption. |
| `root_squash` | UID 0 mapped to anonymous | Security measure: prevents client root from having root privileges on server. |
| `no_root_squash`| Keeps UID 0 | Remote root has local root access (use only in trusted environments). |
| `no_subtree_check`| Disables subtree check | Eliminates overhead when subfiles are renamed; improves throughput. |

### 3. Recommended Client Mount Options

```bash
mount -t nfs -o rw,sync,hard,intr,rsize=8192,wsize=8192,timeo=600 <server_ip>:<share> <mount_point>
```
- **`hard`**: If the NFS server becomes unreachable, client processes accessing the share sleep and retry indefinitely until server recovers (prevents application data loss).
- **`intr`**: Allows user interrupts (e.g. `Ctrl+C`) to kill processes blocked on an unresponsive NFS mount.
- **`rsize` / `wsize`**: Maximum chunk size for read/write requests (8KB - 64KB optimizes network frame efficiency).
- **`_netdev`** (in `/etc/fstab`): Tells the OS to delay mounting during boot until network interfaces are up.

---

## 🚀 Quick Start Guide

### Method 1: Interactive Terminal Menu (`nfs-share`)

Launch the unified interactive menu (or install system-wide via `sudo apt install ./dist/nfs-share_1.0.0_all.deb`):

```bash
./scripts/nfs_share.sh
```

```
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

---

### Method 2: Direct CLI Commands (LAN NFS, Web Link, or Internet Tunnel)

#### Share a folder
```bash
./scripts/nfs_share.sh share ~/Documents --internet       # Public HTTPS link via Cloudflare tunnel
./scripts/nfs_share.sh share ~/Downloads --rw --nfs --lan # LAN NFS export + LAN Web UI link
```

#### Connect from another machine (or mount directly)
```bash
# Interactive LAN scan / mount or web link browser
./scripts/nfs_share.sh connect <SERVER_IP_OR_LINK>

# Or non-interactive direct NFS mount
sudo ./scripts/nfs_share.sh mount <SERVER_IP> /home/user/Downloads /mnt/nfs/downloads
```

#### Run Automated 6-Step Self-Test
```bash
sudo ./scripts/nfs_share.sh test
```

**Test Suite Verification Checklist:**
- [x] **Test 1**: Dynamic Export Registration & RPC Mount
- [x] **Test 2**: Read-Only Policy Enforcement (attempts write, expects permission error)
- [x] **Test 3**: Read-Write Integrity (writes token, reads back, verifies byte-for-byte)
- [x] **Test 4**: Root Squashing Security (verifies client root is never server root)
- [x] **Test 5**: Concurrency Test (5 parallel client processes writing simultaneously)
- [x] **Test 6**: I/O Throughput & Latency (16MB sequential write/read)

#### Stop & Cleanup
```bash
./scripts/nfs_share.sh cleanup
```

---

### Method 3: Two Real Physical Machines (or 2 VMs on Wi-Fi / LAN)

For a real two-machine LAN demonstration:

1. **On Machine A (Server):** Share any folder over LAN NFS (and/or Web):
   ```bash
   ./scripts/nfs_share.sh share ~/Downloads --rw --nfs --lan
   ```
2. **On Machine B (Client):** Scan the LAN or connect to Machine A's IP:
   ```bash
   ./scripts/nfs_share.sh connect <SERVER_IP>
   ```
   Pick the folder from the menu — it mounts under `~/nfs-share-mounts/` automatically!

---

### Method 4: Multi-Node Docker Simulation (Instant Demo on 1 Laptop)

If you need to demonstrate a multi-machine network (1 Server and 2 Clients) without setting up multiple virtual machines:

```bash
cd /home/rizve/Documents/os-project/nfs/demo
./run_docker_demo.sh
```
This launches 3 containers on a dedicated bridge network (`172.28.0.0/16`), automatically mounts shares between nodes, and demonstrates concurrent multi-client file updates.

---

## 🧪 Viva Voce / Lab Evaluation Q&A

**Q1: What is the difference between NFSv3 and NFSv4?**
- *Answer*: NFSv3 is stateless, requires multiple auxiliary daemons (`lockd`, `mountd`, `statd`) across dynamic ports, and relies heavily on RPC/portmapper. NFSv4 is stateful, integrates file locking and mount operations into a single daemon, uses only TCP port 2049, supports strong security (Kerberos), and has built-in pseudo-filesystems.

**Q2: What is "Root Squashing" and why is it crucial for NFS security?**
- *Answer*: When a client with root privileges (`UID 0`) accesses an NFS share, root squashing maps `UID 0` to the unprivileged user `nobody` (`UID 65534`). Without root squashing (`no_root_squash`), a compromised client could modify system binaries or read protected files on the server with root privileges.

**Q3: What happens if an NFS server crashes when a client mounts with `hard` vs `soft`?**
- *Answer*: With `hard`, client I/O requests retry indefinitely until the server recovers. Applications freeze until the server is back, but no data is corrupted. With `soft`, after a timeout (`timeo`), the client reports an I/O error to the calling program, which may cause data loss or application crashes.

**Q4: Why is `sync` preferred over `async` in production file systems?**
- *Answer*: `sync` enforces that the server commits data to physical storage before acknowledging the client's RPC request. If power fails or the server crashes, the client knows exactly what data was saved. `async` replies immediately while data is still in RAM cache, leading to severe file corruption if a crash occurs.
