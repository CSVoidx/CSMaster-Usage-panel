<p align="center">
  <img src="assets/banner.svg" alt="CSMASTER - VPN STORE usage panel" width="900">
</p>

<p align="center">
  <a href="https://t.me/CSMaster_real"><img src="https://img.shields.io/badge/Telegram-CSMaster__real-26A5E4?style=for-the-badge&logo=telegram&logoColor=white" alt="Join the Telegram channel"></a>
</p>

<p align="center"><b>Join our Telegram channel: <a href="https://t.me/CSMaster_real">https://t.me/CSMaster_real</a></b></p>

# CS Master VPN STORE - Usage Panel

Read-only usage page for **3x-ui** subscriptions. Customers open their normal subscription link in a browser and see
data usage, days left, daily usage chart, QR codes and config links. VPN apps using the same link still get the normal
subscription. Customers can **not** change usage, expiry or renew anything (there is no such endpoint).

- Works with any 3x-ui version (2.9.x, 3.5.0+): it only reads the subscription URL, it never patches 3x-ui
- **Same links as before**: customers keep `https://your-domain:PORT/path/<subId>` - no extra domain, no reverse proxy
- Uses the SSL certificate that 3x-ui already has, so it works behind Cloudflare orange cloud like 3x-ui does
- Blue + teal hacker theme, light / dark switch, Sinhala / English switch

## One-command install (as root, on the 3x-ui server)

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/CSVoidx/CSMaster-Usage-panel/main/install.sh)
```

No questions, and **3x-ui is not changed at all** (same port, same path, no Reverse Proxy URI, no restart).
The installer reads the subscription port and SSL certificate from 3x-ui, starts the panel on a private port
and adds one firewall (nat) rule that sends the subscription port to the panel. The panel asks 3x-ui itself on
`localhost`. If the panel ever stops, the rule is removed automatically and 3x-ui answers by itself again.

- `https://your-domain:PORT/sub/<subId>` in a **browser** shows the usage page
- the same link in a **VPN app** returns the normal subscription (unchanged)
- works behind Cloudflare orange cloud exactly like 3x-ui does; the panel uses 3x-ui's own certificate

Traffic created on the server itself (for example a client connected to this server's VPN who opens the same server's subscription link) is redirected too, so the panel also loads for them.

## Remove it (one command)

```bash
cs-panel uninstall
```

It removes the panel, its services and the firewall rule; your 3x-ui keeps working exactly as before.
(No `cs-panel` command? `bash <(curl -fsSL https://raw.githubusercontent.com/CSVoidx/CSMaster-Usage-panel/main/install.sh) uninstall`)

Only one 3x-ui per server is handled in this mode. Other modes (all optional):
`CSP_MODE=move` (moves 3x-ui to a private port instead of using a firewall rule, for servers without iptables).

### Advanced: panel on its own domain (old way)

`CSP_MODE=caddy` (Caddy + automatic HTTPS on 80/443) or `CSP_MODE=http` (plain HTTP port, for your own nginx) -
supports several 3x-ui servers behind one domain. Then set 3x-ui's Reverse Proxy URI to `https://YOUR-DOMAIN/sub/`.

## Manage

`cs-panel status | logs | restart | config | update | uninstall`

Config file: `/etc/cs-usage-panel/config.json` (brand, telegram link, notice banner, extra 3x-ui servers...).

## Notes

- "Last online" is not available from a subscription link, so it is not shown.
- Usage history (daily chart) is built from snapshots taken whenever someone opens the page.
- Test locally: `python3 tools/mock_xui.py 2096` and `CSP_CONFIG=app/config.example.json python3 app/server.py`.

---

Made by **CS MASTER** · Telegram: https://t.me/CSMaster_real

## Rules card

The page shows an "Important rules" card (no torrenting, disabled config is not replaced, no refund) in Sinhala and English. To hide it, set `"rules_enabled": false` in `/etc/cs-usage-panel/config.json` and run `cs-panel restart`. The wording is in `app/static/js/i18n.js` (`rules_1` ... `rules_4`).
