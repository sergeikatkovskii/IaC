"""A stand-in for GitHub, as far as its runner sees it: signing a machine up, and handing it jobs
(tcm KAT-688 T-005).

GitHub's own runner talks to it, on the practice machine (practice_machine.py), where the names it
asks lead here. What they say to each other was read in the runner's public source, at the version
that modules/way-in names. It knows no more of GitHub than that: one runner at a time, one job at
a time, and a job is a row of scripts.

scripts/try_the_runner.py tells it which jobs there are and reads what became of them, under
/practice/. A job can say something there too.
"""

import argparse
import base64
import json
import socketserver
import ssl
import threading
import time
import uuid
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs

# Where a runner asks for work. It is GitHub's own name for it: the runner reads the repository's
# name from its address only then.
HOST = "broker.actions.githubusercontent.com"
SERVICE = f"https://{HOST}/"


class Server(ThreadingHTTPServer):
    # Python's own asks the network for the address's name first, and nobody answers that.
    server_bind = socketserver.TCPServer.server_bind
    daemon_threads = True


def token(**says):
    """One in GitHub's shape, which the runner looks into. Nobody checks who signed it."""
    parts = [base64.urlsafe_b64encode(json.dumps(part).encode()) for part in ({"typ": "JWT", "alg": "RS256"}, says)]
    return b".".join([*parts, b"bm9ib2R5"]).replace(b"=", b"").decode()


def as_context(thing):
    """How GitHub writes what `github.…` holds: an object is a list of its names and values."""
    if isinstance(thing, dict):
        return {"t": 2, "d": [{"k": k, "v": as_context(v)} for k, v in thing.items()]}
    return thing


def as_template(thing):
    """How it writes what a step was given."""
    return {"type": 2, "map": [{"Key": k, "Value": v} for k, v in thing.items()]}


class GitHub:
    """`token`: the one that its page would have shown."""

    def __init__(self, token):
        self.token = token
        self.changed = threading.Condition()
        self.runners: list[dict] = []
        self.sessions: list[dict] = []
        self.messages: list[dict] = []
        self.jobs: dict[str, dict] = {}
        self.said: list[str] = []
        self.unknown: list[str] = []
        self.sent = 0

    # ── what there is to do ─────────────────────────────────────────────────────

    def send(self, kind, body):
        with self.changed:
            self.sent += 1
            self.messages.append({"messageId": self.sent, "messageType": kind, "body": json.dumps(body)})
            self.changed.notify_all()

    def job(self, asked):
        """`asked`: the workflow and how it was started, and its steps: each a script, and perhaps
        a `name`, an `if`, a `shell` and an `env`, as a workflow has them."""
        job = str(uuid.uuid4())
        workflow_ref = asked["workflow_ref"]
        repository, _, rest = workflow_ref.partition("/.github/workflows/")
        github = {
            "repository": repository, "repository_owner": repository.partition("/")[0],
            "event_name": asked["event_name"], "workflow_ref": workflow_ref, "workflow": rest.partition("@")[0],
            "ref": workflow_ref.partition("@")[2], "sha": "0" * 40, "job": "cluster", "actor": "founder",
            "run_id": "1", "run_number": "1", "run_attempt": "1", "server_url": "https://github.com",
            "api_url": "https://api.github.com", "graphql_url": "https://api.github.com/graphql", "event": {"inputs": {}},
        }
        steps = [{
            "type": "action", "id": str(uuid.uuid4()), "name": f"step{i}", "contextName": f"step{i}",
            "displayNameToken": step.get("name", f"step {i}"), "reference": {"type": "script"}, "condition": step.get("if", "success()"),
            "inputs": as_template({"script": step["run"], **({"shell": step["shell"]} if "shell" in step else {})}),
            "environment": as_template(step.get("env", {})),
        } for i, step in enumerate(asked["steps"])]
        message = {
            "messageType": "RunnerJobRequest",
            "plan": {"scopeIdentifier": str(uuid.uuid4()), "planType": "actions", "version": 12, "planId": str(uuid.uuid4())},
            "timeline": {"id": str(uuid.uuid4())}, "jobId": job, "jobDisplayName": "cluster", "jobName": "cluster", "requestId": 1,
            "resources": {"endpoints": [{
                "name": "SystemVssConnection", "url": f"{SERVICE}run/", "data": {},
                "authorization": {"scheme": "OAuth", "parameters": {"AccessToken": token(orch_id=job)}}}]},
            "contextData": {"github": as_context(github)},
            "variables": {"system.github.job": {"value": "cluster"}}, "mask": [], "fileTable": [rest.partition("@")[0]], "steps": steps,
        }
        self.jobs[job] = {"message": message, "taken": None, "ended": []}
        self.send("RunnerJobRequest", {
            "id": job, "runner_request_id": job, "should_acknowledge": True, "run_service_url": f"{SERVICE}run/", "billing_owner_id": "1"})
        return job

    # ── how it answers ──────────────────────────────────────────────────────────

    def listen(self, host, port, certificate):
        outer = self

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *_):
                pass

            def do_GET(self):
                raw = self.rfile.read(int(self.headers.get("Content-Length") or 0))
                path, _, query = self.path.partition("?")
                if (raw or self.command == "POST") and "json" in (self.headers.get("Content-Type") or ""):
                    raw = json.loads(raw or "null")
                try:
                    code, words = outer.answer(self.command, path, parse_qs(query), raw, self.headers)
                    said = json.dumps(words).encode() if words is not None else b""
                    self.send_response(code)
                    if words is not None:
                        self.send_header("Content-Type", "application/json; charset=utf-8")
                    self.send_header("Content-Length", str(len(said)))
                    self.end_headers()
                    self.wfile.write(said)
                except (BrokenPipeError, ConnectionResetError, ssl.SSLError):
                    pass  # a runner that is told to stop hangs up in the middle of its question

            do_POST = do_DELETE = do_GET

        server = Server((host, port), Handler)
        tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        tls.minimum_version = ssl.TLSVersion.TLSv1_3
        tls.load_cert_chain(certificate)
        server.socket = tls.wrap_socket(server.socket, server_side=True, do_handshake_on_connect=False)
        threading.Thread(target=server.serve_forever, kwargs={"poll_interval": 0.01}, daemon=True).start()

    def answer(self, method, path, query, body, headers):
        """The code, and what comes with it. Nothing at all is what GitHub says when there is no work."""
        if path.startswith("/practice/"):
            return self.practice(path.removeprefix("/practice/"), body)

        # Signing up. A token that nobody was shown is an address that isn't there.
        if (method, path) == ("POST", "/actions/runner-registration"):
            if headers.get("Authorization") != f"RemoteAuth {self.token}":
                return 404, {"message": "Not Found"}
            return 200, {"url": SERVICE, "token_schema": "OAuthAccessToken", "token": "signs-up", "use_v2_flow": True}
        if method == "GET" and path.endswith("/actions/runner-groups"):
            return 200, {"total_count": 1, "runner_groups": [{"id": 1, "name": "Default", "default": True, "is_hosted": False}]}
        if method == "GET" and path.endswith("/actions/runners"):
            same = [r for r in self.runners if r["name"] == query.get("name", [""])[0]]
            return 200, {"total_count": len(same), "runners": [{"id": r["id"], "name": r["name"]} for r in same]}
        if (method, path) == ("POST", "/actions/runners/register"):
            self.runners = [r for r in self.runners if r["name"] != body["name"]] + [{**body, "id": len(self.runners) + 1}]
            return 200, {"id": self.runners[-1]["id"], "name": body["name"], "authorization": {
                "authorization_url": f"{SERVICE}token", "server_url": SERVICE, "client_id": str(uuid.uuid4())}}
        if path == "/token":
            return 200, {"access_token": "the-runners-own", "token_type": "Bearer", "expires_in": 3600}

        # Asking for work.
        if (method, path) == ("POST", "/session"):
            self.sessions.append({"id": str(uuid.uuid4()), "ended": False, "version": (body.get("agent") or {}).get("version")})
            return 200, {**body, "sessionId": self.sessions[-1]["id"]}
        if (method, path) == ("DELETE", "/session"):
            with self.changed:
                for session in self.sessions:
                    session["ended"] = session["ended"] or session["id"] == query.get("sessionId", [""])[0]
                self.changed.notify_all()
            return 200, None
        if (method, path) == ("GET", "/message"):
            # A runner hangs up when it stops, and what is handed to that question is lost. So only
            # the newest session is told anything, and one with a job in hand gets no second one.
            session, busy = query.get("sessionId", [""])[0], query.get("status", [""])[0] == "Busy"

            def for_it():
                newest = self.sessions[-1] if self.sessions else {"id": None}
                here = newest["id"] == session and not newest["ended"]
                return [m for m in self.messages if here and not (busy and m["messageType"] == "RunnerJobRequest")]

            with self.changed:
                self.changed.wait_for(for_it, timeout=5)
                for message in for_it()[:1]:
                    self.messages.remove(message)
                    return 200, message
            return 202, None
        if (method, path) == ("POST", "/acknowledge"):
            return 200, None

        # A job.
        if (method, path) == ("POST", "/run/acquirejob"):
            job = self.jobs[body["jobMessageId"]]
            job["taken"] = time.time()
            return 200, job["message"]
        if (method, path) == ("POST", "/run/renewjob"):
            return 200, {"lockedUntil": (datetime.now(timezone.utc) + timedelta(minutes=10)).isoformat().replace("+00:00", "Z")}
        if (method, path) == ("POST", "/run/completejob"):
            with self.changed:
                self.jobs[body["jobId"]]["ended"].append(body)
                self.changed.notify_all()
            return 200, None

        self.unknown.append(f"{method} {path}")
        return 404, {"message": "Not Found"}

    def practice(self, what, body):
        if what == "job":
            return 200, {"job": self.job(body)}
        if what == "update":
            self.send("RunnerRefresh", body)
            return 200, {}
        if what == "says":
            self.said.append(body.decode())
            return 200, None
        if what == "ended":  # waits for a job's end, or says after twenty seconds that it hasn't come
            with self.changed:
                self.changed.wait_for(lambda: self.jobs[body["job"]]["ended"], timeout=20)
            return 200, {"ended": self.jobs[body["job"]]["ended"], "taken": self.jobs[body["job"]]["taken"]}
        said, self.said = self.said, []
        return 200, {"runners": self.runners, "sessions": self.sessions, "said": said, "unknown": self.unknown, "waiting": len(self.messages)}


def main():
    parser = argparse.ArgumentParser(description=__doc__.partition("\n")[0])
    parser.add_argument("--at", required=True, help=f"host:port that stands for api.github.com and {HOST}")
    parser.add_argument("--certificate", required=True, help="its certificate and key, in one file")
    parser.add_argument("--token", required=True, help="the one that signs a machine up")
    given = parser.parse_args()
    host, _, port = given.at.rpartition(":")
    GitHub(given.token).listen(host, int(port), given.certificate)
    threading.Event().wait()


if __name__ == "__main__":
    main()
