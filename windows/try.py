#!/usr/bin/env python3
"""The window for Windows, tried on a Mac: the same pages and the same core, in the browser.

    python3 windows/try.py                 a library of its own, thrown away afterwards
    python3 windows/try.py --db my.sqlite  a library that stays

Only this computer can reach it, and only with the key in the address."""
import argparse, http.server, json, os, queue, secrets, subprocess, sys, tempfile, threading, webbrowser

HERE = os.path.dirname(os.path.abspath(__file__))
UI = os.path.join(HERE, "ui")
KINDS = {".html": "text/html; charset=utf-8", ".css": "text/css", ".js": "text/javascript", ".webp": "image/webp", ".woff2": "font/woff2"}


class Core:
    """The core, spoken to line by line. Everything it says goes to whoever listens; answers this script asked for itself stay here."""

    def __init__(self, command):
        self.p = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, encoding="utf8", bufsize=1)
        self.lock, self.listeners, self.own, self.n = threading.Lock(), [], {}, 0
        threading.Thread(target=self.read, daemon=True).start()

    def read(self):
        for line in self.p.stdout:
            try:
                i = json.loads(line).get("id")
            except ValueError:
                continue
            if isinstance(i, int) and i < 0:
                self.own.pop(i).put(json.loads(line))
            else:
                for q in list(self.listeners):
                    q.put(line)

    def send(self, line):
        with self.lock:
            self.p.stdin.write(line.replace("\n", " ") + "\n"); self.p.stdin.flush()

    def ask(self, what, **more):
        with self.lock:
            self.n -= 1; i = self.n; q = self.own[i] = queue.Queue()
        self.send(json.dumps({**more, "id": i, "do": what}))
        return q.get(timeout=10)


def choose_folder():
    r = subprocess.run(["osascript", "-e", 'POSIX path of (choose folder with prompt "Which folder should Sheaf read?")'], capture_output=True, text=True)
    return r.stdout.strip() or None


def make_handler(core, key, folder):
    class Handler(http.server.BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"
        def log_message(self, *a): pass

        def give(self, code, body=b"", kind="application/json"):
            self.send_response(code); self.send_header("Content-Type", kind); self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store"); self.end_headers(); self.wfile.write(body)

        def allowed(self):
            # Another page in the same browser neither knows the key nor may send this header here.
            return self.headers.get("Host", "").split(":")[0] == "127.0.0.1" and secrets.compare_digest(self.headers.get("X-Sheaf-Key", ""), key)

        def do_GET(self):
            path = self.path.split("?")[0]
            if path == "/said":
                if not self.allowed(): return self.give(403)
                self.send_response(200); self.send_header("Content-Type", "text/plain; charset=utf-8"); self.send_header("Connection", "close"); self.end_headers()
                q = queue.Queue(); core.listeners.append(q)
                try:
                    self.wfile.write(b"\n"); self.wfile.flush()
                    while True: self.wfile.write(q.get().encode()); self.wfile.flush()
                except OSError: pass
                finally: core.listeners.remove(q); self.close_connection = True
                return
            f = os.path.realpath(os.path.join(UI, path.lstrip("/") or "index.html"))
            if not f.startswith(os.path.realpath(UI) + os.sep) or not os.path.isfile(f): return self.give(404)
            self.give(200, open(f, "rb").read(), KINDS.get(os.path.splitext(f)[1], "application/octet-stream"))

        def do_POST(self):
            if not self.allowed(): return self.give(403)
            body = self.rfile.read(int(self.headers.get("Content-Length", 0))).decode()
            if self.path == "/ask": core.send(body); return self.give(200, b"{}")
            if self.path != "/host": return self.give(404)
            m, out = json.loads(body), {}
            if m["what"] == "folder": out = {"path": folder or choose_folder()}
            elif m["what"] in ("open", "show"):
                path = core.ask("file", file=m["file"]).get("ok", {}).get("path")
                if path: subprocess.run(["open", *(["-R"] if m["what"] == "show" else []), path])
            self.give(200, json.dumps(out).encode())
    return Handler


if __name__ == "__main__":
    a = argparse.ArgumentParser()
    a.add_argument("--db"); a.add_argument("--core", help="another core to talk to"); a.add_argument("--folder", help="given instead of asking"); a.add_argument("--no-open", action="store_true")
    o = a.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        command = o.core.split() if o.core else [os.path.join(HERE, "..", ".build-portable", "release", "sheaf-cli"), "--db", o.db or os.path.join(tmp, "try.sqlite"), "serve"]
        core, key = Core(command), secrets.token_urlsafe(16)
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), make_handler(core, key, o.folder)); server.daemon_threads = True
        url = f"http://127.0.0.1:{server.server_port}/?key={key}"
        print(url, "\nControl C stops it.", flush=True)
        if not o.no_open: webbrowser.open(url)
        try: server.serve_forever()
        except KeyboardInterrupt: pass
        finally: core.p.stdin.close(); core.p.wait(5)
