#!/usr/bin/env python3
"""
NFS Management & Monitoring Web UI
Operating Systems Lab Project
"""

import mimetypes
import os
import shutil
import stat as stat_mod
import subprocess
import time
from pathlib import Path
from flask import Flask, render_template, request, jsonify, send_file

app = Flask(__name__)

BASE_DIR = Path(__file__).resolve().parent.parent
SCRIPTS_DIR = BASE_DIR / "scripts"

# Allowed directories for the file manager
ALLOWED_BASE_DIRS = [
    Path("/srv/nfs"),
    Path("/mnt/nfs"),
    Path("/mnt/client_general"),
    Path("/mnt/client_readonly")
]

def run_cmd(cmd, as_sudo=False):
    """Executes a shell command and returns status, stdout, stderr."""
    if as_sudo and os.geteuid() != 0:
        if isinstance(cmd, list):
            cmd = ["sudo", "-n"] + cmd
        else:
            cmd = f"sudo -n {cmd}"
    try:
        proc = subprocess.run(
            cmd,
            shell=isinstance(cmd, str),
            capture_output=True,
            text=True,
            timeout=45
        )
        return proc.returncode, proc.stdout.strip(), proc.stderr.strip()
    except subprocess.TimeoutExpired:
        return -1, "", "Command timed out after 45 seconds"
    except Exception as e:
        return -1, "", str(e)

def is_safe_path(target_path: Path) -> bool:
    """Verifies that the requested path falls within allowed NFS directories."""
    resolved = target_path.resolve()
    for allowed in ALLOWED_BASE_DIRS:
        try:
            resolved.relative_to(allowed.resolve())
            return True
        except ValueError:
            continue
    return False

@app.route("/")
def index():
    return render_template("index.html")

@app.route("/api/status")
def api_status():
    """Returns NFS daemon statuses, active exports, client mounts, and disk usage."""
    # Check services
    services = {}
    for svc in ["nfs-kernel-server", "nfs-server", "rpcbind"]:
        code, out, _ = run_cmd(["systemctl", "is-active", svc])
        services[svc] = (out == "active")
    
    # Active exports
    code, exports_out, _ = run_cmd(["exportfs", "-v"], as_sudo=True)
    exports = [line for line in exports_out.splitlines() if line.strip()] if exports_out else []
    if not exports:
        # Fallback: Read /etc/exports directly if available
        try:
            exp_file = Path("/etc/exports")
            if exp_file.exists():
                exports = [line.strip() for line in exp_file.read_text().splitlines() if line.strip() and not line.strip().startswith("#")]
        except Exception:
            pass

    # Active NFS mounts
    code, mounts_out, _ = run_cmd(["mount", "-t", "nfs,nfs4"])
    mounts = [line for line in mounts_out.splitlines() if line.strip()] if mounts_out else []

    # Disk usage for NFS folders
    disk_usage = []
    code, df_out, _ = run_cmd(["df", "-hT"])
    if df_out:
        lines = df_out.splitlines()
        header = lines[0].split()
        for line in lines[1:]:
            parts = line.split()
            if len(parts) >= 7 and ("nfs" in parts[1].lower() or "nfs" in parts[6].lower()):
                disk_usage.append({
                    "filesystem": parts[0],
                    "type": parts[1],
                    "size": parts[2],
                    "used": parts[3],
                    "avail": parts[4],
                    "use_percent": parts[5],
                    "mounted_on": parts[6]
                })

    return jsonify({
        "success": True,
        "services": services,
        "exports": exports,
        "mounts": mounts,
        "disk_usage": disk_usage,
        "timestamp": time.strftime("%Y-%m-%d %H:%M:%S")
    })

def build_item_metadata(entry_path: Path, st) -> dict:
    """Builds standardized file/folder metadata for the Drive UI."""
    is_dir = stat_mod.S_ISDIR(st.st_mode)
    ext = "" if is_dir else entry_path.suffix.lstrip(".").lower()
    mime_type, _ = mimetypes.guess_type(entry_path.name)
    return {
        "name": entry_path.name,
        "path": str(entry_path.resolve()),
        "is_dir": is_dir,
        "size": st.st_size,
        "ext": ext,
        "mime": mime_type or ("inode/directory" if is_dir else "application/octet-stream"),
        "permissions": stat_mod.filemode(st.st_mode),
        "mtime_ts": st.st_mtime,
        "modified": time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(st.st_mtime))
    }

@app.route("/api/files")
def api_files():
    """Lists files inside an allowed directory."""
    path_str = request.args.get("path", "/srv/nfs")
    target = Path(path_str)

    if not is_safe_path(target):
        return jsonify({"success": False, "error": "Access denied: Path is outside allowed NFS directories"}), 403

    if not target.exists():
        return jsonify({"success": False, "error": f"Path '{path_str}' does not exist"}), 404

    try:
        items = []
        for entry in os.scandir(target):
            try:
                st = entry.stat()
                items.append(build_item_metadata(Path(entry.path), st))
            except OSError:
                continue
        items.sort(key=lambda x: (not x["is_dir"], x["name"].lower()))
        return jsonify({
            "success": True,
            "current_path": str(target.resolve()),
            "items": items
        })
    except PermissionError:
        return jsonify({"success": False, "error": "Permission denied reading directory"}), 403
    except Exception as e:
        return jsonify({"success": False, "error": str(e)}), 500

@app.route("/api/files/info")
def api_file_info():
    """Returns detailed metadata for a single file or folder."""
    path_str = request.args.get("path", "")
    target = Path(path_str)

    if not is_safe_path(target) or not target.exists():
        return jsonify({"success": False, "error": "Invalid or inaccessible path"}), 404

    try:
        st = target.stat()
        info = build_item_metadata(target, st)
        if target.is_dir():
            try:
                info["item_count"] = sum(1 for _ in os.scandir(target))
            except OSError:
                info["item_count"] = None
        return jsonify({"success": True, "info": info})
    except Exception as e:
        return jsonify({"success": False, "error": str(e)}), 500

@app.route("/api/files/search")
def api_search_files():
    """Searches files and folders recursively inside an allowed root directory."""
    query = request.args.get("q", "").strip().lower()
    root_str = request.args.get("root", "/srv/nfs")
    root = Path(root_str)

    if not query:
        return jsonify({"success": True, "items": []})

    if not is_safe_path(root) or not root.exists():
        return jsonify({"success": False, "error": "Invalid search root"}), 400

    matches = []
    try:
        for dirpath, dirnames, filenames in os.walk(root):
            for dname in dirnames:
                if query in dname.lower():
                    p = Path(dirpath) / dname
                    try:
                        matches.append(build_item_metadata(p, p.stat()))
                    except OSError:
                        pass
            for fname in filenames:
                if query in fname.lower():
                    p = Path(dirpath) / fname
                    try:
                        matches.append(build_item_metadata(p, p.stat()))
                    except OSError:
                        pass
            if len(matches) >= 100:
                break
        matches.sort(key=lambda x: (not x["is_dir"], x["name"].lower()))
        return jsonify({"success": True, "items": matches[:100]})
    except Exception as e:
        return jsonify({"success": False, "error": str(e)}), 500

@app.route("/api/files/read")
def api_read_file():
    """Reads content of a text file inside an allowed directory."""
    path_str = request.args.get("path", "")
    target = Path(path_str)

    if not is_safe_path(target) or not target.is_file():
        return jsonify({"success": False, "error": "Invalid or inaccessible file"}), 400

    try:
        content = target.read_text(encoding="utf-8", errors="replace")
        return jsonify({
            "success": True,
            "path": str(target.resolve()),
            "content": content
        })
    except Exception as e:
        return jsonify({"success": False, "error": str(e)}), 500

@app.route("/api/files/download")
def api_download_file():
    """Downloads or previews a file inside an allowed directory."""
    path_str = request.args.get("path", "")
    preview = request.args.get("preview", "0") == "1"
    target = Path(path_str)

    if not is_safe_path(target) or not target.is_file():
        return jsonify({"success": False, "error": "Invalid or inaccessible file"}), 404

    return send_file(
        target.resolve(),
        as_attachment=not preview,
        download_name=target.name
    )

@app.route("/api/files/write", methods=["POST"])
def api_write_file():
    """Creates or updates a file inside an allowed directory."""
    data = request.json or {}
    path_str = data.get("path", "")
    content = data.get("content", "")
    target = Path(path_str)

    if not is_safe_path(target):
        return jsonify({"success": False, "error": "Access denied: Target path outside allowed directories"}), 403

    try:
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(content, encoding="utf-8")
        return jsonify({"success": True, "message": f"Saved {target.name} successfully."})
    except PermissionError:
        # Try writing with sudo tee if local permission fails
        code, _, err = run_cmd(f"echo {subprocess.list2cmdline([content])} | sudo tee {target}", as_sudo=True)
        if code == 0:
            return jsonify({"success": True, "message": f"Saved {target.name} via elevated privileges."})
        return jsonify({"success": False, "error": f"Permission denied: {err}"}), 403
    except Exception as e:
        return jsonify({"success": False, "error": str(e)}), 500

@app.route("/api/files/mkdir", methods=["POST"])
def api_mkdir():
    """Creates a new folder inside an allowed directory."""
    data = request.json or {}
    parent_str = data.get("parent", "")
    name = os.path.basename(data.get("name", "").strip())

    if not name or name in (".", ".."):
        return jsonify({"success": False, "error": "Invalid folder name"}), 400

    target = Path(parent_str) / name if parent_str else Path(data.get("path", ""))
    if not is_safe_path(target):
        return jsonify({"success": False, "error": "Access denied: Target path outside allowed directories"}), 403

    try:
        target.mkdir(parents=True, exist_ok=False)
        return jsonify({"success": True, "message": f"Created folder '{target.name}'"})
    except FileExistsError:
        return jsonify({"success": False, "error": f"Folder '{target.name}' already exists"}), 409
    except PermissionError:
        code, _, err = run_cmd(["mkdir", "-p", str(target)], as_sudo=True)
        if code == 0:
            return jsonify({"success": True, "message": f"Created folder '{target.name}' via sudo."})
        return jsonify({"success": False, "error": f"Permission denied: {err}"}), 403
    except Exception as e:
        return jsonify({"success": False, "error": str(e)}), 500

@app.route("/api/files/rename", methods=["POST"])
def api_rename():
    """Renames or moves a file or folder inside allowed directories."""
    data = request.json or {}
    old_path = Path(data.get("old_path", ""))
    new_name = os.path.basename(data.get("new_name", "").strip())

    if not new_name or new_name in (".", ".."):
        return jsonify({"success": False, "error": "Invalid new name"}), 400

    new_path = old_path.parent / new_name

    if not is_safe_path(old_path) or not is_safe_path(new_path):
        return jsonify({"success": False, "error": "Access denied: Path outside allowed directories"}), 403

    if not old_path.exists():
        return jsonify({"success": False, "error": "Source item does not exist"}), 404

    if new_path.exists():
        return jsonify({"success": False, "error": f"'{new_name}' already exists"}), 409

    try:
        old_path.rename(new_path)
        return jsonify({"success": True, "message": f"Renamed to '{new_name}'"})
    except PermissionError:
        code, _, err = run_cmd(["mv", str(old_path), str(new_path)], as_sudo=True)
        if code == 0:
            return jsonify({"success": True, "message": f"Renamed to '{new_name}' via sudo."})
        return jsonify({"success": False, "error": f"Permission denied: {err}"}), 403
    except Exception as e:
        return jsonify({"success": False, "error": str(e)}), 500

@app.route("/api/files/upload", methods=["POST"])
def api_upload():
    """Uploads one or more files into an allowed directory."""
    target_dir_str = request.form.get("target_dir", "/srv/nfs/general")
    target_dir = Path(target_dir_str)

    if not is_safe_path(target_dir) or not target_dir.is_dir():
        return jsonify({"success": False, "error": "Access denied or invalid target directory"}), 403

    files = request.files.getlist("files")
    if not files:
        return jsonify({"success": False, "error": "No files provided"}), 400

    saved = []
    errors = []
    for f in files:
        filename = os.path.basename(f.filename or "").strip()
        if not filename or filename in (".", ".."):
            continue
        dest = target_dir / filename
        if not is_safe_path(dest):
            errors.append(f"{filename}: invalid path")
            continue
        try:
            f.save(str(dest))
            saved.append(filename)
        except Exception as e:
            errors.append(f"{filename}: {e}")

    if not saved and errors:
        return jsonify({"success": False, "error": "; ".join(errors)}), 500

    return jsonify({
        "success": True,
        "message": f"Uploaded {len(saved)} file(s)",
        "saved": saved,
        "errors": errors
    })

@app.route("/api/files/delete", methods=["POST"])
def api_delete_file():
    """Deletes a file or directory."""
    data = request.json or {}
    path_str = data.get("path", "")
    target = Path(path_str)

    if not is_safe_path(target):
        return jsonify({"success": False, "error": "Access denied: Path outside allowed directories"}), 403

    if not target.exists():
        return jsonify({"success": False, "error": "File does not exist"}), 404

    try:
        if target.is_dir():
            shutil.rmtree(target)
        else:
            target.unlink()
        return jsonify({"success": True, "message": f"Deleted {target.name}"})
    except Exception:
        # Fallback to sudo rm
        code, _, err = run_cmd(["rm", "-rf", str(target)], as_sudo=True)
        if code == 0:
            return jsonify({"success": True, "message": f"Deleted {target.name} via sudo."})
        return jsonify({"success": False, "error": err}), 500

@app.route("/api/action/setup-server", methods=["POST"])
def api_setup_server():
    """Runs setup_server.sh with target subnet."""
    data = request.json or {}
    subnet = data.get("subnet", "127.0.0.1").strip() or "127.0.0.1"
    script = SCRIPTS_DIR / "setup_server.sh"

    code, out, err = run_cmd([str(script), subnet], as_sudo=True)
    return jsonify({
        "success": (code == 0),
        "code": code,
        "output": out or err
    })

@app.route("/api/action/mount", methods=["POST"])
def api_mount():
    """Mounts a remote share to a local mount point."""
    data = request.json or {}
    server_ip = data.get("server_ip", "127.0.0.1").strip()
    remote_share = data.get("remote_share", "/srv/nfs/general").strip()
    mount_point = data.get("mount_point", "/mnt/nfs/general").strip()
    enable_fstab = "true" if data.get("enable_fstab") else "false"

    script = SCRIPTS_DIR / "setup_client.sh"
    code, out, err = run_cmd([str(script), server_ip, remote_share, mount_point, enable_fstab], as_sudo=True)
    return jsonify({
        "success": (code == 0),
        "code": code,
        "output": out or err
    })

@app.route("/api/action/unmount", methods=["POST"])
def api_unmount():
    """Unmounts a specified mount point."""
    data = request.json or {}
    mount_point = data.get("mount_point", "").strip()
    if not mount_point:
        return jsonify({"success": False, "error": "Mount point cannot be empty"}), 400

    code, out, err = run_cmd(["umount", "-f", "-l", mount_point], as_sudo=True)
    return jsonify({
        "success": (code == 0),
        "code": code,
        "output": f"Unmounted {mount_point}" if code == 0 else err
    })

@app.route("/api/action/test-suite", methods=["POST"])
def api_test_suite():
    """Executes test_suite.sh and returns raw test output."""
    data = request.json or {}
    server_ip = data.get("server_ip", "127.0.0.1").strip() or "127.0.0.1"
    script = SCRIPTS_DIR / "test_suite.sh"

    code, out, err = run_cmd([str(script), server_ip], as_sudo=True)
    # Strip ANSI color codes for clean HTML display
    clean_out = subprocess.run(
        ["sed", "-r", "s/\\x1B\\[[0-9;]*[mK]//g"],
        input=out or err,
        capture_output=True,
        text=True
    ).stdout

    return jsonify({
        "success": (code == 0),
        "code": code,
        "output": clean_out
    })

@app.route("/api/action/benchmark", methods=["POST"])
def api_benchmark():
    """Executes a 16MB write and read benchmark on a mounted directory."""
    data = request.json or {}
    target_dir = data.get("target_dir", "/mnt/nfs/general").strip()
    test_file = Path(target_dir) / f"bench_web_{int(time.time())}.bin"

    try:
        # 16MB Write Benchmark
        t0 = time.perf_counter()
        code, _, err = run_cmd(
            f"dd if=/dev/zero of={test_file} bs=1M count=16 conv=fdatasync status=none",
            as_sudo=True
        )
        t_write = (time.perf_counter() - t0) * 1000

        if code != 0:
            return jsonify({"success": False, "error": f"Write benchmark failed: {err}"}), 500

        # Read Benchmark
        t0 = time.perf_counter()
        code, _, err = run_cmd(
            f"dd if={test_file} of=/dev/null bs=1M status=none",
            as_sudo=True
        )
        t_read = (time.perf_counter() - t0) * 1000

        # Cleanup
        run_cmd(["rm", "-f", str(test_file)], as_sudo=True)

        write_mbps = (16 / (t_write / 1000)) if t_write > 0 else 0
        read_mbps = (16 / (t_read / 1000)) if t_read > 0 else 0

        return jsonify({
            "success": True,
            "write_latency_ms": round(t_write, 2),
            "read_latency_ms": round(t_read, 2),
            "write_throughput_mbps": round(write_mbps, 2),
            "read_throughput_mbps": round(read_mbps, 2)
        })
    except Exception as e:
        return jsonify({"success": False, "error": str(e)}), 500

if __name__ == "__main__":
    host = os.environ.get("HOST", "0.0.0.0")
    port = int(os.environ.get("PORT", 5000))
    print(f"\n=======================================================")
    print(f"  NFS Lab Web UI running at: http://localhost:{port}")
    print(f"=======================================================\n")
    app.run(host=host, port=port, debug=False)
