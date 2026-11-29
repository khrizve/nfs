#!/usr/bin/env bash
# ==============================================================================
# Script Name: start_web_ui.sh
# Purpose    : Starts the NFS Control Center & Web File Explorer
# OS Lab     : Network File System (NFS) Implementation
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WEB_UI_DIR="${SCRIPT_DIR}/web_ui"
VENV_DIR="${SCRIPT_DIR}/venv"
VENV_PYTHON="${VENV_DIR}/bin/python3"

# ANSI Colors
GREEN='\033[0;32m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
BOLD='\033[1m'
NC='\033[0m'

echo -e "${CYAN}====================================================================${NC}"
echo -e "${BOLD}${CYAN}            NFS LAB CONTROL CENTER - WEB DASHBOARD                 ${NC}"
echo -e "${CYAN}====================================================================${NC}"

# 1. Check Python 3
if ! command -v python3 &>/dev/null; then
    echo -e "${RED}[ERROR] Python 3 is required but not installed.${NC}"
    exit 1
fi

# 2. Verify or initialize virtual environment
if [[ ! -f "${VENV_PYTHON}" ]]; then
    echo -e "${YELLOW}[INFO] Setting up Python virtual environment in ${VENV_DIR}...${NC}"
    python3 -m venv "${VENV_DIR}"
    "${VENV_PYTHON}" -m ensurepip --upgrade
    "${VENV_PYTHON}" -m pip install -r "${WEB_UI_DIR}/requirements.txt"
    echo -e "${GREEN}[SUCCESS] Virtual environment ready.${NC}"
fi

# 3. Quick module check inside venv
if ! "${VENV_PYTHON}" -c "import flask" 2>/dev/null; then
    echo -e "${YELLOW}[INFO] Installing dependencies inside virtual environment...${NC}"
    "${VENV_PYTHON}" -m pip install -r "${WEB_UI_DIR}/requirements.txt"
fi

PORT="${PORT:-5000}"
HOST="${HOST:-0.0.0.0}"

echo -e "${GREEN}[INFO] Starting Web Control Center via virtualenv Python (${VENV_PYTHON})...${NC}"
echo -e "${BOLD}${BLUE}👉 Open your browser at:${NC} ${GREEN}http://localhost:${PORT}${NC}"
echo -e "${BLUE}👉 Local Network Access:${NC}  ${YELLOW}http://$(hostname -I 2>/dev/null | awk '{print $1}' || echo '127.0.0.1'):${PORT}${NC}"
echo -e "\n${YELLOW}Press [Ctrl+C] to stop the Web UI server.${NC}\n"

# Run Flask backend using the virtual environment python
exec "${VENV_PYTHON}" "${WEB_UI_DIR}/app.py"
