#!/usr/bin/env python3
"""Tiny fake 3x-ui subscription server for testing the panel (not installed on VPS)."""
import base64, json, sys, time, urllib.parse
from http.server import BaseHTTPRequestHandler, HTTPServer

GB = 1024 ** 3
START = time.time()
USERS = {
    "y019wdcgwczyssnv": dict(up=int(87.8 * 1024 ** 2), down=int(1.44 * GB), total=100 * GB, days=29, name="CS Master-Afrath-Airtel-260"),
    "hasalzoom123": dict(up=int(209.6 * 1024 ** 2), down=int(5.64 * GB), total=100 * GB, days=29, name="CS Master-Hasal-Mobitel-Zoom-94.16GB\U0001F4CA-29D\u23F3"),
    "lowdata12345": dict(up=int(8 * GB), down=int(81 * GB), total=100 * GB, days=2, name="CS Master-Kasun-Dialog-100"),
    "expired12345": dict(up=int(2 * GB), down=int(30 * GB), total=50 * GB, days=-3, name="CS Master-Old-User"),
    "unlimited123": dict(up=int(3 * GB), down=int(12 * GB), total=0, days=0, name="CS Master-Unlimited-VIP"),
}

def links(name):
    q = urllib.parse.quote
    vless = ("vless://ca3414cc-3466-4144-ab4a-52ae42c4dbf5@vip.csmasterofficial.store:443?type=ws&encryption=none"
             "&path=%2Fca&host=vip.csmasterofficial.store&security=tls&fp=chrome&alpn=h3%2Ch2%2Chttp%2F1.1"
             "&sni=m.youtube.com#" + q(name))
    reality = ("vless://11111111-2222-3333-4444-555555555555@203.0.113.10:8443?type=tcp&encryption=none&security=reality"
               "&pbk=abcdefghijklmnopqrstuvwxyz0123456789ABCDEFG&fp=chrome&sni=www.microsoft.com&sid=ab12cd34&spx=%2F"
               "&flow=xtls-rprx-vision#" + q(name + "-Reality"))
    vm = base64.b64encode(json.dumps({"v": "2", "ps": name + "-VMess", "add": "vip1.csmasterofficial.store", "port": "2053",
                                       "id": "99999999-8888-7777-6666-555555555555", "net": "grpc", "tls": "tls"}).encode()).decode()
    return [vless, reality, "vmess://" + vm]

class H(BaseHTTPRequestHandler):
    def do_GET(self):
        sid = self.path.split("?")[0].rstrip("/").split("/")[-1]
        if "text/html" in self.headers.get("Accept", ""):
            self.send_response(200); self.end_headers(); self.wfile.write(b"<html>3x-ui builtin page</html>"); return
        u = USERS.get(sid)
        if not u or not (self.path.startswith("/sub/") or self.path.startswith("/json/")):
            self.send_response(404); self.end_headers(); return
        grow = int((time.time() - START) * 2.5 * 1024 ** 2) if sid == "y019wdcgwczyssnv" else 0  # ~2.5 MB/s demo traffic
        exp = 0 if u["days"] == 0 else int(time.time()) + u["days"] * 86400
        body = base64.b64encode("\n".join(links(u["name"])).encode())
        self.send_response(200)
        self.send_header("Subscription-Userinfo", f"upload={u['up'] + grow // 5}; download={u['down'] + grow}; total={u['total']}; expire={exp}")
        self.send_header("Profile-Title", "base64:" + base64.b64encode(u["name"].encode()).decode())
        self.send_header("Profile-Update-Interval", "12")
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.end_headers(); self.wfile.write(body)
    def log_message(self, *a): pass

if __name__ == "__main__":
    HTTPServer(("127.0.0.1", int(sys.argv[1]) if len(sys.argv) > 1 else 2096), H).serve_forever()
