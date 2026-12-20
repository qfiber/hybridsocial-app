"""Serves the files of a directory to the app under test, and keeps what it sends."""
import http.server
import os
import sys


class Handler(http.server.SimpleHTTPRequestHandler):
    def do_PUT(self):
        with open(os.path.basename(self.path), "wb") as f:
            f.write(self.rfile.read(int(self.headers["Content-Length"])))
        self.send_response(201)
        self.send_header("Content-Length", "0")
        self.end_headers()


os.chdir(sys.argv[1])
http.server.ThreadingHTTPServer(("127.0.0.1", 8099), Handler).serve_forever()
