"""Exercise the published Avalonia client with delayed file responses on loopback.

python test_file_cards.py <KitelineApp[.exe]> result.png [--switch | --search]
Use --capture-only on a machine without Pillow, then --verify result.png elsewhere.
"""
import argparse
import base64
import hashlib
import json
import os
import secrets
import struct
import subprocess
import tempfile
import threading
import time
import zlib
from collections import Counter
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

COLORS = {"single": (246, 0, 204), "info": (0, 234, 69), "thumb": (27, 44, 241)}
KEY = "local#cards"
PATHS = [f"/demo/{name}.png" for name in COLORS]


def thumbnail(rgb):
    def chunk(tag, payload):
        return (struct.pack(">I", len(payload)) + tag + payload
                + struct.pack(">I", zlib.crc32(tag + payload)))

    header = struct.pack(">2I5B", 300, 72, 8, 2, 0, 0, 0)
    pixels = zlib.compress((b"\0" + bytes(rgb) * 300) * 72)
    data = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", pixels) + chunk(b"IEND", b"")
    return base64.b64encode(data).decode()


def verify(path, search):
    from PIL import Image
    with Image.open(path) as image:
        rgb = image.convert("RGB")
        rows = [rgb.crop((0, y, rgb.width, y + 1)).tobytes() for y in range(rgb.height)]
    if search:
        # Two 128-point square tiles on a 2x screenshot, rounded corners excluded.
        width = max(row.count(bytes(COLORS["single"])) for row in rows)
        print(path, "search thumbnail pixels", width)
        assert 490 <= width <= 512, width
        return
    counts = {}
    for name, color in COLORS.items():
        bands = [row.count(bytes(color)) > 160 for row in rows]
        counts[name] = sum(on and (i == 0 or not bands[i - 1]) for i, on in enumerate(bands))
    print(path, counts)
    assert counts == {"single": 1, "info": 2, "thumb": 2}, counts


def capture(app, output, switch, search):
    def now():
        return int(time.time() * 1000)

    session = dict(key=KEY, sessionId="cards", sourceId="local", sourceName="QA",
                   cwd="/demo", cwdShort="demo", title="Codex", agent="codex", lastActive=now(),
                   updatedAt=now(), startedAt=now(), activity="busy", live=True)
    state = dict(name="QA", sessions=[session], sources=[dict(id="local", name="QA", kind="local", online=True)],
                 mobile=dict(enabled=True), pro=True, features=["fileCards"], errors=[])
    history, info, thumb, stop = (threading.Event() for _ in range(4))
    items = [dict(t="user", id="1.0", text="preview", ts=now())]
    queries, previews = [], []

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def events(self):
            def send(event, data):
                self.wfile.write(f"event: {event}\ndata: {json.dumps(data)}\n\n".encode())
                self.wfile.flush()

            def post(kind, text):
                message = dict(t=kind, text=text, id=f"{len(items)+1}.0", ts=now(),
                               name="list_agents", input={}, ok=True)
                items.append(message)
                send("entries", dict(key=KEY, items=[message]))

            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.end_headers()
            send("state", state)
            if search:
                stop.wait(90)
                return
            if not history.wait(10):
                return
            time.sleep(.45)
            post("text", "[original](/demo/single.png) [missing](/demo/missing.png)")
            time.sleep(.16)
            post("tool", "list_agents")
            time.sleep(.33)
            post("text", "[info A](/demo/info.png)")
            info.wait(3)
            time.sleep(.16)
            post("text", "[info B](/demo/info.png) [private](/demo/secret.png)")
            time.sleep(.22)
            post("text", "[thumb A](/demo/thumb.png)")
            thumb.wait(3)
            time.sleep(.16)
            post("text", "[thumb B](/demo/thumb.png)")
            stop.wait(90)

        def do_GET(self):
            url = urlsplit(self.path)
            route = url.path.split("/")[-1]
            query = {k: values[0] for k, values in parse_qs(url.query).items()}
            response = {"ok": True}
            if route == "events":
                return self.events()
            if route == "state":
                response = state
            if route == "history":
                response = dict(items=items.copy(), hasMore=False, session=session)
                history.set()
            if route == "finds":
                images = [dict(id=str(i), path=PATHS[0], name="single.png") for i in range(2)]
                response = dict(kinds=dict(image=images), counts=dict(image=len(images)))
            if route == "fileinfo":
                paths = json.loads(query["paths"])
                queries.extend(paths)
                if PATHS[1] in paths:
                    info.set()
                    time.sleep(3 if switch else 1.6)
                response = dict(files=[
                    dict(ref=p, error="missing") if "missing" in p else
                    dict(ref=p, path=p, name=Path(p).name, size=389, mtime=1, secret="secret" in p)
                    for p in paths])
            if route == "filethumb":
                path = query["path"]
                previews.append(path)
                if search:
                    time.sleep(1)
                if path == PATHS[2]:
                    thumb.set()
                    time.sleep(3 if switch else 1.5)
                if path in PATHS:
                    response = dict(thumb=thumbnail(COLORS[Path(path).stem]))
            raw = json.dumps(response).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)

        do_POST = do_GET

    print("DLL", hashlib.sha256(app.with_suffix(".dll").read_bytes()).hexdigest(), flush=True)
    wait = f"wait:2;select:;wait:0.3;select:{KEY};wait:6" if switch else "wait:7"
    if search:
        wait = "wait:1;action:search;wait:0.5;findtab:image;wait:3"
    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server, tempfile.TemporaryDirectory() as tmp:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            subprocess.run([str(app), "--server", f"http://127.0.0.1:{server.server_port}",
                            "--render", str(output), "--lang", "zh", "--size", "1140x1920",
                            "--steps", f"select:{KEY};{wait};{'dialogshot' if search else 'shot'}:{output}"],
                           env=dict(os.environ, KITELINE_CONFIG_DIR=tmp, KITELINE_TOKEN=secrets.token_hex(20)),
                           timeout=180, check=True)
        finally:
            stop.set()
            server.shutdown()
    print("info", queries, "thumb", previews)
    if search:
        assert previews == [PATHS[0]], previews
        return
    assert Counter(queries) == Counter(PATHS + ["/demo/missing.png", "/demo/secret.png"])
    assert Counter(previews) == Counter(PATHS)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path, nargs="?")
    parser.add_argument("output", type=Path)
    scenario = parser.add_mutually_exclusive_group()
    scenario.add_argument("--switch", action="store_true")
    scenario.add_argument("--search", action="store_true")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--verify", action="store_true")
    mode.add_argument("--capture-only", action="store_true")
    args = parser.parse_args()
    if not args.verify:
        if not args.app:
            parser.error("specify KitelineApp or --verify")
        capture(args.app.resolve(), args.output, args.switch, args.search)
    if not args.capture_only:
        verify(args.output, args.search)
