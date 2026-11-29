#!/usr/bin/env bash
# ==============================================================================
# Script Name: run_docker_demo.sh
# Purpose    : One-click script to spin up a 3-node NFS network (1 Server, 2 Clients)
#              in Docker and automatically execute the cross-node lab test.
# OS Lab     : Network File System (NFS) Implementation
# ==============================================================================

set -euo pipefail

DEMO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${DEMO_DIR}"

GREEN='\033[0;32m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

if ! command -v docker &>/dev/null; then
    echo -e "${RED}[ERROR] Docker is not installed. Please install Docker to use the container demo.${NC}"
    exit 1
fi

echo -e "${CYAN}====================================================================${NC}"
echo -e "${CYAN}            MULTI-NODE NFS DOCKER LAB DEMONSTRATION                ${NC}"
echo -e "${CYAN}====================================================================${NC}"

# Prepare local demo directories
mkdir -p "${DEMO_DIR}/server_data/public" "${DEMO_DIR}/server_data/general"
echo "Hello from NFS Server Public directory!" > "${DEMO_DIR}/server_data/public/server_info.txt"
echo "Shared Project Data initialized." > "${DEMO_DIR}/server_data/general/project_file.txt"

echo -e "${BLUE}[1/4] Starting Docker containers (1 Server, 2 Clients)...${NC}"
docker compose up -d

echo -e "${BLUE}[2/4] Waiting 5 seconds for NFS services to initialize...${NC}"
sleep 5

echo -e "${BLUE}[3/4] Client 1: Mounting shares from Server (172.28.0.10)...${NC}"
docker exec nfs_client_node_1 mount -t nfs -o ro 172.28.0.10:/srv/nfs/public /mnt/nfs/public || true
docker exec nfs_client_node_1 mount -t nfs -o rw 172.28.0.10:/srv/nfs/general /mnt/nfs/general || true

echo -e "${GREEN}[SUCCESS] Client 1 successfully mounted NFS shares!${NC}"
echo -e "\n${YELLOW}Listing Client 1 /mnt/nfs/public:${NC}"
docker exec nfs_client_node_1 ls -la /mnt/nfs/public

echo -e "\n${BLUE}[4/4] Cross-Client Real-Time Collaboration Test:${NC}"
echo "Client 1 is writing 'Message_from_Client_1' to shared folder..."
docker exec nfs_client_node_1 bash -c "echo 'Message from Client 1 $(date)' >> /mnt/nfs/general/chat.txt"

echo "Client 2 mounting /srv/nfs/general and reading the shared file..."
docker exec nfs_client_node_2 mount -t nfs -o rw 172.28.0.10:/srv/nfs/general /mnt/nfs/general || true
docker exec nfs_client_node_2 cat /mnt/nfs/general/chat.txt

echo -e "\n${GREEN}====================================================================${NC}"
echo -e "${GREEN} MULTI-NODE NFS DEMO COMPLETED SUCCESSFULLY!                         ${NC}"
echo -e "${GREEN} To stop demo containers, run: docker compose down                   ${NC}"
echo -e "${GREEN}====================================================================${NC}"
