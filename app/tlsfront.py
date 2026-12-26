#!/usr/bin/env python3
"""TLS front for the CS Master usage panel (standard library only).

It listens on the public subscription port, terminates TLS with the same
certificate 3x-ui already uses, and forwards each request to the panel on
127.0.0.1.  Per request it sets X-Forwarded-For / X-Real-IP / X-Forwarded-Proto
itself, so nobody can fake their address - the CF-Connecting-IP header is only
trusted when the connection really comes from a Cloudflare address.
"""
import asyncio
import ipaddress
import json
import os
import ssl
import sys

MAX_HEAD = 32 * 1024
HANDSHAKE_TIMEOUT = 10
HEAD_TIMEOUT = 15
IDLE_TIMEOUT = 120
MAX_CONN = 400

# Cloudflare edge ranges (https://www.cloudflare.com/ips/)
CF_NETS = [ipaddress.ip_network(n) for n in (
    "173.245.48.0/20", "103.21.244.0/22", "103.22.200.0/22", "103.31.4.0/22",
    "141.101.64.0/18", "108.162.192.0/18", "190.93.240.0/20", "188.114.96.0/20",
    "197.234.240.0/22", "198.41.128.0/17", "162.158.0.0/15", "104.16.0.0/13",
    "104.24.0.0/14", "172.64.0.0/13", "131.0.72.0/22",
    "2400:cb00::/32", "2606:4700::/32", "2803:f800::/32", "2405:b500::/32",
    "2405:8100::/32", "2a06:98c0::/29", "2c0f:f248::/32",
)]

DROP = {
    b"x-forwarded-for", b"x-forwarded-proto", b"x-forwarded-host", b"x-real-ip",
    b"connection", b"keep-alive", b"proxy-connection", b"upgrade", b"cf-connecting-ip",
}


def parse_ip(text):
    try:
        ip = ipaddress.ip_address(text.strip())
    except ValueError:
        return None
    if getattr(ip, "ipv4_mapped", None):
        ip = ip.ipv4_mapped
    return ip


def is_cloudflare(ip):
    return any(ip.version == n.version and ip in n for n in CF_NETS)


def rewrite_head(head, peer):
    """Return the request head with trusted forwarding headers, or None if malformed."""
    lines = head.split(b"\r\n")
    if len(lines) < 2 or b" " not in lines[0]:
        return None
    peer_ip = parse_ip(peer) or ipaddress.ip_address("0.0.0.0")
    real = peer_ip
    cf_value = None
    out = [lines[0]]
    for line in lines[1:]:
        if not line:
            continue
        if b":" not in line or line[:1] in (b" ", b"\t"):
            return None
        name, value = line.split(b":", 1)
        low = name.strip().lower()
        if low == b"cf-connecting-ip":
            cf_value = value.strip().decode("latin-1")
        if low in DROP:
            continue
        out.append(line)
    if is_cloudflare(peer_ip) and cf_value:
        cf_ip = parse_ip(cf_value)
        if cf_ip is not None:
            real = cf_ip
            out.append(b"CF-Connecting-IP: " + str(cf_ip).encode())
    out.append(b"X-Forwarded-For: " + str(real).encode())
    out.append(b"X-Real-IP: " + str(real).encode())
    out.append(b"X-Forwarded-Proto: https")
    out.append(b"Connection: close")
    return b"\r\n".join(out) + b"\r\n\r\n"


async def pipe(reader, writer, half_close):
    try:
        while True:
            data = await asyncio.wait_for(reader.read(65536), IDLE_TIMEOUT)
            if not data:
                break
            writer.write(data)
            await writer.drain()
    except Exception:
        pass
    finally:
        try:
            if half_close and writer.can_write_eof():
                writer.write_eof()
            else:
                writer.close()
        except Exception:
            pass


def make_handler(backend_host, backend_port, gate):
    async def handle(creader, cwriter):
        async with gate:
            bwriter = None
            try:
                peer = (cwriter.get_extra_info("peername") or ("0.0.0.0",))[0]
                buf = b""
                while b"\r\n\r\n" not in buf:
                    if len(buf) > MAX_HEAD:
                        raise ValueError("head too large")
                    chunk = await asyncio.wait_for(creader.read(8192), HEAD_TIMEOUT)
                    if not chunk:
                        raise ValueError("closed")
                    buf += chunk
                head, rest = buf.split(b"\r\n\r\n", 1)
                new_head = rewrite_head(head, peer)
                if new_head is None:
                    cwriter.write(b"HTTP/1.1 400 Bad Request\r\nConnection: close\r\nContent-Length: 0\r\n\r\n")
                    await cwriter.drain()
                    raise ValueError("bad request")
                breader, bwriter = await asyncio.wait_for(
                    asyncio.open_connection(backend_host, backend_port), 5
                )
                bwriter.write(new_head + rest)
                await bwriter.drain()
                await asyncio.gather(
                    pipe(creader, bwriter, True),
                    pipe(breader, cwriter, False),
                )
            except Exception:
                pass
            finally:
                for w in (cwriter, bwriter):
                    try:
                        if w is not None:
                            w.close()
                    except Exception:
                        pass

    return handle


async def watch_cert(ctx, cert, key):
    def stamp():
        try:
            return (os.stat(cert).st_mtime, os.stat(key).st_mtime)
        except OSError:
            return None

    last = stamp()
    while True:
        await asyncio.sleep(float(os.environ.get("CSP_CERT_WATCH_SECS", "60")))
        now = stamp()
        if now and now != last:
            try:
                ctx.load_cert_chain(cert, key)
                last = now
                print("certificate reloaded", flush=True)
            except Exception as e:  # keep serving the old one
                print("certificate reload failed: %s" % e, flush=True)


async def main():
    path = os.environ.get("CSP_CONFIG", "/etc/cs-usage-panel/config.json")
    with open(path, encoding="utf-8") as f:
        cfg = json.load(f)
    t = cfg.get("tls") or {}
    cert, key = t["cert"], t["key"]
    port = int(t.get("port", 2096))
    bhost = cfg.get("listen_host", "127.0.0.1")
    bport = int(cfg.get("listen_port", 8088))

    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    ctx.load_cert_chain(cert, key)
    ctx.set_alpn_protocols(["http/1.1"])

    gate = asyncio.Semaphore(MAX_CONN)
    server = await asyncio.start_server(
        make_handler(bhost, bport, gate), host=t.get("listen") or None, port=port,
        ssl=ctx, ssl_handshake_timeout=HANDSHAKE_TIMEOUT, reuse_address=True, backlog=256,
    )
    print("TLS front listening on port %d -> %s:%d" % (port, bhost, bport), flush=True)
    asyncio.get_running_loop().create_task(watch_cert(ctx, cert, key))
    async with server:
        await server.serve_forever()


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
    except Exception as e:
        print("tlsfront failed: %s" % e, file=sys.stderr, flush=True)
        sys.exit(1)
