#!/usr/bin/env python3
"""Cloud Offline — shows which Dropbox and Google Drive files are downloaded locally.

Run: python3 server.py  (opens http://127.0.0.1:8765)
Offline files are detected by the macOS SF_DATALESS flag (online-only = dataless).
"""
import heapq
import json
import os
import subprocess
import sys
import threading
import time
import urllib.parse
import webbrowser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = 8765
HERE = os.path.dirname(os.path.abspath(__file__))
CLOUD = os.path.expanduser("~/Library/CloudStorage")
DATALESS = 0x40000000
HELPER = os.path.join(HERE, "fpctl")
TOP_N = 300


def providers():
    out = []
    if not os.path.isdir(CLOUD):
        return out
    for name in sorted(os.listdir(CLOUD)):
        p = os.path.join(CLOUD, name)
        if not os.path.isdir(p) or name.startswith("."):
            continue
        if name.startswith("Dropbox"):
            label, kind = name, "dropbox"
        elif name.startswith("GoogleDrive-"):
            label, kind = "Drive · " + name[len("GoogleDrive-"):], "drive"
        else:
            label, kind = name, "other"
        out.append({"id": name, "label": label, "kind": kind, "path": p})
    return out


class Scan:
    """Per-folder aggregates: local/total size and counts."""

    def __init__(self):
        self.lock = threading.Lock()
        self.dirs = {}  # path -> [local_bytes, total_bytes, local_files, total_files]
        self.top_files = []  # (local_bytes, path)
        self.state = "idle"
        self.progress = 0
        self.started = self.finished = None

    def run(self):
        with self.lock:
            if self.state == "scanning":
                return
            self.state = "scanning"
        self.started, self.progress = time.time(), 0
        dirs, top = {}, []
        for prov in providers():
            self._walk(prov["path"], dirs, top)
        with self.lock:
            self.dirs = dirs
            self.top_files = sorted(top, reverse=True)
            self.state = "done"
            self.finished = time.time()

    def _walk(self, root, dirs, top):
        # iterative post-order: collect first, then aggregate bottom-up
        order, stack = [], [root]
        while stack:
            d = stack.pop()
            order.append(d)
            agg = [0, 0, 0, 0]
            try:
                entries = list(os.scandir(d))
            except OSError:
                dirs[d] = agg
                continue
            for e in entries:
                try:
                    st = e.stat(follow_symlinks=False)
                except OSError:
                    continue
                if e.is_dir(follow_symlinks=False):
                    if not st.st_flags & DATALESS:
                        stack.append(e.path)
                    continue
                agg[1] += st.st_size
                agg[3] += 1
                if not st.st_flags & DATALESS:
                    lb = st.st_blocks * 512
                    agg[0] += lb
                    agg[2] += 1
                    if lb > 0:
                        if len(top) < TOP_N:
                            heapq.heappush(top, (lb, e.path))
                        elif lb > top[0][0]:
                            heapq.heapreplace(top, (lb, e.path))
            self.progress += len(entries)
            dirs[d] = agg
        for d in reversed(order):
            if d == root:
                continue
            parent = os.path.dirname(d)
            if parent in dirs:
                a, b = dirs[parent], dirs[d]
                for i in range(4):
                    a[i] += b[i]

    def status(self):
        return {
            "state": self.state,
            "progress": self.progress,
            "finished": self.finished,
            "seconds": round((self.finished or time.time()) - self.started, 1) if self.started else None,
        }


SCAN = Scan()


def inside_cloud(path):
    real = os.path.realpath(path)
    return real == CLOUD or real.startswith(CLOUD + os.sep)


def list_dir(path):
    items = []
    for e in os.scandir(path):
        if e.name.startswith(".") or e.name == "Icon\r":
            continue
        try:
            st = e.stat(follow_symlinks=False)
        except OSError:
            continue
        isdir = e.is_dir(follow_symlinks=False)
        dataless = bool(st.st_flags & DATALESS)
        if isdir:
            agg = SCAN.dirs.get(e.path)
            if agg is None:
                agg = [0, 0, 0, 0]
                known = False
            else:
                known = True
            items.append({"name": e.name, "path": e.path, "dir": True, "local": agg[0], "total": agg[1],
                          "localFiles": agg[2], "files": agg[3], "known": known, "dataless": dataless})
        else:
            lb = 0 if dataless else st.st_blocks * 512
            items.append({"name": e.name, "path": e.path, "dir": False, "local": lb, "total": st.st_size,
                          "localFiles": 0 if dataless else 1, "files": 1, "known": True, "dataless": dataless})
    items.sort(key=lambda x: (-x["local"], -x["total"], x["name"].lower()))
    return items


def run_helper(action, path):
    if not os.path.exists(HELPER):
        src = os.path.join(HERE, "fpctl.swift")
        subprocess.run(["swiftc", "-O", src, "-o", HELPER], check=True)
    r = subprocess.run([HELPER, action, path], capture_output=True, text=True, timeout=120)
    return (r.stdout + r.stderr).strip()


def refresh_entry(path):
    """After a change, recompute one item and propagate the difference to its parents."""
    if os.path.isdir(path):
        tmp = Scan()
        dirs, top = {}, []
        tmp._walk(path, dirs, top)
        new = dirs.get(path, [0, 0, 0, 0])
        old = SCAN.dirs.get(path, [0, 0, 0, 0])
        with SCAN.lock:
            SCAN.dirs.update(dirs)
    else:
        try:
            st = os.stat(path, follow_symlinks=False)
            dl = st.st_flags & DATALESS
            new = [0 if dl else st.st_blocks * 512, st.st_size, 0 if dl else 1, 1]
        except OSError:
            return
        old = None
    if old is None:
        return  # for files the previous state is not known exactly → just rescan the folder
    delta = [n - o for n, o in zip(new, old)]
    p = os.path.dirname(path)
    with SCAN.lock:
        while p in SCAN.dirs:
            for i in range(4):
                SCAN.dirs[p][i] += delta[i]
            p = os.path.dirname(p)


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def send_json(self, obj, code=200):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        u = urllib.parse.urlparse(self.path)
        q = dict(urllib.parse.parse_qsl(u.query))
        if u.path == "/":
            with open(os.path.join(HERE, "index.html"), "rb") as f:
                body = f.read()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.end_headers()
            self.wfile.write(body)
        elif u.path == "/api/status":
            provs = providers()
            for p in provs:
                agg = SCAN.dirs.get(p["path"])
                p["local"], p["total"] = (agg[0], agg[1]) if agg else (None, None)
                p["localFiles"], p["files"] = (agg[2], agg[3]) if agg else (None, None)
            self.send_json({"scan": SCAN.status(), "providers": provs})
        elif u.path == "/api/list":
            path = q.get("path", "")
            if not inside_cloud(path) or not os.path.isdir(path):
                return self.send_json({"error": "bad path"}, 400)
            self.send_json({"path": path, "items": list_dir(path)})
        elif u.path == "/api/top":
            with SCAN.lock:
                top = list(SCAN.top_files)
            res = []
            for lb, p in top:
                try:
                    st = os.stat(p, follow_symlinks=False)
                    if st.st_flags & DATALESS:
                        continue
                except OSError:
                    continue
                res.append({"path": p, "name": os.path.basename(p), "local": lb})
            self.send_json({"items": res})
        else:
            self.send_json({"error": "not found"}, 404)

    def do_POST(self):
        u = urllib.parse.urlparse(self.path)
        length = int(self.headers.get("Content-Length") or 0)
        data = json.loads(self.rfile.read(length) or b"{}")
        if u.path == "/api/rescan":
            threading.Thread(target=SCAN.run, daemon=True).start()
            return self.send_json({"ok": True})
        if u.path in ("/api/evict", "/api/download", "/api/reveal"):
            path = data.get("path", "")
            if not inside_cloud(path) or not os.path.exists(path):
                return self.send_json({"error": "bad path"}, 400)
            if u.path == "/api/reveal":
                subprocess.run(["open", "-R", path])
                return self.send_json({"ok": True})
            action = "evict" if u.path == "/api/evict" else "download"
            try:
                out = run_helper(action, path)
            except Exception as e:  # noqa
                return self.send_json({"error": str(e)}, 500)
            if action == "evict":
                time.sleep(0.5)
                refresh_entry(path)
            return self.send_json({"ok": out.startswith("ok"), "message": out})
        self.send_json({"error": "not found"}, 404)


def main():
    threading.Thread(target=SCAN.run, daemon=True).start()
    try:
        srv = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
    except OSError:
        print("Server is already running – opening the browser.")
        webbrowser.open(f"http://127.0.0.1:{PORT}")
        return
    url = f"http://127.0.0.1:{PORT}"
    print("Cloud Offline is running at", url, "(Ctrl+C to quit)")
    if "--no-open" not in sys.argv:
        webbrowser.open(url)
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
