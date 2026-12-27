"""A stand-in for Azure, as far as the small machine sees it: its sign-in, and things that are
seen, made and removed by their id (tcm KAT-688).

The tests of take_bastion_away.py ask it on this computer. On the practice machine
(practice_machine.py) it stands at Azure's own two addresses, and the machine's real timer asks it.
It knows one habit of Azure's: a Bastion takes a while to go, and holds its address until then.
"""

import argparse
import json
import socketserver
import ssl
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

SIGN_IN = "/metadata/identity/oauth2/token"


class Server(ThreadingHTTPServer):
    # Python's own asks the network for the address's name first, and nobody answers that.
    server_bind = socketserver.TCPServer.server_bind


class Azure:
    """`removal_takes`: seconds until a Bastion that was told to go has gone. None is never: a
    test says so itself, with `gone`."""

    def __init__(self, there=None, removal_takes=None):
        self.there: dict[str, dict] = there or {}
        self.asked: list[tuple[str, str]] = []
        self.silent = False
        self.refuses: dict[str, tuple[int, str, str]] = {}
        self.removal_takes = removal_takes
        self.going: dict[str, float] = {}
        self.servers: list[Server] = []

    # ── what is there ───────────────────────────────────────────────────────────

    def make(self, resource_id, thing):
        self.there[resource_id] = thing
        for address in self._holds(resource_id):
            self.there.setdefault(address, {"properties": {}})["properties"]["ipConfiguration"] = {"id": f"{resource_id}/x"}

    def gone(self, resource_id):
        for address in self._holds(resource_id):
            self.there.get(address, {"properties": {}})["properties"].pop("ipConfiguration", None)
        self.there.pop(resource_id, None)
        self.going.pop(resource_id, None)

    def _holds(self, resource_id):
        """The addresses a Bastion was made with."""
        for part in self.there.get(resource_id, {}).get("properties", {}).get("ipConfigurations", []):
            yield part["properties"]["publicIPAddress"]["id"]

    def _remove(self, resource_id):
        if "/bastionHosts/" not in resource_id:
            self.gone(resource_id)
            return
        self.there[resource_id]["properties"]["provisioningState"] = "Deleting"
        if self.removal_takes is not None:
            self.going.setdefault(resource_id, time.monotonic() + self.removal_takes)

    def removed(self):
        return [path for method, path in self.asked if method == "DELETE"]

    # ── how it answers ──────────────────────────────────────────────────────────

    def listen(self, host="127.0.0.1", port=0, certificate=None):
        """Starts to answer there, over TLS 1.3 when it has a certificate. Returns the address."""
        outer = self

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *_):
                pass

            def do_GET(self):
                size = int(self.headers.get("Content-Length") or 0)
                outer.answer(self, json.loads(self.rfile.read(size)) if size else None)

            do_PUT = do_DELETE = do_GET

        server = Server((host, port), Handler)
        if certificate:
            tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            tls.minimum_version = ssl.TLSVersion.TLSv1_3
            tls.load_cert_chain(certificate)
            server.socket = tls.wrap_socket(server.socket, server_side=True)
        threading.Thread(target=server.serve_forever, kwargs={"poll_interval": 0.01}, daemon=True).start()
        self.servers.append(server)
        return f"{'https' if certificate else 'http'}://{host}:{server.server_address[1]}"

    def close(self):
        for server in self.servers:
            server.shutdown()
            server.server_close()

    def answer(self, request, body):
        def say(code, words=None):
            raw = json.dumps(words).encode() if words is not None else b""
            request.send_response(code)
            request.send_header("Content-Length", str(len(raw)))
            request.end_headers()
            request.wfile.write(raw)

        for resource_id in [r for r, when in self.going.items() if time.monotonic() >= when]:
            self.gone(resource_id)

        path, _, query = request.path.partition("?")
        if path == SIGN_IN:
            self.asked.append(("GET", path))
            if request.headers.get("Metadata") != "true" or "resource=https%3A%2F%2Fmanagement.azure.com%2F" not in query:
                return say(400, {"error": "not how a machine asks"})
            return say(200, {"access_token": "the-machines-own"})

        self.asked.append((request.command, path))
        if self.silent:
            return say(503)
        if request.headers.get("Authorization") != "Bearer the-machines-own" or "api-version=" not in query:
            return say(401, {"error": {"code": "NoSignIn", "message": "who asks?"}})
        if request.command in self.refuses:
            code, word, sentence = self.refuses[request.command]
            return say(code, {"error": {"code": word, "message": sentence}})
        if request.command == "PUT":
            self.make(path, body)
            return say(201, body)
        if path not in self.there:
            return say(204) if request.command == "DELETE" else say(404, {"error": {"code": "ResourceNotFound"}})
        if request.command == "DELETE":
            self._remove(path)
            return say(202)
        return say(200, self.there[path])


def main():
    parser = argparse.ArgumentParser(description=__doc__.partition("\n")[0])
    parser.add_argument("--management", required=True, help="host:port that stands for management.azure.com")
    parser.add_argument("--certificate", required=True, help="its certificate and key, in one file")
    parser.add_argument("--metadata", required=True, help="host:port that stands for the machine's host")
    parser.add_argument("--removal-takes", type=float, default=2, help="seconds until a Bastion has gone")
    given = parser.parse_args()
    azure = Azure(removal_takes=given.removal_takes)
    for where, certificate in ((given.management, given.certificate), (given.metadata, None)):
        host, _, port = where.rpartition(":")
        azure.listen(host, int(port), certificate)
    threading.Event().wait()


if __name__ == "__main__":
    main()
