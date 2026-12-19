"""Loopback endpoint for a transient outage, run inside the test container."""
from http.server import BaseHTTPRequestHandler, HTTPServer
from time import sleep

responses = iter([503, 429, 200])


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(next(responses))
        self.send_header("Retry-After", "1")
        self.end_headers()
        self.wfile.write(b"ok")


sleep(0.8)
with HTTPServer(("127.0.0.1", 18419), Handler) as server:
    for _ in range(3):
        server.handle_request()
