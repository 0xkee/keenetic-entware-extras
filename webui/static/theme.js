// theme.js — light or dark, the same as in the stock Keenetic UI.
// Only for /custom/, first in <body>, so the page is never drawn in the wrong
// theme. On stock pages the stock UI sets the class on <body> by itself.
// Stock variables are declared in ":root .light" / ":root .dark", so the class
// must be on <body>. On <html> it is for the page scrollbar (layout.css).
"use strict";

(function() {
    var darkOs = window.matchMedia('(prefers-color-scheme: dark)');

    /**
     * Theme chosen in the stock UI. It is a field of <vendor>_app_settings in
     * localStorage; there is no such field when the choice is "auto".
     * @returns {string} 'light', 'dark' or ''
     */
    function stockTheme() {
        try {
            for (var i = 0; i < localStorage.length; i++) {
                var key = localStorage.key(i);
                if (!/_app_settings$/.test(key)) continue;
                var theme = (JSON.parse(localStorage.getItem(key)) || {}).uiTheme;
                if (theme === 'light' || theme === 'dark') return theme;
            }
        } catch (_) { /* no access or broken data: as in the OS */ }
        return '';
    }

    function apply() {
        var theme = stockTheme() || (darkOs.matches ? 'dark' : 'light');
        [document.documentElement, document.body].forEach(function(el) {
            el.classList.toggle('light', theme === 'light');
            el.classList.toggle('dark', theme === 'dark');
        });
    }

    apply();
    // Changed in the stock UI: around our iframe or in another tab
    window.addEventListener('storage', apply);
    darkOs.addEventListener('change', apply);
})();
