#!/usr/bin/env python3
"""Reads and (reversibly) changes the 3x-ui subscription settings.  Standard library only.

  detect  --db DB --state STATE [--shell]
  apply   --db DB --state STATE --local-port N [--sub-uri URI] [--json-uri URI]
  restore --db DB --state STATE

Run `apply` / `restore` only while x-ui is stopped.  The first `apply` saves the
original values to STATE so that `restore` (cs-panel uninstall) puts them back.
"""
import argparse
import datetime
import json
import os
import re
import shlex
import shutil
import sqlite3
import subprocess
import sys

KEYS = ["subPort", "subListen", "subURI", "subJsonURI"]


def read_settings(db):
    con = sqlite3.connect("file:%s?mode=ro" % db, uri=True)
    try:
        return {k: v for k, v in con.execute("select key, value from settings")}
    finally:
        con.close()


def load_state(path):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def domain_from_cert(cert):
    """First non-wildcard DNS name of the certificate (needs the openssl binary)."""
    if not cert or not os.path.isfile(cert):
        return ""
    cmds = (
        ["openssl", "x509", "-in", cert, "-noout", "-ext", "subjectAltName"],
        ["openssl", "x509", "-in", cert, "-noout", "-subject"],
    )
    for cmd in cmds:
        try:
            out = subprocess.run(cmd, capture_output=True, text=True, timeout=10).stdout
        except Exception:
            continue
        names = re.findall(r"DNS:([A-Za-z0-9._-]+)", out) or re.findall(r"CN\s*=\s*([A-Za-z0-9._*-]+)", out)
        for n in names:
            if "*" not in n and "." in n:
                return n
    return ""


def cmd_detect(a):
    s = read_settings(a.db)
    st = load_state(a.state)
    orig = (st or {}).get("original", {})
    port = (orig.get("subPort") if st else None) or s.get("subPort") or "2096"
    listen = orig.get("subListen") if st and "subListen" in orig else s.get("subListen", "")
    cert, key = s.get("subCertFile", ""), s.get("subKeyFile", "")
    tls = bool(cert and key)
    domain = s.get("subDomain", "") or s.get("webDomain", "") or domain_from_cert(cert)
    local = ""
    if st and s.get("subPort") and s.get("subPort") != str(orig.get("subPort") or ""):
        local = s.get("subPort")
    d = {
        "X_PORT": str(port),
        "X_LISTEN": listen or "",
        "X_PATH": s.get("subPath") or "/sub/",
        "X_JSON": s.get("subJsonPath") or "/json/",
        "X_TLS": "1" if tls else "0",
        "X_CERT": cert if tls else "",
        "X_KEY": key if tls else "",
        "X_DOMAIN": domain,
        "X_SUBDOMAIN": s.get("subDomain", ""),
        "X_LOCAL": local,
        "X_ENABLED": s.get("subEnable", "true"),
    }
    if a.shell:
        for k, v in d.items():
            print("%s=%s" % (k, shlex.quote(str(v))))
    else:
        print(json.dumps(d, indent=2))


def set_key(con, key, value):
    cur = con.execute("select id from settings where key=?", (key,)).fetchone()
    if value is None:
        if cur:
            con.execute("delete from settings where key=?", (key,))
    elif cur:
        con.execute("update settings set value=? where key=?", (str(value), key))
    else:
        con.execute("insert into settings(key, value) values(?, ?)", (key, str(value)))


def backup_db(db):
    dst = "%s.cs-backup-%s" % (db, datetime.datetime.now().strftime("%Y%m%d-%H%M%S"))
    src = sqlite3.connect(db)
    out = sqlite3.connect(dst)
    try:
        src.backup(out)
    finally:
        out.close()
        src.close()
    return dst


def cmd_apply(a):
    st = load_state(a.state)
    s = read_settings(a.db)
    if not st:
        st = {"original": {k: s.get(k) for k in KEYS}, "db_backup": backup_db(a.db)}
        os.makedirs(os.path.dirname(a.state) or ".", exist_ok=True)
        with open(a.state, "w", encoding="utf-8") as f:
            json.dump(st, f, indent=2)
        os.chmod(a.state, 0o600)
    con = sqlite3.connect(a.db)
    try:
        with con:
            set_key(con, "subPort", a.local_port)
            set_key(con, "subListen", "127.0.0.1")
            if a.sub_uri:
                set_key(con, "subURI", a.sub_uri)
            if a.json_uri:
                set_key(con, "subJsonURI", a.json_uri)
    finally:
        con.close()
    print("applied")


def cmd_restore(a):
    st = load_state(a.state)
    if not st:
        print("nothing to restore")
        return
    con = sqlite3.connect(a.db)
    try:
        with con:
            for k, v in st["original"].items():
                set_key(con, k, v)
    finally:
        con.close()
    os.remove(a.state)
    print("restored")


def main():
    p = argparse.ArgumentParser()
    sub = p.add_subparsers(dest="cmd", required=True)
    for name in ("detect", "apply", "restore"):
        sp = sub.add_parser(name)
        sp.add_argument("--db", required=True)
        sp.add_argument("--state", required=True)
        if name == "detect":
            sp.add_argument("--shell", action="store_true")
        if name == "apply":
            sp.add_argument("--local-port", required=True)
            sp.add_argument("--sub-uri", default="")
            sp.add_argument("--json-uri", default="")
    a = p.parse_args()
    try:
        {"detect": cmd_detect, "apply": cmd_apply, "restore": cmd_restore}[a.cmd](a)
    except Exception as e:
        print("error: %s" % e, file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
