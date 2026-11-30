"""Personal single-user Responses API relay. Serve HTTPS, including on loopback."""
import base64
import hmac
import json
import os
import socket
import ssl
import threading
from time import monotonic
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

INSTRUCTIONS = (Path(__file__).resolve().parents[1] / "Resources/Assistant.txt").read_text()


def model_input(obj):
    if not isinstance(obj, dict):
        raise ValueError("Invalid request")
    question = obj.get("question")
    if not isinstance(question, str) or not question.strip() or len(question) > 4000:
        raise ValueError("Invalid question")
    fields = {"question": question}
    for key, limit in (("page_excerpt", 12000), ("page_site", 512), ("page_title", 240)):
        value = obj.get(key, "")
        if not isinstance(value, str) or len(value) > limit:
            raise ValueError("Invalid page context")
        if value:
            fields[key] = value
    text = json.dumps(fields, ensure_ascii=False)
    if "screen_jpeg" not in obj:
        return text
    encoded = obj["screen_jpeg"]
    if not isinstance(encoded, str) or not 4 <= len(encoded) <= 1_333_336:
        raise ValueError("Invalid image")
    image = base64.b64decode(encoded, validate=True)
    if len(image) > 1_000_000 or not image.startswith(bytes.fromhex("ffd8ff")) or not image.endswith(bytes.fromhex("ffd9")):
        raise ValueError("Invalid JPEG")
    return [{"role": "user", "content": [
        {"type": "input_text", "text": text},
        {"type": "input_image", "image_url": "data:image/jpeg;base64," + encoded, "detail": "high"},
    ]}]


class RelayServer(ThreadingHTTPServer):
    max_clients = 8
    request_queue_size = 8
    receive_seconds = 15

    def __init__(self, address, handler, tls_context):
        self.slots = threading.BoundedSemaphore(self.max_clients)
        self.tls_context = tls_context
        super().__init__(address, handler)

    def process_request(self, request, client_address):
        if not self.slots.acquire(blocking=False):
            self.shutdown_request(request)
            return
        try:
            super().process_request(request, client_address)
        except BaseException:
            self.slots.release()
            raise

    def process_request_thread(self, request, client_address):
        try:
            super().process_request_thread(request, client_address)
        finally:
            self.slots.release()


class Handler(BaseHTTPRequestHandler):
    def setup(self):
        # TLS and request parsing run only after the server grants a worker slot.
        self.request = self.server.tls_context.wrap_socket(
            self.request, server_side=True, do_handshake_on_connect=False)
        self.request.settimeout(self.server.receive_seconds)
        try:
            super().setup()
        except BaseException:
            self.request.close()
            raise

    def handle(self):
        self.receive_deadline = monotonic() + self.server.receive_seconds
        self.receive_timer = threading.Timer(self.server.receive_seconds, self.expire_request)
        self.receive_timer.daemon = True
        self.receive_timer.start()
        try:
            super().handle()
        except (ssl.SSLError, ConnectionError, TimeoutError):
            pass
        finally:
            self.receive_timer.cancel()

    def finish(self):
        try:
            super().finish()
        finally:
            self.request.close()

    def expire_request(self):
        try:
            self.request.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass

    def log_message(self, *args):
        pass

    def do_POST(self):
        if self.path != "/ask":
            self.send_error(404)
            return
        if not hmac.compare_digest(self.headers.get("Authorization", "").encode(),
                                   ("Bearer " + self.server.token).encode()):
            self.send_error(401)
            return
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if not 0 < size <= 1_500_000:
                self.send_error(413)
                return
            body = self.rfile.read(size)
            if len(body) != size:
                self.close_connection = True
                return
            obj = json.loads(body)
            content = model_input(obj)
        except (ValueError, KeyError, OSError):
            self.send_error(400)
            return
        if monotonic() >= self.receive_deadline:
            self.close_connection = True
            return
        self.receive_timer.cancel()
        self.connection.settimeout(75)
        payload = {"model": self.server.model, "instructions": INSTRUCTIONS,
                   "input": content,
                   "store": False, "stream": True, "max_output_tokens": 1600}
        req = urllib.request.Request("https://api.openai.com/v1/responses", method="POST",
                                     headers={"Authorization": "Bearer " + self.server.api_key,
                                              "Content-Type": "application/json"},
                                     data=json.dumps(payload).encode())
        try:
            upstream = urllib.request.urlopen(req, timeout=70)
        except urllib.error.HTTPError as exc:
            self.send_error(429 if exc.code == 429 else 502)
            return
        except (urllib.error.URLError, OSError):
            self.send_error(502)
            return
        with upstream:
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Accel-Buffering", "no")
            if "screen_jpeg" in obj:
                self.send_header("X-JMB-Screen", "accepted")
            self.end_headers()
            try:
                for chunk in upstream:
                    self.wfile.write(chunk)
                    self.wfile.flush()
            except (BrokenPipeError, ConnectionResetError, socket.timeout):
                return


if __name__ == "__main__":
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    context.load_cert_chain(os.environ["JMB_TLS_CERT"], os.environ["JMB_TLS_KEY"])
    server = RelayServer(("127.0.0.1", int(os.getenv("PORT", "8765"))), Handler, context)
    server.token = os.environ["JMB_RELAY_TOKEN"]
    server.api_key = os.environ["OPENAI_API_KEY"]
    server.model = os.environ["OPENAI_MODEL"]
    if not all([server.token, server.api_key, server.model]):
        raise SystemExit("Set JMB_RELAY_TOKEN, OPENAI_API_KEY and OPENAI_MODEL.")
    server.serve_forever()
