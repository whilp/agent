"use strict";
// The page's last element, a script that blocks: it runs as the page is read, before the deferred scripts and, where
// the browser allows, before the first paint. The log the server drew (its end) shows at once, at its end. Until
// app.js runs, app.css hid the log, and a phone (Safari paints before deferred scripts run) showed an empty page first,
// then the log: a flash on every load.
(() => {
  const sc = document.getElementById("scroller");
  document.documentElement.classList.add("shown");
  if (sc) sc.scrollTop = sc.scrollHeight;
})();
