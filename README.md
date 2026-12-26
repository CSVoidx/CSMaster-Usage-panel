<p align="center">
  <img src="assets/banner.svg" alt="CSMASTER - VPN STORE usage panel" width="900">
</p>

<p align="center">
  <a href="https://t.me/CSMaster_real"><img src="https://img.shields.io/badge/Telegram-CSMaster__real-26A5E4?style=for-the-badge&logo=telegram&logoColor=white" alt="Join the Telegram channel"></a>
  <img src="https://img.shields.io/badge/version-2.2.1-2d9bff?style=for-the-badge" alt="version 2.2.1">
  <img src="https://img.shields.io/badge/3x--ui-2.9.x%20%7C%203.5%2B-12e6b5?style=for-the-badge" alt="3x-ui 2.9.x and 3.5+">
  <img src="https://img.shields.io/badge/read--only-for%20customers-1557e0?style=for-the-badge" alt="read only">
</p>

<p align="center"><b>Join our Telegram channel: <a href="https://t.me/CSMaster_real">https://t.me/CSMaster_real</a></b></p>

# CS Master VPN STORE - Usage Panel

A **read-only usage page for 3x-ui subscriptions**. Your customers open their normal subscription link in a browser
and see their data usage, days left, daily usage chart, QR codes and config links, in a blue / teal hacker-style page.
VPN apps that use the same link still get the normal subscription. Customers can **not** change usage, expiry or
renew anything (there is no such endpoint).

<table align="center">
  <tr>
    <td align="center"><img src="assets/preview-mobile.jpg" alt="Phone view" width="260"></td>
    <td align="center"><img src="assets/preview-desktop.jpg" alt="Desktop view" width="620"></td>
  </tr>
  <tr><td align="center"><sub>Phone</sub></td><td align="center"><sub>Desktop</sub></td></tr>
</table>

## Features

| | |
|---|---|
| **Usage at a glance** | animated usage ring, used / total, upload / download, remaining data, days left, expiry date |
| **Server Radar** | live server info and ping, so the customer can see the connection is healthy |
| **Daily usage chart** | history built from snapshots whenever someone opens the page |
| **Configs and QR** | every config in the subscription with copy buttons and QR codes, plus "Copy all links" |
| **Clean client names** | the remaining data / days that 3x-ui adds to a client's name (`Name-94.16GB-29D`) are hidden, the page shows them itself |
| **Rules card** | an "Important rules" card (no torrenting, disabled config is not replaced, no refund) in **Sinhala and English** |
| **Looks** | electric blue theme, light / dark switch, Sinhala / English switch, built for phones (fits any width) |
| **Safe by design** | read-only, per-customer rate limits, unknown-ID guessing is blocked, no login |

## One-command install (as root, on the 3x-ui server)

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/CSVoidx/CSMaster-Usage-panel/main/install.sh)
```

No questions, and **3x-ui is not changed at all** (same port, same path, no Reverse Proxy URI, no restart).
The installer reads the subscription port and SSL certificate from 3x-ui, starts the panel on a private port
and adds one firewall (nat) rule that sends the subscription port to the panel. The panel asks 3x-ui itself on
`localhost`. If the panel ever stops, the rule is removed automatically and 3x-ui answers by itself again.

```mermaid
flowchart LR
  A[Browser] -->|"https://domain:PORT/sub/ID"| R{{nat rule}}
  V[VPN app] -->|same link| R
  R --> P[Usage panel]
  P -->|asks on localhost| X[3x-ui]
  P -->|browser: usage page| A
  P -->|app: normal subscription| V
```

- `https://your-domain:PORT/sub/<subId>` in a **browser** shows the usage page
- the same link in a **VPN app** returns the normal subscription (unchanged)
- works behind Cloudflare orange cloud exactly like 3x-ui does; the panel uses 3x-ui's own certificate
- also loads for clients who are **connected to this server's own VPN** and open the same link (the rule covers traffic created on the server too)

## Remove it (one command)

```bash
cs-panel uninstall
```

It removes the panel, its services, the user and the firewall rule, then checks and prints whether anything is left.
Your 3x-ui keeps working exactly as before.
(No `cs-panel` command? `bash <(curl -fsSL https://raw.githubusercontent.com/CSVoidx/CSMaster-Usage-panel/main/install.sh) uninstall`)

## Manage

`cs-panel status | logs | restart | config | update | uninstall`

Use a different brand when you install (for example for a friend):

```bash
CSP_BRAND="My VPN Store" bash <(curl -fsSL https://raw.githubusercontent.com/CSVoidx/CSMaster-Usage-panel/main/install.sh)
```

## Configuration

File: `/etc/cs-usage-panel/config.json` (run `cs-panel config` to edit, then `cs-panel restart`).

| Key | What it does |
|---|---|
| `brand`, `tagline` | name and tagline shown on the page |
| `telegram` | channel link on the Telegram button (default `https://t.me/CSMaster_real`) |
| `support` | support contact link |
| `notice` | a banner shown to every customer (maintenance news and so on), empty = none |
| `rules_enabled` | `true` shows the Sinhala / English rules card, `false` hides it. The wording is in `app/static/js/i18n.js` (`rules_1` ... `rules_4`) |
| `rate_limit_per_min` | requests per minute for one visitor and one subscription |
| `history_days` | how many days of daily usage to keep |
| `upstreams` | the 3x-ui server(s) the panel asks (several servers are supported) |

## Other modes (all optional)

- `CSP_MODE=move` - moves 3x-ui to a private port instead of using a firewall rule (for servers without iptables).
- `CSP_MODE=caddy` (Caddy + automatic HTTPS on 80/443) or `CSP_MODE=http` (plain HTTP port, for your own nginx) -
  the panel on its own domain, supports several 3x-ui servers behind one domain. Then set 3x-ui's Reverse Proxy URI to `https://YOUR-DOMAIN/sub/`.

Only one 3x-ui per server is handled in the default mode.

## Notes

- "Last online" is not available from a subscription link, so it is not shown.
- Usage history (daily chart) is built from snapshots taken whenever someone opens the page.
- Test locally: `python3 tools/mock_xui.py 2096` and `CSP_CONFIG=app/config.example.json python3 app/server.py`.

## Changelog

- **2.2.1** - client names that end with punctuation (`...-27D,`) are cleaned too
- **2.2.0** - phone layout fix, rules card (Sinhala + English), electric theme (rotating edge, lightning, orbit ring, count-up, logo), clean client names
- **2.1.3** - `cs-panel uninstall` removes everything and checks the result
- **2.1.2** - panel also loads for clients connected to the same server's VPN
- **2.1.1** - rate limit is per visitor and subscription (VPN users share one IP)
- **2.1.0** - redirect mode: 3x-ui settings are never touched

---

Made by **CS MASTER** · Telegram: https://t.me/CSMaster_real
