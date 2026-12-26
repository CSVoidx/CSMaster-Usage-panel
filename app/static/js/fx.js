/* Light visual effects: occasional electric bolts around the hero card + number count-up.
   Everything stops for "reduce motion", hidden tabs, and is torn down on every re-render. */
(function () {
  "use strict";
  var reduce = window.matchMedia && matchMedia("(prefers-reduced-motion: reduce)").matches;
  var current = null;

  function rnd(a, b) { return a + Math.random() * (b - a); }

  function attach(card) {
    if (current) { current(); current = null; }
    if (reduce || !card) return;
    var cv = document.createElement("canvas");
    cv.className = "bolt"; cv.setAttribute("aria-hidden", "true");
    card.appendChild(cv);
    var ctx = cv.getContext("2d");
    if (!ctx) { card.removeChild(cv); return; }
    var W = 0, H = 0, dpr = Math.min(window.devicePixelRatio || 1, 2), timer = 0, raf = 0, stopped = false, ro = null;

    function size() {
      var r = card.getBoundingClientRect();
      W = Math.max(1, r.width); H = Math.max(1, r.height);
      cv.width = Math.round(W * dpr); cv.height = Math.round(H * dpr);
      cv.style.width = W + "px"; cv.style.height = H + "px";
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    }
    size();
    if (window.ResizeObserver) { ro = new ResizeObserver(size); ro.observe(card); }

    function path(x, y, ang, len, jag) {
      var pts = [[x, y]], n = Math.max(5, Math.round(len / 9));
      for (var i = 1; i <= n; i++) {
        var step = len / n;
        ang += rnd(-jag, jag);
        x += Math.cos(ang) * step; y += Math.sin(ang) * step;
        pts.push([x, y]);
      }
      return pts;
    }
    function make() {
      var bolts = [], side = Math.floor(Math.random() * 4), x, y, ang;
      if (side === 0) { x = rnd(W * .08, W * .92); y = 0; ang = Math.PI / 2 + rnd(-.5, .5); }
      else if (side === 1) { x = W; y = rnd(H * .08, H * .92); ang = Math.PI + rnd(-.5, .5); }
      else if (side === 2) { x = rnd(W * .08, W * .92); y = H; ang = -Math.PI / 2 + rnd(-.5, .5); }
      else { x = 0; y = rnd(H * .08, H * .92); ang = rnd(-.5, .5); }
      var main = path(x, y, ang, rnd(50, 110), .75);
      bolts.push(main);
      var k = main[Math.floor(main.length / 2)];
      bolts.push(path(k[0], k[1], ang + rnd(-1.1, 1.1), rnd(20, 45), .9));
      return bolts;
    }
    function draw(bolts, a) {
      ctx.clearRect(0, 0, W, H);
      if (a <= 0) return;
      var light = document.documentElement.getAttribute("data-theme") === "light";
      ctx.lineJoin = "round"; ctx.lineCap = "round";
      bolts.forEach(function (b, i) {
        ctx.beginPath();
        b.forEach(function (p, j) { j ? ctx.lineTo(p[0], p[1]) : ctx.moveTo(p[0], p[1]); });
        ctx.shadowColor = light ? "rgba(20,100,255,.9)" : "rgba(60,170,255,.95)";
        ctx.shadowBlur = 12;
        ctx.strokeStyle = (light ? "rgba(20,90,230," : "rgba(190,235,255,") + a + ")";
        ctx.lineWidth = i ? 1 : 1.8;
        ctx.stroke();
      });
    }
    function strike() {
      if (stopped) return;
      if (document.hidden) { timer = setTimeout(strike, 4000); return; }
      var bolts = make(), t0 = performance.now(), flick = [1, .15, .9, .3, .75];
      (function frame(now) {
        var e = now - t0, dur = 520;
        if (stopped) return;
        if (e >= dur) { ctx.clearRect(0, 0, W, H); timer = setTimeout(strike, rnd(2200, 5600)); return; }
        var f = flick[Math.min(flick.length - 1, Math.floor(e / 70))];
        draw(bolts, e < 350 ? f : f * (1 - (e - 350) / 170));
        raf = requestAnimationFrame(frame);
      })(t0);
    }
    timer = setTimeout(strike, 1200);

    current = function () {
      stopped = true; clearTimeout(timer); cancelAnimationFrame(raf);
      if (ro) ro.disconnect();
      if (cv.parentNode) cv.parentNode.removeChild(cv);
    };
  }

  /* count a number up to the text it already contains (keeps decimals) */
  function countUp(node, ms) {
    if (reduce || !node || node.nodeType !== 3) return;
    var txt = node.nodeValue, m = /^(\d+)(?:\.(\d+))?$/.exec(txt.trim());
    if (!m) return;
    var end = parseFloat(txt), dec = m[2] ? m[2].length : 0, t0 = performance.now();
    node.nodeValue = (0).toFixed(dec);
    (function step(now) {
      var p = Math.min(1, (now - t0) / ms), e = 1 - Math.pow(1 - p, 3);
      node.nodeValue = (end * e).toFixed(dec);
      if (p < 1) requestAnimationFrame(step); else node.nodeValue = txt;
    })(t0);
  }

  window.CS_FX = { attach: attach, countUp: countUp };
})();
