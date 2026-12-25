"""A stand-in for GitHub's token service and the registry, for the trial of registry-token.sh."""
import json
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import parse_qs, urlparse


class Fake(BaseHTTPRequestHandler):
    def answer(self, status, body):
        data = body.encode()
        self.send_response(status)
        self.send_header("content-length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        audience = parse_qs(urlparse(self.path).query).get("audience", [""])[0]
        ok = self.headers["authorization"] == "bearer req" and audience == "http://127.0.0.1:8124"
        self.answer(200 if ok else 401, json.dumps({"value": "the-identity"}))

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["content-length"])))
        if self.path != "/api/v1/oidc/token" or body.get("token") != "the-identity":
            self.answer(400, json.dumps({"error": "wrong request"}))
        elif body["package"] == "good":
            self.answer(200, json.dumps({"token": "the-token"}))
        elif body["package"] == "broken":
            self.answer(502, "<html>bad gateway</html>")
        else:
            self.answer(403, json.dumps({"error": "no trusted publisher"}))


HTTPServer(("127.0.0.1", 8124), Fake).serve_forever()
