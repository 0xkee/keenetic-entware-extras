// inject.js — Keenetic NDMS WebUI sidebar + dashboard integration for Entware extras.
// Injected via nginx sub_filter into every proxied Keenetic page.
// Uses stock Keenetic DOM classes (dashboard-card, ndw-status, ndw-router-link).
// Reconciler model: nginx patches Angular bundle (set order + getTemplate);
// this script reconciles Angular-created rows by order index from __ewLastOrder.
// Dashboard card rendering delegated to inject-dashboard.js (EW._dash namespace).
(function() {
    'use strict';
    try {

    // ═══════════════════════════════════════════════════════════════════
    // §1. CONFIGURATION & STATE
    // ═══════════════════════════════════════════════════════════════════

    var __cfg = window.__ewConfig || {};

    var CUSTOM_ITEMS = [
        { id: 'dashboard',          label: 'Dashboard',    url: '/custom/' },
        { id: 'geo-split',          label: 'Geo Split',    url: '/custom/#geo-split' },
        { id: 'smartdns',           label: 'SmartDNS Geo-Config', url: '/custom/#smartdns' },
        { id: 'smartdns-redirect',  label: 'DNS Redirect', url: '/custom/#smartdns-redirect' },
        { id: 'sys-tune',           label: 'System Tune',  url: '/custom/#sys-tune' },
        { id: 'entware-care',       label: 'Entware Care', url: '/custom/#entware-care' },
        { id: 'webui',              label: 'WebUI',        url: '/custom/#webui' },
    ];

    var DASH_POLL_INTERVAL = (__cfg.pollInterval > 0) ? __cfg.pollInterval : 30000;

    var injected = false;
    var activeItem = null;
    var menuCountTimer = null;
    var MENU_COUNT_INTERVAL = 60000;
    var menuGroupOpen = false;        // Our group expanded while the stock menu itself is collapsed
    var ROUTE_POLL_INTERVAL = 2000;   // Route change detection interval (ms)
    var DRAG_SETTLE_DELAY = 300;      // Delay after drag to let CDK animation finish (ms)

    /** Ticker for live uptime/freshness counters — updates dashboard chip DOM. */
    var ticker = EW.createTicker(function(id, currentSeconds) {
        var row = document.getElementById('ew-dash-' + id);
        if (!row) return;
        var chip = row.querySelector('.ew-chip');
        if (!chip) return;
        if (!chip.classList.contains('ew-chip--running') && !chip.classList.contains('ew-chip--caution')) return;
        chip.innerHTML = '<span class="ew-chip__dot"></span> ' + EW._dash.upper(EW.th('Running')) + ' ' + EW.formatUptimeStock(currentSeconds);
    });

    /** Fast poller for geo-split during background updates. */
    var geoPoller = EW.createPoller(
        function() { EW._dash.fetchSingleServiceStatus('geo-split', true); },
        EW._dash.TOGGLE_FAST_POLL,
        function() {
            var card = document.querySelector('.ew-dash-card');
            if (card) {
                card.querySelectorAll('.ew-update-btn--spinning').forEach(function(btn) {
                    btn.classList.remove('ew-update-btn--spinning');
                    btn.disabled = false;
                });
            }
        }
    );

    /** Per-service toggle poller — fast-poll until state settles or timeout. */
    var togglePoller = EW.createTogglePoller({ interval: EW._dash.TOGGLE_FAST_POLL });

    // Initialize dashboard module with shared pollers and callbacks
    EW._dash.init({
        ticker: ticker,
        geoPoller: geoPoller,
        togglePoller: togglePoller,
        showInContent: showInContent
    });

    // ═══════════════════════════════════════════════════════════════════
    // §2. RECONCILER — Angular CDK row patching
    //     Finds ENTWARE_EXTRAS in __ewLastOrder, patches empty CDK row.
    // ═══════════════════════════════════════════════════════════════════
    var EW_KEY = 'ENTWARE_EXTRAS';
    var EW_ATTR = 'data-ew-key';

    var ewScheduled = false;
    var ewInDrag = false;

    /** Schedule deferred reconcile — 2x rAF ensures Angular render complete. */
    function ewScheduleReconcile(reason) {
        if (ewScheduled) return;
        ewScheduled = true;
        requestAnimationFrame(function() {
            requestAnimationFrame(function() {
                ewScheduled = false;
                ewReconcile(reason);
            });
        });
    }

    /** Filter out CDK drag previews/placeholders (transient clones). */
    function ewIsCdkNoise(el) {
        return el.classList.contains('cdk-drag-preview') ||
               el.classList.contains('cdk-drag-placeholder') ||
               !!el.closest('.cdk-drag-preview') ||
               !!el.closest('.cdk-drag-placeholder');
    }

    /** Find the dashboard drag panel root. */
    function ewFindPanelRoot() {
        return document.querySelector('ndw-drag-panel');
    }

    /** Get live Angular-created rows in a column, excluding CDK noise. */
    function ewGetColRows(col) {
        return [].slice.call(col.querySelectorAll(
            ':scope > .cdk-drag.ndw-drag-panel__row'
        )).filter(function(row) { return !ewIsCdkNoise(row); });
    }

    /**
     * Main reconcile — find ENTWARE_EXTRAS row by order index, patch it.
     * Source of truth: window.__ewLastOrder ONLY.
     * Never creates/moves CDK rows. Idempotent.
     */
    function ewReconcile(reason) {
        if (ewInDrag) {
            ewScheduleReconcile('drag-active');
            return;
        }

        var order = window.__ewLastOrder;
        if (!Array.isArray(order)) return;

        // Flatten order to find ENTWARE_EXTRAS
        var flat = [].concat.apply([], order);
        var entwareCount = 0;
        for (var i = 0; i < flat.length; i++) {
            if (flat[i] === EW_KEY) entwareCount++;
        }
        if (entwareCount !== 1) return;

        // Find column and index of ENTWARE_EXTRAS in order
        var entwareCol = -1, entwareIdx = -1;
        for (var ci = 0; ci < order.length; ci++) {
            var idx = order[ci].indexOf(EW_KEY);
            if (idx >= 0) {
                entwareCol = ci;
                entwareIdx = idx;
                break;
            }
        }
        if (entwareCol < 0) return;

        var root = ewFindPanelRoot();
        if (!root) return;

        // Find column containers
        var columns = root.querySelectorAll('.ndw-drag-panel__column');
        var col = columns[entwareCol];
        if (!col) return;

        // Get rows in this column (excluding CDK noise)
        var rows = ewGetColRows(col);

        if (rows.length <= entwareIdx) {
            ewScheduleReconcile('rows-not-ready');
            return;
        }

        // DOM consistency: row count must match order column length.
        // During CDK drag animation, DOM may have stale/transitional rows.
        if (rows.length !== order[entwareCol].length) {
            ewScheduleReconcile('dom-inconsistent');
            return;
        }

        var targetRow = rows[entwareIdx];

        // Remove stale ENTWARE marks from ALL rows across ALL columns
        var allMarked = root.querySelectorAll('[' + EW_ATTR + ']');
        for (var mi = 0; mi < allMarked.length; mi++) {
            if (allMarked[mi] !== targetRow) {
                ewUnpatchRow(allMarked[mi]);
            }
        }

        // ── Card visibility: respect cardStates toggle from Cards Position dialog.
        // Angular applies ndw-drag-panel__row--hidden when cardStates.ENTWARE_EXTRAS = false.
        // We must honour this — unpatch our content and stop polling.
        if (targetRow.classList.contains('ndw-drag-panel__row--hidden')) {
            if (targetRow.hasAttribute(EW_ATTR)) {
                ewUnpatchRow(targetRow);
            }
            EW._dash.stopPolling();
            return;
        }

        // Patch the target row
        var patched = ewPatchDashboardRow(targetRow);

        if (patched) {
            // Ensure dashboard polling is started
            if (!EW._dash.getDashboardInjected() && window.location.pathname === '/dashboard') {
                EW._dash.setDashboardInjected(true);
                EW.loadIfaceMap().then(function() {
                    EW._dash.fetchDashboardStatuses();
                });
                if (!EW._dash.getDashboardTimer()) {
                    EW._dash.setDashboardTimer(setInterval(EW._dash.fetchDashboardStatuses, DASH_POLL_INTERVAL));
                }
                ticker.start();
            }
        }
    }

    // ═══════════════════════════════════════════════════════════════════
    // §3. DASHBOARD CARD — DOM construction
    //     Creates/removes Entware card inside Angular CDK rows.
    // ═══════════════════════════════════════════════════════════════════

    /**
     * Remove our injected content from a CDK row.
     * With sub_filter #9 (null ngTemplateOutlet), the row is empty —
     * just remove our card DOM. Angular CDK wrapper stays untouched.
     */
    function ewUnpatchRow(row) {
        row.removeAttribute(EW_ATTR);
        row.classList.remove('ew-row');
        var card = row.querySelector('.ew-dash-card');
        if (card) card.remove();
    }

    /**
     * Patch an Angular-created EMPTY CDK row — create full card DOM inside.
     * Sub_filter #9 renders ngTemplateOutlet=null → inner div is empty.
     * We create the complete dashboard-card structure with header + content.
     * Does NOT create/move .cdk-drag elements. Idempotent.
     */
    function ewPatchDashboardRow(row) {
        if (!row || !row.isConnected) return false;

        // Mark the row
        row.setAttribute(EW_ATTR, 'entware-extras');
        row.classList.add('ew-row');

        // Already patched — nothing to do (idempotent)
        if (row.querySelector('.ew-dash-card') &&
            row.querySelector('#entware-dash-content')) return true;

        // Find Angular's inner div (ngTemplateOutlet container)
        var inner = row.querySelector(':scope > div');
        if (!inner) return false;

        // Create full card structure inside empty Angular container
        var card = document.createElement('div');
        card.className = 'dashboard-card ew-dash-card';

        // Header — stock Keenetic structure
        var header = document.createElement('div');
        header.className = 'dashboard-card__header';
        header.innerHTML =
            '<div class="dashboard-card__header-link" style="cursor:pointer">' +
                '<span class="text-card-heading" role="heading" aria-level="2">ENTWARE EXTRAS</span>' +
            '</div>' +
            '<div class="dashboard-card__header-buttons">' +
                '<ndw-svg-icon class="ndw-drag-handle dashboard-card__drag-icon">' +
                    '<svg class="ndw-svg-icon" style="width:20px;height:20px;fill:currentColor">' +
                        '<use href="/assets/sprite/sprite.svg#drag-and-drop"></use>' +
                    '</svg>' +
                '</ndw-svg-icon>' +
            '</div>';

        // Content area — populated by EW._dash.fetchDashboardStatuses()
        var content = document.createElement('div');
        content.className = 'dashboard-card__content';
        content.appendChild(EW._dash.buildEntwareDashboardContent());

        card.appendChild(header);
        card.appendChild(content);
        inner.appendChild(card);

        var headerLink = header.querySelector('.dashboard-card__header-link');
        if (headerLink) {
            headerLink.addEventListener('click', function(e) {
                e.preventDefault();
                showInContent({ id: 'dashboard', url: '/custom/' });
            });
        }

        // Event delegation for update buttons (geo-split refresh, cache flush)
        card.addEventListener('click', function(e) {
            var btn = e.target.closest('.ew-update-btn');
            if (!btn || btn.disabled) return;
            var actionUrl = btn.getAttribute('data-action');
            btn.classList.add('ew-update-btn--spinning');
            btn.disabled = true;
            fetch(actionUrl, { method: 'POST' })
                .then(function(r) { return r.json(); })
                .then(function() {
                    btn.classList.remove('ew-update-btn--spinning');
                    btn.disabled = false;
                    var _label = actionUrl.indexOf('flush') !== -1 ? '\u2713 ' + EW.t('Flushed') + ' ' : '\u2713 ' + EW.t('Updating\u2026') + ' ';
                    var _p = btn.parentNode;
                    if (_p) { for (var _n = _p.firstChild; _n; _n = _n.nextSibling) {
                        if (_n !== btn && (_n.nodeType === 3 || _n.nodeType === 1)) { _n.textContent = _label; break; }
                    }}
                    if (actionUrl.indexOf('geo-split') !== -1) {
                        geoPoller.start();
                    } else {
                        EW._dash.fetchDashboardStatuses();
                    }
                })
                .catch(function() {
                    btn.classList.remove('ew-update-btn--spinning');
                    btn.disabled = false;
                });
        });

        return true;
    }

    // ── Inject dashboard card CSS ────────────────────────────────────────────

    /**
     * Inject external CSS stylesheets for dashboard card layout (once).
     * Loads common.css (shared styles) and inject.css (stock page styles)
     * via <link> elements instead of inline <style>.
     */
    function injectDashStyles() {
        if (document.getElementById('entware-dash-styles')) return;
        var marker = document.createElement('meta');
        marker.id = 'entware-dash-styles';
        document.head.appendChild(marker);
        ['common.css', 'inject.css'].forEach(function(file) {
            var link = document.createElement('link');
            link.rel = 'stylesheet';
            link.href = '/custom/' + file;
            document.head.appendChild(link);
        });
    }

    // ═══════════════════════════════════════════════════════════════════
    // §4. SIDEBAR — menu section + iframe navigation
    //     Sidebar DOM, collapse state, history-driven iframe view.
    // ═══════════════════════════════════════════════════════════════════

    /**
     * Create the "Entware Extras" sidebar section DOM.
     * Uses stock Keenetic menu classes. Inline list-style:none because
     * stock CSS doesn't cascade to dynamically injected DOM nodes.
     * @returns {HTMLDivElement}
     */
    function buildSection() {
        var section = document.createElement('div');
        section.className = 'menu__group entware-menu-section';

        // Group header — stock classes: menu__header menu-subtitle.
        // Own icon (two layers: packages on top of the firmware), not the stock
        // gear: "Management" has it, and the collapsed menu shows only icons.
        var header = document.createElement('div');
        header.setAttribute('role', 'menuitem');
        header.tabIndex = 0;
        header.className = 'menu__header menu-subtitle';
        header.innerHTML =
            '<ndw-svg-icon class="menu-subtitle__icon">' +
                '<svg class="ndw-svg-icon" viewBox="0 0 24 24" style="width:100%;height:100%;fill:none;stroke:currentColor;stroke-width:2.4;stroke-linecap:round;stroke-linejoin:round;">' +
                    '<path d="M12 1.8L22.4 7.6 12 13.4 1.6 7.6zM1.6 15.4L12 21.2 22.4 15.4"></path>' +
                '</svg>' +
            '</ndw-svg-icon>' +
            '<div class="menu-subtitle__label">' +
                'Entware Extras' +
            '</div>';
        header.addEventListener('click', openMenuGroup);
        header.addEventListener('keydown', function(e) {
            if (e.key === 'Enter') openMenuGroup();
        });
        section.appendChild(header);

        // Items list — stock classes: menu__pages page-link
        var ul = document.createElement('ul');
        ul.setAttribute('role', 'menu');
        ul.className = 'menu__pages page-link';
        ul.style.listStyle = 'none';
        ul.style.margin = '0';
        ul.style.padding = '0';

        CUSTOM_ITEMS.forEach(function(item) {
            var li = document.createElement('li');
            li.className = 'page-link__list';

            var link = document.createElement('a');
            link.setAttribute('role', 'menuitem');
            link.className = 'page-link__link text-menu-item page-link__link--wrapped';
            link.tabIndex = 0;
            link.id = 'entware-item-' + item.id;
            link.href = 'javascript:void(0)';

            var span = document.createElement('span');
            span.className = 'page-link__label';
            span.textContent = EW.t(item.label);
            link.appendChild(span);

            link.addEventListener('click', function(e) {
                e.preventDefault();
                e.stopPropagation();
                showInContent(item);
                closeMenuAfterClick();
            });

            li.appendChild(link);
            ul.appendChild(li);
        });

        section.appendChild(ul);
        return section;
    }

    /** Red counts of available updates: each service has its own, the group icon has the total. */
    function syncCounts() {
        var data = EW.careStatus;
        if (!data) return;
        CUSTOM_ITEMS.forEach(function(item) {
            EW.setServiceCount(document.querySelector('#entware-item-' + item.id + ' .page-link__label'), data, item.id);
            EW.setServiceCount(document.querySelector('#ew-dash-' + item.id + ' .ew-dash-title'), data, item.id);
        });
        // Collapsed menu shows only the group icon (inject.css)
        EW.setServiceCount(document.querySelector('.entware-menu-section .menu-subtitle__icon'), data);
    }

    /**
     * New entware-care status, from any source: our own poll, the dashboard
     * card or the /custom/ page in the iframe (it calls window.parent.EW).
     */
    EW.onCareStatus = function(data) {
        EW.careStatus = data;
        syncCounts();
    };

    /** The menu is on every stock page, so this does not depend on the dashboard. */
    function fetchMenuCount() {
        if (document.hidden) return;
        fetch('/api/entware-care/status?fresh=1', { cache: 'no-store' })
            .then(function(r) { return r.json(); })
            .then(function(d) { if (d.status !== 'pending') EW.onCareStatus(d); })
            .catch(function() { /* keep the last count */ });
    }

    // ── Sidebar collapse state ───────────────────────────────────────────────

    /** Set class on element only when it differs (avoids MutationObserver loops). */
    function setClass(el, cls, on) {
        if (el && el.classList.contains(cls) !== !!on) el.classList.toggle(cls, !!on);
    }

    /**
     * Read stock menu state from the classes Angular renders.
     * expanded — whole menu open (toggle button / mobile burger)
     * groupOpen — menu collapsed, but one stock group is opened by click
     */
    function readMenuState(menu) {
        var expanded = !!menu.querySelector('.menu-toggle--expanded');
        return {
            expanded: expanded,
            groupOpen: !expanded && !!menu.querySelector('.menu__container--expanded'),
            narrow: !!menu.querySelector('.menu__group--narrow:not(.entware-menu-section)')
        };
    }

    /** Mirror stock menu state onto our section — same classes as stock groups. Idempotent. */
    function syncMenuSection() {
        var menu = document.querySelector('ndw-menu');
        if (!menu) return;
        setClass(menu, 'ew-page-active', activeItem);

        var section = menu.querySelector('.entware-menu-section');
        if (!section) return;
        var st = readMenuState(menu);
        if (st.expanded || st.groupOpen) menuGroupOpen = false;
        var open = st.expanded || menuGroupOpen;
        setClass(menu, 'ew-group-open', menuGroupOpen);

        setClass(section, 'menu__group--collapsed', !open);
        setClass(section, 'menu__group--narrow', st.narrow);

        var header = section.querySelector('.menu-subtitle');
        setClass(header, 'menu-subtitle--expanded', open);
        setClass(header, 'menu-subtitle--active', !open && activeItem);
        setClass(header, 'menu-subtitle--narrow', st.narrow);

        var label = section.querySelector('.menu-subtitle__label');
        var stockLabel = menu.querySelector('.menu__group:not(.entware-menu-section) .menu-subtitle__label');
        setClass(label, 'menu-subtitle__label--hidden', !open && !st.groupOpen);
        setClass(label, 'menu-subtitle__label--wrapped',
            stockLabel && stockLabel.classList.contains('menu-subtitle__label--wrapped'));

        section.querySelectorAll('.page-link__link').forEach(function(el) {
            setClass(el, 'page-link__link--active', el.id === 'entware-item-' + activeItem);
        });
    }

    /** Header click with collapsed menu: open our group (stock toggleGroupMenu behaviour). */
    function openMenuGroup() {
        var menu = document.querySelector('ndw-menu');
        if (!menu) return;
        var st = readMenuState(menu);
        if (st.expanded) return;
        // Only one group may be open: Escape is the stock way to close its group
        if (st.groupOpen) {
            document.body.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
        }
        // Defer: Angular re-renders the closed stock group first
        requestAnimationFrame(function() {
            menuGroupOpen = true;
            syncMenuSection();
        });
    }

    /** Page selected: close our group; on narrow screens also close the menu, as stock does. */
    function closeMenuAfterClick() {
        var menu = document.querySelector('ndw-menu');
        var st = menu && readMenuState(menu);
        menuGroupOpen = false;
        if (st && st.expanded && st.narrow) menu.querySelector('.menu-toggle').click();
        syncMenuSection();
    }

    // ── Custom page view (iframe) — driven by history.state ──────────────────
    //
    // history.state.__ew of the top window is the only source of truth: set →
    // custom page shown, absent → stock page. URL stays the stock one, so Angular
    // Router skips our entries (same-URL navigation) and preserves __ew when it
    // rewrites state on popstate. The iframe never adds history entries itself:
    // location.replace() here, EW.onEmbeddedTab() for tab clicks inside (app.js).

    /** @returns {object|null} CUSTOM_ITEMS entry for the current history entry */
    function currentItem() {
        var id = history.state && history.state.__ew;
        for (var i = 0; id && i < CUSTOM_ITEMS.length; i++) {
            if (CUSTOM_ITEMS[i].id === id) return CUSTOM_ITEMS[i];
        }
        return null;
    }

    /** @returns {Element|null} Stock layout content container */
    function findContent() {
        var menu = document.querySelector('ndw-menu');
        var content = null;
        if (menu && menu.parentElement) {
            content = menu.parentElement.querySelector('[class*="layout__content"]') ||
                      menu.nextElementSibling;
        }
        return content || document.querySelector('[class*="layout__content"]');
    }

    /**
     * Navigate to a custom page: push history entry, then render from it.
     * @param {{id: string, url: string}} item
     */
    function showInContent(item) {
        if (!findContent()) {
            window.open(item.url, '_blank');
            return;
        }
        var cur = currentItem();
        if (!cur || cur.id !== item.id) {
            history.pushState(Object.assign({}, history.state, { __ew: item.id }), '');
        }
        syncView();
    }

    /** Leave custom page for the stock page with the same URL (Angular won't navigate). */
    function leaveToStock() {
        var state = Object.assign({}, history.state);
        delete state.__ew;
        history.pushState(state, '');
        syncView();
    }

    /** Make the DOM match the current history entry. Idempotent, called on any change. */
    function syncView() {
        var item = currentItem();
        var iframe = document.getElementById('entware-iframe');
        if (!item) {
            if (iframe || activeItem) removeIframe();
        } else {
            var content = findContent();
            if (!content) return;   // layout not rendered yet — observer will call again
            if (!iframe) {
                iframe = document.createElement('iframe');
                iframe.id = 'entware-iframe';
                iframe.style.cssText = 'width:100%;height:100%;border:none;min-height:calc(100vh - 64px);background:var(--dashboard-background, #1b2434);display:block;';
                // Send stock CSS URL to iframe for theme resilience
                iframe.onload = function() { sendCSSUrlToIframe(iframe); };
                iframe.src = item.url;   // before append: initial load adds no history entry
                content.appendChild(iframe);
            } else if (activeItem !== item.id) {
                var hash = item.url.split('#')[1] || '';
                var win = iframe.contentWindow;
                if (win.location.hash.replace('#', '') !== hash) {
                    // '#all' keeps it a fragment navigation (no iframe reload)
                    win.location.replace('/custom/#' + (hash || 'all'));
                }
            }
            for (var i = 0; i < content.children.length; i++) {
                var child = content.children[i];
                if (child !== iframe && !('entwareHidden' in child.dataset)) {
                    child.dataset.entwareHidden = child.style.display;
                    child.style.display = 'none';
                }
            }
            activeItem = item.id;
        }
        syncMenuSection();
    }

    /** Tab clicked inside the embedded page (called from app.js). */
    EW.onEmbeddedTab = function(tabId) {
        var id = (tabId === 'all') ? 'dashboard' : tabId;
        for (var i = 0; i < CUSTOM_ITEMS.length; i++) {
            if (CUSTOM_ITEMS[i].id === id) showInContent(CUSTOM_ITEMS[i]);
        }
    };

    // ── CSS URL resilience ───────────────────────────────────────────────────

    /** @returns {string|null} Current stock styles-*.css URL */
    function getStockCSSUrl() {
        var link = document.querySelector('link[rel="stylesheet"][href*="styles-"]');
        return link ? link.href : null;
    }

    /**
     * Send stock CSS URL to iframe via postMessage.
     * @param {HTMLIFrameElement} iframe
     */
    function sendCSSUrlToIframe(iframe) {
        var url = getStockCSSUrl();
        if (url && iframe.contentWindow) {
            try {
                iframe.contentWindow.postMessage({ type: 'keenetic-css-url', url: url }, '*');
            } catch (_) { /* cross-origin */ }
        }
    }

    // ── Remove iframe ────────────────────────────────────────────────────────

    /** Remove the custom iframe and restore stock content hidden by syncView(). */
    function removeIframe() {
        activeItem = null;
        var iframe = document.getElementById('entware-iframe');
        if (iframe) {
            var content = iframe.parentElement;
            iframe.remove();
            // Restore Angular children that were hidden by syncView()
            if (content) {
                for (var i = 0; i < content.children.length; i++) {
                    var child = content.children[i];
                    if ('entwareHidden' in child.dataset) {
                        child.style.display = child.dataset.entwareHidden || '';
                        delete child.dataset.entwareHidden;
                    }
                }
            }
        }
    }

    // ── Stock navigation to the page under our iframe ────────────────────────
    //
    // Angular ignores navigation to the page it already shows, so no history entry
    // appears and we must leave ourselves. Navigation to other pages needs nothing:
    // Angular pushes an entry without __ew and syncView() follows.

    /** Router pages found by header search (knowledge base results open a new tab). */
    var SEARCH_RESULT = '.search-results-block:not(.search-results-knowledge-block) .search-results-block__item';
    var SAME_PAGE_CHECK_DELAY = 200;  // Time for Angular to start a real navigation (ms)

    /** Did the click hit a stock link to the page Angular currently shows? */
    function isLinkToCurrentPage(e) {
        var path = location.pathname;
        // Router logo: goToDashboard() by click handler, no href
        if (e.target.closest('.header__wrapper')) return path === '/dashboard';

        var link = e.target.closest('a[href]');
        if (!link || link.target === '_blank' || link.origin !== location.origin ||
            e.ctrlKey || e.metaKey || e.shiftKey) return false;
        return link.pathname === path;
    }

    /**
     * Menu item of the current page when its URL is nested (/wired →
     * /wired/GigabitEthernet1). Stock onMenuItemClick() cancels such clicks on all
     * pages except Segments, where Angular does navigate.
     */
    function isMenuLinkToParentPage(e) {
        var link = e.target.closest('ndw-menu a[href]');
        return !!link && !e.ctrlKey && !e.metaKey && !e.shiftKey &&
            location.pathname.indexOf(link.pathname + '/') === 0;
    }

    /**
     * Stock pages redirect to a nested URL after their data loads (/wired →
     * /wired/GigabitEthernet1) by replacing the current entry. If our page was opened
     * meanwhile, keep __ew — otherwise the late redirect closes it.
     * Replacing with an unrelated URL (e.g. /login) still drops it.
     */
    function keepViewOnRedirect() {
        var replaceState = history.replaceState;
        history.replaceState = function(state, title, url) {
            try {
                var ew = history.state && history.state.__ew;
                if (ew && !(state && state.__ew)) {
                    var path = url ? new URL(url, document.baseURI).pathname : location.pathname;
                    if (path === location.pathname || path.indexOf(location.pathname + '/') === 0) {
                        state = Object.assign({}, state, { __ew: ew });
                    }
                }
            } catch (_) { /* never break stock navigation */ }
            return replaceState.call(history, state, title, url);
        };
    }

    /** Leave unless Angular has navigated by itself (target URL is not known upfront). */
    function leaveIfNotNavigated() {
        var path = location.pathname;
        setTimeout(function() {
            if (activeItem && location.pathname === path) leaveToStock();
        }, SAME_PAGE_CHECK_DELAY);
    }

    // ── View / menu listeners ────────────────────────────────────────────────

    var navigationReady = false;

    /** Set up history and click listeners (once — tryInject() may run repeatedly). */
    function setupNavigation() {
        if (navigationReady) return;
        navigationReady = true;

        keepViewOnRedirect();
        window.addEventListener('popstate', syncView);

        document.addEventListener('click', function(e) {
            if (e.target.closest('.entware-menu-section')) return;
            if (menuGroupOpen) {
                menuGroupOpen = false;
                syncMenuSection();
            }
            if (!activeItem) return;
            if (isLinkToCurrentPage(e)) leaveToStock();
            else if (isMenuLinkToParentPage(e) || e.target.closest(SEARCH_RESULT)) leaveIfNotNavigated();
        }, true);

        document.addEventListener('keydown', function(e) {
            // Enter in header search opens the highlighted result
            if (e.key === 'Enter' && activeItem && e.target.closest('.header__search-field') &&
                document.querySelector(SEARCH_RESULT + '.search-results-block__item--highlighted')) {
                leaveIfNotNavigated();
            }
            if (e.key === 'Escape' && menuGroupOpen) {
                menuGroupOpen = false;
                syncMenuSection();
            }
        }, true);

        syncView();   // page reload on a custom page: history.state survives
    }

    // ═══════════════════════════════════════════════════════════════════
    // §5. BOOTSTRAP — sidebar injection + tryInject
    // ═══════════════════════════════════════════════════════════════════

    /**
     * Try injecting sidebar section into ndw-menu.
     * @returns {boolean} true if injected
     */
    function tryInject() {
        if (injected) return true;
        // Config guard: skip sidebar injection when disabled
        if (!__cfg.injectSidebar) {
            injected = true;
            injectDashStyles();
            setupNavigation(); // Always needed: showInContent() is reachable via dashboard card click
            ewScheduleReconcile('no-sidebar');
            return true;
        }
        var container = document.querySelector('ndw-menu .menu__contents');
        if (!container) return false;
        // DOM-level dedupe: section already present (Angular kept it)
        if (container.querySelector('.entware-menu-section')) {
            injected = true;
            return true;
        }
        container.appendChild(buildSection());
        injected = true;
        syncCounts();
        if (!menuCountTimer) {
            fetchMenuCount();
            menuCountTimer = setInterval(fetchMenuCount, MENU_COUNT_INTERVAL);
            document.addEventListener('visibilitychange', fetchMenuCount);
        }
        injectDashStyles();
        setupNavigation();
        syncMenuSection();
        ewScheduleReconcile('after-sidebar');
        return true;
    }

    // ═══════════════════════════════════════════════════════════════════
    // §6. EVENT HANDLERS & INITIALIZATION
    //     Drag lifecycle, MutationObserver, route change watcher.
    // ═══════════════════════════════════════════════════════════════════
    document.addEventListener('pointerdown', function(e) {
        try {
        if (e.target.closest('.cdk-drag.ndw-drag-panel__row')) {
            ewInDrag = true;
        }
        } catch (_) {}
    }, true);

    document.addEventListener('pointerup', function() {
        try {
        if (ewInDrag) {
            ewInDrag = false;
            // Delay reconcile to let CDK drop animation finish (~250ms).
            // Immediate reconcile would find stale/transitional DOM.
            setTimeout(function() {
                ewScheduleReconcile('pointerup-delayed');
            }, DRAG_SETTLE_DELAY);
        }
        } catch (_) {}
    }, true);

    document.addEventListener('drop', function() {
        try {
        ewInDrag = false;
        ewScheduleReconcile('drop');
        } catch (_) {}
    }, true);

    // ── Single MutationObserver — sidebar + reconcile ─────────────────
    var observer = new MutationObserver(function() {
        try {
        // Sidebar re-injection (only when enabled)
        if (__cfg.injectSidebar) {
            if (!document.querySelector('.entware-menu-section')) {
                injected = false;
            }
        }
        if (!injected) {
            tryInject();
        }
        // Follow Angular: route changes, menu collapse/expand
        if (navigationReady) syncView();
        // Dashboard reconcile (coalesced via ewScheduled flag)
        ewScheduleReconcile('mutation');
        } catch (_) {}
    });
    observer.observe(document.documentElement, {
        childList: true, subtree: true,
        attributes: true, attributeFilter: ['class']
    });

    // ── Language ─────────────────────────────────────────────────────
    // Changed in the stock UI without a page reload: build our menu and card
    // again. The page in the iframe reloads itself (i18n.js, storage event).
    EW_I18N.onChange(function() {
        var section = document.querySelector('.entware-menu-section');
        if (section) section.remove();
        injected = false;
        tryInject();
        EW._dash.stopPolling();
        document.querySelectorAll('[' + EW_ATTR + ']').forEach(ewUnpatchRow);
        ewScheduleReconcile('language');
    });

    // ── Route change watcher ─────────────────────────────────────────
    var lastPath = window.location.pathname;
    setInterval(function() {
        var currentPath = window.location.pathname;

        // Came from /custom/ to sign in
        EW.returnAfterSignIn();

        // Re-inject sidebar if Angular removed it (only when enabled)
        if (__cfg.injectSidebar && !document.querySelector('.entware-menu-section')) {
            injected = false;
            tryInject();
        }

        // Safety net: history changed without DOM mutations
        if (navigationReady) syncView();

        // Reset dashboard state on route change
        if (currentPath !== lastPath) {
            lastPath = currentPath;
            EW._dash.stopPolling();
            // Clear our markers — let Angular manage its own rows
            var marked = document.querySelectorAll('[' + EW_ATTR + ']');
            for (var i = 0; i < marked.length; i++) {
                ewUnpatchRow(marked[i]);
            }
            // Trigger reconcile for new route
            if (currentPath === '/dashboard') {
                ewScheduleReconcile('route-change');
            }
        }
    }, ROUTE_POLL_INTERVAL);

    } catch (e) {
        // Error boundary: never break stock Keenetic UI
        console.error('[Entware Extras] inject.js failed:', e);
    }
})();
