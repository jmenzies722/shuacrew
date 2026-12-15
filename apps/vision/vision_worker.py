"""Shua's local eyes: a GUI grounding model (UI-Venus-1.5-2B on MLX) kept warm beside the app.

Protocol, over a Unix domain socket (owner-only folder), one JSON header line per message, sometimes followed by raw
bytes:
  {"op":"frame","id":7,"w":1568,"h":1013,"bpr":6272,"bytes":N}\n + N bytes of BGRA
      The newest settled screen. Its picture is read at once, in the background (the slow part, ~4.5 s on an M1
      Pro), so questions about it only cost their own words (~0.3 s). A newer frame replaces one still waiting.
  {"op":"ground","target":"the gear icon","frame":7}\n
      -> {"ok":true,"x":0.512,"y":0.088,"ms":281,"frame":7,"raw":"[512, 88]"} (x, y: 0..1 of the frame)
      -> {"ok":false,"why":"..."}
  {"op":"ping"}\n -> {"ok":true,"model":"venus-2b","ready":true,"frame":7,"warm":true}
Nothing is written to disk and nothing goes over the network (HF_HUB_OFFLINE is set by the app): frames live in
memory until the next one arrives.
"""
from __future__ import annotations

import json
import os
import queue
import socket
import sys
import threading
import time

from PIL import Image

# Run with -I (the app does): the script's own folder isn't on the path then, and grounders.py lives beside it.
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from grounders import Grounder  # noqa: E402

MODEL = os.environ.get("SHUA_VISION_MODEL", "venus-2b")
# A warm question: shares the picture and the fixed instruction words with every real question.
WARM_TARGET = "the Apple menu"


class Eyes:
    def __init__(self) -> None:
        self.g = Grounder(MODEL)
        self.jobs: "queue.Queue[tuple]" = queue.Queue()
        self.lock = threading.Lock()
        self.frame_id = -1
        self.image: Image.Image | None = None
        self.cache = None
        self.warm = False
        self.pending_frame: tuple | None = None
        # One tiny question first: MLX builds its GPU kernels on first use (seconds), better now than on a real ask.
        t = time.time()
        try:
            self.g.ground(Image.new("RGB", (448, 280), (30, 30, 30)), WARM_TARGET)
        except Exception as e:
            log(f"warm-up failed: {e}")
        log(f"ready: {MODEL} loaded in {self.g.load_ms} ms, warmed in {int((time.time() - t) * 1000)} ms")
        threading.Thread(target=self.run, daemon=True).start()

    # All model work happens on this one thread (MLX is not shared across threads here).
    def run(self) -> None:
        while True:
            job = self.jobs.get()
            kind = job[0]
            if kind == "frame":
                with self.lock:
                    pending, self.pending_frame = self.pending_frame, None
                if pending is None:
                    continue
                fid, image = pending
                self.start_frame(fid, image)
            elif kind == "ground":
                _, target, want, zoom, reply = job
                # A newer frame waiting to be read comes first: questions are about the screen as it is now.
                with self.lock:
                    pending, self.pending_frame = self.pending_frame, None
                if pending is not None:
                    self.start_frame(*pending)
                reply(self.ground(target, want, zoom))

    def start_frame(self, fid: int, image: Image.Image) -> None:
        from mlx_vlm.generate.common import PromptCacheState

        t = time.time()
        self.frame_id, self.image, self.cache, self.warm = fid, image, PromptCacheState(), False
        try:
            self.g.ground(image, WARM_TARGET, cache=self.cache)
            self.warm = True
            log(f"frame {fid}: read in {int((time.time() - t) * 1000)} ms")
        except Exception as e:  # a broken frame must not stop the eyes
            log(f"frame {fid}: read failed: {e}")
            self.cache = None

    def ground(self, target: str, want: int | None, zoom: bool = False) -> dict:
        if self.image is None:
            return {"ok": False, "why": "no frame yet"}
        if want is not None and want != self.frame_id:
            return {"ok": False, "why": f"frame {want} is gone (now {self.frame_id})"}
        p = self.g.ground(self.image, target, cache=self.cache)
        if zoom and p.x >= 0:
            p = self.zoom(target, p)
        if p.x < 0:
            return {"ok": False, "why": "not found", "raw": p.raw.strip()[-60:], "ms": p.ms, "frame": self.frame_id}
        return {"ok": True, "x": round(p.x, 4), "y": round(p.y, 4), "ms": p.ms, "frame": self.frame_id, "raw": p.raw.strip()[-60:]}

    def zoom(self, target: str, first):
        """Second look: a crop around the first guess (~40% of the screen each way), shown at twice the size.
        Measured on 40 controls of a real screen: 20 → 25 inside the real box, ~2.7 s more. The app asks for it
        only when the first guess isn't confirmed by the control the Mac finds there."""
        from grounders import Point

        image = self.image
        w, h = image.size
        cw, ch = int(w * 0.41), int(h * 0.41)
        cx, cy = first.x * w, first.y * h
        x0 = int(min(max(cx - cw / 2, 0), w - cw))
        y0 = int(min(max(cy - ch / 2, 0), h - ch))
        crop = image.crop((x0, y0, x0 + cw, y0 + ch)).resize((cw * 2, ch * 2), Image.Resampling.LANCZOS)
        q = self.g.ground(crop, target)
        if q.x < 0:
            return first
        return Point((x0 + q.x * cw) / w, (y0 + q.y * ch) / h, q.raw, first.ms + q.ms)

    def frame(self, fid: int, w: int, h: int, bpr: int, data: bytes) -> None:
        image = Image.frombuffer("RGBA", (w, h), data, "raw", "BGRA", bpr, 1).convert("RGB")
        with self.lock:
            self.pending_frame = (fid, image)
        self.jobs.put(("frame",))


def log(line: str) -> None:
    print(f"vision: {line}", file=sys.stderr, flush=True)


def recv_exact(conn: socket.socket, n: int) -> bytes:
    buf = bytearray()
    while len(buf) < n:
        chunk = conn.recv(min(1 << 20, n - len(buf)))
        if not chunk:
            raise ConnectionError("closed")
        buf += chunk
    return bytes(buf)


def serve(eyes: Eyes, path: str) -> None:
    if os.path.exists(path):
        os.unlink(path)
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    old = os.umask(0o077)
    s.bind(path)
    os.umask(old)
    s.listen(4)
    print("READY", flush=True)

    def handle(conn: socket.socket) -> None:
        f = conn.makefile("rb")
        try:
            while True:
                line = f.readline()
                if not line:
                    return
                msg = json.loads(line)
                op = msg.get("op")
                if op == "frame":
                    n = int(msg["bytes"])
                    data = f.read(n)
                    if len(data) != n:
                        return
                    eyes.frame(int(msg["id"]), int(msg["w"]), int(msg["h"]), int(msg["bpr"]), data)
                    conn.sendall(b'{"ok":true}\n')
                elif op == "ground":
                    done = threading.Event()
                    out: dict = {}

                    def reply(r: dict) -> None:
                        out.update(r)
                        done.set()

                    eyes.jobs.put(("ground", str(msg.get("target", ""))[:200], msg.get("frame"), bool(msg.get("zoom")), reply))
                    done.wait(timeout=30)
                    conn.sendall((json.dumps(out or {"ok": False, "why": "timed out"}) + "\n").encode())
                elif op == "ping":
                    conn.sendall((json.dumps({"ok": True, "model": MODEL, "ready": True, "frame": eyes.frame_id, "warm": eyes.warm}) + "\n").encode())
                else:
                    conn.sendall(b'{"ok":false,"why":"unknown op"}\n')
        except (ConnectionError, json.JSONDecodeError, ValueError) as e:
            log(f"connection: {e}")
        finally:
            conn.close()

    while True:
        conn, _ = s.accept()
        threading.Thread(target=handle, args=(conn,), daemon=True).start()


if __name__ == "__main__":
    serve(Eyes(), sys.argv[1])
