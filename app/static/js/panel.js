/* Usage page renderer (read-only). */
(function () {
  "use strict";
  var app = document.getElementById("app");
  var parts = location.pathname.split("/").filter(Boolean);
  var subId = decodeURIComponent(parts[parts.length - 1] || "");
  var state = { data: null, error: null, at: 0, loading: true, infra: null, latency: undefined, samples: [], speed: null };
  var h = window.h, t = window.t;
  var CIRC = 2 * Math.PI * 84;

  function lang() { return CS_THEME.lang(); }
  function locale() { return lang() === "si" ? "si-LK" : "en-GB"; }

  /* 3x-ui appends the remaining data / days to the client name ("Name-94.16GB-29D").
     The page shows those numbers itself, so hide the suffix from the displayed name. */
  var NAME_TAIL = /[\s\-_|·•,.;:]*(?:\d+(?:[.,]\d+)?\s*(?:TB|GB|MB|KB|T|G|M)\b|\d+\s*(?:Days?|D|Hrs?|H)\b|∞|unlimited)[\s\u2190-\u2BFF\uFE0F\u200D\u{1F000}-\u{1FFFF},.;:!]*$/iu;
  function cleanName(n) {
    var s = String(n || ""), prev;
    try { do { prev = s; s = s.replace(NAME_TAIL, ""); } while (s !== prev && s.length); } catch (e) { return String(n || ""); }
    s = s.replace(/[\s\-_|·•,.;:]+$/, "");
    return s || String(n || "");
  }

  function load(silent) {
    if (!silent) { state.loading = true; render(); }
    var btn = document.getElementById("refreshBtn");
    if (btn) btn.classList.add("spin");
    return fetch("/api/usage/" + encodeURIComponent(subId), { cache: "no-store" })
      .then(function (r) {
        return r.json().catch(function () { return {}; }).then(function (j) { return { ok: r.ok, status: r.status, j: j }; });
      })
      .then(function (res) {
        state.loading = false;
        if (res.ok) {
          var first = !state.data;
          state.data = res.j; state.error = null; state.at = Date.now();
          if (first) { loadInfra(); measureLatency(false); startLive(); }
        }
        else if (!silent || !state.data) { state.error = res.j.error || "upstream"; }
        render();
      })
      .catch(function () {
        state.loading = false;
        if (!state.data) state.error = "upstream";
        render();
      });
  }

  /* ---------------- helpers ---------------- */
  function dayWord(n) { return n === 1 ? t("day") : t("days"); }
  function statusKey(d) {
    if (d.status === "active" && d.unlimited && d.expire_mode === "never") return "unlimited";
    return d.status;
  }
  function tone(d) {
    if (d.status !== "active") return "danger";
    if (d.flags.indexOf("low_data") >= 0 || d.flags.indexOf("expiring") >= 0) return "warn";
    return "ok";
  }
  function ringTone(d) {
    if (d.percent == null) return "ok";
    return d.percent >= 95 ? "danger" : d.percent >= 80 ? "warn" : "ok";
  }
  function fmtDate(ts) {
    try {
      return new Date(ts * 1000).toLocaleDateString(locale(), { year: "numeric", month: "short", day: "numeric" });
    } catch (e) { return new Date(ts * 1000).toDateString(); }
  }
  function fmtTime(ms) {
    try { return new Date(ms).toLocaleTimeString(locale(), { hour: "2-digit", minute: "2-digit" }); }
    catch (e) { return ""; }
  }

  function icon(name) {
    var P = {
      up: "M12 19V5M5 12l7-7 7 7",
      down: "M12 5v14M19 12l-7 7-7-7",
      clock: "M12 7v5l3 2M12 21a9 9 0 1 1 0-18 9 9 0 0 1 0 18z",
      cal: "M7 3v3M17 3v3M4 9h16M5 5h14a1 1 0 0 1 1 1v13a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1V6a1 1 0 0 1 1-1z",
      drop: "M12 3s6 6.5 6 11a6 6 0 0 1-12 0c0-4.5 6-11 6-11z",
      pulse: "M3 12h4l2-6 4 12 2-6h6",
      copy: "M9 9h10v10H9zM5 15V5h10",
      qr: "M4 4h6v6H4zM14 4h6v6h-6zM4 14h6v6H4zM14 14h3v3h-3zM18 18h2v2h-2zM14 19v1",
      refresh: "M20 11a8 8 0 1 0-2.3 5.7M20 4v7h-7",
      shield: "M12 3l8 3v6c0 5-3.5 8.5-8 9-4.5-.5-8-4-8-9V6l8-3z",
      warn: "M12 4l9 16H3L12 4zM12 10v4M12 17v.5",
      tg: "M21 4L3 11l5 2 2 6 3-4 5 4L21 4zM8 13l9-6",
      bolt: "M13 2L4 14h7l-1 8 9-12h-7l1-8z",
      server: "M4 5h16v6H4zM4 13h16v6H4zM8 8h.01M8 16h.01",
      globe: "M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM3 12h18M12 3c3 3 3 15 0 18M12 3c-3 3-3 15 0 18",
      wifi: "M2 9a15 15 0 0 1 20 0M5 12.5a10.500 10.500 0 0 1 14 0M8.500 16a6 6 0 0 1 7 0M12 19.500h.01"
    };
    return h("svg.ic", { viewBox: "0 0 24 24", fill: "none", stroke: "currentColor", "stroke-width": "1.8", "stroke-linecap": "round", "stroke-linejoin": "round", "aria-hidden": "true" },
      h("path", { d: P[name] || P.pulse }));
  }

  function card(cls, label, children) {
    return h("section.card." + cls, h("div.card-label", h("span.tick", "//"), " ", label), children);
  }

  /* ---------------- sections ---------------- */
  function banners(d) {
    var out = [];
    if (d.notice) out.push(h("div.banner.info", icon("bolt"), h("span", d.notice)));
    if (d.announce) out.push(h("div.banner.info", icon("bolt"), h("span", d.announce)));
    var msg = null;
    if (d.status === "expired") msg = t("warn_expired");
    else if (d.status === "depleted") msg = t("warn_depleted");
    else if (d.flags.indexOf("expiring") >= 0) msg = t("warn_exp");
    else if (d.flags.indexOf("low_data") >= 0) msg = t("warn_low");
    if (msg) out.push(h("div.banner." + (d.status === "active" ? "warn" : "danger"), icon("warn"), h("span", msg)));
    return out;
  }

  function ring(d) {
    var pct = d.percent == null ? 100 : d.percent;
    var rt = ringTone(d);
    var bar = h("circle.ring-bar", { cx: 100, cy: 100, r: 84, "stroke-dasharray": CIRC, "stroke-dashoffset": CIRC, stroke: "url(#rg-" + rt + ")" });
    var svg = h("svg.ring-svg", { viewBox: "0 0 200 200", role: "img", "aria-label": d.percent == null ? "unlimited" : d.percent + "%" },
      h("defs",
        grad("rg-ok", "#2d7bff", "#12e6b5"),
        grad("rg-warn", "#ffb83d", "#ff8a3d"),
        grad("rg-danger", "#ff5470", "#ff2d6f")),
      h("path", { id: "rg-txt", d: "M100,100 m-112,0 a112,112 0 1,1 224,0 a112,112 0 1,1 -224,0", fill: "none" }),
      h("circle.ring-track", { cx: 100, cy: 100, r: 84 }),
      h("circle.ring-orbit", { cx: 100, cy: 100, r: 104 }),
      h("g.ring-txt", h("text", h("textPath", { href: "#rg-txt", textLength: "700", lengthAdjust: "spacing" },
        "FAST · SECURE · UNLIMITED · FAST · SECURE · UNLIMITED · FAST · SECURE · UNLIMITED · "))),
      h("circle.ring-ticks", { cx: 100, cy: 100, r: 95 }),
      bar);
    requestAnimationFrame(function () {
      requestAnimationFrame(function () {
        bar.setAttribute("stroke-dashoffset", String(CIRC * (1 - Math.max(pct, d.percent == null ? 100 : 1.2) / 100)));
      });
    });
    var center = d.percent == null
      ? h("div.ring-center", h("div.ring-big.inf", "∞"), h("div.ring-sub", t("unlimitedData")))
      : h("div.ring-center", h("div.ring-big", String(d.percent).replace(/\.0$/, ""), h("small", "%")), h("div.ring-sub", t("used")));
    return h("div.ring.tone-" + rt, svg, center);
  }
  function grad(id, a, b) {
    return h("linearGradient", { id: id, x1: "0", y1: "0", x2: "1", y2: "1" },
      h("stop", { offset: "0%", "stop-color": a }), h("stop", { offset: "100%", "stop-color": b }));
  }

  function hero(d) {
    var u = window.fmtParts(d.used);
    var total = d.total == null ? t("unlimitedData") : t("of") + " " + window.fmtBytes(d.total);
    var upPct = d.used > 0 ? Math.round((d.upload / d.used) * 100) : 0;
    var sk = statusKey(d), tn = tone(d);
    return h("section.card.hero",
      h("div.hero-bg", { "aria-hidden": "true" }), h("i.hero-edge", { "aria-hidden": "true" }),
      h("div.card-label", h("span.tick", "//"), " ", t("dataUsage")),
      h("div.hero-head",
        h("div.who", h("div.prompt", "$ whoami"), h("h1.name", cleanName(d.name))),
        h("div.chip.tone-" + tn, h("span.dot"), t("status_" + sk))),
      h("div.hero-body",
        ring(d),
        h("div.hero-nums",
          h("div.used-line", h("span.used-num", u.num), h("span.used-unit", u.unit)),
          h("div.used-of", total),
          h("div.split", { title: t("upload") + " / " + t("download") },
            h("i.s-up", { style: "width:" + upPct + "%" }), h("i.s-down", { style: "width:" + (d.used > 0 ? 100 - upPct : 0) + "%" })),
          h("div.split-legend",
            h("span", h("b.sw.up"), t("upload") + " ", h("em", window.fmtBytes(d.upload))),
            h("span", h("b.sw.down"), t("download") + " ", h("em", window.fmtBytes(d.download)))),
          h("div.hero-actions", copyAllBtn(d)))));
  }

  function tile(ic, label, value, sub, cls) {
    return h("div.tile" + (cls ? "." + cls : ""),
      h("div.tile-ic", icon(ic)),
      h("div.tile-val", value),
      h("div.tile-lab", label),
      sub ? h("div.tile-sub", sub) : null);
  }

  function tiles(d) {
    var days, daysSub, daysCls = "";
    if (d.expire_mode === "never") { days = "∞"; daysSub = t("never"); }
    else if (d.expire_mode === "first_use") { days = String(d.days_left); daysSub = t("startsOnUse"); }
    else { days = String(d.days_left); daysSub = fmtDate(d.expire); if (d.days_left <= 3) daysCls = "warn"; }
    if (d.status === "expired") daysCls = "danger";
    var rem = d.remaining == null ? "∞" : window.fmtBytes(d.remaining);
    var remCls = d.status === "depleted" ? "danger" : d.percent != null && d.percent >= 80 ? "warn" : "";
    return h("div.tiles",
      tile("drop", t("remaining"), rem, null, remCls),
      tile("cal", t("daysLeft"), days, daysSub, daysCls),
      tile("up", t("upload"), window.fmtBytes(d.upload)),
      tile("down", t("download"), window.fmtBytes(d.download)),
      tile("pulse", t("avgDaily"), d.avg_daily != null ? window.fmtBytes(d.avg_daily) : "-", d.avg_daily != null ? t("perDay") : null),
      tile("clock", t("expires"), d.expire_mode === "date" ? fmtDate(d.expire) : t("never"), null));
  }

  function insights(d) {
    var rows = [];
    if (d.suggested_daily != null) rows.push(row(t("ins_budget"), window.fmtBytes(d.suggested_daily) + " / " + t("day")));
    if (d.avg_daily != null) rows.push(row(t("ins_avg"), window.fmtBytes(d.avg_daily) + " / " + t("day")));
    var verdict = null;
    if (d.runs_out_in_days != null) {
      rows.push(row(t("ins_runout"), d.runs_out_in_days + " " + dayWord(d.runs_out_in_days)));
      var bad = d.days_left != null && d.expire_mode === "date" && d.runs_out_in_days < d.days_left;
      verdict = h("div.verdict." + (bad ? "bad" : "good"), icon(bad ? "warn" : "shield"), h("span", bad ? t("ins_runout_bad") : t("ins_runout_ok")));
    }
    if (!rows.length) rows.push(h("p.muted", t("ins_none")));
    return card("insights", t("insights"), [h("div.rows", rows), verdict]);
    function row(k, v) { return h("div.row", h("span.k", k), h("span.v", v)); }
  }

  function chart(d) {
    var hist = d.history || [];
    var body;
    if (hist.length < 2) {
      var ph = [];
      for (var i = 0; i < 14; i++) ph.push(h("i", { style: "height:" + (12 + ((i * 37) % 50)) + "%" }));
      body = h("div.chart-empty", h("div.ghost-bars", ph), h("p.muted", t("chartEmpty")));
    } else {
      var W = 640, H = 190, pad = 26, bw = (W - pad * 2) / hist.length;
      var max = Math.max.apply(null, hist.map(function (x) { return x.bytes; }).concat([1]));
      var svg = h("svg.bars", { viewBox: "0 0 " + W + " " + H, preserveAspectRatio: "none", role: "img" },
        h("defs", grad("bg", "#12e6b5", "#2d7bff")),
        h("line.gl", { x1: pad, x2: W - pad, y1: H - 24, y2: H - 24 }),
        h("line.gl.dash", { x1: pad, x2: W - pad, y1: 24, y2: 24 }));
      hist.forEach(function (x, i) {
        var bh = Math.max(2, (x.bytes / max) * (H - 60)), bx = pad + i * bw + bw * 0.18, ww = bw * 0.64;
        svg.appendChild(h("rect.bar" + (x.est ? ".est" : ""), { x: bx, y: H - 24 - bh, width: ww, height: bh, rx: 3, fill: "url(#bg)" },
          h("title", x.date + "  -  " + window.fmtBytes(x.bytes) + (x.est ? " (" + t("estimated") + ")" : ""))));
        if (hist.length <= 16 || i % 2 === 0)
          svg.appendChild(h("text.xl", { x: bx + ww / 2, y: H - 6, "text-anchor": "middle" }, x.date.slice(8)));
      });
      svg.appendChild(h("text.xl.top", { x: pad, y: 16 }, window.fmtBytes(max)));
      body = h("div.chart-wrap", svg);
    }
    return card("chart", t("chart"), body);
  }

  function subCard(d) {
    var url = d.sub_url, u;
    try { u = new URL(url); } catch (e) { u = null; }
    var shown = u
      ? h("code.url", h("span.sch", u.protocol + "//"), h("span.dom", u.host), h("span.path", u.pathname + u.search))
      : h("code.url", url);
    var name = d.name || "CS Master VPN";
    var enc = encodeURIComponent;
    var apps = [
      ["v2rayNG", "v2rayng://install-sub?url=" + enc(url) + "&name=" + enc(name)],
      ["Hiddify", "hiddify://import/" + url + "#" + enc(name)],
      ["Streisand", "streisand://import/" + url],
      ["Shadowrocket", "sub://" + btoa(url) + "#" + enc(name)],
      ["V2Box", "v2box://install-sub?url=" + enc(url) + "&name=" + enc(name)],
      ["Happ", "happ://add/" + url],
      ["sing-box", "sing-box://import-remote-profile?url=" + enc(url) + "#" + enc(name)]
    ];
    return card("sub", t("subscription"), [
      h("div.urlbar", shown,
        h("button.btn.ghost", { type: "button", onclick: function () { window.copyText(url); } }, icon("copy"), h("span", t("copy"))),
        h("button.btn.ghost", { type: "button", onclick: function () { window.showQR(url, t("subscription")); } }, icon("qr"), h("span", t("qr")))),
      h("div.sub-label", t("addToApp")),
      h("div.apps", apps.map(function (a) { return h("a.app", { href: a[1], rel: "noopener" }, a[0]); }))
    ]);
  }

  function configs(d) {
    var list = d.links || [];
    var body = list.length
      ? h("div.cfgs", list.map(function (l) {
          var meta = [l.host && l.port ? l.host + ":" + l.port : l.host, l.net, l.sec && l.sec !== "none" ? l.sec : ""].filter(Boolean);
          return h("div.cfg",
            h("span.proto.p-" + l.proto.replace(/[^a-z0-9]/g, ""), l.proto.toUpperCase()),
            h("div.cfg-main", h("div.cfg-name", cleanName(l.name) || l.host || l.proto),
              h("div.cfg-meta", meta.map(function (m, i) { return h("span" + (i ? ".pill" : ""), m); }))),
            h("div.cfg-act",
              h("button.icon-btn", { type: "button", "aria-label": t("copy"), title: t("copy"), onclick: function () { window.copyText(l.raw); } }, icon("copy")),
              h("button.icon-btn", { type: "button", "aria-label": t("qr"), title: t("qr"), onclick: function () { window.showQR(l.raw, l.name || l.proto); } }, icon("qr"))));
        }))
      : h("p.muted", t("noConfigs"));
    return card("cfgcard", t("configs"), [body, list.length > 1 ? h("div.cfg-foot", copyAllBtn(d, "sm")) : null]);
  }

  function rulesCard(d) {
    if (d.rules === false) return null;
    var I = window.CS_I18N;
    function block(code, label) {
      var D = I[code];
      return h("div.rules-lang", { lang: code },
        h("div.rules-tag", label),
        h("ul.rules-list", [1, 2, 3, 4].map(function (n) { return h("li", D["rules_" + n]); })));
    }
    return h("section.card.rules",
      h("div.card-label", h("span.tick", "//"), " ", icon("warn"), " ", I.si.rules_title + " · " + I.en.rules_title),
      h("div.rules-cols", block("si", "සිංහල"), block("en", "ENGLISH")));
  }

  function howto() {
    return card("how", t("howTo"), h("ol.steps", h("li", t("how1")), h("li", t("how2")), h("li", t("how3"))));
  }

  function footerBits(d) {
    var links = [];
    if (d.telegram) links.push(h("a.btn.primary", { href: d.telegram, target: "_blank", rel: "noopener noreferrer" }, icon("tg"), h("span", t("join"))));
    if (d.support) links.push(h("a.btn.ghost", { href: d.support, target: "_blank", rel: "noopener noreferrer" }, icon("shield"), h("span", t("support"))));
    return h("div.foot-links", links);
  }


  /* ---------------- infrastructure insights ---------------- */
  function loadInfra() {
    fetch("/api/infra/" + encodeURIComponent(subId), { cache: "default" })
      .then(function (r) { return r.json(); })
      .then(function (j) { state.infra = j && !j.error ? j : { provider: "", region: "" }; paintInfra(); })
      .catch(function () { state.infra = { provider: "", region: "" }; paintInfra(); });
  }
  function pingOnce() {
    var t0 = performance.now();
    return fetch("/api/ping?_=" + Math.random().toString(36).slice(2), { cache: "no-store" })
      .then(function (r) { return r.json(); }).then(function () { return performance.now() - t0; });
  }
  function measureLatency(toastIt) {
    state.latency = null; paintInfra();
    var out = [];
    (function next(i) {
      if (i >= 4) {
        out.shift(); /* first request pays for the TLS handshake */
        out.sort(function (a, b) { return a - b; });
        state.latency = Math.round(out[Math.floor(out.length / 2)]);
        paintInfra();
        if (toastIt) window.toast(t("latencyToast") + ": " + state.latency + "ms");
        return;
      }
      pingOnce().then(function (ms) { out.push(ms); next(i + 1); })
        .catch(function () { state.latency = -1; paintInfra(); });
    })(0);
  }
  function startLive() {
    function tick() {
      if (document.hidden) return;
      fetch("/api/live/" + encodeURIComponent(subId), { cache: "no-store" })
        .then(function (r) { return r.json(); })
        .then(function (j) {
          if (j.error) return;
          var now = Date.now();
          var last = state.samples[state.samples.length - 1];
          if (!last || last.t !== j.t) state.samples.push({ t: j.t, wall: now, up: j.up, down: j.down });
          state.samples = state.samples.filter(function (x) { return now - x.wall < 45000; });
          var a = state.samples[0], b = state.samples[state.samples.length - 1];
          var dt = b.t - a.t;
          state.speed = dt >= 8 ? { up: Math.max(0, (b.up - a.up) / dt), down: Math.max(0, (b.down - a.down) / dt) } : null;
          paintInfra();
        }).catch(function () {});
    }
    tick(); setInterval(tick, 5000);
  }
  function latCls(ms) { return ms == null || ms < 0 ? "" : ms <= 150 ? "good" : ms <= 300 ? "warn" : "danger"; }
  function infraTile(ic, label, valueNode, cls) {
    return h("div.tile.infra-tile" + (cls ? "." + cls : ""), h("div.tile-ic", icon(ic)),
      h("div.tile-body", valueNode, h("div.tile-lab", label)));
  }
  function infraBody() {
    var inf = state.infra, lat = state.latency, sp = state.speed;
    var tiles = [];
    if (inf === null) {
      tiles.push(infraTile("server", t("provider"), h("div.tile-val", "…")));
      tiles.push(infraTile("globe", t("region"), h("div.tile-val", "…")));
    } else {
      if (inf.provider) tiles.push(infraTile("server", t("provider"), h("div.tile-val", inf.provider)));
      if (inf.region) tiles.push(infraTile("globe", t("region"), h("div.tile-val", inf.region)));
    }
    var latTxt = lat === undefined || lat === null ? t("measuring") : lat < 0 ? "-" : lat + "ms";
    tiles.push(h("div.tile.infra-tile.lat-" + latCls(lat),
      h("div.tile-ic", icon("wifi")),
      h("div.tile-body", h("div.tile-val", latTxt), h("div.tile-lab", t("latency"))),
      h("div.lat-act", h("i.live-dot"),
        h("button.pulse-btn", { type: "button", title: t("retest"), "aria-label": t("retest"), onclick: function () { measureLatency(true); } }, icon("pulse")))));
    tiles.push(infraTile("up", t("liveUp"), h("div.tile-val", sp ? window.fmtBytes(sp.up) + "/s" : t("measuring"))));
    tiles.push(infraTile("down", t("liveDown"), h("div.tile-val", sp ? window.fmtBytes(sp.down) + "/s" : t("measuring"))));
    return [h("div.infra-grid", tiles), h("p.muted.small", t("liveNote"))];
  }
  function paintInfra() {
    var box = document.getElementById("infraBox");
    if (!box) return;
    box.textContent = "";
    infraBody().forEach(function (n) { box.appendChild(n); });
  }
  function infraCard() {
    return h("section.card.infra", h("div.card-label", h("span.tick", "//"), " ", t("infra")), h("div#infraBox", infraBody()));
  }

  /* ---------------- copy v2ray links ---------------- */
  function copyAll(d) {
    var list = (d.links || []).map(function (l) { return l.raw; });
    if (!list.length) return;
    window.copyText(list.join("\n"));
    window.toast(t("copiedN") + " " + list.length + " " + (list.length === 1 ? t("link") : t("links")));
  }
  function copyAllBtn(d, cls) {
    var n = (d.links || []).length;
    if (!n) return null;
    return h("button.btn.primary" + (cls ? "." + cls : ""), { type: "button", onclick: function () { copyAll(d); } },
      icon("copy"), h("span", n === 1 ? t("copyOne") : t("copyAllLinks") + " (" + n + ")"));
  }

  /* ---------------- render ---------------- */
  function stateCard(title, text) {
    return h("section.card.state", icon("warn"), h("h2", title), h("p.muted", text),
      h("div.state-act",
        h("a.btn.primary", { href: "/" }, h("span", t("home"))),
        h("button.btn.ghost", { type: "button", onclick: function () { load(false); } }, icon("refresh"), h("span", t("refresh")))));
  }

  function render() {
    document.title = (state.data ? cleanName(state.data.name) + " · " : "") + (state.data ? state.data.brand : "CS Master VPN STORE") + " " + t("title");
    app.textContent = "";
    if (state.loading && !state.data) {
      app.appendChild(h("div.skeleton", h("div.sk.big"), h("div.sk"), h("div.sk")));
      return;
    }
    if (state.error && !state.data) {
      var m = { not_found: ["notFound", "notFoundText"], rate_limited: ["rateErr", "rateErrText"] }[state.error] || ["upstreamErr", "upstreamErrText"];
      app.appendChild(stateCard(t(m[0]), t(m[1])));
      return;
    }
    var d = state.data;
    var main = h("div.layout",
      banners(d),
      h("div.top-grid", hero(d), tiles(d)),
      rulesCard(d),
      h("div.two-grid", insights(d), chart(d)),
      infraCard(),
      subCard(d),
      configs(d),
      howto(),
      h("div.meta-row",
        h("span.muted", t("readonly")),
        h("button#refreshBtn.btn.ghost.sm", { type: "button", onclick: function () { load(true); } }, icon("refresh"), h("span", t("refresh") + " · " + t("updated") + " " + fmtTime(state.at)))),
      footerBits(d));
    app.appendChild(main);
    if (window.CS_FX) {
      CS_FX.attach(main.querySelector(".card.hero"));
      if (!state.counted) {
        state.counted = true;
        var cb = main.querySelector(".ring-big"), cu = main.querySelector(".used-num");
        if (cb) CS_FX.countUp(cb.firstChild, 1300);
        if (cu) CS_FX.countUp(cu.firstChild, 1300);
      }
    }
    var tgb = document.getElementById("tgBtn");
    if (tgb && d.telegram) tgb.setAttribute("href", d.telegram);
    var sv = document.getElementById("serverTag");
    if (sv) sv.textContent = d.server ? d.server : "";
  }

  document.addEventListener("cs-lang", function () { if (state.data || state.error) render(); });
  document.addEventListener("DOMContentLoaded", function () {
    var q = document.getElementById("qrModal");
    load(false);
    setInterval(function () { if (!document.hidden) load(true); }, 60000);
  });
})();
