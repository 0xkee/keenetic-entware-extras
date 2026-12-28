// i18n.js — UI language of Entware Extras: the same as in the stock Keenetic UI.
// Loaded first, on /custom/ and on the patched stock pages.
// The stock UI chooses the language and keeps it in localStorage.language (as
// JSON) and in <html lang>. Here both are only read.
// The key of a text is the English text itself: no translation = English.
// Dictionaries: lang/<code>.js. How to add a text or a language: README.md.
"use strict";

window.EW_I18N = (function() {
    var LANGS = ['en', 'de', 'fr', 'es', 'it', 'da', 'fi', 'pl', 'pt', 'ru', 'sv', 'tr', 'uk'];
    var isCustom = location.pathname.indexOf('/custom/') === 0;
    var root = document.documentElement;
    var dicts = { en: {} };
    var lang = chooseLang();
    var plural = null;
    var listeners = [];

    /** @returns {string} supported language code or '' */
    function supported(value) {
        var code = String(value || '').slice(0, 2).toLowerCase();
        return LANGS.indexOf(code) !== -1 ? code : '';
    }

    /** Language chosen in the stock UI, '' = not known. */
    function stockLang() {
        try { return supported(JSON.parse(localStorage.getItem('language'))); } catch (_) { return ''; }
    }

    /** On stock pages <html lang> is the language that is really applied. */
    function chooseLang() {
        return (!isCustom && supported(root.lang)) || stockLang() || supported(navigator.language) || 'en';
    }

    function fill(text, vars) {
        return text.replace(/\{(\w+)\}/g, function(all, name) {
            return vars && name in vars ? String(vars[name]) : all;
        });
    }

    /**
     * Translate a text.
     * @param {string} text - English text, may have {names}
     * @param {Object} [vars] - values for {names}
     * @returns {string} plain text: escape it before putting it into HTML
     */
    function t(text, vars) {
        var found = (dicts[lang] || {})[text];
        return fill(typeof found === 'string' ? found : text, vars);
    }

    /**
     * Translate a text with a number. In a dictionary its key is the English
     * plural, the value has the forms [one, other] or [one, few, many].
     * @param {number} n - value of {n}
     * @returns {string}
     */
    function tn(n, one, other, vars) {
        var forms = (dicts[lang] || {})[other], rule = n === 1 ? 'one' : 'other';
        if (Array.isArray(forms)) {
            if (!plural) plural = new Intl.PluralRules(lang);
            rule = plural.select(n);
        } else {
            forms = [one, other];
        }
        var i = rule === 'one' ? 0 : (rule === 'few' && forms.length === 3 ? 1 : forms.length - 1);
        return fill(forms[i], Object.assign({ n: n }, vars));
    }

    function src(code) { return '/custom/lang/' + code + '.js'; }

    /** Stock UI language has changed without a page reload. */
    function change() {
        var next = chooseLang();
        if (next === lang) return;
        var apply = function() {
            if (chooseLang() !== next || next === lang) return;   // changed again meanwhile
            lang = next;
            plural = null;
            listeners.forEach(function(fn) { fn(); });
        };
        if (dicts[next]) { apply(); return; }
        var script = document.createElement('script');
        script.src = src(next);
        script.onload = apply;
        document.head.appendChild(script);
    }

    /** /custom/ page: reload, but do not throw away an open settings form. */
    function reload() {
        if (chooseLang() === lang) return;
        if (document.querySelector('.ew-modal-backdrop')) setTimeout(reload, 1000);
        else location.reload();
    }

    if (isCustom) {
        root.lang = lang;
        window.addEventListener('storage', function(e) { if (e.key === 'language') reload(); });
    } else {
        new MutationObserver(change).observe(root, { attributes: true, attributeFilter: ['lang'] });
    }

    // Only while the page is parsed: the dictionary runs before the next script,
    // so nothing is drawn in English first
    if (lang !== 'en') document.write('<script src="' + src(lang) + '"></' + 'script>');

    return {
        LANGS: LANGS,
        t: t,
        tn: tn,
        lang: function() { return lang; },
        /** Called by lang/<code>.js */
        add: function(code, dict) { dicts[code] = dict; },
        /** Redraw after a change of the language (stock pages) */
        onChange: function(fn) { listeners.push(fn); }
    };
})();
