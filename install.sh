#!/usr/bin/env bash
# =====================================================================
#  CS Master VPN STORE - Usage Panel installer
#
#  One command (run as root on your VPS):
#     bash <(curl -fsSL https://raw.githubusercontent.com/CSVoidx/CSMaster-Usage-panel/main/install.sh)
#
#  Other actions:   install.sh [install|update|uninstall]
#
#  Default ("in-place"): no questions. The panel takes over the 3x-ui
#  subscription port, reuses 3x-ui's own SSL certificate, and 3x-ui keeps
#  running on a private local port. Customers keep the SAME subscription links.
#  Advanced (old way, own domain): CSP_MODE=caddy or CSP_MODE=http
# =====================================================================
set -euo pipefail

REPO="${CSP_REPO:-CSVoidx/CSMaster-Usage-panel}"
BRANCH="${CSP_BRANCH:-main}"
APP_DIR="${CSP_APP_DIR:-/opt/cs-usage-panel}"
CONF_DIR="${CSP_CONF_DIR:-/etc/cs-usage-panel}"
DATA_DIR="${CSP_DATA_DIR:-/var/lib/cs-usage-panel}"
SERVICE="cs-usage-panel"
SVC_USER="cspanel"
TLS_SERVICE="cs-usage-tls"
REDIRECT_SERVICE="cs-usage-redirect"
XUI_DB="${CSP_XUI_DB:-/etc/x-ui/x-ui.db}"
STATE_FILE="${CSP_CONF_DIR:-/etc/cs-usage-panel}/xui-state.json"
TEST="${CSP_TEST:-0}"          # 1 = skip packages / systemd / caddy (used for testing only)

B=$'\e[1m'; C=$'\e[36m'; G=$'\e[32m'; Y=$'\e[33m'; R=$'\e[31m'; N=$'\e[0m'
say()  { printf '%s\n' "${C}>${N} $*"; }
ok()   { printf '%s\n' "${G}[ok]${N} $*"; }
warn() { printf '%s\n' "${Y}[!]${N} $*"; }
die()  { printf '%s\n' "${R}[x]${N} $*" >&2; exit 1; }

banner() {
  local art=(
'   ____ ____    __  __    _    ____ _____ _____ ____ '
'  / ___/ ___|  |  \/  |  / \  / ___|_   _| ____|  _ \'
' | |   \___ \  | |\/| | / _ \ \___ \ | | |  _| | |_) |'
' | |___ ___) | | |  | |/ ___ \ ___) || | | |___|  _ < '
'  \____|____/  |_|  |_/_/   \_\____/ |_| |_____|_| \_\'
  )
  local grad=(27 33 39 45 43 48)          # blue -> cyan -> teal -> green (256 colours)
  local anim=0; [ -t 1 ] && [ "$TEST" != "1" ] && anim=1
  local i ch line tag="V P N   S T O R E   -   U S A G E   P A N E L"
  echo
  for i in "${!art[@]}"; do
    if [ "$anim" = "1" ]; then
      printf '\e[1;38;5;%sm' "${grad[$i]}"
      line="${art[$i]}"
      for ((j=0; j<${#line}; j+=4)); do printf '%s' "${line:$j:4}"; sleep 0.004; done
      printf '\e[0m\n'
    else
      printf '%s%s%s\n' "${C}${B}" "${art[$i]}" "$N"
    fi
  done
  printf '  '
  for ((i=0; i<${#tag}; i++)); do
    ch="${tag:$i:1}"
    printf '\e[1;38;5;%sm%s\e[0m' "${grad[$(( i * ${#grad[@]} / ${#tag} ))]}" "$ch"
    [ "$anim" = "1" ] && sleep 0.012
  done
  printf '\n  %sTelegram%s  https://t.me/CSMaster_real\n\n' "$B" "$N"
}

# ---- input helper: works with "curl | bash" too, because it reads /dev/tty ----
HAS_TTY=0
if ( : </dev/tty ) 2>/dev/null && ( : >/dev/tty ) 2>/dev/null; then HAS_TTY=1; fi
ask() { # ask VAR "Question" "default"
  local __var="$1" __q="$2" __def="${3-}" __ans=""
  if [ -n "${!__var:-}" ]; then return 0; fi
  if [ "$HAS_TTY" = "1" ] && [ "${CSP_YES:-0}" != "1" ]; then
    if [ -n "$__def" ]; then printf '%s [%s]: ' "$__q" "$__def" >/dev/tty; else printf '%s: ' "$__q" >/dev/tty; fi
    IFS= read -r __ans </dev/tty || true
  fi
  printf -v "$__var" '%s' "${__ans:-$__def}"
}
yesno() { # yesno "Question" default(y/n)
  local a=""; ask a "$1 (y/n)" "$2"; case "${a,,}" in y|yes) return 0;; *) return 1;; esac
}

need_root() { [ "$(id -u)" -eq 0 ] || [ "$TEST" = "1" ] || die "Please run as root (sudo -i)."; }

PM=""
detect_pm() {
  if command -v apt-get >/dev/null 2>&1; then PM=apt
  elif command -v dnf >/dev/null 2>&1; then PM=dnf
  elif command -v yum >/dev/null 2>&1; then PM=yum
  elif [ "$TEST" = "1" ]; then PM=none
  else die "Unsupported OS: need apt, dnf or yum."; fi
}

install_pkgs() {
  [ "$TEST" = "1" ] && return 0
  say "Installing system packages..."
  case "$PM" in
    apt) export DEBIAN_FRONTEND=noninteractive
         apt-get update -y >/dev/null
         apt-get install -y python3 python3-venv python3-pip curl tar ca-certificates iproute2 openssl iptables >/dev/null ;;
    dnf) dnf install -y python3 python3-pip curl tar ca-certificates iproute openssl iptables >/dev/null ;;
    yum) yum install -y python3 python3-pip curl tar ca-certificates iproute openssl iptables >/dev/null ;;
  esac
  ok "System packages ready"
}

fetch_source() {
  local here; here="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || true)"
  local src=""
  if [ -n "$here" ] && [ -d "$here/app" ] && [ -f "$here/app/server.py" ]; then
    src="$here"; say "Using local source: $src"
  else
    say "Downloading $REPO ($BRANCH)..."
    local tmp; tmp="$(mktemp -d)"
    curl -fsSL "https://github.com/${REPO}/archive/refs/heads/${BRANCH}.tar.gz" -o "$tmp/src.tgz" \
      || die "Could not download the repository. Check CSP_REPO / internet."
    tar -xzf "$tmp/src.tgz" -C "$tmp"
    src="$(find "$tmp" -maxdepth 2 -type d -name app -printf '%h\n' | head -n1)"
    [ -n "$src" ] || die "Downloaded archive has no app/ folder."
  fi
  mkdir -p "$APP_DIR"
  rm -rf "$APP_DIR/app"
  cp -r "$src/app" "$APP_DIR/app"
  cp "$src/VERSION" "$APP_DIR/VERSION" 2>/dev/null || echo "1.0.0" > "$APP_DIR/VERSION"
  cp "$src/requirements.txt" "$APP_DIR/requirements.txt"
  [ -f "$src/install.sh" ] && cp "$src/install.sh" "$APP_DIR/install.sh" || true
  rm -rf "$APP_DIR/app/__pycache__" "$APP_DIR/app/data" 2>/dev/null || true
  ok "Application files installed in $APP_DIR"
}

setup_venv() {
  say "Preparing Python environment..."
  if [ "$TEST" = "1" ]; then
    [ -d "$APP_DIR/venv" ] || python3 -m venv --system-site-packages "$APP_DIR/venv"
  else
    [ -d "$APP_DIR/venv" ] || python3 -m venv "$APP_DIR/venv"
    "$APP_DIR/venv/bin/pip" install --quiet --upgrade pip >/dev/null 2>&1 || true
    "$APP_DIR/venv/bin/pip" install --quiet -r "$APP_DIR/requirements.txt"
  fi
  ok "Python environment ready"
}

# ---- read sub settings from a local 3x-ui database (if present) ----
detect_xui() {
  XUI_URL=""; XUI_SUB="/sub/"; XUI_JSON="/json/"
  local db="${CSP_XUI_DB:-/etc/x-ui/x-ui.db}"
  [ -f "$db" ] || return 0
  local out
  out="$(python3 - "$db" <<'PY' 2>/dev/null || true
import sqlite3, sys
try:
    con = sqlite3.connect("file:%s?mode=ro" % sys.argv[1], uri=True)
    cur = con.execute("select key, value from settings where key like 'sub%'")
    d = {k: v for k, v in cur.fetchall()}
    port = d.get("subPort", "") or "2096"
    listen = d.get("subListen", "") or ""
    tls = bool(d.get("subCertFile", "")) and bool(d.get("subKeyFile", ""))
    host = listen if listen and listen not in ("0.0.0.0", "::") else "127.0.0.1"
    print("%s://%s:%s" % ("https" if tls else "http", host, port))
    print(d.get("subPath", "") or "/sub/")
    print(d.get("subJsonPath", "") or "/json/")
except Exception:
    pass
PY
)"
  if [ -n "$out" ]; then
    XUI_URL="$(printf '%s\n' "$out" | sed -n 1p)"
    XUI_SUB="$(printf '%s\n' "$out" | sed -n 2p)"
    XUI_JSON="$(printf '%s\n' "$out" | sed -n 3p)"
    ok "Detected local 3x-ui subscription server: ${XUI_URL}${XUI_SUB}"
  fi
}

ENV_FILE="$CONF_DIR/install.env"

collect_settings() {
  mkdir -p "$CONF_DIR"

  ask CSP_BRAND "Brand name shown on the panel" "${CSP_BRAND:-CS Master VPN STORE}"
  ask CSP_DOMAIN "Panel domain (e.g. usage.example.com) - this domain appears in customers' subscription links" ""
  [ -n "${CSP_DOMAIN:-}" ] || die "A domain is required."
  CSP_DOMAIN="${CSP_DOMAIN#http://}"; CSP_DOMAIN="${CSP_DOMAIN#https://}"; CSP_DOMAIN="${CSP_DOMAIN%%/*}"

  if [ -z "${CSP_MODE:-}" ]; then
    if [ "$HAS_TTY" = "1" ] && [ "${CSP_YES:-0}" != "1" ]; then
      printf '%s\n' "" "  How should the panel be published?" \
        "   1) Automatic HTTPS with Caddy (ports 80 and 443 must be free)  [recommended]" \
        "   2) Plain HTTP on a port (use behind Cloudflare / your own nginx)" >/dev/tty
    fi
    local m=""; ask m "Choose 1 or 2" "1"; [ "$m" = "2" ] && CSP_MODE=http || CSP_MODE=caddy
  fi
  if [ "$CSP_MODE" = "caddy" ]; then
    CSP_PORT="${CSP_PORT:-8088}"; CSP_LISTEN="127.0.0.1"
    CSP_PUBLIC="https://${CSP_DOMAIN}"
  else
    ask CSP_PORT "Port for the panel" "${CSP_PORT:-8088}"
    CSP_LISTEN="0.0.0.0"
    local p=""; ask p "Public URL customers will use" "https://${CSP_DOMAIN}"; CSP_PUBLIC="${p%/}"
  fi

  detect_xui
  CSP_UPSTREAMS_JSON=""
  if [ "${CSP_UPSTREAM:-}" = "auto" ] && [ -n "$XUI_URL" ]; then CSP_UPSTREAM="$XUI_URL"; fi
  ask CSP_UPSTREAM "3x-ui subscription server URL (scheme://host:port)" "${XUI_URL:-http://127.0.0.1:2096}"
  ask CSP_UP_SUB "3x-ui subscription path" "${XUI_SUB:-/sub/}"
  ask CSP_UP_JSON "3x-ui JSON subscription path" "${XUI_JSON:-/json/}"
  ask CSP_TELEGRAM "Telegram channel link shown to every customer" "https://t.me/CSMaster_real"
  ask CSP_SUPPORT "Support/contact link (optional, Enter to skip)" ""
  ask CSP_NOTICE "Notice banner text shown to customers (optional)" ""

  EXTRA_UPSTREAMS=""
  if [ -z "${CSP_NO_MORE:-}" ] && [ "$HAS_TTY" = "1" ] && [ "${CSP_YES:-0}" != "1" ]; then
    while yesno "Add another 3x-ui server (several servers behind one domain)?" "n"; do
      local n="" u="" s="" j=""
      ask n "  Server name" "Server"
      u=""; ask u "  URL (e.g. https://vip1.example.com:2096)" ""
      s=""; ask s "  Subscription path" "/sub/"
      j=""; ask j "  JSON path" "/json/"
      [ -n "$u" ] && EXTRA_UPSTREAMS="${EXTRA_UPSTREAMS}${n}|${u}|${s}|${j}"$'\n'
      unset n u s j
    done
  fi
}

write_config() {
  mkdir -p "$CONF_DIR" "$DATA_DIR"
  CSP_CFG_OUT="$CONF_DIR/config.json" \
  B_BRAND="$CSP_BRAND" B_LISTEN="$CSP_LISTEN" B_PORT="$CSP_PORT" B_PUBLIC="$CSP_PUBLIC" B_UP="$CSP_UPSTREAM" \
  B_SUB="$CSP_UP_SUB" B_JSON="$CSP_UP_JSON" B_TG="$CSP_TELEGRAM" B_SUP="$CSP_SUPPORT" B_NOTICE="$CSP_NOTICE" \
  B_EXTRA="$EXTRA_UPSTREAMS" B_DATA="$DATA_DIR" python3 - <<'PY'
import json, os
e = os.environ
def sp(p):
    p = p.strip() or "/"
    if not p.startswith("/"): p = "/" + p
    return p if p.endswith("/") else p + "/"
cfg_path = e["CSP_CFG_OUT"]
old = {}
if os.path.exists(cfg_path):
    try: old = json.load(open(cfg_path, encoding="utf-8"))
    except Exception: old = {}
ups = [{"name": "Main", "url": e["B_UP"].rstrip("/"), "sub_path": sp(e["B_SUB"]), "json_path": sp(e["B_JSON"]), "insecure_tls": True}]
for line in e.get("B_EXTRA", "").splitlines():
    parts = (line.split("|") + ["", "", "", ""])[:4]
    if parts[1]:
        ups.append({"name": parts[0] or "Server", "url": parts[1].rstrip("/"), "sub_path": sp(parts[2] or "/sub/"), "json_path": sp(parts[3] or "/json/"), "insecure_tls": True})
old.update({
    "brand": e["B_BRAND"], "listen_host": e["B_LISTEN"], "listen_port": int(e["B_PORT"]),
    "public_url": e["B_PUBLIC"], "sub_path": sp(e["B_SUB"]), "json_path": sp(e["B_JSON"]),
    "upstreams": ups, "telegram": e["B_TG"], "support": e["B_SUP"], "notice": e["B_NOTICE"],
    "data_dir": e["B_DATA"],
})
old.setdefault("tagline", "Secure. Fast. Private.")
old.setdefault("cache_seconds", 8); old.setdefault("rate_limit_per_min", 60)
old.setdefault("history_days", 45); old.setdefault("tz_offset_minutes", 330)
json.dump(old, open(cfg_path, "w", encoding="utf-8"), indent=2, ensure_ascii=False)
PY
  cat > "$ENV_FILE" <<EOF
CSP_REPO="$REPO"
CSP_BRANCH="$BRANCH"
CSP_DOMAIN="$CSP_DOMAIN"
CSP_MODE="$CSP_MODE"
CSP_PORT="$CSP_PORT"
CSP_BRAND="$CSP_BRAND"
EOF
  ok "Configuration written to $CONF_DIR/config.json"
}

setup_service() {
  [ "$TEST" = "1" ] && return 0
  id "$SVC_USER" >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin "$SVC_USER"
  chown -R "$SVC_USER":"$SVC_USER" "$DATA_DIR"
  chown root:"$SVC_USER" "$CONF_DIR/config.json"; chmod 640 "$CONF_DIR/config.json"
  cat > "/etc/systemd/system/${SERVICE}.service" <<EOF
[Unit]
Description=CS Master VPN STORE usage panel
After=network-online.target
Wants=network-online.target

[Service]
User=$SVC_USER
Group=$SVC_USER
Environment=CSP_CONFIG=$CONF_DIR/config.json
ExecStart=$APP_DIR/venv/bin/python $APP_DIR/app/server.py
Restart=always
RestartSec=3
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=full
ProtectHome=true
ReadWritePaths=$DATA_DIR

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable "$SERVICE" >/dev/null 2>&1
  systemctl restart "$SERVICE"
  ok "Service ${SERVICE} started"
}

port_busy() { ss -ltn 2>/dev/null | awk '{print $4}' | grep -Eq "[:.]$1\$"; }

install_caddy() {
  [ "$TEST" = "1" ] && return 0
  if ! command -v caddy >/dev/null 2>&1; then
    say "Installing Caddy (automatic HTTPS)..."
    case "$PM" in
      apt) apt-get install -y debian-keyring debian-archive-keyring apt-transport-https gnupg >/dev/null
           curl -fsSL 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' | gpg --batch --yes --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
           curl -fsSL 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' > /etc/apt/sources.list.d/caddy-stable.list
           apt-get update -y >/dev/null; apt-get install -y caddy >/dev/null ;;
      dnf|yum) "$PM" install -y 'dnf-command(copr)' >/dev/null 2>&1 || true
           dnf copr enable -y @caddy/caddy >/dev/null 2>&1 && dnf install -y caddy >/dev/null \
             || die "Could not install Caddy automatically. Install it manually, then choose mode 2." ;;
    esac
  fi
  mkdir -p /etc/caddy
  cat > /etc/caddy/cs-usage-panel.caddy <<EOF
${CSP_DOMAIN} {
	encode gzip
	reverse_proxy 127.0.0.1:${CSP_PORT}
}
EOF
  [ -f /etc/caddy/Caddyfile ] || : > /etc/caddy/Caddyfile
  grep -q 'cs-usage-panel.caddy' /etc/caddy/Caddyfile || printf '\nimport /etc/caddy/cs-usage-panel.caddy\n' >> /etc/caddy/Caddyfile
  systemctl enable caddy >/dev/null 2>&1 || true
  systemctl restart caddy
  ok "Caddy is serving https://${CSP_DOMAIN}"
}

open_firewall() {
  [ "$TEST" = "1" ] && return 0
  if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
    if [ "$CSP_MODE" = "caddy" ]; then ufw allow 80/tcp >/dev/null; ufw allow 443/tcp >/dev/null
    else ufw allow "${CSP_PORT}/tcp" >/dev/null; fi
    ok "Firewall (ufw) updated"
  fi
}

install_cli() {
  [ "$TEST" = "1" ] && return 0
  cat > /usr/local/bin/cs-panel <<'EOF'
#!/usr/bin/env bash
SVC=cs-usage-panel
TLS=cs-usage-tls
RED=cs-usage-redirect
APP=/opt/cs-usage-panel
CONF=/etc/cs-usage-panel
[ -f $CONF/install.env ] && . $CONF/install.env
have() { systemctl cat "$1" >/dev/null 2>&1; }
remote() { bash <(curl -fsSL "https://raw.githubusercontent.com/${CSP_REPO}/${CSP_BRANCH:-main}/install.sh") "$@"; }
case "${1:-help}" in
  status)  systemctl status $SVC --no-pager; have $TLS && systemctl status $TLS --no-pager; have $RED && systemctl status $RED --no-pager ;;
  restart) systemctl restart $SVC; have $TLS && systemctl restart $TLS; have $RED && systemctl restart $RED; echo "restarted" ;;
  logs)    units="-u $SVC"; have $TLS && units="$units -u $TLS"; journalctl $units -f --no-pager ;;
  config)  ${EDITOR:-nano} $CONF/config.json && systemctl restart $SVC && { have $TLS && systemctl restart $TLS; echo "config saved, panel restarted"; } ;;
  update)  remote update ;;
  uninstall) if [ -f $APP/install.sh ]; then bash $APP/install.sh uninstall; else remote uninstall; fi ;;
  *) echo "cs-panel {status|restart|logs|config|update|uninstall}" ;;
esac
EOF
  chmod +x /usr/local/bin/cs-panel
}

health_check() {
  [ "$TEST" = "1" ] && return 0
  local i
  for i in 1 2 3 4 5 6 7 8; do
    if curl -fsS "http://127.0.0.1:${CSP_PORT}/healthz" >/dev/null 2>&1; then ok "Panel is running"; return 0; fi
    sleep 1
  done
  warn "Panel did not answer yet. Check: cs-panel logs"
}

summary() {
  local base="$CSP_PUBLIC"
  printf '\n%s\n' "${G}${B}================  INSTALLED  ================${N}"
  printf '  Panel home      : %s/\n' "$base"
  printf '  Customer link   : %s%s%s\n' "$base" "$CSP_UP_SUB" "<subId>"
  printf '\n%s\n' "${B}Last step in 3x-ui (do this once on every server):${N}"
  printf '  Panel Settings > Subscription > "Reverse Proxy URI" set to:\n'
  printf '      %s%s\n' "$base" "$CSP_UP_SUB"
  printf '  (JSON subscription URI, if you use it:  %s%s)\n' "$base" "$CSP_UP_JSON"
  printf '  New clients will then get links with your domain automatically.\n'
  if [ "$CSP_MODE" = "caddy" ]; then
    printf '\n  %sCloudflare:%s DNS record for %s may be orange cloud (proxied). Set SSL/TLS mode to "Full".\n' "$Y" "$N" "$CSP_DOMAIN"
  fi
  printf '\n  Manage: %scs-panel status | logs | restart | config | update | uninstall%s\n' "$B" "$N"
  printf '  Telegram: %shttps://t.me/CSMaster_real%s\n\n' "$C" "$N"
}

# =====================================================================
#  In-place mode (default): no questions
# =====================================================================
XUI_TOOL() { python3 -I "$APP_DIR/app/xui_tool.py" "$@"; }

remove_old_caddy_site() {
  # an earlier version of this installer published the panel through Caddy
  [ -f /etc/caddy/cs-usage-panel.caddy ] || return 0
  say "Removing the old Caddy site (not needed any more)..."
  rm -f /etc/caddy/cs-usage-panel.caddy
  if [ -f /etc/caddy/Caddyfile ]; then
    sed -i '/cs-usage-panel.caddy/d' /etc/caddy/Caddyfile
    if ! grep -qv '^[[:space:]]*$' /etc/caddy/Caddyfile; then
      systemctl disable --now caddy >/dev/null 2>&1 || true
      ok "Caddy was only used by the panel - stopped (ports 80/443 are free again)"
    else
      systemctl reload caddy >/dev/null 2>&1 || true
    fi
  fi
}

collect_inplace() {
  [ -f "$XUI_DB" ] || die "3x-ui database not found at $XUI_DB. Is 3x-ui installed on this server? (Use CSP_XUI_DB=/path/to/x-ui.db, or CSP_MODE=caddy for the advanced mode.)"
  local out
  out="$(XUI_TOOL detect --db "$XUI_DB" --state "$STATE_FILE" --shell)" || die "Could not read the 3x-ui settings."
  eval "$out"
  if [ "$X_TLS" = "1" ]; then [ -r "$X_CERT" ] && [ -r "$X_KEY" ] || die "3x-ui subscription certificate files are not readable: $X_CERT"; fi

  local dom="${CSP_DOMAIN:-$X_DOMAIN}"
  if [ -z "$dom" ]; then
    ask dom "Domain your customers use in the subscription link (e.g. sub.example.com)" ""
  fi
  dom="${dom#http://}"; dom="${dom#https://}"; dom="${dom%%/*}"; dom="${dom%%:*}"
  [ -n "$dom" ] || die "Need the domain used in the subscription link (set CSP_DOMAIN=your.domain)."
  DOMAIN="$dom"

  X_PATH="/${X_PATH#/}"; X_PATH="${X_PATH%/}/"
  X_JSON="/${X_JSON#/}"; X_JSON="${X_JSON%/}/"
  SCHEME=http; [ "$X_TLS" = "1" ] && SCHEME=https
  local hp="$DOMAIN:$X_PORT"
  case "$SCHEME:$X_PORT" in https:443|http:80) hp="$DOMAIN" ;; esac
  SUB_URI="$SCHEME://$hp$X_PATH"; JSON_URI="$SCHEME://$hp$X_JSON"

  # private port that 3x-ui's subscription server will move to
  if [ -n "$X_LOCAL" ]; then LOCAL_PORT="$X_LOCAL"
  else
    LOCAL_PORT=$((X_PORT + 10000)); [ "$LOCAL_PORT" -gt 64000 ] && LOCAL_PORT=$((X_PORT - 1000))
    while port_busy "$LOCAL_PORT"; do LOCAL_PORT=$((LOCAL_PORT + 1)); done
  fi
  # port of the panel itself (behind the TLS front)
  BACKEND_PORT=8088
  if [ "$X_TLS" = "1" ]; then
    if [ -f "$CONF_DIR/config.json" ]; then
      BACKEND_PORT="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("listen_port",8088))' "$CONF_DIR/config.json" 2>/dev/null || echo 8088)"
    else
      while port_busy "$BACKEND_PORT"; do BACKEND_PORT=$((BACKEND_PORT + 1)); done
    fi
  fi
  UP_HOST=127.0.0.1; UP_PORT="$LOCAL_PORT"; PUBLIC_PORT="$X_PORT"; MODE_NAME=move
  ok "3x-ui subscription: ${SCHEME}://${DOMAIN}:${X_PORT}${X_PATH}"
}

write_config_inplace() {
  mkdir -p "$CONF_DIR" "$DATA_DIR"
  CSP_CFG_OUT="$CONF_DIR/config.json" B_TLS="$X_TLS" B_CERT="$X_CERT" B_KEY="$X_KEY" B_PORT="$PUBLIC_PORT" \
  B_BACKEND="$BACKEND_PORT" B_LOCAL="$UP_PORT" B_UPHOST="$UP_HOST" B_SCHEME="$SCHEME" B_SUB="$X_PATH" B_JSON="$X_JSON" \
  B_HOSTHDR="$X_SUBDOMAIN" B_BRAND="${CSP_BRAND:-CS Master VPN STORE}" B_DATA="$DATA_DIR" python3 - <<'PY'
import json, os
e = os.environ
path = e["CSP_CFG_OUT"]
cfg = {}
if os.path.exists(path):
    try: cfg = json.load(open(path, encoding="utf-8"))
    except Exception: cfg = {}
up = {"name": "Main", "url": "%s://%s:%s" % (e["B_SCHEME"], e["B_UPHOST"], e["B_LOCAL"]),
      "sub_path": e["B_SUB"], "json_path": e["B_JSON"], "insecure_tls": True}
if e["B_HOSTHDR"]:
    up["host_header"] = e["B_HOSTHDR"]
cfg.update({"sub_path": e["B_SUB"], "json_path": e["B_JSON"], "upstreams": [up],
            "public_url": "", "data_dir": e["B_DATA"]})
if e["B_TLS"] == "1":
    cfg["listen_host"], cfg["listen_port"] = "127.0.0.1", int(e["B_BACKEND"])
    cfg["tls"] = {"cert": e["B_CERT"], "key": e["B_KEY"], "port": int(e["B_PORT"])}
else:
    cfg["listen_host"], cfg["listen_port"] = "0.0.0.0", int(e["B_PORT"])
    cfg.pop("tls", None)
cfg.setdefault("brand", e["B_BRAND"])
cfg.setdefault("tagline", "Secure. Fast. Private.")
cfg.setdefault("telegram", "https://t.me/CSMaster_real")
cfg.setdefault("support", ""); cfg.setdefault("notice", "")
cfg.setdefault("cache_seconds", 5); cfg.setdefault("rate_limit_per_min", 120)
cfg.setdefault("history_days", 45); cfg.setdefault("tz_offset_minutes", 330)
json.dump(cfg, open(path, "w", encoding="utf-8"), indent=2, ensure_ascii=False)
PY
  cat > "$ENV_FILE" <<EOF
CSP_REPO="$REPO"
CSP_BRANCH="$BRANCH"
CSP_MODE="$MODE_NAME"
CSP_DOMAIN="${DOMAIN:-}"
CSP_REDIR_PORT="${REDIR_PORT:-}"
CSP_FW="${FW_KIND:-}"
EOF
  ok "Configuration written to $CONF_DIR/config.json"
}

setup_services_inplace() {
  [ "$TEST" = "1" ] && return 0
  id "$SVC_USER" >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin "$SVC_USER"
  chown -R "$SVC_USER":"$SVC_USER" "$DATA_DIR"
  chown root:"$SVC_USER" "$CONF_DIR/config.json"; chmod 640 "$CONF_DIR/config.json"
  cat > "/etc/systemd/system/${SERVICE}.service" <<EOF
[Unit]
Description=CS Master VPN STORE usage panel
After=network-online.target
Wants=network-online.target

[Service]
User=$SVC_USER
Group=$SVC_USER
Environment=CSP_CONFIG=$CONF_DIR/config.json
ExecStart=$APP_DIR/venv/bin/python $APP_DIR/app/server.py
Restart=always
RestartSec=3
AmbientCapabilities=CAP_NET_BIND_SERVICE
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=full
ProtectHome=true
ReadWritePaths=$DATA_DIR

[Install]
WantedBy=multi-user.target
EOF
  if [ "$X_TLS" = "1" ]; then
    cat > "/etc/systemd/system/${TLS_SERVICE}.service" <<EOF
[Unit]
Description=CS Master usage panel TLS front (uses the 3x-ui certificate)
After=network-online.target ${SERVICE}.service
Wants=${SERVICE}.service

[Service]
Environment=CSP_CONFIG=$CONF_DIR/config.json
ExecStart=$APP_DIR/venv/bin/python $APP_DIR/app/tlsfront.py
Restart=always
RestartSec=3
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict

[Install]
WantedBy=multi-user.target
EOF
  else
    systemctl disable --now "$TLS_SERVICE" >/dev/null 2>&1 || true
    rm -f "/etc/systemd/system/${TLS_SERVICE}.service"
  fi
  systemctl daemon-reload
  systemctl enable "$SERVICE" >/dev/null 2>&1
  [ "$X_TLS" = "1" ] && systemctl enable "$TLS_SERVICE" >/dev/null 2>&1
  return 0
}

switch_xui() {
  say "Moving the 3x-ui subscription service to private port $LOCAL_PORT (3x-ui restarts for a few seconds)..."
  [ "$TEST" = "1" ] || { systemctl stop "$SERVICE" "$TLS_SERVICE" >/dev/null 2>&1 || true; systemctl stop x-ui; }
  if ! XUI_TOOL apply --db "$XUI_DB" --state "$STATE_FILE" --local-port "$LOCAL_PORT" \
        --sub-uri "$SUB_URI" --json-uri "$JSON_URI"; then
    [ "$TEST" = "1" ] || systemctl start x-ui || true
    die "Could not change the 3x-ui settings. Nothing was changed."
  fi
  [ "$TEST" = "1" ] && return 0
  systemctl start x-ui
  local i
  for i in $(seq 1 20); do port_busy "$LOCAL_PORT" && return 0; sleep 1; done
  warn "3x-ui did not start on port $LOCAL_PORT - putting the old settings back."
  systemctl stop x-ui || true
  XUI_TOOL restore --db "$XUI_DB" --state "$STATE_FILE" || true
  systemctl start x-ui || true
  die "Install cancelled. Your 3x-ui is back as it was. Check: journalctl -u x-ui -n 30"
}

start_services_inplace() {
  [ "$TEST" = "1" ] && return 0
  systemctl restart "$SERVICE"
  [ "$X_TLS" = "1" ] && systemctl restart "$TLS_SERVICE"
  local i url
  if [ "$X_TLS" = "1" ]; then url="https://127.0.0.1:${X_PORT}/healthz"; else url="http://127.0.0.1:${X_PORT}/healthz"; fi
  for i in $(seq 1 12); do
    if curl -fsSk "$url" >/dev/null 2>&1; then ok "Panel is running on port $X_PORT"; return 0; fi
    sleep 1
  done
  warn "Panel did not answer yet. Check: cs-panel logs   (undo everything: cs-panel uninstall)"
}

summary_inplace() {
  printf '\n%s\n' "${G}${B}================  INSTALLED  ================${N}"
  printf '  Customers keep using the same subscription links:\n'
  printf '      %s%s<subId>\n' "${SUB_URI%"$X_PATH"}" "$X_PATH"
  printf '  Open one in a browser  -> CS Master usage panel\n'
  printf '  Same link in a VPN app -> normal subscription (unchanged)\n'
  printf '\n  Nothing else to set up. New clients get this link automatically.\n'
  if [ "$X_TLS" = "1" ]; then
    printf '  SSL: the panel uses the same certificate as 3x-ui (renewals are picked up automatically).\n'
  fi
  printf '\n  Manage: %scs-panel status | logs | restart | config | update | uninstall%s\n' "$B" "$N"
  printf '  Telegram: %shttps://t.me/CSMaster_real%s\n\n' "$C" "$N"
}

do_install_move() {
  need_root; banner
  detect_pm
  [ -f "$XUI_DB" ] || die "3x-ui database not found at $XUI_DB. Is 3x-ui installed here? (Use CSP_XUI_DB=/path/to/x-ui.db)"
  install_pkgs
  fetch_source
  setup_venv
  collect_inplace
  if [ "$TEST" != "1" ] && [ "${CSP_YES:-0}" != "1" ]; then
    printf '\n  %sNote:%s 3x-ui (and Xray) restarts once for a few seconds. Starting in 5 s - Ctrl+C to cancel.\n\n' "$Y" "$N"
    sleep 5
  fi
  remove_old_caddy_site
  write_config_inplace
  setup_services_inplace
  switch_xui
  start_services_inplace
  install_cli
  summary_inplace
}

# =====================================================================
#  Redirect mode (default): 3x-ui is NOT changed at all
#  The server's firewall (nat table) sends the subscription port to the panel.
#  The panel asks 3x-ui itself on localhost. Remove the rule = back to normal.
# =====================================================================
collect_redirect() {
  [ -f "$XUI_DB" ] || die "3x-ui database not found at $XUI_DB. Is 3x-ui installed on this server? (Use CSP_XUI_DB=/path/to/x-ui.db)"
  command -v iptables >/dev/null 2>&1 || [ "$TEST" = "1" ] || die "iptables is not available. Install it (apt install iptables) or use CSP_MODE=move."
  if [ -f "$STATE_FILE" ]; then
    say "An earlier version changed your 3x-ui settings - putting them back first (3x-ui restarts once)..."
    if [ "$TEST" != "1" ]; then
      systemctl stop "$SERVICE" "$TLS_SERVICE" >/dev/null 2>&1 || true
      systemctl stop x-ui
    fi
    XUI_TOOL restore --db "$XUI_DB" --state "$STATE_FILE" || { [ "$TEST" = "1" ] || systemctl start x-ui; die "Could not restore the 3x-ui settings."; }
    [ "$TEST" = "1" ] || { systemctl start x-ui; sleep 4; }
  fi
  local out
  out="$(XUI_TOOL detect --db "$XUI_DB" --state "$STATE_FILE" --shell)" || die "Could not read the 3x-ui settings."
  eval "$out"
  if [ "$X_TLS" = "1" ]; then [ -r "$X_CERT" ] && [ -r "$X_KEY" ] || die "3x-ui subscription certificate files are not readable: $X_CERT"; fi
  X_PATH="/${X_PATH#/}"; X_PATH="${X_PATH%/}/"
  X_JSON="/${X_JSON#/}"; X_JSON="${X_JSON%/}/"
  SCHEME=http; [ "$X_TLS" = "1" ] && SCHEME=https
  DOMAIN=""

  UP_HOST="${X_LISTEN:-127.0.0.1}"
  case "$UP_HOST" in 0.0.0.0|::|"") UP_HOST=127.0.0.1 ;; esac
  UP_PORT="$X_PORT"
  REDIR_PORT=""
  [ -f "$ENV_FILE" ] && REDIR_PORT="$(. "$ENV_FILE"; echo "${CSP_REDIR_PORT:-}")"
  if [ -z "$REDIR_PORT" ]; then
    REDIR_PORT=$((X_PORT + 10000)); [ "$REDIR_PORT" -gt 64000 ] && REDIR_PORT=$((X_PORT - 1000))
    while port_busy "$REDIR_PORT"; do REDIR_PORT=$((REDIR_PORT + 1)); done
  fi
  PUBLIC_PORT="$REDIR_PORT"
  BACKEND_PORT=8088
  if [ "$X_TLS" = "1" ]; then
    if [ -f "$CONF_DIR/config.json" ]; then
      BACKEND_PORT="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("listen_port",8088))' "$CONF_DIR/config.json" 2>/dev/null || echo 8088)"
    else
      while port_busy "$BACKEND_PORT"; do BACKEND_PORT=$((BACKEND_PORT + 1)); done
    fi
  fi
  MODE_NAME=redirect
  ok "3x-ui subscription on port $X_PORT (${SCHEME}, path ${X_PATH}) - settings stay untouched"
}

setup_redirect_unit() {
  [ "$TEST" = "1" ] && return 0
  cat > "$APP_DIR/redirect.sh" <<'EOF'
#!/bin/sh
# redirect.sh add|del PUBLIC_PORT PANEL_PORT  - sends TCP PUBLIC_PORT to the panel (nat table)
#  PREROUTING: visitors coming in from outside
#  OUTPUT:     traffic created on this server itself, e.g. a VPN client that is connected
#              to this server and opens this server's own subscription link
act="$1"; from="$2"; to="$3"
rc=0
for ipt in iptables ip6tables; do
  command -v "$ipt" >/dev/null 2>&1 || continue
  if [ "$ipt" = ip6tables ]; then lo="::1/128"; else lo="127.0.0.0/8"; fi
  case "$act" in
    add)
      "$ipt" -w -t nat -C PREROUTING -p tcp --dport "$from" -j REDIRECT --to-ports "$to" 2>/dev/null \
        || "$ipt" -w -t nat -A PREROUTING -p tcp --dport "$from" -j REDIRECT --to-ports "$to" \
        || { [ "$ipt" = iptables ] && rc=1; }
      # best effort: never fail the install because of this one
      "$ipt" -w -t nat -C OUTPUT -p tcp --dport "$from" -m addrtype --dst-type LOCAL ! -d "$lo" -j REDIRECT --to-ports "$to" 2>/dev/null \
        || "$ipt" -w -t nat -A OUTPUT -p tcp --dport "$from" -m addrtype --dst-type LOCAL ! -d "$lo" -j REDIRECT --to-ports "$to" 2>/dev/null || true ;;
    del)
      while "$ipt" -w -t nat -C PREROUTING -p tcp --dport "$from" -j REDIRECT --to-ports "$to" 2>/dev/null; do
        "$ipt" -w -t nat -D PREROUTING -p tcp --dport "$from" -j REDIRECT --to-ports "$to" || break
      done
      while "$ipt" -w -t nat -C OUTPUT -p tcp --dport "$from" -m addrtype --dst-type LOCAL ! -d "$lo" -j REDIRECT --to-ports "$to" 2>/dev/null; do
        "$ipt" -w -t nat -D OUTPUT -p tcp --dport "$from" -m addrtype --dst-type LOCAL ! -d "$lo" -j REDIRECT --to-ports "$to" || break
      done ;;
  esac
done
exit $rc
EOF
  chmod +x "$APP_DIR/redirect.sh"
  local bind="BindsTo=${SERVICE}.service"
  [ "$X_TLS" = "1" ] && bind="$bind ${TLS_SERVICE}.service"
  cat > "/etc/systemd/system/${REDIRECT_SERVICE}.service" <<EOF
[Unit]
Description=CS Master usage panel - send port ${X_PORT} to the panel (stops automatically if the panel stops)
After=network-online.target ${SERVICE}.service ${TLS_SERVICE}.service
${bind}

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=$APP_DIR/redirect.sh add ${X_PORT} ${REDIR_PORT}
ExecStop=$APP_DIR/redirect.sh del ${X_PORT} ${REDIR_PORT}

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable "$REDIRECT_SERVICE" >/dev/null 2>&1
}

open_redirect_port() {
  [ "$TEST" = "1" ] && return 0
  FW_KIND=""
  if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
    ufw allow "${REDIR_PORT}/tcp" >/dev/null 2>&1 && FW_KIND=ufw && ok "Firewall (ufw): allowed port $REDIR_PORT"
  elif command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    firewall-cmd --permanent --add-port="${REDIR_PORT}/tcp" >/dev/null 2>&1 && firewall-cmd --reload >/dev/null 2>&1 && FW_KIND=firewalld && ok "Firewall (firewalld): allowed port $REDIR_PORT"
  fi
  # remember it for uninstall
  sed -i '/^CSP_FW=/d' "$ENV_FILE"; echo "CSP_FW=\"$FW_KIND\"" >> "$ENV_FILE"
}

summary_redirect() {
  printf '\n%s\n' "${G}${B}================  INSTALLED  ================${N}"
  printf '  Your 3x-ui settings were %sNOT%s changed (port %s, path %s stay as they are).\n' "$B" "$N" "$X_PORT" "$X_PATH"
  printf '  Customers keep the same subscription links:\n'
  printf '      %s://<your-domain>:%s%s<subId>\n' "$SCHEME" "$X_PORT" "$X_PATH"
  printf '  Browser  -> CS Master usage panel\n'
  printf '  VPN app  -> normal subscription (unchanged)\n'
  [ "$X_TLS" = "1" ] && printf '  SSL: same certificate as 3x-ui (renewals are picked up automatically).\n'
  printf '\n  Remove it any time with ONE command:  %scs-panel uninstall%s\n' "$B" "$N"
  printf '  Other commands: %scs-panel status | logs | restart | config | update%s\n' "$B" "$N"
  printf '  Telegram: %shttps://t.me/CSMaster_real%s\n\n' "$C" "$N"
}

do_install_redirect() {
  need_root; banner
  detect_pm
  [ -f "$XUI_DB" ] || die "3x-ui database not found at $XUI_DB. Is 3x-ui installed here? (Use CSP_XUI_DB=/path/to/x-ui.db)"
  install_pkgs
  fetch_source
  setup_venv
  remove_old_caddy_site
  [ "$TEST" = "1" ] || systemctl stop "$REDIRECT_SERVICE" >/dev/null 2>&1 || true
  collect_redirect
  write_config_inplace
  setup_services_inplace
  if [ "$TEST" != "1" ]; then
    systemctl restart "$SERVICE"
    [ "$X_TLS" = "1" ] && systemctl restart "$TLS_SERVICE"
    local i url ready=0
    if [ "$X_TLS" = "1" ]; then url="https://127.0.0.1:${REDIR_PORT}/healthz"; else url="http://127.0.0.1:${REDIR_PORT}/healthz"; fi
    for i in $(seq 1 15); do curl -fsSk "$url" >/dev/null 2>&1 && { ready=1; break; }; sleep 1; done
    [ "$ready" = "1" ] || die "The panel did not start (nothing was redirected, 3x-ui is untouched). Check: journalctl -u $SERVICE -u $TLS_SERVICE -n 30"
    ok "Panel is running"
    open_redirect_port
    setup_redirect_unit
    systemctl restart "$REDIRECT_SERVICE" || die "Could not add the port redirect (iptables). Nothing changed for your customers. Check: journalctl -u $REDIRECT_SERVICE"
    ok "Port $X_PORT now goes to the panel"
  fi
  install_cli
  summary_redirect
}

# remove every nat REDIRECT rule that belongs to this panel (matched by its private port)
purge_nat_rules() {
  local ipt chain line rule port dport tp match
  for ipt in iptables ip6tables; do
    command -v "$ipt" >/dev/null 2>&1 || continue
    for chain in PREROUTING OUTPUT; do
      while IFS= read -r line; do
        case "$line" in -A*REDIRECT*) ;; *) continue ;; esac
        match=0
        tp="$(printf '%s' "$line" | sed -n 's/.*--to-ports \([0-9]*\).*/\1/p')"
        dport="$(printf '%s' "$line" | sed -n 's/.*--dport \([0-9]*\).*/\1/p')"
        for port in "$@"; do [ -n "$port" ] && [ "$tp" = "$port" ] && match=1; done
        # our scheme: public port X -> private port X+10000 (or the next free one)
        if [ -n "$tp" ] && [ -n "$dport" ] && [ "$tp" -ge $((dport + 10000)) ] && [ "$tp" -le $((dport + 10100)) ]; then match=1; fi
        [ "$match" = 1 ] || continue
        rule="${line/-A /-D }"
        # shellcheck disable=SC2086
        "$ipt" -w -t nat $rule >/dev/null 2>&1 || true
      done < <("$ipt" -w -t nat -S "$chain" 2>/dev/null || true)
    done
  done
}

do_uninstall() {
  need_root
  # run from a temporary copy: this script lives in the folder that is about to be deleted
  case "$0" in
    "$APP_DIR"/*)
      if [ "${CSP_UNINSTALL_COPY:-}" != "1" ] && [ -r "$0" ]; then
        local tmp; tmp="$(mktemp /tmp/cs-panel-uninstall.XXXXXX)"; cp "$0" "$tmp"
        CSP_UNINSTALL_COPY=1 exec bash "$tmp" uninstall
      fi ;;
  esac
  [ "${CSP_UNINSTALL_COPY:-}" = "1" ] && trap 'rm -f "$0"' EXIT
  warn "This removes the panel and its services and gives the subscription port back to 3x-ui."
  [ "${CSP_YES:-0}" = "1" ] || yesno "Continue?" "n" || exit 0
  if [ -f "$ENV_FILE" ]; then . "$ENV_FILE" || true; fi

  # 1. stop every unit, one by one (a missing unit must not stop the others)
  local u
  for u in "$REDIRECT_SERVICE" "$TLS_SERVICE" "$SERVICE"; do
    systemctl stop "$u" >/dev/null 2>&1 || true
    systemctl disable "$u" >/dev/null 2>&1 || true
  done

  # 2. take the redirect rules away (by saved port, by unit file, and by our port scheme)
  local ports="${CSP_REDIR_PORT:-}" p
  p="$(sed -n 's/.*redirect.sh add [0-9]* \([0-9]*\).*/\1/p' "/etc/systemd/system/${REDIRECT_SERVICE}.service" 2>/dev/null | head -1 || true)"
  [ -n "$p" ] && ports="$ports $p"
  if [ -x "$APP_DIR/redirect.sh" ] && [ -f "$CONF_DIR/config.json" ] && [ -n "${CSP_REDIR_PORT:-}" ]; then
    local xp
    xp="$(python3 -c 'import json,sys;u=json.load(open(sys.argv[1]))["upstreams"][0]["url"];print(u.rsplit(":",1)[1])' "$CONF_DIR/config.json" 2>/dev/null || true)"
    [ -n "$xp" ] && "$APP_DIR/redirect.sh" del "$xp" "$CSP_REDIR_PORT" >/dev/null 2>&1 || true
  fi
  # shellcheck disable=SC2086
  purge_nat_rules $ports

  case "${CSP_FW:-}" in
    ufw) ufw delete allow "${CSP_REDIR_PORT}/tcp" >/dev/null 2>&1 || true ;;
    firewalld) { firewall-cmd --permanent --remove-port="${CSP_REDIR_PORT}/tcp" >/dev/null 2>&1 && firewall-cmd --reload >/dev/null 2>&1; } || true ;;
  esac

  # 3. give 3x-ui its original settings back (only if an old v2.0 install changed them)
  if [ -f "$STATE_FILE" ] && [ -f "$APP_DIR/app/xui_tool.py" ]; then
    say "Restoring the 3x-ui subscription settings (changed by an earlier version)..."
    systemctl stop x-ui >/dev/null 2>&1 || true
    XUI_TOOL restore --db "$XUI_DB" --state "$STATE_FILE" || warn "Could not restore automatically. A copy of your database is next to $XUI_DB (x-ui.db.cs-backup-*)."
    systemctl start x-ui >/dev/null 2>&1 || true
  fi

  # 4. make sure nothing of ours is still running, then delete the files
  pkill -u "$SVC_USER" >/dev/null 2>&1 || true
  pkill -f "$APP_DIR/app/" >/dev/null 2>&1 || true
  sleep 1
  pkill -9 -u "$SVC_USER" >/dev/null 2>&1 || true
  rm -f "/etc/systemd/system/${SERVICE}.service" "/etc/systemd/system/${TLS_SERVICE}.service" \
        "/etc/systemd/system/${REDIRECT_SERVICE}.service" /usr/local/bin/cs-panel /etc/caddy/cs-usage-panel.caddy
  rm -f /etc/systemd/system/multi-user.target.wants/{"${SERVICE}","${TLS_SERVICE}","${REDIRECT_SERVICE}"}.service 2>/dev/null || true
  if [ -f /etc/caddy/Caddyfile ]; then sed -i '/cs-usage-panel.caddy/d' /etc/caddy/Caddyfile || true; systemctl reload caddy >/dev/null 2>&1 || true; fi
  systemctl daemon-reload >/dev/null 2>&1 || true
  systemctl reset-failed >/dev/null 2>&1 || true
  rm -rf "$APP_DIR" "$CONF_DIR" "$DATA_DIR"
  if id "$SVC_USER" >/dev/null 2>&1; then userdel "$SVC_USER" >/dev/null 2>&1 || true; fi
  hash -r 2>/dev/null || true

  # 5. check the result honestly
  local left=0 ipt line
  for u in "$REDIRECT_SERVICE" "$TLS_SERVICE" "$SERVICE"; do
    if systemctl is-active --quiet "$u" 2>/dev/null || [ -f "/etc/systemd/system/${u}.service" ]; then warn "Still present: service $u"; left=1; fi
  done
  for line in "$APP_DIR" "$CONF_DIR" "$DATA_DIR" /usr/local/bin/cs-panel; do
    [ -e "$line" ] && { warn "Still present: $line"; left=1; }
  done
  id "$SVC_USER" >/dev/null 2>&1 && { warn "Still present: user $SVC_USER"; left=1; }
  for ipt in iptables ip6tables; do
    command -v "$ipt" >/dev/null 2>&1 || continue
    line="$("$ipt" -w -t nat -S 2>/dev/null | grep -E -- '-A (PREROUTING|OUTPUT) .*REDIRECT' | grep -E -- '--to-ports 1[0-9]{4}' || true)"
    [ -n "$line" ] && { warn "A port redirect rule is still there (check: $ipt -t nat -S | grep REDIRECT):"; printf '%s\n' "$line"; left=1; }
  done
  if (exec 3<>/dev/tcp/127.0.0.1/8088) 2>/dev/null; then warn "Something still answers on 127.0.0.1:8088 (check: ss -ltnp | grep 8088)"; left=1; fi
  if [ "$left" = 0 ]; then ok "Removed completely. Your 3x-ui works exactly as before."
  else warn "Removed, but the items above are still there. Send me this output."; fi
}

do_install_advanced() {
  need_root; banner
  detect_pm
  collect_settings
  if [ "$CSP_MODE" = "caddy" ] && [ "$TEST" != "1" ]; then
    for p in 80 443; do
      if port_busy "$p" && ! systemctl is-active --quiet caddy 2>/dev/null; then
        die "Port $p is already used by another program (maybe nginx/3x-ui). Free it, or re-run and choose mode 2."
      fi
    done
  fi
  install_pkgs
  fetch_source
  setup_venv
  write_config
  setup_service
  [ "$CSP_MODE" = "caddy" ] && install_caddy
  open_firewall
  install_cli
  health_check
  summary
}

do_install() {
  case "${CSP_MODE:-redirect}" in
    caddy|http) do_install_advanced ;;
    move)       do_install_move ;;
    *)          do_install_redirect ;;
  esac
}

do_update() {
  need_root; banner
  [ -f "$ENV_FILE" ] || die "Panel is not installed yet."
  . "$ENV_FILE"
  detect_pm
  fetch_source
  setup_venv
  if [ "$TEST" != "1" ]; then
    chown -R "$SVC_USER":"$SVC_USER" "$DATA_DIR"
    systemctl restart "$SERVICE"
    systemctl cat "$TLS_SERVICE" >/dev/null 2>&1 && systemctl restart "$TLS_SERVICE"
    systemctl cat "$REDIRECT_SERVICE" >/dev/null 2>&1 && systemctl restart "$REDIRECT_SERVICE"
  fi
  ok "Updated to $(cat "$APP_DIR/VERSION")"
}

case "${1:-install}" in
  install)   do_install ;;
  update)    do_update ;;
  uninstall) do_uninstall ;;
  *) echo "Usage: $0 [install|update|uninstall]"; exit 1 ;;
esac
