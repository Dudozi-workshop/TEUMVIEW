#!/usr/bin/env python3
"""Companion tests against a fake phone. Run: python -m unittest."""

import argparse
import json
import threading
import unittest
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import teumview_companion as companion


class FakePhone:
    """Records approval requests; answers by callback or not at all."""

    def __init__(self, answer=None):
        self.answer = answer  # decision to send back, or None to stay silent
        self.requests = []
        self.cancelled = []
        self.decisions = {}
        phone = self

        class Handler(BaseHTTPRequestHandler):
            def _json(self):
                length = int(self.headers.get("Content-Length") or 0)
                return json.loads(self.rfile.read(length) or b"{}")

            def _reply(self, status, body=b'{"ok":true}'):
                self.send_response(status)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def do_POST(self):
                payload = self._json()
                if self.path == "/approval":
                    phone.requests.append(payload)
                    if phone.answer:
                        phone.decisions[payload["id"]] = phone.answer
                        threading.Thread(
                            target=phone._callback, args=(payload,),
                            daemon=True).start()
                    self._reply(202)
                elif self.path == "/approval/cancel":
                    phone.cancelled.append(payload["id"])
                    self._reply(200)
                else:
                    self._reply(404)

            def do_GET(self):
                request_id = self.path.rsplit("/", 1)[-1]
                body = json.dumps(
                    {"decision": phone.decisions.get(request_id)}).encode()
                self._reply(200, body)

            def log_message(self, *args):
                pass

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.url = f"http://127.0.0.1:{self.server.server_address[1]}"

    def _callback(self, payload):
        request = urllib.request.Request(
            payload["replyTo"],
            data=json.dumps({"id": payload["id"], "decision": self.answer,
                             "token": payload["token"]}).encode(),
            headers={"Content-Type": "application/json",
                     "X-Teumview-Code": "123456"},
            method="POST")
        with urllib.request.urlopen(request, timeout=3) as response:
            response.read()

    def close(self):
        self.server.shutdown()
        self.server.server_close()


def args_for(phone, timeout=5):
    return argparse.Namespace(phone=phone.url, code="123456",
                              session="틈뷰 작업", source="테스트 PC",
                              timeout=timeout)


EVENT = {"session_id": "s1", "cwd": "/home/user/teumview",
         "tool_name": "Bash", "tool_input": {"command": "git push"}}


class HookOutputTest(unittest.TestCase):
    def test_allow_and_deny_shapes(self):
        allow = json.loads(companion.hook_output("allow"))
        self.assertEqual(
            allow["hookSpecificOutput"]["decision"], {"behavior": "allow"})
        deny = json.loads(companion.hook_output("deny"))
        self.assertEqual(
            deny["hookSpecificOutput"]["decision"]["behavior"], "deny")

    def test_defer_and_timeout_print_nothing(self):
        self.assertEqual(companion.hook_output("defer"), "")
        self.assertEqual(companion.hook_output(None), "")

    def test_describe_extracts_command(self):
        tool, detail = companion.describe(EVENT)
        self.assertEqual((tool, detail), ("Bash", "git push"))


class RoundTripTest(unittest.TestCase):
    def test_phone_allow_returns_allow(self):
        phone = FakePhone(answer="allow")
        self.addCleanup(phone.close)
        decision = companion.ask_phone(args_for(phone), EVENT)
        self.assertEqual(decision, "allow")
        sent = phone.requests[0]
        self.assertEqual(sent["session"], "틈뷰 작업")
        self.assertEqual(sent["detail"], "git push")
        self.assertIn("/decision", sent["replyTo"])

    def test_phone_deny_returns_deny(self):
        phone = FakePhone(answer="deny")
        self.addCleanup(phone.close)
        self.assertEqual(companion.ask_phone(args_for(phone), EVENT), "deny")

    def test_silent_phone_times_out_and_withdraws(self):
        phone = FakePhone(answer=None)
        self.addCleanup(phone.close)
        decision = companion.ask_phone(args_for(phone, timeout=0.6), EVENT)
        self.assertIsNone(decision)  # PC prompt decides, never auto-allow
        self.assertEqual(phone.cancelled, [phone.requests[0]["id"]])

    def test_unreachable_phone_falls_back(self):
        args = argparse.Namespace(phone="http://127.0.0.1:1", code="123456",
                                  session="x", source="pc", timeout=1)
        self.assertIsNone(companion.ask_phone(args, EVENT))

    def test_many_chats_get_distinct_ids_and_tokens(self):
        phone = FakePhone(answer="allow")
        self.addCleanup(phone.close)
        results = []
        threads = [
            threading.Thread(
                target=lambda i=i: results.append(companion.ask_phone(
                    argparse.Namespace(
                        phone=phone.url, code="123456",
                        session=f"채팅 {i}", source="pc", timeout=5),
                    EVENT)))
            for i in range(3)
        ]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join(10)
        self.assertEqual(results, ["allow"] * 3)
        self.assertEqual(len({r["id"] for r in phone.requests}), 3)
        self.assertEqual(len({r["token"] for r in phone.requests}), 3)
        self.assertEqual({r["session"] for r in phone.requests},
                         {"채팅 0", "채팅 1", "채팅 2"})


class WaiterTest(unittest.TestCase):
    def test_first_decision_wins_and_token_is_checked(self):
        waiter = companion.DecisionWaiter("id1", "tok", "123456")
        self.assertFalse(waiter.accept(
            {"id": "id1", "decision": "allow", "token": "wrong"}, "123456"))
        self.assertTrue(waiter.accept(
            {"id": "id1", "decision": "deny", "token": "tok"}, "123456"))
        self.assertTrue(waiter.accept(
            {"id": "id1", "decision": "allow", "token": "tok"}, "123456"))
        self.assertEqual(waiter.decision, "deny")


if __name__ == "__main__":
    unittest.main()
