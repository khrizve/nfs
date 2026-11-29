#!/usr/bin/env bash
# ==============================================================================
# Script Name: setup_client.sh
# Purpose    : Installs NFS client tools and mounts remote NFS shares.
# OS Lab     : Network File System (NFS) Implementation
# ==============================================================================

set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'

SERVER_IP="${1:-127.0.0.1}"
REMOTE_SHARE="${2:-/srv/nfs/general}"
MOUNT_POINT="${3:-/mnt/nfs/general}"
ENABLE_FSTAB="${4:-false}" # Set to true to append to /etc/fstab for boot persistence

log_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

log_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

log_warn() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1" >&2
}

check_root() {
    if [[ $EUID -ne 0 ]]; then
        log_error "This script must be run as root or with sudo privileges."
        echo "Usage: sudo $0 <SERVER_IP> [REMOTE_SHARE] [MOUNT_POINT] [ENABLE_FSTAB(true/false)]"
        echo "Example: sudo $0 192.168.1.10 /srv/nfs/general /mnt/nfs/general false"
        exit 1
    fi
}

install_client_packages() {
    log_info "Checking and installing NFS client utilities..."
    if command -v apt-get &>/dev/null; then
        export DEBIAN_FRONTEND=noninteractive
        apt-get update -qq
        apt-get install -y -qq nfs-common
    elif command -v dnf &>/dev/null; then
        dnf install -y nfs-utils
    elif command -v yum &>/dev/null; then
        yum install -y nfs-utils
    elif command -v pacman &>/dev/null; then
        pacman -Sy --noconfirm nfs-utils
    fi
    log_success "NFS client packages ready."
}

test_server_connectivity() {
    log_info "Verifying NFS server exports at ${SERVER_IP}..."
    if ! showmount -e "${SERVER_IP}" &>/dev/null; then
        log_warn "showmount could not query ${SERVER_IP}. Checking RPC portmapper..."
        if ! rpcinfo -p "${SERVER_IP}" &>/dev/null; then
            log_error "Cannot reach NFS service on ${SERVER_IP}. Ensure server is running and firewall allows port 2049."
            exit 1
        fi
    fi
    echo -e "${CYAN}Available exports on ${SERVER_IP}:${NC}"
    showmount -e "${SERVER_IP}" || true
}

mount_nfs_share() {
    log_info "Preparing local mount point: ${MOUNT_POINT}..."
    mkdir -p "${MOUNT_POINT}"

    # Check if already mounted
    if mountpoint -q "${MOUNT_POINT}"; then
        log_warn "${MOUNT_POINT} is already mounted. Unmounting first..."
        umount -f -l "${MOUNT_POINT}" || true
    fi

    log_info "Mounting ${SERVER_IP}:${REMOTE_SHARE} onto ${MOUNT_POINT}..."
    # Recommended mount options for network reliability and performance:
    #   rw/ro   : Access mode
    #   sync    : Synchronous writes
    #   hard    : Retry indefinitely if server hangs (avoids file corruption)
    #   intr    : Allows user interruption (Ctrl+C) if server is unreachable
    #   nosuid  : Disables setuid binaries on mounted filesystem (security hardening)
    #   nodev   : Disables device files on mounted filesystem (security hardening)
    #   rsize   : Read buffer chunk size (8192 bytes = 8KB)
    #   wsize   : Write buffer chunk size (8192 bytes = 8KB)
    #   timeo   : Timeout in tenths of a second before retry
    #   _netdev : Wait until network is up before mounting
    mount -t nfs -o rw,sync,hard,intr,nosuid,nodev,rsize=8192,wsize=8192,timeo=600 "${SERVER_IP}:${REMOTE_SHARE}" "${MOUNT_POINT}"

    if mountpoint -q "${MOUNT_POINT}"; then
        log_success "Successfully mounted ${SERVER_IP}:${REMOTE_SHARE} to ${MOUNT_POINT}"
    else
        log_error "Failed to mount NFS share."
        exit 1
    fi
}

configure_persistent_fstab() {
    if [[ "${ENABLE_FSTAB}" == "true" ]]; then
        log_info "Configuring persistent mount in /etc/fstab..."
        cp /etc/fstab "/etc/fstab.bak_$(date +%Y%m%d_%H%M%S)"

        FSTAB_ENTRY="${SERVER_IP}:${REMOTE_SHARE}    ${MOUNT_POINT}    nfs    rw,sync,hard,intr,nosuid,nodev,rsize=8192,wsize=8192,timeo=600,_netdev,nofail    0    0"

        # Check if already in fstab
        if grep -Fq "${MOUNT_POINT}" /etc/fstab; then
            log_warn "Mount point ${MOUNT_POINT} already in /etc/fstab. Updating entry..."
            sed -i "\|${MOUNT_POINT}|d" /etc/fstab
        fi

        echo "${FSTAB_ENTRY}" >> /etc/fstab
        log_success "Added entry to /etc/fstab for boot persistence."
    fi
}

show_client_status() {
    echo ""
    echo -e "${CYAN}======================================================${NC}"
    echo -e "${CYAN}            NFS CLIENT MOUNT SUMMARY                  ${NC}"
    echo -e "${CYAN}======================================================${NC}"
    echo -e "Mounted Share: ${GREEN}${SERVER_IP}:${REMOTE_SHARE}${NC} -> ${GREEN}${MOUNT_POINT}${NC}"
    echo ""
    echo -e "${GREEN}Filesystem Mount Verification (df -hT):${NC}"
    df -hT "${MOUNT_POINT}"
    echo ""
    echo -e "${GREEN}Directory Contents:${NC}"
    ls -la "${MOUNT_POINT}"
    echo -e "${CYAN}======================================================${NC}"
}

main() {
    check_root
    install_client_packages
    test_server_connectivity
    mount_nfs_share
    configure_persistent_fstab
    show_client_status
}

main "$@"
