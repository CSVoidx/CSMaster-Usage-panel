/* Faint rotating dotted globe with glowing connection arcs (decor only). */
(function () {
  "use strict";
  var canvas = document.getElementById("globe");
  if (!canvas || !window.CS_LAND) return;
  var ctx = canvas.getContext("2d");
  var reduce = window.matchMedia && matchMedia("(prefers-reduced-motion: reduce)").matches;
  var DEG = Math.PI / 180;

  function inPoly(lon, lat, poly) {
    var inside = false;
    for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
      var xi = poly[i][0], yi = poly[i][1], xj = poly[j][0], yj = poly[j][1];
      if ((yi > lat) !== (yj > lat) && lon < ((xj - xi) * (lat - yi)) / (yj - yi) + xi) inside = !inside;
    }
    return inside;
  }
  function isLand(lon, lat) {
    var L = window.CS_LAND, i, hit = false;
    for (i = 0; i < L.land.length; i++) if (inPoly(lon, lat, L.land[i])) { hit = true; break; }
    if (!hit) return false;
    for (i = 0; i < L.water.length; i++) if (inPoly(lon, lat, L.water[i])) return false;
    return true;
  }

  /* evenly spaced dots on land */
  var dots = [];
  (function () {
    var step = 2.6;
    for (var lat = -84; lat <= 84; lat += step) {
      var c = Math.cos(lat * DEG), n = Math.max(1, Math.round(360 * c / step));
      for (var k = 0; k < n; k++) {
        var lon = -180 + (k + 0.5) * (360 / n);
        if (isLand(lon, lat)) dots.push(unit(lat, lon));
      }
    }
  })();

  function unit(lat, lon) {
    var la = lat * DEG, lo = lon * DEG;
    return [Math.cos(la) * Math.sin(lo), Math.sin(la), Math.cos(la) * Math.cos(lo)];
  }

  var NODES = [
    ["Colombo", 6.93, 79.86], ["Singapore", 1.35, 103.82], ["Dubai", 25.2, 55.27], ["Mumbai", 19.07, 72.88],
    ["London", 51.5, -0.12], ["Frankfurt", 50.11, 8.68], ["New York", 40.71, -74], ["Los Angeles", 34.05, -118.24],
    ["Sao Paulo", -23.55, -46.63], ["Johannesburg", -26.2, 28.04], ["Tokyo", 35.68, 139.69], ["Sydney", -33.87, 151.2],
    ["Hong Kong", 22.3, 114.17], ["Moscow", 55.75, 37.6], ["Cairo", 30.04, 31.24]
  ].map(function (n) { return { name: n[0], v: unit(n[1], n[2]) }; });
  var LINKS = [
    [0, 1], [0, 2], [0, 3], [0, 4], [0, 5], [0, 6], [0, 10], [0, 11], [0, 12], [0, 9], [1, 10], [1, 11], [2, 4],
    [5, 6], [6, 7], [10, 7], [12, 11], [4, 6], [2, 14], [13, 5], [9, 8], [3, 2]
  ].map(function (p, i) { return { a: NODES[p[0]].v, b: NODES[p[1]].v, phase: (i * 0.173) % 1, speed: 0.00006 + (i % 5) * 0.000012 }; });

  /* colours come from CSS variables so the theme switch recolours the globe */
  var col = { dot: [90, 200, 255], a: [40, 140, 255], b: [20, 230, 190], alpha: 0.5 };
  function readColors() {
    var cs = getComputedStyle(document.documentElement);
    function rgb(name, fb) {
      var v = cs.getPropertyValue(name).trim().split(/[\s,]+/).map(Number);
      return v.length === 3 && v.every(function (x) { return !isNaN(x); }) ? v : fb;
    }
    col.dot = rgb("--globe-dot", col.dot);
    col.a = rgb("--globe-a", col.a);
    col.b = rgb("--globe-b", col.b);
    var al = parseFloat(cs.getPropertyValue("--globe-alpha"));
    col.alpha = isNaN(al) ? 0.5 : al;
  }
  function rgba(c, a) { return "rgba(" + c[0] + "," + c[1] + "," + c[2] + "," + Math.max(0, Math.min(1, a)).toFixed(3) + ")"; }
  function mix(a, b, t) { return [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t].map(Math.round); }

  var W = 0, H = 0, dpr = 1, cx = 0, cy = 0, R = 0;
  function resize() {
    dpr = Math.min(window.devicePixelRatio || 1, 2);
    W = window.innerWidth; H = window.innerHeight;
    canvas.width = Math.round(W * dpr); canvas.height = Math.round(H * dpr);
    canvas.style.width = W + "px"; canvas.style.height = H + "px";
    var wide = W > 900;
    R = wide ? Math.min(H * 0.5, W * 0.27) : Math.min(W * 0.62, H * 0.36);
    cx = wide ? W * 0.72 : W * 0.5;
    cy = wide ? H * 0.46 : H * 0.34;
  }

  var TILT = 22 * DEG, sT = Math.sin(TILT), cT = Math.cos(TILT);
  var spin = 70 * DEG;
  function rot(v, cs, sn) { /* spin around Y, then tilt around X */
    var x = v[0] * cs + v[2] * sn, z = -v[0] * sn + v[2] * cs, y = v[1];
    return [x, y * cT - z * sT, y * sT + z * cT];
  }

  function drawFrame(t) {
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, W, H);
    var A = col.alpha, cs = Math.cos(spin), sn = Math.sin(spin), i, p;

    /* sphere body + rim glow */
    var g = ctx.createRadialGradient(cx - R * 0.25, cy - R * 0.3, R * 0.1, cx, cy, R * 1.02);
    g.addColorStop(0, rgba(col.a, 0.05 * A * 2));
    g.addColorStop(0.75, rgba(col.b, 0.04 * A * 2));
    g.addColorStop(1, rgba(col.b, 0.16 * A * 2));
    ctx.fillStyle = g;
    ctx.beginPath(); ctx.arc(cx, cy, R, 0, Math.PI * 2); ctx.fill();
    ctx.lineWidth = 1.2;
    ctx.strokeStyle = rgba(mix(col.a, col.b, 0.5), 0.35 * A);
    ctx.beginPath(); ctx.arc(cx, cy, R, 0, Math.PI * 2); ctx.stroke();
    ctx.lineWidth = 6;
    ctx.strokeStyle = rgba(col.b, 0.05 * A);
    ctx.beginPath(); ctx.arc(cx, cy, R + 3, 0, Math.PI * 2); ctx.stroke();

    /* graticule */
    ctx.lineWidth = 0.7;
    ctx.strokeStyle = rgba(col.a, 0.16 * A);
    var lat, lon, s;
    for (lat = -60; lat <= 60; lat += 30) line(function (k) { return unit(lat, -180 + k * 6); }, 61, cs, sn);
    for (lon = -180; lon < 180; lon += 30) line(function (k) { return unit(-90 + k * 3, lon); }, 61, cs, sn);

    /* land dots */
    for (i = 0; i < dots.length; i++) {
      p = rot(dots[i], cs, sn);
      if (p[2] <= 0.02) continue;
      var d = 0.35 + 0.65 * p[2];
      ctx.fillStyle = rgba(col.dot, A * d * 0.95);
      var r = 1.3 + p[2] * 1.1;
      ctx.fillRect(cx + p[0] * R - r / 2, cy - p[1] * R - r / 2, r, r);
    }

    /* connection arcs */
    for (i = 0; i < LINKS.length; i++) arc(LINKS[i], t, cs, sn, A);

    /* city nodes */
    for (i = 0; i < NODES.length; i++) {
      p = rot(NODES[i].v, cs, sn);
      if (p[2] <= 0.05) continue;
      var x = cx + p[0] * R, y = cy - p[1] * R, hub = i === 0;
      var pulse = 0.5 + 0.5 * Math.sin(t / 700 + i);
      ctx.fillStyle = rgba(col.b, A * (hub ? 0.18 : 0.1) * (0.6 + pulse));
      ctx.beginPath(); ctx.arc(x, y, (hub ? 9 : 6) * (0.7 + pulse * 0.5), 0, Math.PI * 2); ctx.fill();
      ctx.fillStyle = rgba(hub ? [255, 255, 255] : col.b, Math.min(1, A * 1.8));
      ctx.beginPath(); ctx.arc(x, y, hub ? 2.6 : 1.8, 0, Math.PI * 2); ctx.fill();
    }
  }

  function line(fn, n, cs, sn) {
    var prev = null;
    ctx.beginPath();
    for (var k = 0; k < n; k++) {
      var p = rot(fn(k), cs, sn);
      if (p[2] > 0) {
        var x = cx + p[0] * R, y = cy - p[1] * R;
        if (prev) ctx.lineTo(x, y); else ctx.moveTo(x, y);
        prev = p;
      } else prev = null;
    }
    ctx.stroke();
  }

  var N = 48;
  function arcPoint(L, t, cs, sn) {
    var A = L.a, B = L.b;
    var dot = Math.max(-1, Math.min(1, A[0] * B[0] + A[1] * B[1] + A[2] * B[2]));
    var w = Math.acos(dot), sw = Math.sin(w) || 1;
    var k1 = Math.sin((1 - t) * w) / sw, k2 = Math.sin(t * w) / sw;
    var h = 1 + (0.07 + 0.2 * (w / Math.PI)) * Math.sin(Math.PI * t);
    var v = [(A[0] * k1 + B[0] * k2) * h, (A[1] * k1 + B[1] * k2) * h, (A[2] * k1 + B[2] * k2) * h];
    var p = rot(v, cs, sn);
    return { x: cx + p[0] * R, y: cy - p[1] * R, vis: p[2] > 0 || p[0] * p[0] + p[1] * p[1] > 1.0 };
  }
  function arc(L, time, cs, sn, A) {
    var pts = [], k;
    for (k = 0; k <= N; k++) pts.push(arcPoint(L, k / N, cs, sn));
    /* faint full path */
    ctx.lineWidth = 1;
    for (k = 0; k < N; k++) {
      if (!pts[k].vis || !pts[k + 1].vis) continue;
      ctx.strokeStyle = rgba(mix(col.a, col.b, k / N), 0.2 * A * 1.6);
      ctx.beginPath(); ctx.moveTo(pts[k].x, pts[k].y); ctx.lineTo(pts[k + 1].x, pts[k + 1].y); ctx.stroke();
    }
    /* travelling pulse */
    var head = (L.phase + time * L.speed) % 1, tail = 0.22, steps = 10;
    for (k = 0; k < steps; k++) {
      var t0 = head - tail * (1 - k / steps), t1 = head - tail * (1 - (k + 1) / steps);
      if (t0 < 0 || t1 > 1) continue;
      var a = pts[Math.floor(t0 * N)], b = pts[Math.min(N, Math.ceil(t1 * N))];
      if (!a.vis || !b.vis) continue;
      ctx.lineWidth = 1.6;
      ctx.strokeStyle = rgba(col.b, A * 1.8 * ((k + 1) / steps));
      ctx.beginPath(); ctx.moveTo(a.x, a.y); ctx.lineTo(b.x, b.y); ctx.stroke();
    }
    var hp = arcPoint(L, Math.min(head, 1), cs, sn);
    if (hp.vis && head <= 1) {
      ctx.fillStyle = rgba([255, 255, 255], Math.min(1, A * 2));
      ctx.beginPath(); ctx.arc(hp.x, hp.y, 1.8, 0, Math.PI * 2); ctx.fill();
    }
  }

  var last = 0, raf = 0, running = false;
  function loop(t) {
    raf = requestAnimationFrame(loop);
    if (t - last < 33) return;
    spin += (t - (last || t)) * 0.00007;
    last = t;
    drawFrame(t);
  }
  function start() {
    if (reduce || running) return;
    running = true; last = 0; raf = requestAnimationFrame(loop);
  }
  function stop() { running = false; cancelAnimationFrame(raf); }

  readColors(); resize(); drawFrame(0); start();
  window.addEventListener("resize", function () { resize(); drawFrame(performance.now()); });
  document.addEventListener("visibilitychange", function () { if (document.hidden) stop(); else start(); });
  document.addEventListener("cs-theme", function () { readColors(); drawFrame(performance.now()); });
})();
