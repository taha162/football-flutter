"""Temporary: the app under tool/look asks here for a picture of the virtual iPhone, or for another setting of it."""
import http.server, os, subprocess, sys, urllib.parse

OUT, HERE = sys.argv[1], os.path.dirname(os.path.abspath(__file__))
TYPES = {".html": "text/html; charset=utf-8", ".webp": "image/webp"}


class Look(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        path = urllib.parse.urlsplit(self.path)
        part = path.path.strip("/").split("/")
        body, kind, status = b"ok", "text/plain", 200
        if part[0] == "shot":
            subprocess.run(["xcrun", "simctl", "io", "booted", "screenshot", f"{OUT}/{part[1]}.png"], capture_output=True)
        elif part[0] == "ui":
            subprocess.run(["xcrun", "simctl", "ui", "booted", part[1], part[2]], capture_output=True)
        elif part[0] == "say":
            print("SAY", urllib.parse.unquote_plus(path.query), flush=True)
        elif part[0] == "part":
            body = open(f"{OUT}/part", "rb").read()
        elif part[0] == "done":
            open(f"{OUT}/done", "w").close()
        else:
            root = HERE if part[0].endswith(".html") else os.path.join(HERE, "../../assets/images/emoji")
            name = os.path.join(root, os.path.basename(part[-1]))
            if os.path.isfile(name):
                body, kind = open(name, "rb").read(), TYPES.get(os.path.splitext(name)[1], "text/plain")
            else:
                body, status = b"", 404
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


http.server.ThreadingHTTPServer(("127.0.0.1", 8123), Look).serve_forever()
