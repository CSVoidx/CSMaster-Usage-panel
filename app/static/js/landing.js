/* Landing page: turn a pasted subscription link / ID into the usage page URL. */
(function () {
  "use strict";
  var subPath = "/sub/";
  fetch("/api/config").then(function (r) { return r.json(); }).then(function (c) {
    if (c.sub_path) subPath = c.sub_path;
    if (c.brand) document.title = c.brand;
    if (c.telegram) {
      ["tgBtn", "tgCta"].forEach(function (id) { var a = document.getElementById(id); if (a) a.setAttribute("href", c.telegram); });
    }
  }).catch(function () {});

  document.addEventListener("DOMContentLoaded", function () {
    var form = document.getElementById("f"), input = document.getElementById("sid"), err = document.getElementById("err");
    form.addEventListener("submit", function (e) {
      e.preventDefault();
      var v = input.value.trim().split(/[?#]/)[0].replace(/\/+$/, "");
      var id = v.split("/").pop();
      if (!/^[A-Za-z0-9_\-]{3,128}$/.test(id)) { err.textContent = window.t("landingBad"); return; }
      err.textContent = "";
      location.href = subPath + id;
    });
    document.addEventListener("cs-lang", function () { if (err.textContent) err.textContent = window.t("landingBad"); });
  });
})();
