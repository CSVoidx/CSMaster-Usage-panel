/* Shared helpers: DOM builder, formatting, copy, toast, QR modal, header controls. */
(function () {
  "use strict";

  /* h("div.cls#id", {attr:..}, children...) - text is always set via textContent (XSS safe) */
  window.h = function (sel, attrs) {
    var m = /^([a-z0-9]+)((?:[.#][\w-]+)*)$/i.exec(sel) || [sel, sel, ""];
    var ns = /^(svg|path|circle|rect|g|defs|lineargradient|stop|line|text|title|polyline|textpath)$/i.test(m[1]);
    var el = ns ? document.createElementNS("http://www.w3.org/2000/svg", m[1]) : document.createElement(m[1]);
    (m[2].match(/[.#][\w-]+/g) || []).forEach(function (p) {
      if (p[0] === ".") el.classList.add(p.slice(1)); else el.id = p.slice(1);
    });
    var start = 1;
    if (attrs && typeof attrs === "object" && !(attrs instanceof Node) && !Array.isArray(attrs)) {
      start = 2;
      Object.keys(attrs).forEach(function (k) {
        var v = attrs[k];
        if (v == null || v === false) return;
        if (k === "text") el.textContent = v;
        else if (k.slice(0, 2) === "on") el.addEventListener(k.slice(2), v);
        else el.setAttribute(k, v === true ? "" : v);
      });
    }
    for (var i = start; i < arguments.length; i++) add(el, arguments[i]);
    return el;
  };
  function add(el, c) {
    if (c == null || c === false) return;
    if (Array.isArray(c)) c.forEach(function (x) { add(el, x); });
    else el.appendChild(c instanceof Node ? c : document.createTextNode(String(c)));
  }

  window.fmtBytes = function (b) {
    if (b == null) return "-";
    var u = ["B", "KB", "MB", "GB", "TB", "PB"], i = 0, v = Math.abs(b);
    while (v >= 1024 && i < u.length - 1) { v /= 1024; i++; }
    var d = i === 0 ? 0 : v >= 100 ? 1 : 2;
    return (b < 0 ? "-" : "") + v.toFixed(d).replace(/\.0+$/, "").replace(/(\.\d)0$/, "$1") + " " + u[i];
  };
  window.fmtParts = function (b) {
    var s = window.fmtBytes(b).split(" ");
    return { num: s[0], unit: s[1] || "" };
  };

  window.toast = function (msg) {
    var el = document.getElementById("toast");
    if (!el) return;
    el.textContent = msg;
    el.classList.add("show");
    clearTimeout(window.__toastT);
    window.__toastT = setTimeout(function () { el.classList.remove("show"); }, 1800);
  };

  window.copyText = function (text) {
    function fallback() {
      var ta = document.createElement("textarea");
      ta.value = text; ta.setAttribute("readonly", ""); ta.style.position = "fixed"; ta.style.opacity = "0";
      document.body.appendChild(ta); ta.select();
      try { document.execCommand("copy"); } catch (e) {}
      document.body.removeChild(ta);
    }
    if (navigator.clipboard && window.isSecureContext) navigator.clipboard.writeText(text).catch(fallback);
    else fallback();
    window.toast(window.t("copied"));
  };

  /* ---- QR modal ---- */
  window.showQR = function (text, title) {
    var modal = document.getElementById("qrModal");
    if (!modal) return;
    var box = modal.querySelector(".qr-box"); box.textContent = "";
    var canvas = document.createElement("canvas");
    canvas.className = "qr-canvas";
    try {
      window.QR.toCanvas(canvas, text, 640, "#04121f", "#ffffff", "M");
    } catch (e) {
      box.textContent = "QR: " + e.message;
    }
    if (canvas.width) box.appendChild(canvas);
    modal.querySelector(".qr-title").textContent = title || window.t("qrTitle");
    modal.querySelector(".qr-sub").textContent = window.t("qrTitle");
    modal.querySelector(".qr-close").textContent = window.t("close");
    modal.classList.add("open");
    modal.setAttribute("aria-hidden", "false");
  };
  function closeQR() {
    var modal = document.getElementById("qrModal");
    if (!modal) return;
    modal.classList.remove("open");
    modal.setAttribute("aria-hidden", "true");
  }

  /* ---- header controls ---- */
  function syncControls() {
    var lb = document.getElementById("langBtn"), tb = document.getElementById("themeBtn");
    if (lb) lb.textContent = CS_THEME.lang() === "si" ? "EN" : "සිං";
    if (tb) tb.setAttribute("aria-label", CS_THEME.get() === "dark" ? "Light theme" : "Dark theme");
    document.querySelectorAll("[data-t]").forEach(function (n) { n.textContent = window.t(n.getAttribute("data-t")); });
    document.querySelectorAll("[data-tph]").forEach(function (n) { n.setAttribute("placeholder", window.t(n.getAttribute("data-tph"))); });
  }
  document.addEventListener("DOMContentLoaded", function () {
    var lb = document.getElementById("langBtn"), tb = document.getElementById("themeBtn");
    if (lb) lb.addEventListener("click", function () { CS_THEME.setLang(CS_THEME.lang() === "si" ? "en" : "si"); });
    if (tb) tb.addEventListener("click", function () { CS_THEME.set(CS_THEME.get() === "dark" ? "light" : "dark"); });
    var modal = document.getElementById("qrModal");
    if (modal) {
      modal.addEventListener("click", function (e) { if (e.target === modal || e.target.classList.contains("qr-close")) closeQR(); });
      document.addEventListener("keydown", function (e) { if (e.key === "Escape") closeQR(); });
    }
    syncControls();
  });
  document.addEventListener("cs-lang", syncControls);
  document.addEventListener("cs-theme", syncControls);
})();
