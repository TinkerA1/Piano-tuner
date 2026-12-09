#!/usr/bin/env python3
"""Local dev server for Pitch Trainer.

Same as `python3 -m http.server`, but tells the browser never to cache, so edits to
JS/CSS show up on a normal reload. Serves this folder on http://localhost:8123.

Usage:  python3 serve.py [port]
"""
import functools
import http.server
import os
import sys


class NoCacheHandler(http.server.SimpleHTTPRequestHandler):
    def end_headers(self):
        self.send_header("Cache-Control", "no-store")
        super().end_headers()


class Server(http.server.ThreadingHTTPServer):
    # The page loads ~15 JS modules at once; Python's default backlog of 5 pending
    # connections can make some of them fail with "connection reset".
    request_queue_size = 64
    daemon_threads = True


def main():
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8123
    root = os.path.dirname(os.path.abspath(__file__))
    handler = functools.partial(NoCacheHandler, directory=root)
    with Server(("127.0.0.1", port), handler) as httpd:
        print(f"Pitch Trainer: http://localhost:{port}  (Ctrl+C to stop)")
        httpd.serve_forever()


if __name__ == "__main__":
    main()
