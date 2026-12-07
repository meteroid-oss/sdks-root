"""A webhook endpoint for the scenarios: 2xx only for a valid Standard Webhooks signature.

The secret comes in the URL (`/hook?secret=whsec_…`), so a delivery marked succeeded proves
Meteroid signed it with the endpoint's secret.
"""
import base64
import hashlib
import hmac
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import unquote, urlsplit

TOLERANCE_S = 300


def secret_of(path):
    for pair in urlsplit(path).query.split("&"):
        key, _, value = pair.partition("=")
        if key == "secret":
            # Not unquote_plus: a raw base64 `+` stays a `+`.
            return unquote(value)
    return None


def verify(secret, headers, body):
    msg_id = headers.get("webhook-id")
    timestamp = headers.get("webhook-timestamp")
    signatures = headers.get("webhook-signature")
    if not (secret and secret.startswith("whsec_") and msg_id and timestamp and signatures):
        return "missing secret or webhook-* headers"
    if abs(time.time() - int(timestamp)) > TOLERANCE_S:
        return "timestamp out of tolerance"
    key = base64.b64decode(secret[len("whsec_"):])
    signed = f"{msg_id}.{timestamp}.".encode() + body
    expected = base64.b64encode(hmac.new(key, signed, hashlib.sha256).digest()).decode()
    for signature in signatures.split():
        version, _, value = signature.partition(",")
        if version == "v1" and hmac.compare_digest(value, expected):
            return None
    return "no valid v1 signature"


class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("content-length") or 0))
        problem = verify(secret_of(self.path), self.headers, body)
        self.send_response(401 if problem else 204)
        self.end_headers()
        if problem:
            self.wfile.write(problem.encode())

    def do_GET(self):
        self.send_response(200)
        self.end_headers()


ThreadingHTTPServer(("0.0.0.0", 8080), Handler).serve_forever()
