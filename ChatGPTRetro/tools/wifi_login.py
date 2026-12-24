"""Run on the sign-in device. Only handles the specific iPad login you supply."""
import getpass
import http.client
import http.server
import ipaddress
import re
import time
import urllib.parse
import webbrowser


def single(query, name):
    values = query.get(name, [])
    if len(values) != 1 or not values[0]:
        raise ValueError(name)
    return values[0]


def pairing(destination, login):
    target = urllib.parse.urlsplit(destination)
    auth = urllib.parse.urlsplit(login)
    ip = ipaddress.IPv4Address(target.hostname)
    networks = ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"]
    if (not any(ip in ipaddress.ip_network(network) for network in networks)
            or not target.port or target.netloc != f"{ip}:{target.port}"
            or target.scheme != "http" or target.query or target.fragment
            or not re.fullmatch(r"/[0-9a-fA-F-]{36}", target.path)):
        raise ValueError("iPad Wi-Fi URL")
    if (auth.scheme, auth.netloc, auth.path, auth.fragment) != (
            "https", "auth.openai.com", "/api/accounts/authorize", ""):
        raise ValueError("OpenAI URL")
    args = urllib.parse.parse_qs(auth.query, keep_blank_values=True)
    redirect = single(args, "redirect_uri")
    if (redirect != f"http://127.0.0.1:{target.port}/auth/callback"
            or single(args, "code_challenge_method") != "S256"
            or not single(args, "code_challenge")):
        raise ValueError("PKCE or redirect")
    return target, redirect, single(args, "state")


def run(destination, login):
    target, redirect, state = pairing(destination, login)

    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def setup(self):
            super().setup()
            self.connection.settimeout(5)

        def do_GET(self):
            path = urllib.parse.urlsplit(self.path)
            args = urllib.parse.parse_qs(path.query, keep_blank_values=True)
            if (self.headers.get("Host") != f"127.0.0.1:{target.port}"
                    or path.path != "/auth/callback" or path.netloc or path.scheme
                    or args.get("state") != [state] or not ("code" in args or "error" in args)):
                self.send_error(400)
                return
            client = http.client.HTTPConnection(target.hostname, target.port, timeout=5)
            try:
                client.request("POST", target.path, (redirect + "?" + path.query).encode(),
                               {"Content-Type": "text/plain"})
                self.server.done = client.getresponse().status == 200
            except OSError:
                self.server.done = False
            finally:
                client.close()
            self.send_response(200 if self.server.done else 502)
            self.send_header("Cache-Control", "no-store")
            self.send_header("Referrer-Policy", "no-referrer")
            self.end_headers()
            self.wfile.write(b"Check your iPad." if self.server.done else b"Transfer failed.")

    with http.server.HTTPServer(("127.0.0.1", target.port), Handler) as server:
        server.done = False
        server.timeout = 1
        deadline = time.monotonic() + 600
        if not webbrowser.open(login):
            raise SystemExit("Open the original sign-in URL in this device's browser.")
        while not server.done and time.monotonic() < deadline:
            server.handle_request()
        if not server.done:
            raise SystemExit("Timed out. Start a new sign-in.")


if __name__ == "__main__":
    try:
        run(getpass.getpass("iPad Wi-Fi QR URL: ").strip(),
            getpass.getpass("Original iPad sign-in QR URL: ").strip())
    except (ValueError, OSError, TypeError):
        raise SystemExit("Check the two URLs, Wi-Fi connection and local port.")
