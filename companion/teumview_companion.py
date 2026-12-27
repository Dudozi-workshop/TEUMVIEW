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
    python teumview_companion.py pc --phone ... --code ... --watch 10

Configuration may also come from TEUMVIEW_PHONE / TEUMVIEW_CODE /
TEUMVIEW_SESSION so hook configs stay short.
"""

from __future__ import annotations

import argparse
import hmac
import json
import os
import secrets
import platform
import re
import socket
import subprocess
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



# ------------------------------------------------------------ PC status
#
# `pc` pushes CPU/memory/battery/network and the foreground app to
# the phone's /pc endpoint for the PC status card and rule-based
# panel switching. Standard library only on every platform: a value
# a platform cannot read is omitted, never invented. The window
# title is used locally for meeting detection and never sent.

MEETING_HINTS = ("zoom", "teams", "google meet", "meet.google",
                 "webex", "whereby", "gotomeeting")


def looks_like_meeting(app: str | None, title: str | None) -> bool:
    """Heuristic: a meeting app (or meeting page) is in front."""
    haystack = f"{app or ''} {title or ''}".lower()
    return any(hint in haystack for hint in MEETING_HINTS)


def cpu_percent_from_ticks(idle_a: int, total_a: int,
                           idle_b: int, total_b: int) -> float | None:
    total = total_b - total_a
    if total <= 0:
        return None
    busy = total - max(0, idle_b - idle_a)
    return round(min(100.0, max(0.0, busy / total * 100)), 1)


def parse_meminfo(text: str) -> float | None:
    values = {}
    for line in text.splitlines():
        match = re.match(r"(MemTotal|MemAvailable):\s+(\d+)", line)
        if match:
            values[match.group(1)] = int(match.group(2))
    total, available = values.get("MemTotal"), values.get("MemAvailable")
    if not total or available is None:
        return None
    return round((total - available) / total * 100, 1)


def parse_pmset_battery(text: str) -> tuple[float | None, bool | None]:
    match = re.search(r"(\d+)%", text)
    percent = float(match.group(1)) if match else None
    if "discharging" in text:
        charging = False
    elif "charging" in text or "AC Power" in text:
        charging = True
    else:
        charging = None
    return percent, charging


def parse_netstat_e(text: str) -> tuple[int, int] | None:
    """(received, sent) byte totals from Windows `netstat -e`.

    Labels are localized; the byte row is the first line carrying
    two large integers.
    """
    for line in text.splitlines():
        numbers = [int(n) for n in re.findall(r"\d+", line)]
        if len(numbers) >= 2 and numbers[0] > 100000 and numbers[1] > 1000:
            return numbers[0], numbers[1]
    return None


def _read_text(path: str) -> str | None:
    try:
        with open(path, encoding="utf-8", errors="ignore") as handle:
            return handle.read()
    except OSError:
        return None


def _run(command: list[str]) -> str | None:
    try:
        result = subprocess.run(command, capture_output=True, text=True,
                                timeout=5)
        return result.stdout if result.returncode == 0 else None
    except (OSError, subprocess.TimeoutExpired):
        return None


def _cpu_ticks() -> tuple[int, int] | None:
    """(idle, total) CPU ticks, or None when unreadable."""
    system = platform.system()
    try:
        if system == "Linux":
            first = (_read_text("/proc/stat") or "").splitlines()
            fields = [int(n) for n in first[0].split()[1:]]
            return fields[3] + fields[4], sum(fields)
        if system == "Windows":
            import ctypes
            from ctypes import wintypes

            class FileTime(ctypes.Structure):
                _fields_ = [("low", wintypes.DWORD),
                            ("high", wintypes.DWORD)]

                def value(self) -> int:
                    return (self.high << 32) | self.low

            idle, kernel, user = FileTime(), FileTime(), FileTime()
            if not ctypes.windll.kernel32.GetSystemTimes(
                    ctypes.byref(idle), ctypes.byref(kernel),
                    ctypes.byref(user)):
                return None
            return idle.value(), kernel.value() + user.value()
        if system == "Darwin":
            import ctypes
            lib = ctypes.CDLL("/usr/lib/libSystem.B.dylib")

            class CpuLoad(ctypes.Structure):
                _fields_ = [("ticks", ctypes.c_uint32 * 4)]

            load = CpuLoad()
            count = ctypes.c_uint32(4)
            # HOST_CPU_LOAD_INFO = 3; ticks are user, system, idle, nice.
            if lib.host_statistics(lib.mach_host_self(), 3,
                                   ctypes.byref(load),
                                   ctypes.byref(count)) != 0:
                return None
            ticks = list(load.ticks)
            return ticks[2], sum(ticks)
    except Exception:
        return None
    return None


def _mem_percent() -> float | None:
    system = platform.system()
    try:
        if system == "Linux":
            return parse_meminfo(_read_text("/proc/meminfo") or "")
        if system == "Windows":
            import ctypes
            from ctypes import wintypes

            class MemoryStatus(ctypes.Structure):
                _fields_ = [("length", wintypes.DWORD),
                            ("load", wintypes.DWORD),
                            ("total_phys", ctypes.c_ulonglong),
                            ("avail_phys", ctypes.c_ulonglong),
                            ("total_page", ctypes.c_ulonglong),
                            ("avail_page", ctypes.c_ulonglong),
                            ("total_virt", ctypes.c_ulonglong),
                            ("avail_virt", ctypes.c_ulonglong),
                            ("avail_ext", ctypes.c_ulonglong)]

            status = MemoryStatus(length=ctypes.sizeof(MemoryStatus))
            if ctypes.windll.kernel32.GlobalMemoryStatusEx(
                    ctypes.byref(status)):
                return float(status.load)
        if system == "Darwin":
            total_text = _run(["sysctl", "-n", "hw.memsize"]) or ""
            vm = _run(["vm_stat"]) or ""
            page = re.search(r"page size of (\d+) bytes", vm)
            free = re.search(r"Pages free:\s+(\d+)", vm)
            inactive = re.search(r"Pages inactive:\s+(\d+)", vm)
            if total_text.strip().isdigit() and page and free:
                total = int(total_text.strip())
                available = (int(free.group(1)) +
                             int(inactive.group(1) if inactive else 0)
                             ) * int(page.group(1))
                return round((total - available) / total * 100, 1)
    except Exception:
        return None
    return None


def _battery() -> tuple[float | None, bool | None]:
    system = platform.system()
    try:
        if system == "Linux":
            import glob
            for base in sorted(glob.glob("/sys/class/power_supply/BAT*")):
                capacity = _read_text(f"{base}/capacity")
                status = (_read_text(f"{base}/status") or "").strip()
                if capacity and capacity.strip().isdigit():
                    return float(capacity.strip()), status == "Charging"
            return None, None
        if system == "Windows":
            import ctypes

            class PowerStatus(ctypes.Structure):
                _fields_ = [("ac", ctypes.c_ubyte),
                            ("battery_flag", ctypes.c_ubyte),
                            ("battery_percent", ctypes.c_ubyte),
                            ("system_flag", ctypes.c_ubyte),
                            ("battery_life_time", ctypes.c_ulong),
                            ("battery_full_life_time", ctypes.c_ulong)]

            status = PowerStatus()
            if not ctypes.windll.kernel32.GetSystemPowerStatus(
                    ctypes.byref(status)):
                return None, None
            percent = (None if status.battery_percent == 255
                       else float(status.battery_percent))
            charging = bool(status.battery_flag & 8) or status.ac == 1
            return percent, charging if percent is not None else None
        if system == "Darwin":
            return parse_pmset_battery(_run(["pmset", "-g", "batt"]) or "")
    except Exception:
        return None, None
    return None, None


def _net_counters() -> tuple[int, int] | None:
    """(received, sent) byte totals across real interfaces."""
    system = platform.system()
    try:
        if system == "Linux":
            received = sent = 0
            for line in (_read_text("/proc/net/dev") or "").splitlines()[2:]:
                name, _, rest = line.partition(":")
                if name.strip() == "lo":
                    continue
                fields = rest.split()
                if len(fields) >= 9:
                    received += int(fields[0])
                    sent += int(fields[8])
            return received, sent
        if system == "Windows":
            return parse_netstat_e(_run(["netstat", "-e"]) or "")
    except Exception:
        return None
    return None  # macOS counters need per-interface dedup; omitted


def _foreground_app() -> tuple[str | None, str | None]:
    """(app name, window title). Title stays on this PC."""
    system = platform.system()
    try:
        if system == "Windows":
            import ctypes
            from ctypes import wintypes
            user32 = ctypes.windll.user32
            handle = user32.GetForegroundWindow()
            if not handle:
                return None, None
            length = user32.GetWindowTextLengthW(handle)
            buffer = ctypes.create_unicode_buffer(length + 1)
            user32.GetWindowTextW(handle, buffer, length + 1)
            title = buffer.value or None
            pid = wintypes.DWORD()
            user32.GetWindowThreadProcessId(handle, ctypes.byref(pid))
            process = ctypes.windll.kernel32.OpenProcess(
                0x1000, False, pid.value)  # PROCESS_QUERY_LIMITED_INFORMATION
            app = None
            if process:
                path = ctypes.create_unicode_buffer(1024)
                size = wintypes.DWORD(1024)
                if ctypes.windll.kernel32.QueryFullProcessImageNameW(
                        process, 0, path, ctypes.byref(size)):
                    app = path.value.replace("\\", "/").rsplit("/", 1)[-1]
                    if app.lower().endswith(".exe"):
                        app = app[:-4]
                ctypes.windll.kernel32.CloseHandle(process)
            return app, title
        if system == "Darwin":
            app = _run(["osascript", "-e",
                        'tell application "System Events" to get name of '
                        "first application process whose frontmost is true"])
            return (app.strip() or None) if app else None, None
        if system == "Linux":
            pid = _run(["xdotool", "getactivewindow", "getwindowpid"])
            title = _run(["xdotool", "getactivewindow", "getwindowname"])
            app = None
            if pid and pid.strip().isdigit():
                app = (_read_text(f"/proc/{pid.strip()}/comm") or "").strip()
            return app or None, (title.strip() or None) if title else None
    except Exception:
        return None, None
    return None, None


def collect_pc_status(source: str, sample_seconds: float = 0.5) -> dict:
    """One PC status payload; unreadable values are omitted."""
    ticks_a, net_a = _cpu_ticks(), _net_counters()
    started = time.monotonic()
    if ticks_a is not None or net_a is not None:
        time.sleep(sample_seconds)
    elapsed = max(time.monotonic() - started, 0.001)
    ticks_b, net_b = _cpu_ticks(), _net_counters()
    battery, charging = _battery()
    app, title = _foreground_app()
    payload: dict = {"source": source, "meeting": looks_like_meeting(app, title)}
    if ticks_a is not None and ticks_b is not None:
        cpu = cpu_percent_from_ticks(*ticks_a, *ticks_b)
        if cpu is not None:
            payload["cpu"] = cpu
    mem = _mem_percent()
    if mem is not None:
        payload["mem"] = mem
    if battery is not None:
        payload["battery"] = battery
    if charging is not None:
        payload["charging"] = charging
    if net_a is not None and net_b is not None:
        payload["netDown"] = max(0, net_b[0] - net_a[0]) / elapsed
        payload["netUp"] = max(0, net_b[1] - net_a[1]) / elapsed
    if app:
        payload["app"] = app
    return payload


DEMO_PC = {"source": "데모 PC", "cpu": 42, "mem": 63, "battery": 78,
           "charging": True, "netDown": 1258291, "netUp": 307200,
           "app": "Zoom", "meeting": True}


def send_pc(args: argparse.Namespace) -> int:
    """Push PC status once, or keep pushing with --watch SECONDS."""
    while True:
        payload = dict(DEMO_PC) if args.demo else collect_pc_status(args.source)
        try:
            status = post_json(f"{args.phone}/pc", args.code, payload)
            ok = status == 200
        except OSError as error:
            print(f"teumview: phone unreachable ({error})", file=sys.stderr)
            ok = False
        if not args.watch:
            return 0 if ok else 1
        try:
            time.sleep(max(2.0, args.watch))
        except KeyboardInterrupt:
            return 0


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

    pc = sub.add_parser("pc", help="push PC status to the PC status card")
    common(pc)
    pc.add_argument("--watch", type=float, default=0,
                    help="keep pushing every N seconds (min 2)")
    pc.add_argument("--demo", action="store_true",
                    help="send sample values labelled as demo")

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
    if args.command == "pc":
        return send_pc(args)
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
