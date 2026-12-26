#!/usr/bin/env python3
"""CS Master VPN STORE - read-only usage panel for 3x-ui subscriptions.

* Works with any 3x-ui version (2.9.x and 3.5.0+) because it only talks to the
  normal subscription URL, never to the admin API or database.
* Customers get ONE link: https://your-domain/sub/<subId>
    - VPN apps   -> receive the raw subscription (proxied from 3x-ui)
    - browsers   -> receive the usage page
* The panel is strictly read-only: there is no endpoint that changes usage,
  expiry or renews anything.
"""
import base64
import ipaddress
import json
import os
import re
import socket
import sqlite3
import ssl
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from collections import OrderedDict, deque

from flask import Flask, Response, jsonify, request, send_from_directory
from werkzeug.middleware.proxy_fix import ProxyFix

BASE_DIR = os.path.dirname(os.path.abspath(__file__))
STATIC_DIR = os.path.join(BASE_DIR, "static")
try:
    with open(os.path.join(BASE_DIR, "..", "VERSION"), encoding="utf-8") as _f:
        VERSION = _f.read().strip()
except OSError:
    VERSION = "1.0.0"

DEFAULTS = {
    "brand": "CS Master VPN STORE",
    "tagline": "Secure. Fast. Private.",
    "listen_host": "127.0.0.1",
    "listen_port": 8088,
    "public_url": "",
    "sub_path": "/sub/",
    "json_path": "/json/",
    "upstreams": [
        {
            "name": "Main",
            "url": "http://127.0.0.1:2096",
            "sub_path": "/sub/",
            "json_path": "/json/",
            "insecure_tls": True,
        }
    ],
    "telegram": "https://t.me/CSMaster_real",
    "support": "",
    "notice": "",
    "rules_enabled": True,
    "cache_seconds": 5,
    "rate_limit_per_min": 120,
    "history_days": 45,
    "tz_offset_minutes": 330,
    "data_dir": "/var/lib/cs-usage-panel",
}


def load_config():
    cfg = json.loads(json.dumps(DEFAULTS))
    candidates = [
        os.environ.get("CSP_CONFIG", ""),
        "/etc/cs-usage-panel/config.json",
        os.path.join(BASE_DIR, "config.json"),
    ]
    for path in candidates:
        if path and os.path.isfile(path):
            with open(path, encoding="utf-8") as f:
                cfg.update(json.load(f))
            break
    return cfg


CFG = load_config()


def norm_path(p, default):
    p = (p or default).strip()
    if not p.startswith("/"):
        p = "/" + p
    if not p.endswith("/"):
        p += "/"
    return p


SUB_PATH = norm_path(CFG["sub_path"], "/sub/")
JSON_PATH = norm_path(CFG["json_path"], "/json/")

UPSTREAMS = []
for _u in CFG["upstreams"]:
    UPSTREAMS.append(
        {
            "name": _u.get("name", "Server"),
            "url": _u["url"].rstrip("/"),
            "sub": norm_path(_u.get("sub_path"), "/sub/"),
            "json": norm_path(_u.get("json_path"), "/json/"),
            "insecure": bool(_u.get("insecure_tls", True)),
            "host_header": str(_u.get("host_header", "") or ""),
            "provider": _u.get("provider", ""),
            "region": _u.get("region", ""),
        }
    )

# ---------------------------------------------------------------- storage
DATA_DIR = CFG["data_dir"]
try:
    os.makedirs(DATA_DIR, exist_ok=True)
    if not os.access(DATA_DIR, os.W_OK):
        raise OSError
except OSError:
    DATA_DIR = os.path.join(BASE_DIR, "data")
    os.makedirs(DATA_DIR, exist_ok=True)
DB_PATH = os.path.join(DATA_DIR, "history.db")
_db_lock = threading.Lock()
_last_prune = 0


def db():
    con = sqlite3.connect(DB_PATH, timeout=10)
    con.execute(
        "CREATE TABLE IF NOT EXISTS samples("
        "sub_id TEXT NOT NULL, ts INTEGER NOT NULL, up INTEGER NOT NULL, down INTEGER NOT NULL)"
    )
    con.execute("CREATE INDEX IF NOT EXISTS ix_samples ON samples(sub_id, ts)")
    return con


def record_sample(sub_id, up, down):
    """Store a usage snapshot at most every 30 minutes per subscription."""
    global _last_prune
    now = int(time.time())
    with _db_lock:
        con = db()
        try:
            row = con.execute(
                "SELECT MAX(ts) FROM samples WHERE sub_id=?", (sub_id,)
            ).fetchone()
            if not row or not row[0] or now - row[0] >= 1800:
                con.execute(
                    "INSERT INTO samples VALUES(?,?,?,?)", (sub_id, now, up, down)
                )
            if now - _last_prune > 3600:
                _last_prune = now
                con.execute(
                    "DELETE FROM samples WHERE ts<?",
                    (now - int(CFG["history_days"]) * 86400,),
                )
            con.commit()
        finally:
            con.close()


def daily_history(sub_id, days=14):
    """Return per-day usage (bytes) built from stored snapshots."""
    tz = int(CFG["tz_offset_minutes"]) * 60
    since = int(time.time()) - (days + 2) * 86400
    with _db_lock:
        con = db()
        try:
            rows = con.execute(
                "SELECT ts, up+down FROM samples WHERE sub_id=? AND ts>=? ORDER BY ts",
                (sub_id, since),
            ).fetchall()
        finally:
            con.close()
    per_day = OrderedDict()
    for ts, tot in rows:
        d = (ts + tz) // 86400
        lo, hi = per_day.get(d, (tot, tot))
        per_day[d] = (min(lo, tot), max(hi, tot))
    out = []
    prev_day, prev_hi = None, None
    for d, (lo, hi) in per_day.items():
        if prev_day is None:
            out.append({"day": d, "bytes": max(hi - lo, 0), "est": False})
        else:
            delta = hi - prev_hi
            if delta < 0:  # counter was reset in 3x-ui
                delta = max(hi - lo, 0)
            gap = d - prev_day
            if gap > 1:
                share = delta // gap
                for k in range(1, gap + 1):
                    out.append({"day": prev_day + k, "bytes": share, "est": True})
            else:
                out.append({"day": d, "bytes": delta, "est": False})
        prev_day, prev_hi = d, hi
    out = out[-days:]
    return [
        {
            "date": time.strftime("%Y-%m-%d", time.gmtime(o["day"] * 86400)),
            "bytes": o["bytes"],
            "est": o["est"],
        }
        for o in out
    ]


# ---------------------------------------------------------------- upstream
_ssl_insecure = ssl.create_default_context()
_ssl_insecure.check_hostname = False
_ssl_insecure.verify_mode = ssl.CERT_NONE

_cache = {}
_cache_lock = threading.Lock()
_sticky = OrderedDict()  # sub_id -> upstream index
_UA = "v2rayN/6.60 (cs-usage-panel)"


def fetch_upstream(up, kind, sub_id):
    url = up["url"] + up[kind] + urllib.parse.quote(sub_id, safe="")
    hdrs = {"User-Agent": _UA, "Accept": "*/*", "Accept-Encoding": "identity"}
    if up.get("host_header"):  # 3x-ui "Listen Domain" only answers for its own domain
        hdrs["Host"] = up["host_header"]
    req = urllib.request.Request(url, headers=hdrs)
    ctx = _ssl_insecure if up["insecure"] else None
    try:
        with urllib.request.urlopen(req, timeout=10, context=ctx) as r:
            return {
                "status": r.status,
                "headers": {k.lower(): v for k, v in r.headers.items()},
                "body": r.read(2_000_000),
            }
    except urllib.error.HTTPError as e:
        return {"status": e.code, "headers": {}, "body": b""}
    except Exception:
        return {"status": 0, "headers": {}, "body": b""}


def lookup(kind, sub_id):
    """Ask the configured 3x-ui servers until one knows this subscription."""
    key = (kind, sub_id)
    ttl = float(CFG["cache_seconds"])
    now = time.time()
    with _cache_lock:
        hit = _cache.get(key)
        if hit and now - hit[0] < (ttl if hit[1]["status"] == 200 else 5):
            return hit[1]
    order = list(range(len(UPSTREAMS)))
    first = _sticky.get(sub_id)
    if first is not None and first in order:
        order.remove(first)
        order.insert(0, first)
    result = {"status": 404, "headers": {}, "body": b"", "server": None}
    reachable = False
    for i in order:
        res = fetch_upstream(UPSTREAMS[i], kind, sub_id)
        res["ts"] = time.time()
        if res["status"] != 0:
            reachable = True
        if res["status"] == 200 and res["body"]:
            res["server"] = UPSTREAMS[i]["name"]
            result = res
            _sticky[sub_id] = i
            if len(_sticky) > 5000:
                _sticky.popitem(last=False)
            break
    else:
        if not reachable:
            result["status"] = 502
    with _cache_lock:
        if len(_cache) > 2000:
            _cache.clear()
        _cache[key] = (time.time(), result)
    return result



# ---------------------------------------------------------------- server info (provider / region)
_geo_cache = {}
_geo_lock = threading.Lock()


def _http_json(url):
    req = urllib.request.Request(url, headers={"User-Agent": "cs-usage-panel/" + VERSION, "Accept": "application/json"})
    with urllib.request.urlopen(req, timeout=4) as r:
        return json.loads(r.read(200_000).decode("utf-8", "replace"))


def geo_lookup(ip):
    """Provider/region of an IP ('' = this machine's own public IP). Cached for a day."""
    mock = os.environ.get("CSP_GEO_MOCK")  # used only by tests
    if mock:
        return json.loads(mock)
    key = ip or "self"
    now = time.time()
    with _geo_lock:
        hit = _geo_cache.get(key)
        if hit and now - hit[0] < (86400 if hit[1] else 600):
            return hit[1]
    data = None
    try:
        j = _http_json("https://ipwho.is/" + ip)
        if j.get("success", True) is not False:
            conn = j.get("connection") or {}
            data = {
                "provider": conn.get("isp") or conn.get("org") or "",
                "region": ", ".join(x for x in (j.get("city"), j.get("country")) if x),
            }
    except Exception:
        pass
    if not data or not data["provider"]:
        try:
            j = _http_json("https://ipapi.co/%sjson/" % (ip + "/" if ip else ""))
            if not j.get("error"):
                data = {
                    "provider": j.get("org") or "",
                    "region": ", ".join(x for x in (j.get("city"), j.get("country_name")) if x),
                }
        except Exception:
            pass
    if data and not (data["provider"] or data["region"]):
        data = None
    with _geo_lock:
        _geo_cache[key] = (now, data)
    return data


def infra_for(server_name):
    up = next((u for u in UPSTREAMS if u["name"] == server_name), None)
    if not up:
        return None
    if up["provider"] or up["region"]:
        return {"provider": up["provider"], "region": up["region"]}
    host = urllib.parse.urlsplit(up["url"]).hostname or ""
    try:
        ip = socket.gethostbyname(host)
        addr = ipaddress.ip_address(ip)
    except Exception:
        return None
    if addr.is_loopback or addr.is_private:
        ip = ""  # panel and 3x-ui share this machine: look up our own public IP
    return geo_lookup(ip)


# ---------------------------------------------------------------- parsing
SUB_ID_RE = re.compile(r"^[A-Za-z0-9_\-]{3,128}$")


def parse_userinfo(value):
    out = {}
    for k, v in re.findall(r"(\w+)\s*=\s*(-?\d+)", value or ""):
        out[k.lower()] = int(v)
    return out


def decode_header_text(value):
    if not value:
        return ""
    value = value.strip()
    if value.lower().startswith("base64:"):
        try:
            return base64.b64decode(value[7:] + "===").decode("utf-8", "replace")
        except Exception:
            return ""
    return urllib.parse.unquote(value)


def b64_text(s):
    s = re.sub(r"\s+", "", s)
    s = s.replace("-", "+").replace("_", "/")
    return base64.b64decode(s + "=" * (-len(s) % 4)).decode("utf-8", "replace")


def split_links(body):
    text = body.decode("utf-8", "replace").strip()
    if not re.search(r"^[a-z0-9+.\-]+://", text, re.M | re.I):
        try:
            text = b64_text(text)
        except Exception:
            return []
    links = []
    for line in text.splitlines():
        line = line.strip()
        if re.match(r"^[a-z0-9+.\-]+://", line, re.I):
            links.append(line)
    return links


def parse_link(link):
    proto = link.split("://", 1)[0].lower()
    info = {"proto": proto, "name": "", "host": "", "port": "", "net": "", "sec": "", "raw": link}
    try:
        if proto == "vmess":
            d = json.loads(b64_text(link[8:]))
            info.update(
                name=str(d.get("ps", "")),
                host=str(d.get("add", "")),
                port=str(d.get("port", "")),
                net=str(d.get("net", "")),
                sec=str(d.get("tls", "")) or "none",
            )
        else:
            u = urllib.parse.urlsplit(link)
            q = urllib.parse.parse_qs(u.query)
            info["name"] = urllib.parse.unquote(u.fragment)
            host = u.hostname or ""
            port = u.port
            if proto == "ss" and not host:
                body = link[5:].split("#", 1)[0].split("?", 1)[0]
                dec = b64_text(body)
                m = re.search(r"@([^:@/]+):(\d+)", dec)
                if m:
                    host, port = m.group(1), int(m.group(2))
            info["host"] = host
            info["port"] = str(port or "")
            info["net"] = (q.get("type") or [""])[0]
            info["sec"] = (q.get("security") or [""])[0]
    except Exception:
        pass
    return info


# ---------------------------------------------------------------- build info
def build_info(sub_id, res):
    h = res["headers"]
    ui = parse_userinfo(h.get("subscription-userinfo", ""))
    up, down = ui.get("upload", 0), ui.get("download", 0)
    total = ui.get("total", 0)
    expire = ui.get("expire", 0)
    used = up + down
    now = int(time.time())

    links = [parse_link(x) for x in split_links(res["body"])]
    name = decode_header_text(h.get("profile-title", "")) or (links[0]["name"] if links else "")
    if not name:
        name = sub_id[:6] + "..."

    unlimited = total <= 0
    remaining = None if unlimited else max(total - used, 0)
    percent = None if unlimited else min(round(used * 100.0 / total, 1), 100.0)

    expire_mode = "never"
    days_left = None
    expire_ts = None
    if expire > 0:
        expire_mode = "date"
        expire_ts = expire
        days_left = (expire - now + 86399) // 86400 if expire > now else 0
    elif expire < 0:
        expire_mode = "first_use"  # 3x-ui: starts counting after first connection
        days_left = abs(expire) // 86400

    expired = expire_mode == "date" and expire <= now
    depleted = (not unlimited) and used >= total
    status = "expired" if expired else "depleted" if depleted else "active"
    flags = []
    if status == "active":
        if percent is not None and percent >= 80:
            flags.append("low_data")
        if expire_mode == "date" and days_left is not None and days_left <= 3:
            flags.append("expiring")

    record_sample(sub_id, up, down)
    hist = daily_history(sub_id)
    recent = [x["bytes"] for x in hist[-7:] if not x["est"]] or [x["bytes"] for x in hist[-7:]]
    avg_daily = (sum(recent) // len(recent)) if len(recent) >= 1 and len(hist) >= 2 else None

    suggested = None
    if remaining is not None and days_left and expire_mode == "date" and status == "active":
        suggested = remaining // max(days_left, 1)
    runs_out_in = None
    if avg_daily and remaining is not None and status == "active":
        runs_out_in = round(remaining / avg_daily, 1)

    base = CFG["public_url"].rstrip("/") or request.host_url.rstrip("/")
    announce = decode_header_text(h.get("announce", ""))

    return {
        "id": sub_id,
        "name": name,
        "status": status,
        "flags": flags,
        "unlimited": unlimited,
        "upload": up,
        "download": down,
        "used": used,
        "total": None if unlimited else total,
        "remaining": remaining,
        "percent": percent,
        "expire_mode": expire_mode,
        "expire": expire_ts,
        "days_left": days_left,
        "history": hist,
        "avg_daily": avg_daily,
        "suggested_daily": suggested,
        "runs_out_in_days": runs_out_in,
        "links": [
            {k: v for k, v in l.items()} for l in links
        ],
        "sub_url": base + SUB_PATH + sub_id,
        "server": res.get("server"),
        "announce": announce,
        "brand": CFG["brand"],
        "tagline": CFG["tagline"],
        "telegram": CFG["telegram"],
        "support": CFG["support"],
        "notice": CFG["notice"],
        "rules": bool(CFG.get("rules_enabled", True)),
        "server_time": now,
        "fetched_at": res.get("ts") or now,
        "tz_offset_minutes": int(CFG["tz_offset_minutes"]),
    }


# ---------------------------------------------------------------- flask app
app = Flask(__name__, static_folder=STATIC_DIR, static_url_path="/assets")
app.wsgi_app = ProxyFix(app.wsgi_app, x_for=1, x_proto=1, x_host=1)

_hits = {}
_hits_lock = threading.Lock()


def client_ip():
    return (
        request.headers.get("CF-Connecting-IP")
        or request.headers.get("X-Real-IP")
        or request.remote_addr
        or "?"
    )


MISS_LIMIT = 40  # unknown subscription IDs per IP per minute (stops ID guessing)
_misses = {}


def _bucket(store, key, limit, now):
    dq = store.setdefault(key, deque())
    while dq and now - dq[0] > 60:
        dq.popleft()
    return dq, len(dq) >= limit


def rate_limited(sub_id=None):
    """Limit per (visitor IP + subscription), not per IP alone.

    People connected to the same VPN server all reach this panel from the same
    exit IP, so a per-IP limit locked them out of their own usage page.
    """
    limit = int(CFG["rate_limit_per_min"])
    if limit <= 0:
        return False
    ip, now = client_ip(), time.time()
    with _hits_lock:
        dq, full = _bucket(_misses, ip, MISS_LIMIT, now)
        if full:
            return True
        dq, full = _bucket(_hits, (ip, sub_id or ""), max(limit, 120), now)
        if full:
            return True
        dq.append(now)
        if len(_hits) > 20000:
            _hits.clear()
        if len(_misses) > 20000:
            _misses.clear()
    return False


def note_miss():
    ip, now = client_ip(), time.time()
    with _hits_lock:
        _misses.setdefault(ip, deque()).append(now)


@app.after_request
def secure(resp):
    resp.headers["X-Content-Type-Options"] = "nosniff"
    resp.headers["X-Frame-Options"] = "DENY"
    resp.headers["Referrer-Policy"] = "no-referrer"
    resp.headers["X-Robots-Tag"] = "noindex, nofollow"
    if resp.mimetype == "text/html":
        resp.headers["Content-Security-Policy"] = (
            "default-src 'self'; img-src 'self' data:; style-src 'self' 'unsafe-inline'; "
            "script-src 'self'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'"
        )
    return resp


APP_UA = re.compile(
    r"v2ray|hiddify|streisand|happ|shadowrocket|clash|sing-?box|nekobox|nekoray|v2box|foxray|"
    r"karing|loon|surge|quantumult|stash|husi|nekoray|okhttp|cfnetwork|dart|curl|wget|python",
    re.I,
)


def wants_page():
    if request.args.get("raw"):
        return False
    if request.args.get("page"):
        return True
    ua = request.headers.get("User-Agent", "")
    accept = request.headers.get("Accept", "")
    return "text/html" in accept.lower() and "Mozilla" in ua and not APP_UA.search(ua)


def page(name):
    resp = send_from_directory(STATIC_DIR, name)
    resp.headers["Cache-Control"] = "no-store"
    return resp


RAW_HEADERS = (
    "subscription-userinfo",
    "profile-title",
    "profile-update-interval",
    "profile-web-page-url",
    "support-url",
    "content-disposition",
    "announce",
    "routing",
)


def proxy_raw(kind, sub_id):
    res = lookup(kind, sub_id)
    if res["status"] != 200:
        if res["status"] == 404:
            note_miss()
        return Response("Not found", status=404 if res["status"] == 404 else 502, mimetype="text/plain")
    headers = {k: v for k, v in res["headers"].items() if k in RAW_HEADERS}
    resp = Response(res["body"], status=200, headers=headers, mimetype="text/plain")
    resp.headers["Cache-Control"] = "no-store"
    return resp


@app.get(SUB_PATH + "<sub_id>")
def sub_entry(sub_id):
    if not SUB_ID_RE.match(sub_id):
        return Response("Not found", status=404, mimetype="text/plain")
    if rate_limited(sub_id):
        return Response("Too many requests", status=429, mimetype="text/plain")
    if wants_page():
        return page("panel.html")
    return proxy_raw("sub", sub_id)


@app.get(JSON_PATH + "<sub_id>")
def json_entry(sub_id):
    if not SUB_ID_RE.match(sub_id):
        return Response("Not found", status=404, mimetype="text/plain")
    if rate_limited(sub_id):
        return Response("Too many requests", status=429, mimetype="text/plain")
    return proxy_raw("json", sub_id)


@app.get("/api/config")
def api_config():
    resp = jsonify(
        brand=CFG["brand"],
        tagline=CFG["tagline"],
        telegram=CFG["telegram"],
        support=CFG["support"],
        notice=CFG["notice"],
        sub_path=SUB_PATH,
        version=VERSION,
    )
    resp.headers["Cache-Control"] = "no-store"
    return resp


@app.get("/api/usage/<sub_id>")
def api_usage(sub_id):
    if not SUB_ID_RE.match(sub_id):
        return jsonify(error="not_found"), 404
    if rate_limited(sub_id):
        return jsonify(error="rate_limited"), 429
    res = lookup("sub", sub_id)
    if res["status"] == 404:
        note_miss()
        return jsonify(error="not_found"), 404
    if res["status"] != 200:
        return jsonify(error="upstream"), 502
    resp = jsonify(build_info(sub_id, res))
    resp.headers["Cache-Control"] = "no-store"
    return resp



@app.get("/api/infra/<sub_id>")
def api_infra(sub_id):
    if not SUB_ID_RE.match(sub_id):
        return jsonify(error="not_found"), 404
    if rate_limited(sub_id):
        return jsonify(error="rate_limited"), 429
    res = lookup("sub", sub_id)
    if res["status"] != 200:
        return jsonify(error="not_found"), 404
    info = infra_for(res.get("server")) or {}
    resp = jsonify(provider=info.get("provider", ""), region=info.get("region", ""))  # never the IP itself
    resp.headers["Cache-Control"] = "private, max-age=600"
    return resp


@app.get("/api/live/<sub_id>")
def api_live(sub_id):
    if not SUB_ID_RE.match(sub_id):
        return jsonify(error="not_found"), 404
    if rate_limited(sub_id):
        return jsonify(error="rate_limited"), 429
    res = lookup("sub", sub_id)
    if res["status"] != 200:
        return jsonify(error="upstream"), 502
    ui = parse_userinfo(res["headers"].get("subscription-userinfo", ""))
    resp = jsonify(up=ui.get("upload", 0), down=ui.get("download", 0), t=res.get("ts") or time.time())
    resp.headers["Cache-Control"] = "no-store"
    return resp


@app.get("/api/ping")
def api_ping():
    resp = jsonify(ok=True)
    resp.headers["Cache-Control"] = "no-store"
    return resp


@app.get("/healthz")
def healthz():
    return jsonify(ok=True, version=VERSION)


@app.get("/robots.txt")
def robots():
    return Response("User-agent: *\nDisallow: /\n", mimetype="text/plain")


@app.get("/")
def index():
    return page("index.html")


def main():
    host, port = CFG["listen_host"], int(CFG["listen_port"])
    try:
        from waitress import serve

        serve(app, host=host, port=port, threads=8, ident="cs-usage-panel")
    except ImportError:
        app.run(host=host, port=port, threaded=True)


if __name__ == "__main__":
    main()
