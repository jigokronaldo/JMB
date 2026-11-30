"""Personal single-user Responses API relay. Run behind HTTPS for remote use."""
import base64
import hmac
import json
import os
import socket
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


class Handler(BaseHTTPRequestHandler):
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
        self.connection.settimeout(75)
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if not 0 < size <= 1_500_000:
                self.send_error(413)
                return
            obj = json.loads(self.rfile.read(size))
            content = model_input(obj)
        except (ValueError, KeyError, OSError):
            self.send_error(400)
            return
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
    server = ThreadingHTTPServer(("127.0.0.1", int(os.getenv("PORT", "8765"))), Handler)
    server.token = os.environ["JMB_RELAY_TOKEN"]
    server.api_key = os.environ["OPENAI_API_KEY"]
    server.model = os.environ["OPENAI_MODEL"]
    if not all([server.token, server.api_key, server.model]):
        raise SystemExit("Set JMB_RELAY_TOKEN, OPENAI_API_KEY and OPENAI_MODEL.")
    server.serve_forever()
