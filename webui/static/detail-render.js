// detail-render.js — Detail rendering helpers for Entware Extras WebUI.
// Extracted from app.js; shared helpers (EW.renderRulesDetail, EW.renderDnsTests)
// are used by both app.js (custom dashboard) and inject-dashboard.js (stock Keenetic page).
"use strict";

/** Key detail labels shown in Summary mode per service. Others are hidden via CSS. */
var SUMMARY_KEYS = {
    'geo-split':         ['geo_zone', 'active_zones', 'subnets', 'domains', 'route_in', 'route_out'],
    'smartdns':          ['dns_zone', 'active_zones', 'zone_dns_providers', 'other_dns_providers', 'custom_providers', 'servers', 'rules'],
    'smartdns-redirect': ['interfaces', 'name'],
    'webui':             ['firmware', 'patch_set'],
    'sys-tune':          ['zram', 'zram_size_mb', 'zram_ratio', 'mem_available_mb', 'installed'],
    'entware-care':      ['last_update', 'last_check', 'automatic_updates']
};

/**
 * Fields on a card in each mode, for the first visit. Later the real numbers of the
 * last visit are used. Modes: summary (Summary tab), tab (tab of the service),
 * stock (card on the stock dashboard).
 */
var SKELETON_COUNTS = {
    'geo-split':         { summary: 6, tab: 19, stock: 17 },
    'smartdns':          { summary: 6, tab: 13, stock: 11 },
    'smartdns-redirect': { summary: 2, tab: 13, stock: 12 },
    'webui':             { summary: 2, tab: 15, stock: 13 },
    'sys-tune':          { summary: 4, tab: 11, stock: 10 },
    'entware-care':      { summary: 3, tab: 4,  stock: 3 }
};
var SKELETON_STORE = 'ew-skeletons';

/** Numbers of fields seen last time: { 'geo-split:tab': 19, ... } */
function skeletonStore() {
    try { return JSON.parse(localStorage.getItem(SKELETON_STORE)) || {}; } catch (_) { return {}; }
}

function skeletonCount(id, mode) {
    return skeletonStore()[id + ':' + mode] || (SKELETON_COUNTS[id] || {})[mode] || 9;
}

/** Placeholders of the details of a card. On /custom/ one grid serves both the Summary and the tab. */
EW.skeletonHtml = function(id, stock) {
    var high = stock ? 0 : skeletonCount(id, 'summary');
    var all = stock ? skeletonCount(id, 'stock') : Math.max(high, skeletonCount(id, 'tab'));
    var html = '';
    for (var i = 0; i < all; i++) {
        html += '<div class="ew-detail-item" data-priority="' + (i < high ? 'high' : 'low') + '">' +
            '<div class="ew-skeleton ew-skeleton--short"></div>' +
            '<div class="ew-skeleton ew-skeleton--medium" style="margin-top:4px"></div></div>';
    }
    return html;
};

/** Remember how many fields a card has, for the placeholders of the next visit. */
EW.saveSkeletonCount = function(id, grid, stock) {
    if (!grid || grid.querySelector('.ew-skeleton')) return;   // no data yet
    var count = function(selector) { return grid.querySelectorAll(selector).length; };
    var store = skeletonStore(), was = JSON.stringify(store);
    if (stock) {
        store[id + ':stock'] = count('.ew-detail-item');
    } else {
        // As in layout.css: Packages is on the Summary tab and on the card of Entware Care
        store[id + ':summary'] = count('.ew-detail-item:not([data-priority="low"])');
        store[id + ':tab'] = count('.ew-detail-item:not(.ew-packages), .ew-packages--care');
    }
    try {
        if (JSON.stringify(store) !== was) localStorage.setItem(SKELETON_STORE, JSON.stringify(store));
    } catch (_) { /* private mode: defaults are used */ }
};

/**
 * Render rules_detail per-iface condensed breakdown into HTML.
 * Replaces the "Rules" detail item value with per-interface summary lines.
 * All OK: "br0: v4+v6 DNS/DoT" — one line per iface.
 * Failures: "br0: v4+v6 DNS/DoT (6/8)" + per-failure "✗ v4 udp DoT".
 * @param {Array} rulesDetail - data.rules_detail array from API
 * @param {string} html - current details HTML string
 * @returns {string} modified HTML with rules breakdown injected
 */
EW.renderRulesDetail = function(rulesDetail, html) {
    if (!rulesDetail || !rulesDetail.length) return html;

    var byIface = {}, order = [];
    for (var i = 0; i < rulesDetail.length; i++) {
        var r = rulesDetail[i];
        if (!byIface[r.iface]) { byIface[r.iface] = []; order.push(r.iface); }
        byIface[r.iface].push(r);
    }

    var lines = [];
    for (var g = 0; g < order.length; g++) {
        var iface = order[g];
        var rules = byIface[iface];
        var allOk = true, okCount = 0;
        var famSet = {}, portSet = {};
        for (var j = 0; j < rules.length; j++) {
            famSet[rules[j].family] = 1;
            portSet[rules[j].type === 'dot_block' ? 'DoT' : 'DNS'] = 1;
            if (rules[j].ok) { okCount++; } else { allOk = false; }
        }
        var fams = (famSet.v4 ? 'v4' : '') + (famSet.v4 && famSet.v6 ? '+' : '') + (famSet.v6 ? 'v6' : '');
        var ports = (portSet.DNS ? 'DNS' : '') + (portSet.DNS && portSet.DoT ? '/' : '') + (portSet.DoT ? 'DoT' : '');
        var line = EW.escapeHtml(iface) + ': ' + EW.escapeHtml(fams + ' ' + ports);
        if (!allOk) line += ' (' + okCount + '/' + rules.length + ')';
        lines.push(line);

        if (!allOk) {
            for (var k = 0; k < rules.length; k++) {
                if (!rules[k].ok) {
                    lines.push('\u00a0\u00a0<span class="ew-bool-icon ew-bool-icon--fail">\u2717</span> ' +
                        EW.escapeHtml(rules[k].family + ' ' + rules[k].proto + ' ' + (rules[k].type === 'dot_block' ? 'DoT' : 'DNS')));
                }
            }
        }
    }

    var breakdown = '<div class="ew-dns-line">' + lines.join('</div><div class="ew-dns-line">') + '</div>';
    var rp = html.indexOf('data-key="rules"');
    if (rp !== -1) {
        var vp = html.indexOf('ew-detail-value', rp);
        if (vp !== -1) {
            var endTag = html.indexOf('</div>', html.indexOf('>', vp) + 1);
            if (endTag !== -1) {
                html = html.substring(0, vp) + 'ew-detail-value">' + breakdown + html.substring(endTag);
            }
        }
    }
    return html;
};

/**
 * Render DNS test results into HTML.
 * Inserts a "DNS Tests" detail item before the "Cache" item, or appends at end.
 * Each test line: checkmark/cross icon + linked domain + arrow + result.
 * @param {Array} dnsTests - data.dns_tests array from API
 * @param {string} html - current details HTML string
 * @returns {string} modified HTML with DNS tests item inserted
 */
EW.renderDnsTests = function(dnsTests, html) {
    if (!dnsTests || !dnsTests.length) return html;

    var dnsLines = [];
    for (var i = 0; i < dnsTests.length; i++) {
        var t = dnsTests[i];
        var ok = t.result && t.result !== 'FAILED';
        var icon = ok ? '\u2713' : '\u2717';
        var cls = ok ? 'ew-bool-icon--ok' : 'ew-bool-icon--fail';
        dnsLines.push('<span class="ew-bool-icon ' + cls + '">' + icon + '</span> ' +
            '<a class="ew-dns-link" href="https://' + EW.escapeHtml(t.domain) + '" target="_blank" rel="noopener">' +
            EW.escapeHtml(t.domain) + '</a> \u2192 ' + EW.escapeHtml(ok ? t.result : EW.t('FAILED')));
    }

    var dnsItem = '<div class="ew-detail-item" data-priority="low">' +
        '<div class="ew-detail-label">' + EW.th('DNS Tests') + '</div>' +
        '<div class="ew-detail-value">' +
        '<div class="ew-dns-line">' + dnsLines.join('</div><div class="ew-dns-line">') + '</div>' +
        '</div></div>';

    // Insert before "Cache" item if present, otherwise append
    var cachePos = html.indexOf('data-key="cache"');
    if (cachePos !== -1) {
        var insertPos = html.lastIndexOf('<div class="ew-detail-item"', cachePos);
        if (insertPos !== -1) {
            html = html.substring(0, insertPos) + dnsItem + html.substring(insertPos);
        } else {
            html += dnsItem;
        }
    } else {
        html += dnsItem;
    }
    return html;
};

/**
 * Set structured details for a service card.
 * Uses EW.parseDetails() for parsing, wraps entries in list rows.
 * Calls EW.renderRulesDetail() and EW.renderDnsTests() for shared rendering.
 * @param {string} id - service id
 * @param {Object} data - full JSON response from API
 */
function setDetails(id, data) {
    var el = document.getElementById("details-" + id);
    if (!el) return;
    if (!data.details) { el.innerHTML = ""; return; }

    var entries = EW.parseDetails(data.details, { isRunning: data.running, serviceId: id, checks: data.checks });
    var html = "";
    var summaryKeys = SUMMARY_KEYS[id] || [];
    for (var i = 0; i < entries.length; i++) {
        var e = entries[i];
        if (e.isSpacer) { html += '<div class="ew-detail-item"></div>'; continue; }

        // Base rendering from shared
        var valHtml = EW.renderDetailValue(e, { dnsServerChecks: data.dns_server_checks });
        var valStyle = EW.detailValueStyle(e);

        // app.js-specific: priority for summary condensed mode
        var priority = (summaryKeys.indexOf(e.key) !== -1) ? 'high' : 'low';
        if (priority === 'high' && e.shortValue) {
            valHtml = '<span class="ew-val-short">' + EW.escapeHtml(e.shortValue) + '</span>' +
                '<span class="ew-val-full">' + valHtml + '</span>';
        }

        // app.js-specific: version badge link
        if (e.key === 'version') {
            valHtml = '<a class="ew-version-badge" href="https://github.com/0xkee/keenetic-entware-extras" target="_blank" rel="noopener" data-tooltip="' + EW.th('Open project page on GitHub') + '">' + EW.escapeHtml(e.value) + '</a>';
        }

        // Texts like "3 h ago, 5 packages" may break only after a comma
        if (id === 'entware-care' && !e.updateAction && e.key !== 'version') {
            valHtml = '<span class="ew-nowrap">' + valHtml.split(', ').join(',</span> <span class="ew-nowrap">') + '</span>';
        }
        var isNumericOnly = /^\d[\d,.]*[KMG]?[Bb]?$/.test(e.value.trim());
        var numClass = isNumericOnly ? ' ew-detail-value--numeric' : '';
        var updateBtn = EW.renderUpdateBtn(e);
        var dataAttr = e.freshnessKey ? ' data-freshness-key="' + e.freshnessKey + '"' : '';
        html += '<div class="ew-detail-item" data-key="' + EW.escapeHtml(e.key) + '" data-priority="' + priority + '">' +
            '<div class="ew-detail-label">' + EW.escapeHtml(e.label) + '</div>' +
            '<div class="ew-detail-value' + numClass + '"' + valStyle + dataAttr + '>' + valHtml + updateBtn + '</div></div>';
    }

    // Shared: rules_detail and dns_tests rendering
    html = EW.renderRulesDetail(data.rules_detail, html);
    html = EW.renderDnsTests(data.dns_tests, html);

    el.innerHTML = html;
    carePackagesField(id);
    EW.saveSkeletonCount(id, el);
}
