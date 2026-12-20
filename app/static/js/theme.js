/* Runs in <head> before first paint so there is no theme flash. */
(function () {
  var theme = "dark", lang = "";
  try {
    var t = localStorage.getItem("cs-theme");
    if (t === "light" || t === "dark") theme = t;
    else if (window.matchMedia && matchMedia("(prefers-color-scheme: light)").matches) theme = "light";
    lang = localStorage.getItem("cs-lang") || "";
  } catch (e) {}
  if (lang !== "si" && lang !== "en") {
    lang = (navigator.language || "").toLowerCase().indexOf("si") === 0 ? "si" : "en";
  }
  var root = document.documentElement;
  root.setAttribute("data-theme", theme);
  root.setAttribute("lang", lang);
  window.CS_THEME = {
    get: function () { return root.getAttribute("data-theme"); },
    set: function (v) {
      root.setAttribute("data-theme", v);
      try { localStorage.setItem("cs-theme", v); } catch (e) {}
      document.dispatchEvent(new Event("cs-theme"));
    },
    lang: function () { return root.getAttribute("lang"); },
    setLang: function (v) {
      root.setAttribute("lang", v);
      try { localStorage.setItem("cs-lang", v); } catch (e) {}
      document.dispatchEvent(new Event("cs-lang"));
    }
  };
})();
