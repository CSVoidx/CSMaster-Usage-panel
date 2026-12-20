/* Animated "CSMASTER" wordmark: letters scramble, then lock in one by one, repeat. */
(function () {
  "use strict";
  var els = document.querySelectorAll(".wordmark");
  if (!els.length) return;
  var CH = "01<>/\\{}[]#$%&*+=?ABCDEFGHJKLMNPQRSTUVWXYZ";
  var reduce = window.matchMedia && matchMedia("(prefers-reduced-motion: reduce)").matches;
  els.forEach(function (el) {
    var text = el.getAttribute("data-text") || "CSMASTER", timer;
    el.textContent = text;
    if (reduce) return;
    function run() {
      var frame = 0, total = text.length * 4 + 8;
      (function step() {
        var locked = Math.floor(frame / 4), out = "";
        for (var i = 0; i < text.length; i++) out += i < locked ? text[i] : CH.charAt(Math.floor(Math.random() * CH.length));
        el.textContent = out;
        if (++frame <= total) timer = setTimeout(step, 48);
        else { el.textContent = text; timer = setTimeout(run, 7000); }
      })();
    }
    setTimeout(run, 400);
    document.addEventListener("visibilitychange", function () { if (document.hidden) clearTimeout(timer); else { clearTimeout(timer); timer = setTimeout(run, 500); } });
  });
})();
