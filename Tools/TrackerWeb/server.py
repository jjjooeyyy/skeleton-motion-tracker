"""Single local analysis slot. No file URLs or user-supplied paths."""
import json
import subprocess
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

HERE = Path(__file__).resolve().parent
CACHE = HERE.parents[1] / "research/cache/web"
HOST = "127.0.0.1:8765"
SLOT = threading.Lock()
FILES = {"/": ("index.html", "text/html"), "/app.js": ("app.js", "text/javascript"),
         "/style.css": ("style.css", "text/css"), "/demo": ("demo.html", "text/html"),
         "/demo.js": ("demo.js", "text/javascript"), "/demo.css": ("demo.css", "text/css"),
         "/activity.js": ("activity.js", "text/javascript"), "/second.json": ("second.json", "application/json"),
         "/poses.js": ("poses.js", "text/javascript"), "/third.json": ("third.json", "application/json"),
         "/fourth.json": ("fourth.json", "application/json"), "/fifth.json": ("fifth.json", "application/json"),
         "/sixth.json": ("sixth.json", "application/json"), "/squat.json": ("squat.json", "application/json")}


def analyze(folder, exercise, start, end):
    stream = folder / "stream.json"
    subprocess.run([CACHE / "build/release/tracker-eval", "run", folder / "clip.mp4",
                    "--out", folder, "--exercise", exercise, "--start", str(start),
                    "--duration", str(end - start), "--max-frames", "3601", "--stream", stream],
                   check=True, timeout=180, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    rows = json.loads(stream.read_bytes())["records"]
    if not rows or len(rows) > 3600:
        raise ValueError
    return json.dumps(rows, allow_nan=False).encode()


class Handler(BaseHTTPRequestHandler):
    timeout = 30

    def reply(self, status, body, mime="text/plain"):
        self.send_response(status)
        self.send_header("Content-Type", mime + "; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Content-Security-Policy", "default-src 'self'; media-src blob:; frame-ancestors 'none'; base-uri 'none'")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.headers.get("Host") != HOST or self.path not in FILES:
            return self.reply(404, b"")
        name, mime = FILES[self.path]
        self.reply(200, (HERE / name).read_bytes(), mime)

    def do_POST(self):
        h = self.headers
        if (h.get("Host") != HOST or h.get("Origin") != "http://" + HOST
                or self.path != "/analyze" or "Transfer-Encoding" in h
                or h.get("Content-Type") != "application/octet-stream"):
            return self.reply(403, b"")
        try:
            size = int(h.get("Content-Length", "0"))
            exercise = h.get("X-Exercise", "auto")
            start, end = float(h.get("X-Start", "")), float(h.get("X-End", ""))
            if (exercise not in ("auto", "pushUp", "squat", "bicepCurl")
                    or not 0 <= start < end <= start + 60 or not 16 <= size <= 512 * 1024**2):
                raise ValueError
        except ValueError:
            return self.reply(400, b"")
        if not SLOT.acquire(False):
            return self.reply(409, b"")
        try:
            with tempfile.TemporaryDirectory(dir=CACHE, prefix="job-") as path:
                folder = Path(path)
                with (folder / "clip.mp4").open("xb") as dest:
                    header = self.rfile.read(16)
                    if header[4:8] != b"ftyp":
                        raise ValueError
                    dest.write(header)
                    remaining = size - 16
                    while remaining:
                        data = self.rfile.read(min(remaining, 1024**2))
                        if not data:
                            raise ValueError
                        dest.write(data)
                        remaining -= len(data)
                body = analyze(folder, exercise, start, end)
        except subprocess.TimeoutExpired:
            return self.reply(504, b"")
        except (ValueError, OSError, subprocess.CalledProcessError):
            return self.reply(422, b"")
        finally:
            SLOT.release()
        self.reply(200, body, "application/json")


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", 8765), Handler).serve_forever()
