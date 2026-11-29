#!/usr/bin/env bash
# ==============================================================================
# Script Name: test_suite.sh
# Purpose    : Automated verification test suite for NFS access control,
#              read/write integrity, root-squashing security, and performance.
# OS Lab     : Network File System (NFS) Implementation
# ==============================================================================

set -uo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

SERVER_IP="${1:-127.0.0.1}"
MOUNT_BASE="/mnt/nfs_test_$(date +%s)"
TOTAL_TESTS=6
PASSED_TESTS=0
FAILED_TESTS=0

log_test() {
    echo -e "\n${BOLD}${CYAN}[TEST $1/$TOTAL_TESTS] $2${NC}"
    echo "------------------------------------------------------------------"
}

pass() {
    echo -e "${GREEN}[PASS]${NC} $1"
    PASSED_TESTS=$((PASSED_TESTS + 1))
}

fail() {
    echo -e "${RED}[FAIL]${NC} $1"
    FAILED_TESTS=$((FAILED_TESTS + 1))
}

# Ensure root privileges for mounting tests
if [[ $EUID -ne 0 ]]; then
    echo -e "${RED}[ERROR]${NC} The test suite requires root privileges to mount and unmount shares."
    echo "Usage: sudo $0 [SERVER_IP]"
    exit 1
fi

setup_test_mounts() {
    echo -e "${BLUE}[INFO]${NC} Preparing temporary client mount points under ${MOUNT_BASE}..."
    mkdir -p "${MOUNT_BASE}/public"
    mkdir -p "${MOUNT_BASE}/general"
    mkdir -p "${MOUNT_BASE}/secure"

    # Mount public (read-only)
    mount -t nfs -o ro,sync "${SERVER_IP}:/srv/nfs/public" "${MOUNT_BASE}/public" 2>/dev/null || true
    # Mount general (read-write, root_squash)
    mount -t nfs -o rw,sync "${SERVER_IP}:/srv/nfs/general" "${MOUNT_BASE}/general" 2>/dev/null || true
    # Mount secure (read-write, no_root_squash)
    mount -t nfs -o rw,sync "${SERVER_IP}:/srv/nfs/secure" "${MOUNT_BASE}/secure" 2>/dev/null || true
}

cleanup_test_mounts() {
    echo -e "\n${BLUE}[INFO]${NC} Cleaning up temporary test mounts..."
    umount -f -l "${MOUNT_BASE}/public" 2>/dev/null || true
    umount -f -l "${MOUNT_BASE}/general" 2>/dev/null || true
    umount -f -l "${MOUNT_BASE}/secure" 2>/dev/null || true
    rm -rf "${MOUNT_BASE}"
}

trap cleanup_test_mounts EXIT

# TEST 1: Connectivity & Export Discovery
test_rpc_and_exports() {
    log_test 1 "NFS Remote Procedure Call (RPC) & Export Discovery"
    if showmount -e "${SERVER_IP}" &>/dev/null; then
        pass "Server responded to RPC mount requests and announced export shares."
    else
        fail "Could not discover exports on ${SERVER_IP}. Check NFS service & firewall."
    fi
}

# TEST 2: Read-Only Enforcement Verification
test_readonly_enforcement() {
    log_test 2 "Access Control Verification - Read-Only Restriction"
    TEST_FILE="${MOUNT_BASE}/public/test_ro_violation.txt"
    
    if mountpoint -q "${MOUNT_BASE}/public"; then
        # Writing should FAIL on a read-only share
        if touch "${TEST_FILE}" 2>/dev/null; then
            rm -f "${TEST_FILE}"
            fail "Write succeeded on a read-only export! Security policy violated."
        else
            pass "Write attempt was properly denied (Read-only file system). Access control works!"
        fi
    else
        fail "Mount point ${MOUNT_BASE}/public is not mounted."
    fi
}

# TEST 3: Read-Write Data Integrity Test
test_readwrite_integrity() {
    log_test 3 "Data Integrity Test - Sequential Write and Read Verification"
    TEST_FILE="${MOUNT_BASE}/general/integrity_payload.dat"
    
    if mountpoint -q "${MOUNT_BASE}/general"; then
        TEST_STRING="Operating_Systems_Lab_NFS_Token_$(date +%s%N)"
        echo "${TEST_STRING}" > "${TEST_FILE}"
        
        # Read back and compare
        READ_STRING=$(cat "${TEST_FILE}")
        if [[ "${READ_STRING}" == "${TEST_STRING}" ]]; then
            pass "Payload successfully written, read back, and verified byte-for-byte."
            rm -f "${TEST_FILE}"
        else
            fail "Read payload does not match written data! Data corruption detected."
        fi
    else
        fail "Mount point ${MOUNT_BASE}/general is not mounted."
    fi
}

# TEST 4: Security Verification - Root Squashing
test_root_squashing() {
    log_test 4 "Security Verification - Root Squashing (UID 0 Mapping)"
    TEST_FILE="${MOUNT_BASE}/general/squash_test.txt"
    
    if mountpoint -q "${MOUNT_BASE}/general"; then
        # Create file as root
        touch "${TEST_FILE}"
        
        # Check owner UID / username
        OWNER_UID=$(stat -c '%u' "${TEST_FILE}")
        OWNER_USER=$(stat -c '%U' "${TEST_FILE}")
        
        rm -f "${TEST_FILE}"
        
        # In NFS with root_squash, UID should be squashed to 65534 (nobody)
        if [[ "${OWNER_UID}" -eq 65534 || "${OWNER_USER}" == "nobody" || "${OWNER_USER}" == "nfsnobody" ]]; then
            pass "Root squashing is ACTIVE: Client root (UID 0) was mapped to UID ${OWNER_UID} (${OWNER_USER})."
        else
            fail "Root squashing FAILED! Client created file with local UID: ${OWNER_UID} (${OWNER_USER})."
        fi
    else
        fail "Mount point ${MOUNT_BASE}/general is not mounted."
    fi
}

# TEST 5: Concurrent Write & Lock Simulation
test_concurrency() {
    log_test 5 "Concurrency & Multiple Client Write Simulation"
    if mountpoint -q "${MOUNT_BASE}/general"; then
        TEST_DIR="${MOUNT_BASE}/general/concurrency_run"
        mkdir -p "${TEST_DIR}"

        # Spawn 5 background writer subshells simulating concurrent clients
        for i in {1..5}; do
            (
                echo "Worker_$i" > "${TEST_DIR}/worker_${i}.txt"
            ) &
        done
        wait

        COUNT=$(ls -1 "${TEST_DIR}"/worker_*.txt 2>/dev/null | wc -l)
        rm -rf "${TEST_DIR}"

        if [[ "$COUNT" -eq 5 ]]; then
            pass "All 5 concurrent client worker processes wrote files successfully."
        else
            fail "Expected 5 files from concurrent writes, found: ${COUNT}"
        fi
    else
        fail "Mount point ${MOUNT_BASE}/general is not mounted."
    fi
}

# TEST 6: Performance Benchmark (Throughput & Latency)
test_performance() {
    log_test 6 "NFS Performance Benchmark (Throughput & I/O Latency)"
    if mountpoint -q "${MOUNT_BASE}/general"; then
        BENCH_FILE="${MOUNT_BASE}/general/benchmark_temp.bin"
        
        echo -e "${BLUE}[INFO]${NC} Writing 16MB sequential payload (bs=1M count=16 conv=fdatasync)..."
        START_TIME=$(date +%s%N)
        dd if=/dev/zero of="${BENCH_FILE}" bs=1M count=16 conv=fdatasync status=none
        END_TIME=$(date +%s%N)
        
        WRITE_NANOS=$((END_TIME - START_TIME))
        WRITE_MS=$((WRITE_NANOS / 1000000))
        
        # Read back
        START_TIME=$(date +%s%N)
        dd if="${BENCH_FILE}" of=/dev/null bs=1M status=none
        END_TIME=$(date +%s%N)
        
        READ_NANOS=$((END_TIME - START_TIME))
        READ_MS=$((READ_NANOS / 1000000))
        
        rm -f "${BENCH_FILE}"
        
        pass "Write latency: ${WRITE_MS} ms | Read latency: ${READ_MS} ms for 16MB file."
    else
        fail "Mount point ${MOUNT_BASE}/general is not mounted."
    fi
}

main() {
    echo -e "${BOLD}${CYAN}==================================================================${NC}"
    echo -e "${BOLD}${CYAN}                 NFS AUTOMATED LAB TEST SUITE                    ${NC}"
    echo -e "${BOLD}${CYAN}==================================================================${NC}"
    echo "Target NFS Server: ${SERVER_IP}"

    setup_test_mounts
    test_rpc_and_exports
    test_readonly_enforcement
    test_readwrite_integrity
    test_root_squashing
    test_concurrency
    test_performance

    echo -e "\n${BOLD}${CYAN}==================================================================${NC}"
    echo -e "${BOLD}${CYAN}                        FINAL TEST RESULTS                       ${NC}"
    echo -e "${BOLD}${CYAN}==================================================================${NC}"
    echo -e "Total Tests Run : ${TOTAL_TESTS}"
    echo -e "Tests Passed    : ${GREEN}${PASSED_TESTS}${NC}"
    echo -e "Tests Failed    : ${RED}${FAILED_TESTS}${NC}"

    if [[ "$FAILED_TESTS" -eq 0 ]]; then
        echo -e "\n${GREEN}${BOLD}OVERALL STATUS: ALL TESTS PASSED SUCCESSFULLY! (Grade: A+)${NC}\n"
        exit 0
    else
        echo -e "\n${RED}${BOLD}OVERALL STATUS: SOME TESTS FAILED. Please review issues above.${NC}\n"
        exit 1
    fi
}

main "$@"
