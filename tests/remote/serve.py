"""Serve one directory on a free port of 127.0.0.1, and write the port to a file."""

import functools
import http.server
import sys


class Handler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, format, *args):
        pass


directory, port_file = sys.argv[1], sys.argv[2]
server = http.server.ThreadingHTTPServer(
    ("127.0.0.1", 0), functools.partial(Handler, directory=directory)
)
with open(port_file, "w", encoding="utf-8") as handle:
    handle.write(f"{server.server_address[1]}\n")
server.serve_forever()
