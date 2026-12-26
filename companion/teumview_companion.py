#!/usr/bin/env python3
"""Teumview companion: answer Codex / Claude Code approvals from the phone.

One process per approval. The agent's `PermissionRequest` hook runs
this script, which:

1. opens a one-shot decision endpoint on an ephemeral LAN port,
2. POSTs the request (session, tool, command, expiry, reply URL,
   one-time token) to the phone's `/approval` endpoint,
3. waits for the tap — callback first, polling the phone as fallback
   for PC firewalls that block inbound connections,
4. prints the hook decision JSON and exits.

No decision in time (or the user taps "PC에서") prints nothing, so the
agent shows its normal PC prompt. There is deliberately no
"always allow": every request is answered on its own, and deny rules
in the agent's own settings still win over a phone allow.

Many chats at once need no daemon: each chat's hook is its own
process with its own id/token/port, and the phone keeps one FIFO
queue across all of them, labelled by session.

Standard library only, so it runs the same on Windows/macOS/Linux:

    python teumview_companion.py hook --phone http://192.168.0.10:8765 \
        --code 123456 --session "틈뷰 작업"
    python teumview_companion.py status --phone ... --code ... \
        --session "틈뷰 작업" --state working
    python teumview_companion.py demo --phone ... --code ... \
        --session "데모" --detail "git push origin main"

Configuration may also come from TEUMVIEW_PHONE / TEUMVIEW_CODE /
TEUMVIEW_SESSION so hook configs stay short.
"""

from __future__ import annotations

import argparse
import hmac
import json
import os
import secrets
import socket
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

DECISIONS = ("allow", "deny", "defer")


def hook_output(decision: str | None) -> str:
    """The exact JSON both agents accept; empty means 'ask on the PC'.

    Codex and Claude Code share this shape for PermissionRequest.
    A string decision is silently ignored by both, so the decision
    is always an object with a behavior.
    """
    if decision not in ("allow", "deny"):
        return ""
    body: dict = {"behavior": decision}
    if decision == "deny":
        body["message"] = "틈뷰 패널에서 거부했습니다. 같은 요청을 반복하지 마세요."
    return json.dumps(
        {"hookSpecificOutput": {"hookEventName": "PermissionRequest",
                                "decision": body}},
        ensure_ascii=False,
    )


def describe(event: dict) -> tuple[str | None, str | None]:
    """(tool, one-line detail) from a hook event, whatever the tool."""
    tool = event.get("tool_name") or event.get("toolName")
    tool_input = event.get("tool_input") or event.get("toolInput") or {}
    detail = None
    if isinstance(tool_input, dict):
        for key in ("command", "file_path", "path", "url", "description",
                    "prompt", "query"):
            value = tool_input.get(key)
            if isinstance(value, str) and value.strip():
                detail = " ".join(value.split())
                break
        if detail is None and tool_input:
            detail = " ".join(json.dumps(tool_input, ensure_ascii=False).split())
    if detail and len(detail) > 240:
        detail = detail[:237] + "…"
    return (tool if isinstance(tool, str) else None), detail


def lan_address(towards: str = "8.8.8.8") -> str:
    """This PC's LAN address as the phone will see it.

    Routing towards the phone itself (not the internet) picks the
    right interface on multi-homed PCs and needs no external access.
    """
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        sock.connect((towards, 80))
        return sock.getsockname()[0]
    except OSError:
        return socket.gethostbyname(socket.gethostname())
    finally:
        sock.close()


def post_json(url: str, code: str, payload: dict, timeout: float = 5) -> int:
    request = urllib.request.Request(
        url,
        data=json.dumps(payload, ensure_ascii=False).encode("utf-8"),
        headers={"Content-Type": "application/json",
                 "X-Teumview-Code": code},
        method="POST",
    )
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            response.read()
            return response.status
    except urllib.error.HTTPError as error:
        return error.code


class DecisionWaiter:
    """Waits for one phone decision: callback + polling fallback.

    First decision wins; a duplicate callback (retry) is acknowledged
    but never flips the answer.
    """

    def __init__(self, request_id: str, token: str, code: str):
        self.request_id = request_id
        self.token = token
        self.code = code
        self.decision: str | None = None
        self._event = threading.Event()
        self._lock = threading.Lock()

    def accept(self, payload: dict, code: str | None) -> bool:
        if code != self.code:
            return False
        if payload.get("id") != self.request_id:
            return False
        if not hmac.compare_digest(str(payload.get("token", "")), self.token):
            return False
        decision = payload.get("decision")
        if decision not in DECISIONS:
            return False
        with self._lock:
            if self.decision is None:
                self.decision = decision
                self._event.set()
        return True

    def wait(self, timeout: float) -> str | None:
        self._event.wait(timeout)
        return self.decision


def serve_decisions(waiter: DecisionWaiter) -> ThreadingHTTPServer:
    class Handler(BaseHTTPRequestHandler):
        def do_POST(self):  # noqa: N802 - http.server naming
            length = min(int(self.headers.get("Content-Length") or 0), 16384)
            try:
                payload = json.loads(self.rfile.read(length) or b"{}")
            except (ValueError, UnicodeDecodeError):
                payload = {}
            ok = isinstance(payload, dict) and waiter.accept(
                payload, self.headers.get("X-Teumview-Code"))
            body = b'{"ok":true}' if ok else b'{"ok":false}'
            self.send_response(200 if ok else 401)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *args):  # keep hook stderr clean
            pass

    server = ThreadingHTTPServer(("0.0.0.0", 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


def poll_decision(phone: str, code: str, waiter: DecisionWaiter,
                  deadline: float) -> None:
    """Fallback when the callback cannot reach this PC (firewall)."""
    url = f"{phone}/approval/{waiter.request_id}"
    while time.time() < deadline and waiter.decision is None:
        time.sleep(2)
        request = urllib.request.Request(
            url, headers={"X-Teumview-Code": code}, method="GET")
        try:
            with urllib.request.urlopen(request, timeout=3) as response:
                decision = json.loads(response.read()).get("decision")
        except (OSError, ValueError):
            continue
        if decision in DECISIONS:
            waiter.accept(
                {"id": waiter.request_id, "decision": decision,
                 "token": waiter.token},
                code,
            )
            return


def ask_phone(args: argparse.Namespace, event: dict) -> str | None:
    """Runs one approval round-trip; returns allow/deny/defer/None."""
    tool, detail = describe(event)
    session = (
        args.session
        or event.get("session_name")
        or os.path.basename(str(event.get("cwd") or "")) or "AI 세션"
    )
    request_id = secrets.token_hex(8)
    token = secrets.token_urlsafe(24)
    waiter = DecisionWaiter(request_id, token, args.code)
    server = serve_decisions(waiter)
    try:
        phone_host = urllib.parse.urlparse(args.phone).hostname or "8.8.8.8"
        reply_to = (f"http://{lan_address(phone_host)}"
                    f":{server.server_address[1]}/decision")
        expires_at = int((time.time() + args.timeout) * 1000)
        status = post_json(
            f"{args.phone}/approval",
            args.code,
            {
                "id": request_id,
                "sessionId": event.get("session_id"),
                "session": session,
                "tool": tool,
                "detail": detail,
                "cwd": event.get("cwd"),
                "source": args.source,
                "expiresAt": expires_at,
                "replyTo": reply_to,
                "token": token,
            },
        )
        if status not in (200, 202):
            print(f"teumview: phone refused the request ({status}); "
                  "falling back to the PC prompt", file=sys.stderr)
            return None
        deadline = time.time() + args.timeout
        threading.Thread(
            target=poll_decision,
            args=(args.phone, args.code, waiter, deadline),
            daemon=True,
        ).start()
        decision = waiter.wait(args.timeout)
        if decision is None:
            # Withdraw so the panel does not keep showing a request
            # the PC is about to ask about itself.
            try:
                post_json(f"{args.phone}/approval/cancel", args.code,
                          {"id": request_id}, timeout=2)
            except OSError:
                pass
        return decision
    except OSError as error:
        print(f"teumview: phone unreachable ({error}); "
              "falling back to the PC prompt", file=sys.stderr)
        return None
    finally:
        server.shutdown()
        server.server_close()


def send_status(args: argparse.Namespace) -> int:
    payload: dict = {"source": args.source, "state": args.state,
                     "title": args.session}
    if args.detail:
        payload["detail"] = args.detail
    if args.session:
        payload["sessions"] = [{"name": args.session, "state": args.state}]
    try:
        status = post_json(f"{args.phone}/hook", args.code, payload)
    except OSError as error:
        print(f"teumview: phone unreachable ({error})", file=sys.stderr)
        return 1
    return 0 if status == 200 else 1


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = parser.add_subparsers(dest="command", required=True)

    def common(p: argparse.ArgumentParser) -> None:
        p.add_argument("--phone",
                       default=os.environ.get("TEUMVIEW_PHONE"),
                       help="http://<phone address>:8765")
        p.add_argument("--code", default=os.environ.get("TEUMVIEW_CODE"),
                       help="pairing code shown on the AI card")
        p.add_argument("--session",
                       default=os.environ.get("TEUMVIEW_SESSION"),
                       help="chat/session label shown on the panel")
        p.add_argument("--source", default=socket.gethostname(),
                       help="PC name shown as provenance")

    hook = sub.add_parser("hook", help="PermissionRequest hook entry point")
    common(hook)
    hook.add_argument("--timeout", type=float, default=110,
                      help="seconds to wait for the tap before the PC "
                           "prompt returns (default 110)")

    status = sub.add_parser("status", help="push a session state")
    common(status)
    status.add_argument("--state", default="working",
                        choices=("working", "waiting", "done", "idle"))
    status.add_argument("--detail")

    demo = sub.add_parser("demo", help="send one sample approval request")
    common(demo)
    demo.add_argument("--timeout", type=float, default=110)
    demo.add_argument("--tool", default="Bash")
    demo.add_argument("--detail", default="git push origin main")

    args = parser.parse_args(argv)
    if not args.phone or not args.code:
        parser.error("--phone and --code are required "
                     "(or TEUMVIEW_PHONE / TEUMVIEW_CODE)")
    args.phone = args.phone.rstrip("/")
    return args


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv if argv is not None else sys.argv[1:])
    if args.command == "status":
        return send_status(args)
    if args.command == "demo":
        event = {"tool_name": args.tool,
                 "tool_input": {"command": args.detail},
                 "cwd": os.getcwd()}
    else:  # hook: the agent writes the event JSON to stdin
        try:
            event = json.load(sys.stdin)
        except (ValueError, UnicodeDecodeError):
            event = {}
        if not isinstance(event, dict):
            event = {}
    decision = ask_phone(args, event)
    output = hook_output(decision)
    if output:
        print(output)
    # defer / timeout / unreachable: print nothing, exit 0, and the
    # agent's own prompt decides. Never auto-allow.
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
