"""`just design-launch` starts the design editor together with its agent API.

Runs the real recipe: isonim's launcher, the real editor daemon and the
native save server, on a free port, with a home and a runtime directory of
its own. Nothing is mocked. The agent backend is configured to a port nobody
listens on: opening a session makes a local draft and contacts no agent, so
the test needs no account and starts none. It never makes a valid save, since
that would edit the real token file.

Needs what `just design-build design-server-build` makes. It uses the daemon
that ISONIM_REVIEW_BINARY names; without it the launcher builds the one in
../../isonim first, which takes minutes the first time.
"""
import http.client
import json
import os
from pathlib import Path
import re
import signal
import socket
import subprocess
import tempfile
import time
import unittest

SITE = Path(__file__).resolve().parents[2]
BINARY = os.environ.get("ISONIM_REVIEW_BINARY", "")
START_TIMEOUT = 60 if BINARY else 1800


def free_port():
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        return probe.getsockname()[1]


def call(port, method, path, body=None, origin=None):
    connection = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
    headers = {"Content-Type": "application/json"}
    if origin:
        headers["Origin"] = origin
    try:
        connection.request(method, path, body, headers)
        response = connection.getresponse()
        return response.status, response.read().decode()
    finally:
        connection.close()


def answers(port):
    try:
        socket.create_connection(("127.0.0.1", port), timeout=2).close()
        return True
    except OSError:
        return False


class DesignLaunch(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory(prefix="design-launch-")
        self.addCleanup(folder.cleanup)
        home = Path(folder.name)
        self.temporary = home / "tmp"
        self.temporary.mkdir()
        (home / "run").mkdir(mode=0o700)
        config = home / "config.toml"
        config.write_text("\n".join((
            "[agent]",
            'backend="harbor"',
            f'harbor_url="http://127.0.0.1:{free_port()}"',
            "primer_enabled=false",
            "")))
        self.port = free_port()
        self.log = (home / "log").open("w+")
        self.addCleanup(self.log.close)
        args = ["just", "design-launch", str(self.port), "127.0.0.1", "--config", str(config)]
        if BINARY:
            args += ["--daemon-binary", BINARY]
        env = dict(os.environ)
        env.update(HOME=str(home), TMPDIR=str(self.temporary), XDG_RUNTIME_DIR=str(home / "run"))
        # A process group of its own, so that the test can press Ctrl-C on it.
        self.child = subprocess.Popen(args, cwd=SITE, env=env, stdout=self.log,
                                      stderr=subprocess.STDOUT, start_new_session=True)
        self.addCleanup(self.stop)
        deadline = time.monotonic() + START_TIMEOUT
        while "Editor listening on" not in self.output():
            self.assertIsNone(self.child.poll(), self.output())
            self.assertLess(time.monotonic(), deadline, self.output())
            time.sleep(0.05)

    def output(self):
        return Path(self.log.name).read_text()

    def stop(self):
        if self.child.poll() is None:
            os.killpg(self.child.pid, signal.SIGTERM)
            self.child.wait(20)

    def tokens(self):
        return [p.name for p in self.temporary.iterdir() if p.name.startswith("isonim-review-")]

    def test_one_origin_serves_the_editor_its_saves_and_its_agent_api(self):
        origin = f"http://127.0.0.1:{self.port}"
        status, page = call(self.port, "GET", "/")
        self.assertEqual(status, 200)
        self.assertIn(f'<meta name="isonim-review-api" content="{origin}">', page)
        status, bundle = call(self.port, "GET", "/assets/design_editor.js")
        self.assertEqual(status, 200)
        self.assertGreater(len(bundle), 100_000)

        # The save server's own answers, through the launcher.
        status, body = call(self.port, "POST", "/__isonim_save", "{}", origin)
        self.assertEqual((status, json.loads(body)["error"]), (400, "missing 'var'"))
        status, body = call(self.port, "POST", "/__isonim_save",
                            json.dumps({"var": "--docs-no-such-token", "value": "red"}), origin)
        self.assertEqual(status, 422, body)

        status, body = call(self.port, "POST", "/api/agent/sessions", "{}", origin)
        self.assertEqual(status, 200, body + self.output())
        self.assertTrue(json.loads(body)["sessionId"].startswith("draft-"), body)

        for path in ("/api/agent/sessions", "/__isonim_save"):
            self.assertEqual(call(self.port, "POST", path, "{}", "http://example.com")[0], 403, path)

    def test_ctrl_c_ends_the_save_server_and_the_daemon_too(self):
        ready = re.search(r"^READY (\d+)", self.output(), re.M)
        frontend = re.search(r"design save server -> http://127\.0\.0\.1:(\d+)", self.output())
        self.assertTrue(ready and frontend, self.output())
        ports = [self.port, int(ready[1]), int(frontend[1])]
        self.assertEqual(len(set(ports)), 3)
        self.assertEqual([answers(p) for p in ports], [True] * 3)
        self.assertEqual(len(self.tokens()), 1)
        os.killpg(self.child.pid, signal.SIGINT)
        self.child.wait(20)
        self.assertEqual([answers(p) for p in ports], [False] * 3)
        self.assertEqual(self.tokens(), [])


if __name__ == "__main__":
    unittest.main()
