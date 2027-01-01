"""
The server: connection (encrypted), token, limits and routing to the modules.

HTTP and TLS arrive on the same port and are told apart by the first byte: whoever updates the agent before
the app is not cut off (config.tls = "optional").
"""
import errno
import hmac
import ipaddress
import json
import os
import socket
import sys
import threading
import time
from collections import Counter
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, quote, urlsplit

from . import API, VERSION, system, tls
from .config import Config
from .i18n import again, for_request, t

MAX_CONNECTIONS = 128
MAX_PER_CLIENT = 48
HANDSHAKE = 10          # s to introduce itself: first byte, TLS and first request
IDLE = 40               # s waiting for the next request (the app closes by itself after 15)
TRANSFER = 120          # s without receiving anything halfway through a transfer
SMALL = 64 * 1024


class HttpError(Exception):
    def __init__(self, code, detail):
        super().__init__(detail)
        self.code, self.detail = code, detail


class Data:
    """An answer that is not JSON."""
    def __init__(self, body, kind="application/octet-stream"):
        self.body, self.kind = body, kind


class File:
    """A whole file, sent in chunks: never all in memory."""
    def __init__(self, path):
        self.path = path


class Request:
    """What the function of a module receives."""
    def __init__(self, handler, query):
        self._h, self.query = handler, query
        self.headers = handler.headers
        try:
            self.length = int(handler.headers.get("Content-Length") or 0)
        except ValueError:
            self.length = -1
        self.left = max(0, self.length)

    def get(self, name, default=""):
        return self.query.get(name, default)

    def read(self, n):
        """At most n bytes of the body; empty if it is over or if the client has closed."""
        data = self._h.rfile.read(min(n, self.left)) if self.left else b""
        self.left -= len(data)
        return data

    def json(self, limit=512 * 1024):
        if not 0 < self.length <= limit:
            raise HttpError(413, t("Empty or too large body"))
        try:
            return json.loads(self.read(self.length))
        except ValueError:
            raise HttpError(400, t("Invalid JSON"))

    def drain(self, limit):
        """Discards the incoming body: otherwise the client may lose the error answer."""
        while 0 < self.left <= limit and self.read(65536):
            pass


class Agent:
    def __init__(self, config, modules):
        self.config, self.modules = config, modules
        self.build = system.build()     # right away: an update changes the files under our feet
        self.fingerprint = None
        self._context = None
        self._wrong = Counter()         # wrong tokens per address
        self._lock = threading.Lock()
        self._open = Counter()          # open connections per address
        self._switching = threading.Lock()
        self._removed = {}              # modules uninstalled since it started: their code is still here
        self._route()
        if config.tls != "off":
            try:
                cert, key = tls.ensure(config.path.parent)
                self._context = tls.context(cert, key)
                self.fingerprint = tls.fingerprint(cert)
            except (tls.NoTls, OSError) as e:
                if config.tls == "required":
                    raise SystemExit(f"Encrypted connection not available. {e}")
                print(f"WARNING: connection NOT encrypted. {e}")

    def _route(self):
        routes = {("GET", "/info"): self.info, ("GET", "/modules"): self.catalog, ("POST", "/modules"): self.manage}
        for m in self.modules:
            routes |= m.routes
        self.routes = routes        # all at once: the requests in progress see either before or after

    def manage(self, req):
        """Installs, uninstalls, turns on and off from the app. Only a name arrives: the code is the one of the catalog
        the agent already has. The other modules are code written by someone: only from the device."""
        from . import loader, market
        d = req.json()
        id, action = (d.get("id"), d.get("action")) if isinstance(d, dict) else (None, None)
        if not isinstance(id, str) or action not in ("on", "off", "install", "uninstall"):
            raise HttpError(400, t("Invalid request"))
        with self._switching:
            m = next((m for m in self.modules if m.id == id), None)
            if not m and (action != "install" or id not in market.ids()):
                raise HttpError(404, t("Unknown module"))
            if m and m.custom:
                raise HttpError(403, t("This module is managed only from the device"))
            try:
                if action in ("install", "uninstall"):
                    if not self.remote_install:
                        raise HttpError(403, t("This device does not allow installing modules remotely"))
                    if action == "install":
                        market.install(self.config, id)
                        m = loader.Module(self.config.path.parent / "modules" / id)
                        old = self._removed.pop(id, None)
                        m = old if old and old.digest == m.digest else m        # without starting it a second time
                        self.modules = market.ordered(self.config, [*self.modules, m])
                        m.start(self.config)
                    else:
                        market.remove(self.config, id, data=d.get("data") is True)
                        m.stop()
                        self.modules = [x for x in self.modules if x is not m]
                        self._removed[id] = m
                else:
                    if m.state == "unsupported":
                        raise HttpError(409, m.why)
                    market.turn(self.config, id, action == "on")
                    m.start(self.config) if action == "on" else m.stop()
            except loader.Bad as e:
                raise HttpError(409, again(e))
            except OSError as e:
                raise HttpError(500, t("Failed: {why}", why=e.strerror or e))
            self._route()
        return self.catalog()

    @property
    def remote_install(self):
        """Decided only by whoever is at the device."""
        return self.config.get("remote_install") is True

    def catalog(self, req=None):
        """Like info, plus the modules that can be installed."""
        from . import market
        return {**self.info(), "modules": market.listing(self.config, self.modules)}

    def info(self, req=None):
        return {
            "name": self.config.name, "type": system.SYSTEM, "version": VERSION, "build": self.build, "api": API,
            "features": [],     # earlier apps look here for what to show: nothing, the paths have changed
            "modules": [m.describe() for m in self.modules], "remote_install": self.remote_install,
            "tls": {"mode": self.config.tls, "fingerprint": self.fingerprint},
        }

    # ------------------------------------------------------------ token
    def check_token(self, handler):
        h = handler.headers.get("Authorization") or ""
        given = h[7:] if h.lower().startswith("bearer ") else ""
        who = handler.client_address[0]
        if hmac.compare_digest(given.encode("utf-8", "replace"), self.config["token"].encode()):
            self._wrong.pop(who, None)
            return
        with self._lock:
            if len(self._wrong) > 1000:
                self._wrong.clear()
            self._wrong[who] += 1
            n = self._wrong[who]
        if n in (1, 10, 100) or n % 1000 == 0:
            print(f"[{time.strftime('%F %T')}] wrong token from {who} ({n} times)")
        # Slows down whoever insists. The right token always gets through: nobody can lock the owner out.
        time.sleep(min(2.0, .1 * n))
        raise HttpError(401, t("Missing or wrong token"))

    # ------------------------------------------------------------ connections
    def enter(self, who):
        with self._lock:
            if self._open.total() >= MAX_CONNECTIONS or self._open[who] >= MAX_PER_CLIENT:
                return False
            self._open[who] += 1
            return True

    def leave(self, who):
        with self._lock:
            self._open[who] -= 1
            if self._open[who] <= 0:
                del self._open[who]

    def secure(self, sock):
        """The socket ready to use and whether it is encrypted. The handshake happens here, in the thread of the connection."""
        sock.settimeout(HANDSHAKE)
        first = sock.recv(1, socket.MSG_PEEK)
        if not first:
            raise ConnectionResetError
        if first == b"\x16" and self._context:
            return self._context.wrap_socket(sock, server_side=True), True
        return sock, False


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version, sys_version = "HomeLhub", ""
    disable_nagle_algorithm = True
    agent = None
    encrypted = False
    asked = False

    def handle_one_request(self):
        # A short time for the next request, a longer one during a transfer.
        self.connection.settimeout(IDLE if self.asked else HANDSHAKE)
        super().handle_one_request()

    def _send(self, code, body, kind="application/json"):
        raw = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(raw)))
        self.send_header("X-Content-Type-Options", "nosniff")
        if self.close_connection:
            self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(raw)

    def _send_file(self, path):
        try:
            fh = open(path, "rb")
        except PermissionError:
            raise HttpError(403, t("Permission denied by the operating system"))
        except OSError:
            raise HttpError(404, t("File not found"))
        with fh:
            left = os.fstat(fh.fileno()).st_size
            self.send_response(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Length", str(left))
            self.send_header("Content-Disposition", "attachment; filename*=UTF-8''" + quote(os.path.basename(path)))
            self.end_headers()
            while left > 0:
                chunk = fh.read(min(65536, left))
                if not chunk:       # the file got shorter: the client must notice
                    self.close_connection = True
                    break
                self.wfile.write(chunk)
                left -= len(chunk)

    def _route(self):
        self.connection.settimeout(TRANSFER)
        u = urlsplit(self.path)
        for_request(self.headers.get("Accept-Language"))
        agent, method = self.agent, self.command
        req = Request(self, {k: v[0] for k, v in parse_qs(u.query, keep_blank_values=True).items()})
        if not self.encrypted and agent.config.tls == "required":
            req.drain(SMALL)
            self.close_connection = True
            return self._send(426, {"detail": t("This agent accepts only encrypted connections")})
        if (method, u.path) == ("GET", "/health"):
            return self._send(200, {"status": "ok"})
        started = known = False
        try:
            if self.headers.get("Transfer-Encoding") or req.length < 0:
                self.close_connection = True
                raise HttpError(411, t("Content-Length is needed"))
            agent.check_token(self)
            known = self.asked = True
            fn = agent.routes.get((method, u.path))
            if not fn:
                raise HttpError(404, t("Not found"))
            out = fn(req)
            req.drain(SMALL)
            self.close_connection |= req.left > 0
            started = True
            if isinstance(out, File):
                started = False     # an error on opening can still be reported
                return self._send_file(out.path)
            return self._send(200, out.body, out.kind) if isinstance(out, Data) else self._send(200, out)
        except HttpError as e:
            code, detail = e.code, e.detail
        except (ConnectionError, TimeoutError):
            self.close_connection = True    # the client closed or stopped halfway
            return
        except Exception as e:
            if started:
                self.close_connection = True
                return
            print(f"[{time.strftime('%F %T')}] error in {method} {u.path}: {type(e).__name__}: {e}", file=sys.stderr)
            code, detail = 500, t("Internal error of the agent")
        try:
            # Whoever has the token may be uploading a whole file: let them finish, then answer.
            req.drain(0 if code == 413 else int(agent.config.get("max_upload_mb", 500)) << 20 if known else SMALL)
            self.close_connection |= req.left > 0
            self._send(code, {"detail": detail})
        except OSError:
            self.close_connection = True

    do_GET = do_PUT = do_POST = _route

    def log_message(self, *a):
        pass


class Server(ThreadingHTTPServer):
    daemon_threads = True
    request_queue_size = 64
    # On Windows SO_REUSEADDR would let two programs use the same port together.
    allow_reuse_address = os.name != "nt"

    def __init__(self, agent, host, port):
        self.agent = agent
        self.address_family = socket.AF_INET6 if ":" in host else socket.AF_INET
        super().__init__((host, port), type("AgentHandler", (Handler,), {"agent": agent}))

    def server_bind(self):
        # Like HTTPServer, but without looking up the name of the address: that can block for seconds.
        import socketserver
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address[:2]

    def finish_request(self, sock, client):
        """Already in the thread of the connection."""
        if not self.agent.enter(client[0]):
            return
        ready = sock
        try:
            ready, encrypted = self.agent.secure(sock)
            handler = type("H", (self.RequestHandlerClass,), {"encrypted": encrypted})
            handler(ready, client, self)
        except OSError:         # includes SSLError, timeouts and closed connections
            pass
        finally:
            self.agent.leave(client[0])
            if ready is not sock:
                self.shutdown_request(ready)


def is_public(host):
    try:
        ip = ipaddress.ip_address(host)
    except ValueError:
        return False
    return ip.is_global


def _bind(agent, host, port):
    """Waits for the address to exist: at power on the network (or the VPN) may come later."""
    told = False
    while True:
        try:
            return Server(agent, host, port)
        except OSError as e:
            if e.errno not in (errno.EADDRNOTAVAIL, 10049):      # 10049: the same on Windows
                # The text of the system changes with the language: this one is recognized by the app.
                why = "the port is already in use" if e.errno in (errno.EADDRINUSE, 10048) else e.strerror or e
                raise SystemExit(f"Cannot listen on {host}:{port}: {why}")
            if not told:
                print(f"{host} is not available on this device yet: waiting", flush=True)
                told = True
            time.sleep(5)


def fatal(reason):
    """The agent cannot work: whoever started it (systemd, scheduled task) tries again."""
    os._exit(1)


def _listen(agent, host, port):
    try:
        server = _bind(agent, host, port)
    except SystemExit as e:
        print(e, flush=True)
        fatal(str(e))
        return
    how = {"required": "https", "off": "http"}.get(agent.config.tls, "https or http")
    print(f"Listening on {host}:{port} ({how})", flush=True)
    server.serve_forever()


def serve(agent):
    for host in agent.config.listen:
        threading.Thread(target=_listen, args=(agent, host, agent.config.port), daemon=True).start()
    try:
        system.loop.run_forever()
    except KeyboardInterrupt:
        pass
