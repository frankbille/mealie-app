#!/usr/bin/env python3
"""Mock OIDC provider for testing single sign-on: approves every request as one fixed user. Never expose it.

Usage: mock_oidc.py [port]   (binds to localhost; the Mealie container reaches it as host.docker.internal)
"""
import base64, hashlib, json, secrets, subprocess, sys, tempfile, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlencode, urlparse

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 9555
INTERNAL, BROWSER = f"http://host.docker.internal:{PORT}", f"http://localhost:{PORT}"
CLIENT, codes = "mealie", {}
key = tempfile.NamedTemporaryFile(suffix=".pem")
subprocess.run(["openssl", "genrsa", "-out", key.name, "2048"], check=True, capture_output=True)
modulus = bytes.fromhex(subprocess.run(["openssl", "rsa", "-in", key.name, "-noout", "-modulus"],
                                       check=True, capture_output=True, text=True).stdout.strip().split("=")[1])
b64 = lambda data: base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def jwt(claims):
    head = b64(json.dumps({"alg": "RS256", "typ": "JWT", "kid": "1"}).encode()) + "." + b64(json.dumps(claims).encode())
    signature = subprocess.run(["openssl", "dgst", "-sha256", "-sign", key.name], input=head.encode(), check=True, capture_output=True).stdout
    return head + "." + b64(signature)


class Handler(BaseHTTPRequestHandler):
    def reply(self, body, status=200):
        data = json.dumps(body).encode()
        self.send_response(status); self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)

    def do_GET(self):
        url = urlparse(self.path); q = {k: v[0] for k, v in parse_qs(url.query).items()}
        if url.path == "/.well-known/openid-configuration":
            self.reply({"issuer": INTERNAL, "authorization_endpoint": f"{BROWSER}/authorize", "token_endpoint": f"{INTERNAL}/token",
                        "jwks_uri": f"{INTERNAL}/jwks", "userinfo_endpoint": f"{INTERNAL}/userinfo", "response_types_supported": ["code"],
                        "subject_types_supported": ["public"], "id_token_signing_alg_values_supported": ["RS256"],
                        "scopes_supported": ["openid", "profile", "email", "groups"], "code_challenge_methods_supported": ["S256"]})
        elif url.path == "/jwks":
            self.reply({"keys": [{"kty": "RSA", "kid": "1", "use": "sig", "alg": "RS256", "n": b64(modulus), "e": "AQAB"}]})
        elif url.path == "/authorize":
            code = secrets.token_urlsafe(16); codes[code] = q
            self.send_response(302)
            self.send_header("Location", q["redirect_uri"] + "?" + urlencode({"code": code, "state": q.get("state", "")})); self.end_headers()
        else: self.reply({"error": "not found"}, 404)

    def do_POST(self):
        form = {k: v[0] for k, v in parse_qs(self.rfile.read(int(self.headers["Content-Length"])).decode()).items()}
        grant = codes.pop(form.get("code"), None)
        if not grant or grant["redirect_uri"] != form.get("redirect_uri"): return self.reply({"error": "invalid_grant"}, 400)
        if "code_challenge" in grant and b64(hashlib.sha256(form.get("code_verifier", "").encode()).digest()) != grant["code_challenge"]:
            return self.reply({"error": "invalid_grant", "error_description": "PKCE"}, 400)
        now = int(time.time())
        claims = {"iss": INTERNAL, "aud": CLIENT, "sub": "sso-user", "iat": now, "exp": now + 600, "email": "sso@example.com",
                  "email_verified": True, "name": "Sso Cook", "preferred_username": "sso", "groups": ["users"]}
        if "nonce" in grant: claims["nonce"] = grant["nonce"]
        self.reply({"access_token": secrets.token_urlsafe(16), "token_type": "Bearer", "expires_in": 600, "id_token": jwt(claims)})


ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
