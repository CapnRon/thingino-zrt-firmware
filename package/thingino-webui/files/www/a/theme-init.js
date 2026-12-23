// Inline theme initializer - apply theme before page renders
(function () {
  try {
    const theme = localStorage.getItem("thingino-theme-active") || "dark";
    let resolvedTheme = theme;

    // Resolve 'auto' based on time of day
    if (theme === "auto") {
      const hour = new Date().getHours();
      resolvedTheme = hour >= 8 && hour < 20 ? "light" : "dark";
    }

    document.documentElement.setAttribute("data-bs-theme", resolvedTheme);
  } catch (e) {
    // localStorage not available, use default dark theme
    document.documentElement.setAttribute("data-bs-theme", "dark");
  }
  // Page colours come from bootstrap.min.css. On a slow camera link that can
  // arrive late or not at all, which left the page browser-default white.
  // Paint the theme's base colours now; they match Bootstrap's body colours,
  // and follow later theme switches through the attribute.
  try {
    const style = document.createElement("style");
    style.textContent =
      'html[data-bs-theme="dark"]{background:#212529;color:#dee2e6;color-scheme:dark}' +
      'html[data-bs-theme="light"]{background:#fff;color:#212529;color-scheme:light}';
    (document.head || document.documentElement).appendChild(style);
  } catch (e) {
    // Best effort only
  }
})();
