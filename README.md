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
├── scripts/
│   ├── setup_server.sh         # Installs & configures NFS Server with multi-tier exports
│   ├── setup_client.sh         # Installs client utilities & mounts remote NFS shares
│   ├── test_suite.sh           # Automated 6-step verification suite (A+ grading rubric)
│   ├── nfs_manager.sh          # Interactive Menu-Driven Terminal UI for demo/viva
│   └── cleanup.sh              # Safely unmounts and reverts lab configurations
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

### Method 1: Web UI Control Center & File Explorer (Ultimate Demo)

Launch the modern browser dashboard to manage exports, mounts, live file browsing, automated tests, and benchmarks:

```bash
cd /home/rizve/Documents/os-project/nfs
./start_web_ui.sh
```
Open **`http://localhost:5000`** in your browser. Features included:
- **Live Daemons & Exports Monitor**: Real-time status of `nfs-kernel-server` and `rpcbind`.
- **Live File Explorer**: Create, browse, and edit files on remote and local mount paths in real time.
- **One-Click Test Runner**: Run all 6 grading test scenarios and view formatted results.
- **Performance Benchmark**: Live latency (ms) and throughput (MB/s) read/write testing.

---

### Method 2: Interactive Terminal Menu (CLI Presentation / Demo)

The easiest way to run and showcase via terminal is via the interactive manager:

```bash
cd /home/rizve/Documents/os-project/nfs/scripts
./nfs_manager.sh
```

This presents a terminal menu:
```
====================================================================
          OPERATING SYSTEMS LAB: NFS MANAGEMENT CLI                
====================================================================
Select an action:
  1) Setup NFS Server (Install, create shares, configure /etc/exports)
  2) Add a Custom Directory Export to NFS Server
  3) Setup & Mount NFS Client
  4) View Active NFS Status (Exports, Mounts, RPC Services)
  5) Run Automated NFS Test Suite (Grading & Verification)
  6) Run NFS Performance Benchmark
  7) Unmount & Clean Lab Environment
  8) Exit
--------------------------------------------------------------------
```

---

### Method 2: Manual Script Execution (Single Machine Loopback or Multi-VM)

#### Step 1: Configure NFS Server
On the machine acting as the NFS server:
```bash
sudo ./scripts/setup_server.sh 127.0.0.1
# Or for a LAN / VM subnet:
# sudo ./scripts/setup_server.sh 192.168.1.0/24
```
**What this does:**
1. Installs `nfs-kernel-server` and `rpcbind`.
2. Creates tiered directories:
   - `/srv/nfs/public` (Read-only)
   - `/srv/nfs/general` (Read-write collaborative)
   - `/srv/nfs/secure` (Restricted)
3. Configures `/etc/exports` with access control rules.
4. Restarts `nfs-kernel-server` and activates exports via `exportfs -rav`.

#### Step 2: Configure NFS Client & Mount
On the client machine (or localhost for testing):
```bash
# Mount General Collaborative Share
sudo ./scripts/setup_client.sh 127.0.0.1 /srv/nfs/general /mnt/nfs/general false

# Mount Public Read-Only Share
sudo ./scripts/setup_client.sh 127.0.0.1 /srv/nfs/public /mnt/nfs/public false
```

#### Step 3: Run Automated Verification Tests
Run the automated test suite to verify access control, root squashing, data integrity, and latency:
```bash
sudo ./scripts/test_suite.sh 127.0.0.1
```

**Test Suite Verification Checklist:**
- [x] **Test 1**: RPC & Export Discovery (`showmount -e`)
- [x] **Test 2**: Read-Only Policy Enforcement (attempts write, expects permission error)
- [x] **Test 3**: Read-Write Integrity (writes token, reads back, verifies checksum)
- [x] **Test 4**: Root Squashing Security (checks client root mapped to UID 65534 `nobody`)
- [x] **Test 5**: Concurrency Test (5 parallel client processes writing simultaneously)
- [x] **Test 6**: I/O Throughput & Latency (16MB sequential write/read)

#### Step 4: Cleanup
To cleanly unmount and reset test configurations:
```bash
sudo ./scripts/cleanup.sh
```

---

### Method 3: Two Real Physical Machines (or 2 VMs on Wi-Fi / LAN)

For the most realistic demonstration (e.g. between your laptop and another PC, or 2 VirtualBox/VMware virtual machines):

👉 **Detailed Step-by-Step Guide:** [TWO_MACHINE_LAN_GUIDE.md](file:///home/rizve/Documents/os-project/nfs/TWO_MACHINE_LAN_GUIDE.md)

**Quick Summary of Steps:**
1. **On Machine A (Server):** Find your IP (`hostname -I`). Then configure the server for your local Wi-Fi subnet:
   ```bash
   sudo ./scripts/setup_server.sh 192.168.1.0/24
   ```
2. **On Machine B (Client):** Mount the shared folder from Machine A:
   ```bash
   sudo ./scripts/setup_client.sh <SERVER_IP> /srv/nfs/general /mnt/nfs/general false
   ```
3. **Verify:** Create a file on Machine B inside `/mnt/nfs/general/note.txt` and check it instantly appear on Machine A inside `/srv/nfs/general/note.txt`!
4. **Run Verification Test Across LAN:**
   ```bash
   sudo ./scripts/test_suite.sh <SERVER_IP>
   ```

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
