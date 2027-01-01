"""From the root of the repository: agent/.venv/bin/python -m unittest discover -s agent"""
import json
import time
import unittest
from unittest import mock

from homelhub_agent.catalog.notifications import android, module, pc
from homelhub_agent.core import HttpError


class Body:
    def __init__(self, data):
        self.data = data

    def json(self):
        return self.data


def notify(cookie, title, sender=":1.8"):
    return json.dumps({"type": "method_call", "cookie": cookie, "sender": sender, "member": "Notify",
                       "payload": {"data": ["Mail", 0, "", title, "text", [], {}, -1]}})


def reply(cookie, number, to=":1.8"):
    return json.dumps({"type": "method_return", "cookie": 1, "reply_cookie": cookie, "sender": ":1.0", "destination": to,
                       "payload": {"data": [number]}})


class Linux(unittest.TestCase):
    def setUp(self):
        for x in (pc._items, pc._asked, pc._real):
            x.clear()
        self.closed = []
        for p in (mock.patch.object(pc, "SYSTEM", "linux"), mock.patch.object(module, "here", pc),
                  mock.patch.object(pc, "_close", self.closed.extend), mock.patch.object(pc.time, "sleep", self.stop)):
            p.start()
            self.addCleanup(p.stop)

    def stop(self, _):
        raise InterruptedError

    def hear(self, *lines):
        with mock.patch.object(pc.subprocess, "Popen", lambda *a, **k: mock.Mock(stdout=iter(lines))):
            with self.assertRaises(InterruptedError):
                pc._monitor()

    def wait(self, n):
        end = time.monotonic() + 2
        while len(self.closed) < n and time.monotonic() < end:
            pass
        return sorted(self.closed)

    def test_dismiss(self):
        self.hear(notify(2, "one"), notify(2, "two", ":1.9"), reply(2, 8, ":1.9"), reply(2, 7), notify(3, "three"), reply(99, 5), "broken")
        items = pc.status()["items"]
        self.assertEqual([i["title"] for i in items], ["three", "two", "one"])
        self.assertEqual(len({i["id"] for i in items}), 3)
        left = module.dismiss(Body({"ids": [items[2]["id"], "unknown"]}))["items"]
        self.assertEqual([i["title"] for i in left], ["three", "two"])
        self.assertEqual(self.wait(1), [(":1.0", 7)])
        # the number of "three" never arrived: it disappears only from the list
        self.assertEqual(module.dismiss(Body({"ids": [i["id"] for i in left]}))["items"], [])
        self.assertEqual(self.wait(2), [(":1.0", 7), (":1.0", 8)])

    def test_bad_requests(self):
        for body in ([], {}, {"ids": "1"}, {"ids": [1]}):
            with self.assertRaises(HttpError) as e:
                module.dismiss(Body(body))
            self.assertEqual(e.exception.code, 400)


class Android(unittest.TestCase):
    def test_dismiss(self):
        items = [{"id": "a|1", "title": "A"}, {"id": "b|1", "title": "B"}, {"title": "fixed"}]
        with mock.patch.object(module, "here", android), mock.patch.object(android.androidos, "dismiss") as phone:
            android.receive(Body({"items": items}))
            left = module.dismiss(Body({"ids": ["a|1", "a|0"]}))
            self.assertEqual(left["items"], items[1:])
            phone.assert_called_once_with(["a|1"])
            module.dismiss(Body({"ids": ["a|1"]}))
            phone.assert_called_once()


if __name__ == "__main__":
    unittest.main()
