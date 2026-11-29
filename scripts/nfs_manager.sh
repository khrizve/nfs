#!/usr/bin/env bash
# ==============================================================================
# Script Name: nfs_manager.sh
# Purpose    : Interactive Terminal UI Menu to manage, mount, and test NFS shares.
# OS Lab     : Network File System (NFS) Implementation
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Color Definitions
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
MAGENTA='\033[0;35m'
BOLD='\033[1m'
NC='\033[0m'

header() {
    clear
    echo -e "${CYAN}====================================================================${NC}"
    echo -e "${BOLD}${CYAN}          OPERATING SYSTEMS LAB: NFS MANAGEMENT CLI                ${NC}"
    echo -e "${CYAN}====================================================================${NC}"
    echo -e "User: ${USER} | Host: $(hostname) | Date: $(date '+%Y-%m-%d %H:%M:%S')"
    echo -e "${CYAN}--------------------------------------------------------------------${NC}"
}

pause() {
    echo ""
    read -rp "Press [Enter] to return to the menu..."
}

menu() {
    header
    echo -e "${BOLD}Select an action:${NC}"
    echo -e "  ${GREEN}1)${NC} Setup NFS Server (Install, create shares, configure /etc/exports)"
    echo -e "  ${GREEN}2)${NC} Add a Custom Directory Export to NFS Server"
    echo -e "  ${GREEN}3)${NC} Setup & Mount NFS Client"
    echo -e "  ${GREEN}4)${NC} View Active NFS Status (Exports, Mounts, RPC Services)"
    echo -e "  ${GREEN}5)${NC} Run Automated NFS Test Suite (Grading & Verification)"
    echo -e "  ${GREEN}6)${NC} Run NFS Performance Benchmark"
    echo -e "  ${YELLOW}7)${NC} Unmount & Clean Lab Environment"
    echo -e "  ${RED}8)${NC} Exit"
    echo -e "${CYAN}--------------------------------------------------------------------${NC}"
    echo -n "Enter your choice [1-8]: "
}

opt_setup_server() {
    header
    echo -e "${BOLD}NFS Server Setup Wizard${NC}\n"
    read -rp "Enter allowed client IP or Subnet (default: 127.0.0.1 for local test): " client_target
    client_target="${client_target:-127.0.0.1}"
    
    sudo "${SCRIPT_DIR}/setup_server.sh" "${client_target}"
    pause
}

opt_add_custom_export() {
    header
    echo -e "${BOLD}Add Custom NFS Export${NC}\n"
    read -rp "Enter directory path to share (e.g. /srv/nfs/mydata): " dir_path
    if [[ -z "$dir_path" ]]; then
        echo -e "${RED}Directory path cannot be empty.${NC}"
        pause
        return
    fi
    read -rp "Enter allowed client IP/Subnet (e.g. 192.168.1.0/24 or *): " client_ip
    client_ip="${client_ip:-*}"

    echo "Select permissions:"
    echo "  1) Read-Only (ro)"
    echo "  2) Read-Write (rw)"
    read -rp "Choice [1-2] (default: 2): " perm_choice
    local perm="rw"
    [[ "$perm_choice" == "1" ]] && perm="ro"

    sudo mkdir -p "$dir_path"
    sudo chmod 777 "$dir_path"

    local export_line="${dir_path}    ${client_ip}(${perm},sync,no_subtree_check,root_squash)"
    echo "$export_line" | sudo tee -a /etc/exports >/dev/null
    sudo exportfs -rav
    echo -e "\n${GREEN}[SUCCESS] Added export: ${export_line}${NC}"
    pause
}

opt_setup_client() {
    header
    echo -e "${BOLD}NFS Client Mount Wizard${NC}\n"
    read -rp "Enter NFS Server IP (default: 127.0.0.1): " server_ip
    server_ip="${server_ip:-127.0.0.1}"

    echo -e "\nDiscovering exports on ${server_ip}..."
    showmount -e "${server_ip}" 2>/dev/null || echo -e "${YELLOW}Could not query showmount.${NC}"

    read -rp "Enter remote share path (default: /srv/nfs/general): " remote_share
    remote_share="${remote_share:-/srv/nfs/general}"

    read -rp "Enter local mount point (default: /mnt/nfs/general): " mount_point
    mount_point="${mount_point:-/mnt/nfs/general}"

    read -rp "Make mount persistent in /etc/fstab? [y/N]: " fstab_choice
    local enable_fstab="false"
    [[ "$fstab_choice" =~ ^[Yy]$ ]] && enable_fstab="true"

    sudo "${SCRIPT_DIR}/setup_client.sh" "${server_ip}" "${remote_share}" "${mount_point}" "${enable_fstab}"
    pause
}

opt_view_status() {
    header
    echo -e "${BOLD}=== Current NFS Server Status ===${NC}"
    echo -e "${GREEN}Active Exports (exportfs -v):${NC}"
    sudo exportfs -v 2>/dev/null || echo "No active exports or server not running."

    echo -e "\n${BOLD}=== Current NFS Client Mounts ===${NC}"
    mount -t nfs,nfs4 2>/dev/null || echo "No active NFS mounts."

    echo -e "\n${BOLD}=== NFS / RPC Services Status ===${NC}"
    systemctl is-active nfs-kernel-server nfs-server rpcbind 2>/dev/null || true
    pause
}

opt_run_tests() {
    header
    echo -e "${BOLD}Running NFS Automated Verification Tests...${NC}\n"
    read -rp "Enter Server IP to test (default: 127.0.0.1): " server_ip
    server_ip="${server_ip:-127.0.0.1}"

    sudo "${SCRIPT_DIR}/test_suite.sh" "${server_ip}"
    pause
}

opt_run_benchmark() {
    header
    echo -e "${BOLD}Running NFS Throughput & Latency Benchmark...${NC}\n"
    read -rp "Enter mounted test directory (e.g. /mnt/nfs/general): " target_dir
    target_dir="${target_dir:-/mnt/nfs/general}"

    if ! mountpoint -q "${target_dir}"; then
        echo -e "${RED}[ERROR] Target directory ${target_dir} is not an active mount point.${NC}"
        pause
        return
    fi

    echo -e "${BLUE}[INFO] Running 32MB Write Benchmark...${NC}"
    sudo dd if=/dev/zero of="${target_dir}/bench_test.bin" bs=1M count=32 conv=fdatasync status=progress

    echo -e "\n${BLUE}[INFO] Running 32MB Read Benchmark...${NC}"
    sudo dd if="${target_dir}/bench_test.bin" of=/dev/null bs=1M status=progress

    sudo rm -f "${target_dir}/bench_test.bin"
    echo -e "\n${GREEN}[SUCCESS] Benchmark complete!${NC}"
    pause
}

opt_cleanup() {
    header
    echo -e "${BOLD}NFS Lab Cleanup${NC}\n"
    sudo "${SCRIPT_DIR}/cleanup.sh"
    pause
}

main() {
    while true; do
        menu
        read -r choice
        case "$choice" in
            1) opt_setup_server ;;
            2) opt_add_custom_export ;;
            3) opt_setup_client ;;
            4) opt_view_status ;;
            5) opt_run_tests ;;
            6) opt_run_benchmark ;;
            7) opt_cleanup ;;
            8)
                echo -e "\n${GREEN}Exiting NFS Manager. Have a great lab session!${NC}\n"
                exit 0
                ;;
            *)
                echo -e "${RED}Invalid option.${NC}"
                sleep 1
                ;;
        esac
    done
}

main "$@"
