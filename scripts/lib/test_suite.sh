#!/usr/bin/env bash
# ==============================================================================
# test_suite.sh : Automated 6-step NFS verification self-test.
# Creates throw-away read-only and read-write folders, exports them dynamically
# on 127.0.0.1, mounts them, runs 6 checks, and cleans up completely.
# ==============================================================================

run_test_suite() {
    need_root || return 1
    nfs_ensure_server || return 1
    nfs_ensure_client || return 1

    local T="$STATE_DIR/selftest.$$" M total=6 pass=0 failed=0
    M="$T/mnt"
    mkdir -p "$T/export_ro" "$T/export_rw" "$M/ro" "$M/rw"
    echo "hello" >"$T/export_ro/hello.txt"

    st_cleanup() {
        echo; info "Cleaning up test exports and mounts..."
        as_root umount -f -l "$M/ro" 2>/dev/null || true
        as_root umount -f -l "$M/rw" 2>/dev/null || true
        as_root exportfs -u "127.0.0.1:$T/export_ro" 2>/dev/null || true
        as_root exportfs -u "127.0.0.1:$T/export_rw" 2>/dev/null || true
        rm -rf "$T"
    }
    trap 'st_cleanup; trap - INT; return 130' INT

    t_hdr()  { echo; echo "${BOLD}${CYAN}[TEST $1/$total] $2${NC}"; }
    t_pass() { echo "${GREEN}[PASS]${NC} $1"; pass=$((pass+1)); }
    t_fail() { echo "${RED}[FAIL]${NC} $1"; failed=$((failed+1)); }

    echo "${BOLD}${CYAN}=========== nfs-share self-test (localhost) ===========${NC}"
    nfs_export_add "$T/export_ro" 127.0.0.1 ro && nfs_export_add "$T/export_rw" 127.0.0.1 rw || { st_cleanup; return 1; }
    as_root mount -t nfs -o ro 127.0.0.1:"$T/export_ro" "$M/ro" 2>/dev/null \
        || as_root mount -t nfs -o ro,vers=3 127.0.0.1:"$T/export_ro" "$M/ro" 2>/dev/null || true
    as_root mount -t nfs -o rw 127.0.0.1:"$T/export_rw" "$M/rw" 2>/dev/null \
        || as_root mount -t nfs -o rw,vers=3 127.0.0.1:"$T/export_rw" "$M/rw" 2>/dev/null || true

    t_hdr 1 "Dynamic export registration & RPC mount"
    if as_root exportfs -s 2>/dev/null | grep -qF "$T/export_rw" && mountpoint -q "$M/rw" && mountpoint -q "$M/ro"; then
        t_pass "Folders were exported on the fly and mounted over NFS."
    else
        t_fail "Export or mount failed (is the NFS server running / firewall open?)."
    fi

    t_hdr 2 "Read-only enforcement"
    if mountpoint -q "$M/ro" && [[ $(cat "$M/ro/hello.txt" 2>/dev/null) == hello ]]; then
        if as_root touch "$M/ro/violation.txt" 2>/dev/null; then t_fail "Write succeeded on a read-only share!"
        else t_pass "Read works, write correctly denied."; fi
    else t_fail "RO mount not available."; fi

    t_hdr 3 "Read/write data integrity"
    if mountpoint -q "$M/rw"; then
        local tok="nfs_share_token_$(date +%s%N)"
        echo "$tok" >"$M/rw/integrity.dat" 2>/dev/null
        if [[ $(cat "$M/rw/integrity.dat" 2>/dev/null) == "$tok" ]]; then t_pass "Written and read back byte-for-byte."
        else t_fail "Data mismatch or write denied."; fi
    else t_fail "RW mount not available."; fi

    t_hdr 4 "Root squashing (client root must NOT be server root)"
    if mountpoint -q "$M/rw"; then
        as_root touch "$M/rw/squash.txt" 2>/dev/null
        local uid; uid=$(stat -c %u "$M/rw/squash.txt" 2>/dev/null || echo "?")
        if [[ $uid =~ ^[0-9]+$ && $uid -ne 0 ]]; then t_pass "Client root was mapped to UID $uid (not 0)."
        else t_fail "Squash failed - file owner UID: $uid"; fi
    else t_fail "RW mount not available."; fi

    t_hdr 5 "Concurrent writers"
    if mountpoint -q "$M/rw"; then
        mkdir -p "$M/rw/conc" 2>/dev/null
        local i; for i in 1 2 3 4 5; do ( echo "w$i" >"$M/rw/conc/w$i.txt" ) & done; wait
        local c; c=$(find "$M/rw/conc" -name 'w*.txt' 2>/dev/null | wc -l)
        if (( c == 5 )); then t_pass "All 5 parallel writers succeeded."; else t_fail "Expected 5 files, found $c."; fi
    else t_fail "RW mount not available."; fi

    t_hdr 6 "Throughput & I/O latency (16 MB)"
    if mountpoint -q "$M/rw"; then
        local s e w r
        s=$(date +%s%N); dd if=/dev/zero of="$M/rw/bench.bin" bs=1M count=16 conv=fdatasync status=none 2>/dev/null; e=$(date +%s%N); w=$(( (e-s)/1000000 ))
        s=$(date +%s%N); dd if="$M/rw/bench.bin" of=/dev/null bs=1M status=none 2>/dev/null; e=$(date +%s%N); r=$(( (e-s)/1000000 ))
        t_pass "Write: ${w} ms | Read: ${r} ms"
    else t_fail "RW mount not available."; fi

    st_cleanup; trap - INT
    echo
    echo "${BOLD}Result: ${GREEN}$pass passed${NC}, ${RED}$failed failed${NC} (of $total)"
    (( failed == 0 ))
}
