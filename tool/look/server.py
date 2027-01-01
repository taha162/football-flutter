"""Temporary: the app under tool/look asks here for a picture of the virtual Android, or for a key pressed on it."""
import http.server, os, subprocess, sys, urllib.parse

OUT, HERE = sys.argv[1], os.path.dirname(os.path.abspath(__file__))


class Look(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        path = urllib.parse.urlsplit(self.path)
        part = path.path.strip("/").split("/")
        body = b"ok"
        if part[0] == "shot":
            with open(f"{OUT}/{part[1]}.png", "wb") as f:
                subprocess.run(["adb", "exec-out", "screencap", "-p"], stdout=f)
        elif part[0] == "key":
            subprocess.run(["adb", "shell", "input", "keyevent", part[1]], capture_output=True)
        elif part[0] == "photos":
            body = subprocess.run(["adb", "shell", "content", "query", "--uri", "content://media/external/images/media", "--projection", "_display_name:datetaken:date_added:date_modified:mime_type"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT).stdout
        elif part[0] == "say":
            print("SAY", urllib.parse.unquote_plus(path.query), flush=True)
        elif part[0] == "answers":
            body = open(f"{HERE}/answers.json", "rb").read()
        elif part[0] == "part":
            body = os.environ.get("LOOK_PART", "all").encode()
        elif part[0] == "done":
            open(f"{OUT}/done", "w").close()
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


http.server.ThreadingHTTPServer(("127.0.0.1", 8123), Look).serve_forever()
