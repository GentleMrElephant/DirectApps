import copy
import importlib.util
from pathlib import Path
import socket
import unittest


spec = importlib.util.spec_from_file_location(
    "prepare_proxy", Path(__file__).resolve().parents[1] / "Scripts/prepare_system_proxy.py")
prepare = importlib.util.module_from_spec(spec)
spec.loader.exec_module(prepare)


class ProxyPreparationTests(unittest.TestCase):
    def setUp(self):
        self.saved = dict(service="Wi-Fi", interface="en1", listeners=[
            dict(kind="HTTP", host="127.0.0.1", port=61639, localPort=54298),
            dict(kind="HTTPS", host="127.0.0.1", port=61640, localPort=54299),
        ])
        self.current = copy.deepcopy(self.saved)
        for entry in self.current["listeners"]:
            entry["port"] = 7890

    def test_vpn_reset_replaces_stale_upstreams_but_preserves_ingress_ports(self):
        repaired = prepare.reconcile_config(self.saved, self.current)
        self.assertEqual([e["port"] for e in repaired["listeners"]], [7890, 7890])
        self.assertEqual([e["localPort"] for e in repaired["listeners"]], [54298, 54299])
        self.assertEqual(self.saved["listeners"][0]["port"], 61639)

    def test_reconnect_preserves_original_proxy_when_macos_already_uses_ingress(self):
        for entry in self.saved["listeners"]:
            entry["port"] = 7890
        connected = copy.deepcopy(self.saved)
        for entry in connected["listeners"]:
            entry["port"] = entry["localPort"]
        self.assertEqual(prepare.reconcile_config(self.saved, connected), self.saved)

    def test_rejects_own_proxy_loop(self):
        self.saved["listeners"][0]["port"] = self.saved["listeners"][1]["localPort"]
        with self.assertRaisesRegex(SystemExit, "入口自身"):
            prepare.verify_upstreams(self.saved)

    def test_rejects_dead_upstream(self):
        reserved = socket.socket()
        reserved.bind(("127.0.0.1", 0))
        try:
            self.saved["listeners"] = [dict(kind="HTTP", host="127.0.0.1",
                                           port=reserved.getsockname()[1], localPort=1)]
            with self.assertRaisesRegex(SystemExit, "无法连接"):
                prepare.verify_upstreams(self.saved)
        finally:
            reserved.close()

    def test_accepts_live_upstream(self):
        with socket.socket() as listener:
            listener.bind(("127.0.0.1", 0))
            listener.listen()
            config = dict(listeners=[dict(kind="HTTP", host="127.0.0.1",
                                         port=listener.getsockname()[1], localPort=1)])
            prepare.verify_upstreams(config)


if __name__ == "__main__":
    unittest.main()
