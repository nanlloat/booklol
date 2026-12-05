"""Check benchmark role restrictions without connecting to or changing the database."""

import importlib
import re
import sys
import unittest
from pathlib import Path
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
application = importlib.import_module("app.app")
from app.benchmarks import DOWNLOADS, RESULTS, SCALES


class BenchmarkAccessTests(unittest.TestCase):
    def setUp(self):
        self.app = application.create_app()
        self.app.config.update(TESTING=True, SECRET_KEY="benchmark-access-test")

        def viewer_lookup(query, params=()):
            self.assertIn("FROM members WHERE username", query)
            username = params[0]
            return [{"member_id": 1, "username": username, "display_name": username,
                     "role": "clerk" if username == "shop_clerk" else "reader"}]

        self.lookup = patch.object(application, "rows", side_effect=viewer_lookup)
        self.lookup.start()
        self.addCleanup(self.lookup.stop)

    def client_for(self, username=None):
        client = self.app.test_client()
        if username:
            with client.session_transaction() as session:
                session["demo_user"] = username
        return client

    def test_guests_and_readers_cannot_open_dashboard_or_downloads(self):
        routes = ["/benchmarks", "/benchmarks?scale=s&workload=mixed",
                  "/benchmarks/data/invalid/invalid"]
        routes += [f"/benchmarks/data/{scale}/{kind}" for scale in SCALES for kind in DOWNLOADS]
        for username in (None, "alice", "bob", "carol", "dave"):
            client = self.client_for(username)
            for route in routes:
                with self.subTest(username=username, route=route):
                    response = client.get(route)
                    self.assertEqual(response.status_code, 403)
                    self.assertIn("Clerk access only", response.get_data(as_text=True))
                    self.assertNotIn("attachment", response.headers.get("Content-Disposition", ""))
            self.assertEqual(client.head("/benchmarks").status_code, 403)

    def test_clerk_can_open_dashboard_and_download_recorded_results(self):
        client = self.client_for("shop_clerk")
        for scale in SCALES:
            for workload in ("read", "mixed"):
                with self.subTest(scale=scale, workload=workload):
                    self.assertEqual(client.get(f"/benchmarks?scale={scale}&workload={workload}").status_code, 200)
            for kind, (filename, _) in DOWNLOADS.items():
                response = client.get(f"/benchmarks/data/{scale}/{kind}")
                with self.subTest(scale=scale, download=kind):
                    if (RESULTS / scale / filename).is_file():
                        self.assertEqual(response.status_code, 200)
                        self.assertIn("attachment", response.headers["Content-Disposition"])
                    else:
                        self.assertEqual(response.status_code, 404)
                response.close()
        self.assertEqual(client.get("/benchmarks/data/invalid/invalid").status_code, 404)

    def test_navigation_is_clerk_only_and_footer_link_is_removed(self):
        for username in (None, "alice", "shop_clerk"):
            with self.subTest(username=username):
                html = self.client_for(username).get("/benchmarks").get_data(as_text=True)
                nav = re.search(r'<nav class="primary-nav".*?</nav>', html, re.S).group()
                footer = re.search(r'<footer.*?</footer>', html, re.S).group()
                self.assertEqual('href="/benchmarks"' in nav, username == "shop_clerk")
                self.assertNotIn("/benchmarks", footer)


if __name__ == "__main__":
    unittest.main()
