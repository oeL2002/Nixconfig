"""The internet-facing half of the personal services: checks the token, then hands
the request to the backend over a Unix socket. It knows nothing about calendars
or tasks, holds no data and has no network of its own.

    POST /v1/probe   answered here: echoes a nonce, to test the way in
    /v1/...          passed on to the backend, which checks the token again and
                     decides what it may do

CLIENTS names a JSON file, {"<name>": {"token_sha256": ["<hex>"], ...}}: hashes
only, so there is no token here to steal except the ones passing through.
"""

import hashlib
import hmac
import http.client
import http.server
import json
import os
import re
import shutil
import socket
from pathlib import Path

SERVICE = "personal-services-gateway"
MAX_PROBE = 1024
MAX_BODY = 64 * 1024
MAX_NONCE = 128
# One path segment after another, no empty or dot segments, plus a query.
PATH = re.compile(r"/v1(/(?!\.{1,2}(/|\?|$))[A-Za-z0-9._~%-]+)+(\?[\x21-\x7e]*)?")
PASS_ON = ("Authorization", "Content-Type", "Idempotency-Key")
PASS_BACK = (
    "Content-Type",
    "Content-Length",
    "Content-Disposition",
    "X-Content-Type-Options",
    "WWW-Authenticate",
    "Allow",
    "Change-Id",
    "Idempotent-Replay",
)


class Backend(http.client.HTTPConnection):
    path = ""  # set in main()

    def __init__(self) -> None:
        super().__init__("backend", timeout=30)

    def connect(self) -> None:
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.settimeout(self.timeout)
        self.sock.connect(self.path)


class Handler(http.server.BaseHTTPRequestHandler):
    tokens: tuple[str, ...] = ()  # SHA-256, hex; set in main()
    timeout = 10  # seconds a client may stall
    server_version = SERVICE
    sys_version = ""

    def _reply(self, status: int, obj: dict, **headers: str) -> None:
        body = json.dumps(obj).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        for name, value in headers.items():
            self.send_header(name.replace("_", "-"), value)
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def _error(self, status: int, code: str, message: str, **headers: str) -> None:
        self._reply(status, {"error": {"code": code, "message": message}}, **headers)

    def _authorized(self) -> bool:
        scheme, _, given = self.headers.get("Authorization", "").partition(" ")
        digest = hashlib.sha256(given.strip().encode("utf-8", "surrogateescape")).hexdigest()
        return scheme.lower() == "bearer" and any(
            [hmac.compare_digest(digest, t) for t in self.tokens]
        )

    def _handle(self) -> None:
        # Digits only: int() alone takes "-1", and read(-1) never ends.
        lengths = self.headers.get_all("Content-Length") or []
        raw = lengths[0] if len(lengths) == 1 else ""
        length = int(raw) if raw.isascii() and raw.isdecimal() and len(raw) < 10 else None
        # HTTP requests with neither Content-Length nor Transfer-Encoding have
        # no body. Fetch clients commonly omit Content-Length on bodyless DELETE.
        # Do not confuse absence with a malformed or ambiguous framing header.
        bad_framing = (
            "Transfer-Encoding" in self.headers
            or len(lengths) > 1
            or (bool(lengths) and length is None)
        )
        # A body that is too large is read up to the limit and dropped, so the
        # client gets to see the 413 instead of a reset.
        body = b"" if bad_framing else self.rfile.read(min(length or 0, MAX_BODY))

        probe = self.path == "/v1/probe"
        if not PATH.fullmatch(self.path):
            self._error(404, "not_found", "Not found.")
        elif probe and self.command != "POST":
            self._error(405, "method_not_allowed", "Method not allowed.", Allow="POST")
        elif not self._authorized():
            self._error(401, "unauthorized", "Missing or wrong token.", WWW_Authenticate="Bearer")
        elif self.command in ("HEAD", "OPTIONS"):
            self._error(405, "method_not_allowed", "Method not allowed.")
        elif bad_framing or (probe and length is None):
            self._error(400, "invalid_request", "Valid Content-Length required; Transfer-Encoding is not supported.")
        elif (length or 0) > (MAX_PROBE if probe else MAX_BODY):
            self._error(413, "too_large", "The body is too large.")
        elif probe:
            self._probe(body)
        else:
            self._relay(body)

    do_GET = do_HEAD = do_POST = do_PUT = do_PATCH = do_DELETE = do_OPTIONS = _handle

    def _probe(self, body: bytes) -> None:
        try:
            data = json.loads(body)
        except (ValueError, RecursionError):
            data = None
        nonce = data.get("nonce") if isinstance(data, dict) and set(data) == {"nonce"} else None
        if (
            self.headers.get_content_type() == "application/json"
            and isinstance(nonce, str)
            and 1 <= len(nonce) <= MAX_NONCE
        ):
            self._reply(200, {"ok": True, "nonce": nonce, "service": SERVICE})
        else:
            self._error(
                400,
                "invalid_request",
                f'Send JSON: {{"nonce": "<1 to {MAX_NONCE} characters>"}} and nothing else.',
            )

    def _relay(self, body: bytes) -> None:
        backend = Backend()
        try:
            try:
                headers = {h: self.headers[h] for h in PASS_ON if h in self.headers}
                backend.request(self.command, self.path, body or None, headers)
                answer = backend.getresponse()
            except (OSError, http.client.HTTPException):
                self._error(503, "unavailable", "The backend is not answering. Try again later.")
                return
            self.send_response(answer.status)
            for name in PASS_BACK:
                if (value := answer.getheader(name)) is not None:
                    self.send_header(name, value)
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            shutil.copyfileobj(answer, self.wfile)
        finally:
            backend.close()

    def log_request(self, code="-", size="-") -> None:
        # Status, method and source only: never the path, headers or body, any
        # of which may be private or, from a confused client, hold the token.
        source = self.headers.get("X-Forwarded-For", "-") if hasattr(self, "headers") else "-"
        print(f"{int(code)} {self.command!r} from {source[:64]!r}", flush=True)

    def log_message(self, *_args) -> None:
        pass


def main() -> None:
    clients = json.loads(Path(os.environ["CLIENTS"]).read_text())
    Handler.tokens = tuple(t for c in clients.values() for t in c["token_sha256"])
    if any(not re.fullmatch(r"[0-9a-f]{64}", t) for t in Handler.tokens):
        raise SystemExit("token_sha256 must be hex SHA-256")
    Backend.path = os.environ["BACKEND_SOCKET"]
    httpd = http.server.ThreadingHTTPServer(("", 0), Handler, bind_and_activate=False)
    httpd.socket.close()
    httpd.socket = socket.socket(fileno=3)
    httpd.serve_forever()


if __name__ == "__main__":
    main()

