# Real-World Lab Guide: Two Physical Machines (or 2 VMs on Wi-Fi / LAN)

This guide walks you through setting up and demonstrating the Network File System (NFS) between **two separate computers** (e.g. your laptop and a lab desktop, or 2 Virtual Machines bridged on Wi-Fi).

---

## 🖥️ Network Architecture

```
   +------------------------------------+          +------------------------------------+
   |         MACHINE A: SERVER          |          |         MACHINE B: CLIENT          |
   | IP: 192.168.1.50 (Example)         |          | IP: 192.168.1.60 (Example)         |
   | Storage: /srv/nfs/general (rw)     |<========>| Mount: /mnt/nfs/general            |
   |          /srv/nfs/public  (ro)     | TCP:2049 | Mount: /mnt/nfs/public             |
   +------------------------------------+          +------------------------------------+
```

---

## Step 1: Connect Both Machines & Find Server IP

Ensure both machines are connected to the same Wi-Fi router or Ethernet switch.

### On Machine A (Server):
Find your local IP address:
```bash
hostname -I | awk '{print $1}'
```
*(Example output: `192.168.1.50`. Note this IP down as `<SERVER_IP>`.)*

---

## Step 2: Configure Machine A (Server)

On **Machine A**, run the automated server setup script. Supply your local network subnet (or Machine B's exact IP):

```bash
cd /home/rizve/Documents/os-project/nfs
sudo ./scripts/setup_server.sh 192.168.1.0/24
```
*(Tip: If your IP is `192.168.0.x`, use `192.168.0.0/24`. If you just want to allow only Machine B, use `sudo ./scripts/setup_server.sh 192.168.1.60`)*

**Verify server exports are live:**
```bash
showmount -e 127.0.0.1
```
You will see `/srv/nfs/general`, `/srv/nfs/public`, and `/srv/nfs/secure` listed.

---

## Step 3: Configure Machine B (Client) & Mount

On **Machine B** (copy the `nfs` project folder or just `setup_client.sh` to it):

### 1. Test Network Reachability to Server:
```bash
ping -c 3 <SERVER_IP>
showmount -e <SERVER_IP>
```

### 2. Mount the Shared Directories:
```bash
# Mount the collaborative Read-Write share
sudo ./scripts/setup_client.sh <SERVER_IP> /srv/nfs/general /mnt/nfs/general false

# Mount the Read-Only share
sudo ./scripts/setup_client.sh <SERVER_IP> /srv/nfs/public /mnt/nfs/public false
```

### 3. Verify the Active Mounts:
```bash
df -hT | grep nfs
```

---

## Step 4: Live Demonstration for Your Lab Examiner

### Demo 1: Instant Real-Time Cross-Machine File Sharing
1. **On Machine B (Client):** Create a new file in the mounted share:
   ```bash
   echo "Report drafted by Client $(hostname) at $(date)" > /mnt/nfs/general/team_notes.txt
   ```
2. **On Machine A (Server):** Immediately check the physical directory:
   ```bash
   cat /srv/nfs/general/team_notes.txt
   ```
   *Result:* The file written on Machine B appears instantly on Machine A's hard drive!

---

### Demo 2: Read-Only Policy Enforcement
1. **On Machine B (Client):** Try writing to the public read-only directory:
   ```bash
   touch /mnt/nfs/public/hacked.txt
   ```
   *Result:* Blocked by the Linux kernel with:
   `touch: cannot touch '/mnt/nfs/public/hacked.txt': Read-only file system`

---

### Demo 3: Root Squashing Security (Anti-Privilege Escalation)
1. **On Machine B (Client):** Create a file using `sudo` (as root):
   ```bash
   sudo touch /mnt/nfs/general/root_test.txt
   ```
2. **On Machine A (Server):** Check the file's owner:
   ```bash
   ls -l /srv/nfs/general/root_test.txt
   ```
   *Result:* The owner is `nobody:nogroup` (UID `65534`). Client root has been squashed!

---

### Demo 4: Run the Automated 6-Test Suite Across the Network
On **Machine B (Client)**, run the automated verification suite against Machine A:
```bash
sudo ./scripts/test_suite.sh <SERVER_IP>
```
All 6 tests (RPC, RO enforcement, RW data integrity, Root squashing, Concurrency, and 16MB I/O Latency) will run across the Wi-Fi/LAN and print a formatted **A+ Grade Summary**.

---

## Step 5: Teardown & Cleanup

When your lab demonstration is finished:
- **On Machine B (Client):**
  ```bash
  sudo umount /mnt/nfs/general /mnt/nfs/public
  ```
- **On Machine A (Server):**
  ```bash
  sudo ./scripts/cleanup.sh
  ```
