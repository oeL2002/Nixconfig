"""Runs gateway.py the way systemd does (socket on fd 3) in front of a fake
backend on a Unix socket, and checks the contract over real HTTP."""

import hashlib
import http.client
import http.server
import json
import os
import socket
import socketserver
import subprocess
import sys
import tempfile
import threading
import unittest
from pathlib import Path

TOKEN = "test-token-" + "x" * 32
DIGEST = hashlib.sha256(TOKEN.encode()).hexdigest()
GATEWAY = Path(__file__).with_name("gateway.py")


class FakeBackend(http.server.BaseHTTPRequestHandler):
    """Answers with what it received."""

    def _handle(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        self.server.seen.append(self.path)
        if self.path == "/v1/big":
            out = b"z" * 5_000_000
        else:
            out = json.dumps(
                {"method": self.command, "path": self.path, "body": body.decode(), "headers": dict(self.headers)}
            ).encode()
        self.send_response(404 if self.path == "/v1/missing" else 201)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(out)))
        self.send_header("Change-Id", "c1")
        self.send_header("Set-Cookie", "internal=1")
        self.end_headers()
        self.wfile.write(out)

    do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = _handle

    def log_message(self, *_args):
        pass

    def address_string(self):
        return "unix"


class UnixServer(socketserver.ThreadingMixIn, socketserver.UnixStreamServer):
    daemon_threads = True


class Contract(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.dir = tempfile.TemporaryDirectory()
        cls.sock = str(Path(cls.dir.name, "api.sock"))
        cls.backend = UnixServer(cls.sock, FakeBackend)
        cls.backend.seen = []
        threading.Thread(target=cls.backend.serve_forever, daemon=True).start()
        clients = Path(cls.dir.name, "clients.json")
        clients.write_text(
            json.dumps({"a": {"token_sha256": ["0" * 64]}, "b": {"token_sha256": ["1" * 64, DIGEST]}})
        )
        listener = socket.create_server(("127.0.0.1", 0))
        cls.port = listener.getsockname()[1]
        cls.log = tempfile.TemporaryFile("w+")
        fd = listener.fileno()
        # The shell moves the socket to fd 3, where systemd would put it.
        cls.proc = subprocess.Popen(
            ["/bin/sh", "-c", f'exec "$0" "$1" 3<&{fd}', sys.executable, str(GATEWAY)],
            pass_fds=[fd],
            env={**os.environ, "CLIENTS": str(clients), "BACKEND_SOCKET": cls.sock},
            stdout=cls.log,
            stderr=subprocess.STDOUT,
        )
        listener.close()

    @classmethod
    def tearDownClass(cls):
        cls.proc.kill()
        cls.proc.wait()
        cls.backend.shutdown()
        cls.backend.server_close()
        cls.log.seek(0)
        log = cls.log.read()
        cls.log.close()
        cls.dir.cleanup()
        assert "200 'POST'" in log, log
        assert TOKEN not in log, "token reached the log"
        assert "private" not in log, "a path reached the log"
        assert "Traceback" not in log, log

    def raw(self, body=b'{"nonce": "n"}', method="POST", path="/v1/probe", **headers):
        h = {"Authorization": f"Bearer {TOKEN}", "Content-Type": "application/json"}
        h |= {k.replace("_", "-"): v for k, v in headers.items()}
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
        conn.request(method, path, body, {k: v for k, v in h.items() if v is not None})
        r = conn.getresponse()
        data = r.read()
        conn.close()
        self.assertEqual(r.getheader("Cache-Control"), "no-store")
        return r, data

    def call(self, *args, **kw):
        r, data = self.raw(*args, **kw)
        return r.status, json.loads(data) if data else None

    def test_echo(self):
        for nonce in ["connectivity-test-123", "ü\n\"'🙂", "x" * 128]:
            self.assertEqual(
                self.call(json.dumps({"nonce": nonce}).encode()),
                (200, {"ok": True, "nonce": nonce, "service": "personal-services-gateway"}),
            )

    def test_unauthorized_never_reaches_the_backend(self):
        self.backend.seen.clear()
        for auth in [
            None,
            "",
            "Bearer",
            "Bearer ",
            "Bearer wrong",
            "Bearer \xff",
            TOKEN,
            f"Basic {TOKEN}",
            f"Bearer {TOKEN}x",
            f"Bearer {TOKEN[:-1]}",
            f"Bearer {DIGEST}",
        ]:
            for path in ["/v1/probe", "/v1/tasks"]:
                with self.subTest(auth=auth, path=path):
                    status, body = self.call(path=path, Authorization=auth)
                    self.assertEqual((status, body["error"]["code"]), (401, "unauthorized"))
        self.assertEqual(self.call(b"junk", Authorization=None)[0], 401)
        self.assertEqual(self.backend.seen, [])

    def test_bad_probe(self):
        for body in [
            b"",
            b"junk",
            b"\xff",
            b"[]",
            b"{}",
            b'{"nonce": 1}',
            b'{"nonce": ""}',
            b'{"nonce": "a", "x": 1}',
            b"[" * 1024,
            json.dumps({"nonce": "x" * 129}).encode(),
        ]:
            with self.subTest(body=body[:20]):
                self.assertEqual(self.call(body)[0], 400)
        self.assertEqual(self.call(Content_Type="text/plain")[0], 400)
        self.assertEqual(self.call(b"", Content_Length="-1")[0], 400)
        self.assertEqual(self.call(b"x" * 1025)[0], 413)

    def test_probe_wrong_method(self):
        for method in ["GET", "HEAD", "PUT", "PATCH", "DELETE", "OPTIONS"]:
            with self.subTest(method=method):
                self.assertEqual(self.call(method=method)[0], 405)

    def test_relays_request_and_answer(self):
        for method in ["GET", "POST", "PUT", "PATCH", "DELETE"]:
            body = None if method == "GET" else b'{"a": "\xc3\xbc"}'
            r, data = self.raw(
                body, method, "/v1/files/content?path=a%20b/c.pdf&x=1", Idempotency_Key="k", X_Internal="1", Cookie="c"
            )
            got = json.loads(data)
            self.assertEqual((r.status, got["method"]), (201, method))
            self.assertEqual(got["path"], "/v1/files/content?path=a%20b/c.pdf&x=1")
            self.assertEqual(got["body"], "" if body is None else body.decode())
            self.assertEqual(got["headers"]["Idempotency-Key"], "k")
            self.assertEqual(got["headers"]["Authorization"], f"Bearer {TOKEN}")
            self.assertNotIn("X-Internal", got["headers"])
            self.assertNotIn("Cookie", got["headers"])
            self.assertEqual(r.getheader("Change-Id"), "c1")
            self.assertIsNone(r.getheader("Set-Cookie"))
        self.assertEqual(self.call(None, "GET", "/v1/missing")[0], 404)
        self.assertEqual(len(self.raw(None, "GET", "/v1/big")[1]), 5_000_000)

    def test_only_clean_v1_paths_get_through(self):
        self.backend.seen.clear()
        for path in [
            "/",
            "/v1",
            "/v1/",
            "/v1/probe/",
            "/v10/tasks",
            "/v1//tasks",
            "/v1/../private",
            "/v1/tasks/..",
            "/v1/./tasks",
            "/plan.ics",
            "/v1/tasks#x",
            "http://private/v1/tasks",
        ]:
            with self.subTest(path=path):
                self.assertEqual(self.call(None, "GET", path)[0], 404)
        self.assertEqual(self.backend.seen, [])

    def unframed(self, method, path, headers=()):
        # HTTPConnection.request() may synthesize Content-Length: 0 for
        # bodyless methods. Use the low-level API to control the actual wire.
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
        try:
            conn.putrequest(method, path)
            conn.putheader("Authorization", f"Bearer {TOKEN}")
            conn.putheader("Idempotency-Key", "test-unframed")
            for name, value in headers:
                conn.putheader(name, value)
            conn.endheaders()
            r = conn.getresponse()
            return r.status, json.loads(r.read()), r.getheader("Change-Id")
        finally:
            conn.close()

    def test_bodyless_mutations_without_content_length(self):
        paths = [
            ("DELETE", "/v1/calendar/events/1"),
            ("DELETE", "/v1/calendar/events/1/occurrences/2026-12-08"),
            ("DELETE", "/v1/memories/1"),
            ("DELETE", "/v1/activity/1"),
            ("DELETE", "/v1/reminders/1"),
            ("DELETE", "/v1/topic-triggers/1"),
            ("DELETE", "/v1/gym/sets/1"),
            ("POST", "/v1/changes/c1/undo"),
        ]
        for method, path in paths:
            for headers in ((), (("Content-Length", "0"),)):
                with self.subTest(method=method, path=path, headers=headers):
                    status, body, change = self.unframed(method, path, headers)
                    self.assertEqual((status, change), (201, "c1"))
                    self.assertEqual((body["method"], body["path"], body["body"]), (method, path, ""))
                    self.assertEqual(body["headers"]["Idempotency-Key"], "test-unframed")

    def test_rejects_invalid_and_ambiguous_framing(self):
        self.backend.seen.clear()
        bad_headers = [
            (("Content-Length", "-1"),),
            (("Content-Length", "junk"),),
            (("Content-Length", ""),),
            (("Content-Length", "0"), ("Content-Length", "0")),
            (("Content-Length", "0"), ("Content-Length", "1")),
            (("Transfer-Encoding", "chunked"),),
            (("Transfer-Encoding", "chunked"), ("Content-Length", "0")),
        ]
        for method in ("GET", "DELETE", "POST"):
            for headers in bad_headers:
                with self.subTest(method=method, headers=headers):
                    status, body, _ = self.unframed(method, "/v1/tasks", headers)
                    self.assertEqual(status, 400)
                    self.assertEqual(body["error"]["code"], "invalid_request")
        self.assertEqual(self.unframed("POST", "/v1/probe")[0], 400)
        self.assertEqual(self.backend.seen, [])

    def test_relay_limits(self):
        self.assertEqual(self.call(b"x" * 65536, path="/v1/tasks")[0], 201)
        self.assertEqual(self.call(b"x" * 65537, path="/v1/tasks")[0], 413)
        for method in ["HEAD", "OPTIONS"]:
            self.assertEqual(self.call(method=method, path="/v1/tasks")[0], 405)
        r = self.call(iter([b"x"]), path="/v1/tasks", Transfer_Encoding="chunked")
        self.assertEqual(r[0], 400)

    def test_backend_down(self):
        away = self.sock + ".away"
        os.rename(self.sock, away)
        try:
            status, body = self.call(None, "GET", "/v1/tasks")
        finally:
            os.rename(away, self.sock)
        self.assertEqual((status, body["error"]["code"]), (503, "unavailable"))


if __name__ == "__main__":
    unittest.main()

