import importlib.util
import socket
import threading
import unittest
from http.server import ThreadingHTTPServer
from pathlib import Path
from unittest.mock import Mock, patch

module_path = Path(__file__).resolve().parents[1] / "Relay" / "server.py"
spec = importlib.util.spec_from_file_location("jmb_relay", module_path)
relay = importlib.util.module_from_spec(spec)
spec.loader.exec_module(relay)


class RelayLimitsTests(unittest.TestCase):
    def setUp(self):
        self.server = relay.RelayServer(("127.0.0.1", 0), relay.Handler, None)
        self.addCleanup(self.server.server_close)

    def test_capacity_is_checked_before_creating_workers(self):
        for _ in range(self.server.max_clients):
            self.assertTrue(self.server.slots.acquire(blocking=False))
        with patch.object(self.server, "shutdown_request") as close, \
                patch.object(ThreadingHTTPServer, "process_request") as spawn:
            request = object()
            self.server.process_request(request, ("localhost", 0))
            close.assert_called_once_with(request)
            spawn.assert_not_called()

    def test_slots_return_when_thread_start_fails_or_worker_finishes(self):
        with patch.object(ThreadingHTTPServer, "process_request", side_effect=RuntimeError):
            with self.assertRaises(RuntimeError):
                self.server.process_request(None, None)
        for _ in range(self.server.max_clients):
            self.assertTrue(self.server.slots.acquire(blocking=False))
        with patch.object(ThreadingHTTPServer, "process_request_thread"):
            self.server.process_request_thread(None, None)
        self.assertTrue(self.server.slots.acquire(blocking=False))

    def test_deadline_precedes_request_parsing(self):
        handler = relay.Handler.__new__(relay.Handler)
        handler.server = Mock(receive_seconds=0.02)
        handler.request = Mock()
        stopped = threading.Event()
        handler.request.shutdown.side_effect = lambda _: stopped.set()
        with patch.object(relay.BaseHTTPRequestHandler, "handle", side_effect=lambda: stopped.wait(2)):
            handler.handle()
        handler.request.shutdown.assert_called_once_with(socket.SHUT_RDWR)


if __name__ == "__main__":
    unittest.main()
