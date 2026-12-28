// entware-care.js — "Entware Care" tab: available updates, update progress,
// rollback result, health checks and log. A front end for the entware-care CLI.
// Depends on: shared.js (EW), app.js (fetchStatus) at call time.
"use strict";

// Messages of the router (jobs, health, log) come as English text and are shown as they are.

var CARE_ID = 'entware-care';
var CARE_API = '/api/entware-care/';
var CARE_BACK = 'downgrade';    // target of the return to stable versions: all, or followed by package names
var CARE_FAST_POLL = 2000;      // while a job is running
var CARE_RECONNECT_MAX = 180000; // longer silence during a job = real failure

/** Steps of an update job, in order (job.step from status.sh). */
var CARE_STEPS = [
    { id: 'prepare', label: 'Prepare' },
    { id: 'download', label: 'Download' },
    { id: 'install', label: 'Install' },
    { id: 'verify', label: 'Verify' }
];

var _care = {
    data: null,         // last status response
    confirm: null,      // waiting for confirmation: "group:<id>", "card:<service>" or "back:<packages>"
    notice: null,       // short message: { place, kind, title, text }
    noticeTimer: null,
    // Requested, not in the status yet: target ('' = check) -> true while the
    // request is on its way, false when the router has taken it
    sent: {},
    groupOf: {},        // package -> group id, remembered after the update
    lostSince: 0,       // status requests fail since (ms), 0 = connected
    noCare: false,      // the server answers, but its older version has no Entware Care
    logOpen: false,
    logText: '',
    cfg: null           // open settings review: { file, changes, picked, error, busy }
};

var carePoller = EW.createPoller(function() {
    fetchStatus(CARE_API + 'status?fresh=1', CARE_ID, true);
}, CARE_FAST_POLL);

function careJobRunning() {
    return !!(_care.data && _care.data.job && _care.data.job.state === 'running');
}

/**
 * Status request failed. During a job this is expected: updating nginx or
 * webui restarts the server that answers us.
 * @param {boolean} [noCare] - the server works, but does not know Entware Care:
 *   it was returned to an older version
 * @returns {boolean} true = handled here, keep the card as is
 */
function careConnectionLost(noCare) {
    if (!careJobRunning()) return false;
    _care.noCare = !!noCare;
    if (!_care.lostSince) _care.lostSince = Date.now();
    var waiting = _care.noCare || Date.now() - _care.lostSince < CARE_RECONNECT_MAX;
    renderCare();
    return waiting;
}

/** Counts on the tabs: red = updates, gray = newer than in Stable. */
function careShowCounts(data) {
    EW.SERVICE_APIS.forEach(function(svc) {
        EW.setServiceCount(document.querySelector('#tab-' + svc.id + ' .ndw-tabs__tab__label'), data, svc.id);
    });
}

/** New status data arrived. */
function careApplyData(data) {
    var before = careJobRunning() ? _care.data.job.target || 'check' : '';
    _care.data = data;
    _care.lostSince = 0;
    _care.noCare = false;
    if (!data.job) data.job = {};
    (data.groups || []).forEach(function(g) {
        g.packages.forEach(function(p) { _care.groupOf[p.name] = g.id; });
    });
    careShowCounts(data);
    try {
        // Embedded in the stock UI: update the count in its menu too
        if (window.parent !== window && window.parent.EW && window.parent.EW.onCareStatus) window.parent.EW.onCareStatus(data);
    } catch (_) { /* cross-origin parent */ }

    // The router writes a job down before it answers, so this status has it
    Object.keys(_care.sent).forEach(function(t) { if (!_care.sent[t]) delete _care.sent[t]; });
    var now = careJobRunning() ? data.job.target || 'check' : '';
    if (now || (data.queue || []).length || Object.keys(_care.sent).length) carePoller.start();
    else carePoller.stop();

    if (_care.logOpen && (now || before)) careFetchLog();
    if (before && before !== 'check' && before !== now) {
        // An update has ended: new versions and uptimes on the other cards
        EW.SERVICE_APIS.forEach(function(svc) {
            if (svc.id !== CARE_ID) fetchStatus(svc.api + '?fresh=1', svc.id, true);
        });
    }
    renderCare();
}

function careFetchLog() {
    EW.apiFetch(CARE_API + 'log', { cache: 'no-store' })
        .then(function(r) { return r.json(); })
        .then(function(d) {
            _care.logText = d.output || EW.t('The log is empty.');
            renderCare();
        })
        .catch(function() { /* server restarting: keep the text we have */ });
}

/** @returns {Promise} rejected with a message for the user */
function carePost(action, body) {
    var opts = { method: 'POST' };
    if (body) {
        opts.headers = { 'Content-Type': 'application/json' };
        opts.body = JSON.stringify(body);
    }
    return EW.apiFetch(CARE_API + action, opts).then(function(r) {
        if (r.status === 401) throw new Error(EW.t('Session expired. Sign in to the router and try again.'));
        return r.json();
    }).then(function(d) {
        if (!d.ok) throw new Error(d.output || d.error || EW.t('The router refused the request.'));
        return d;
    });
}

function careCheck() {
    _care.sent[''] = true;
    renderCare();
    carePost('check').then(function() { _care.sent[''] = false; carePoller.start(); }).catch(function(err) {
        delete _care.sent[''];
        // Another job is running: not an error, its progress is shown
        if (/another job is running/i.test(err.message)) carePoller.start();
        else careNotice('', 'error', EW.t('Could not start'), err.message);
    });
}

/** Start an update. During another one it waits for its turn on the router. */
function careUpdate(place) {
    var id = place.substring(place.indexOf(':') + 1);
    var target = place.indexOf('card:') === 0
        ? EW.updatesFor(_care.data, id).map(function(p) { return p.name; }).join(' ') : id;
    _care.confirm = null;
    if (!target) return;
    var back = place.indexOf('back:') === 0 ? target : '';
    if (target === CARE_BACK) place = 'group:kee';   // its messages are shown there
    if (back) {
        var owner = EW.packageOwner(back.split(' ')[0]);
        place = owner === CARE_ID ? 'group:kee' : 'card:' + owner;
        target = CARE_BACK + ' ' + back;
    }
    if (_care.notice && _care.notice.place === place) careNotice();
    _care.sent[target] = true;
    renderCare();
    (_careIsBack(target) ? carePost(CARE_BACK, back ? { target: back } : null) : carePost('update', { target: target })).then(function() { _care.sent[target] = false; carePoller.start(); }).catch(function(err) {
        delete _care.sent[target];
        careNotice(place, 'error', EW.t('Could not start'), err.message);
    });
}

/** Hide the result of an update or cancel the one that waits. */
function careDismiss(target) {
    var other = function(t) { return t !== target; };
    _care.data.queue = (_care.data.queue || []).filter(other);
    _care.data.results = (_care.data.results || []).filter(function(res) { return other(res.target); });
    renderCare();
    carePost('dismiss', { target: target }).catch(function() { /* the next status shows it again */ })
        .then(function() { fetchStatus(CARE_API + 'status?fresh=1', CARE_ID, true); });
}

// ── Rendering ────────────────────────────────────────────────────────────────

function _careBtn(action, label, opts) {
    opts = opts || {};
    return '<button class="ndw-button ndw-button--toggle ndw-button--small' +
        (opts.primary ? ' ndw-button--toggle-enabled' : '') + '" data-care="' + action + '"' +
        (opts.disabled ? ' disabled' : '') + '>' + EW.escapeHtml(label) + '</button>';
}

var CARE_SPINNER = '<span class="ew-care-spinner"></span>';

/**
 * @param {Object} [opts] - extra: HTML below the text, spin: spinner before
 *   the title, close: action of the close button (none = cannot be closed)
 */
function _careBanner(kind, title, text, opts) {
    opts = opts || {};
    return '<div class="ew-care-banner ew-care-banner--' + kind + '">' +
        (opts.close ? '<button class="ew-care-banner__close" data-care="' + opts.close + '" aria-label="' + EW.th('Close') + '">\u2715</button>' : '') +
        '<div class="ew-care-banner__title">' + (opts.spin ? CARE_SPINNER : '') + EW.escapeHtml(title) + '</div>' +
        (text ? '<div>' + EW.escapeHtml(text) + '</div>' : '') + (opts.extra || '') + '</div>';
}

/**
 * Short message: goes away by itself or with its close button.
 * @param {string} [place] - where to show it, '' = top of the Entware Care card
 */
function careNotice(place, kind, title, text) {
    clearTimeout(_care.noticeTimer);
    _care.notice = title ? { place: place, kind: kind, title: title, text: text } : null;
    if (title) _care.noticeTimer = setTimeout(function() { careNotice(); }, kind === 'error' ? 15000 : 8000);
    renderCare();
}

function _careNoticeBanner(place) {
    var n = _care.notice;
    return n && n.place === place ? _careBanner(n.kind, n.title, n.text, { close: 'close-notice' }) : '';
}

function _careProgress(job) {
    var current = 0, i;   // "check" is a part of Prepare
    for (i = 0; i < CARE_STEPS.length; i++) {
        if (CARE_STEPS[i].id === job.step) current = i;
    }
    var html = '<ol class="ew-care-steps">';
    for (i = 0; i < CARE_STEPS.length; i++) {
        var cls = i < current ? 'done' : (i === current ? 'active' : 'todo');
        html += '<li class="ew-care-step ew-care-step--' + cls + '">' +
            '<span class="ew-care-step__icon" aria-hidden="true">' +
            (cls === 'done' ? '\u2713' : (cls === 'active' ? CARE_SPINNER : '')) + '</span>' + EW.th(CARE_STEPS[i].label) + '</li>';
    }
    return html + '</ol>';
}

/** Progress of the running job. */
function _careJobBanner(job) {
    if (_care.noCare) {
        return _careBanner('busy', EW.t('An older WebUI is running'), EW.t('It has no Entware Care page. Reload the page to see the older version. If something stops working, the previous version comes back automatically.'));
    }
    if (_care.lostSince) {
        return Date.now() - _care.lostSince < CARE_RECONNECT_MAX
            ? _careBanner('busy', EW.t('WebUI is restarting\u2026'), EW.t('This is part of the update. The page will reconnect automatically.'), { spin: true })
            : _careBanner('error', EW.t('WebUI is not responding'), EW.t('If the update did not work, the router will restore the previous versions automatically. Reload this page in a few minutes.'));
    }
    if (!job.target && job.step === 'check') return _careBanner('busy', EW.t('Checking for updates\u2026'), '', { spin: true });
    if (job.step === 'rollback') return _careBanner('caution', EW.t('Restoring previous versions\u2026'), job.message, { spin: true });
    var packages = _careNames(job.target);
    if (_careIsBack(job.target)) return _careBanner('busy', packages ? EW.t('Returning to stable versions: {names}\u2026', { names: packages }) : EW.t('Returning to stable versions\u2026'), '', { extra: _careProgress(job) });
    return _careBanner('busy', packages ? EW.t('Updating {names}\u2026', { names: packages }) : EW.t('Updating\u2026'), '', { extra: _careProgress(job) });
}

/** Result of an update. Stays until closed or solved: an update may fail at night. */
function _careResultBanner(res) {
    var names = _careNames(res.target), back = _careIsBack(res.target);
    if (names) names = ': ' + names;
    var opts = res.closable ? { close: 'dismiss:' + res.target } : {};
    if (res.state === 'rolled_back') return _careBanner('caution', (back ? EW.t('Return to stable failed') : EW.t('Update failed')) + names, res.message, opts);
    if (res.state === 'not_started') return _careBanner('caution', (back ? EW.t('Not returned to stable') : EW.t('Not updated')) + names, res.message, opts);
    if (res.state === 'failed') return _careBanner('error', EW.t('Needs your attention') + names, res.message, opts);
    return '';
}

function _careIsGroup(target) {
    return target === 'kee' || target === 'entware' || target === 'core' || target === CARE_BACK;
}

/** Is it a return to stable versions, not an update? */
function _careIsBack(target) {
    return !!target && target.split(' ')[0] === CARE_BACK;
}

/** Package names of a target, "a, b". Empty for a group. */
function _careNames(target) {
    if (!target || _careIsGroup(target)) return '';
    return target.split(' ').slice(_careIsBack(target) ? 1 : 0).join(', ');
}

/**
 * Does an update belong to this place? A target is a group or package names.
 * A group also shows the updates of its single packages, and a card shows the
 * update of the whole group while its own packages are waiting in it.
 */
function _careIsHere(place, target) {
    if (!target) return false;
    var id = place.substring(place.indexOf(':') + 1), first = _careNames(target).split(', ')[0];
    if (place.indexOf('group:') === 0) {
        return target === id || (target === CARE_BACK && id === 'kee') || (!_careIsGroup(target) && (_care.groupOf[first] || 'kee') === id);
    }
    if (target === CARE_BACK) return EW.aheadFor(_care.data, id).some(function(p) { return p.action === 'back'; });
    return _careIsGroup(target) ? target === 'kee' && EW.updatesFor(_care.data, id).length > 0
        : EW.packageOwner(first) === id;
}

/**
 * Everything that happens to the updates of one place.
 * @returns {{html: string, own: boolean}} own - the place itself is being
 *   updated or waits: no Update button
 */
function _carePlace(place) {
    var data = _care.data, html = '', own = false;
    var isCard = place.indexOf('card:') === 0, id = place.substring(place.indexOf(':') + 1);
    var here = function(t) { return _careIsHere(place, t); };
    var mine = function(t) { if (isCard || t === id || t === CARE_BACK) own = true; };

    if (careJobRunning() && here(data.job.target)) {
        html += _careJobBanner(data.job);
        mine(data.job.target);
    }
    (data.queue || []).filter(here).forEach(function(t) {
        if (careJobRunning() && data.job.target === t) return;
        mine(t);
        html += _careBanner('wait', EW.t('Waiting') + (_careIsGroup(t) ? '' : ': ' + _careNames(t)),
            EW.t('Starts after the current update.'), { close: 'dismiss:' + t });
    });
    Object.keys(_care.sent).filter(here).forEach(function(t) {
        mine(t);
        html += _careBanner('busy', EW.t('Starting\u2026'), '', { spin: true });
    });
    (data.results || []).forEach(function(res) {
        // Failures of the whole group are shown once, in the group
        if (here(res.target) && !(isCard && _careIsGroup(res.target)) && !(own && res.target === data.job.target)) html += _careResultBanner(res);
    });
    return { html: html + _careNoticeBanner(place), own: own };
}

/** Button label with the number of packages, if there are several. */
function _careCount(label, pkgs) {
    return label + (pkgs.length > 1 ? ' (' + pkgs.length + ')' : '');
}

/** Our packages that do not touch the traffic. Entware packages may (smartdns, curl, libraries). */
var CARE_QUIET = ['webui', 'net-check', 'sys-tune', 'entware-care', 'keenetic-entware-extras', 'aggregate6'];

/** What the user will notice while these packages are being replaced. */
function _careImpact(pkgs) {
    var names = pkgs.map(function(p) { return p.name; });
    if (names.some(function(n) { return CARE_QUIET.indexOf(n) === -1; })) return EW.t('Internet and DNS may drop for a minute.') + ' ';
    return names.indexOf('webui') !== -1 ? EW.t('This page will be unavailable for a moment, internet and DNS keep working.') + ' ' : '';
}

/** Question before an update. */
function _careConfirm(place, pkgs, warning) {
    return '<div class="ew-care-confirm"><div>' + EW.escapeHtml(warning ||
        _careImpact(pkgs) + EW.t('If something stops working, the previous versions are restored automatically.')) + '</div>' +
        '<div class="ew-care-actions">' + _careBtn('update:' + place, _careCount(EW.t('Update now'), pkgs), { primary: true }) +
        _careBtn('cancel', EW.t('Cancel')) + '</div></div>';
}

/**
 * One field for the Summary tab and the Entware Care card: how many packages can be updated, returned to
 * Stable, or have to stay. Entware Care counts all packages, the others their own.
 */
function _careSummary(id) {
    var pkgs = EW.updatesFor(_care.data, id), ahead = EW.aheadFor(_care.data, id);
    var names = _careReturning(ahead);
    var stays = function(p) { return _careStays(p, names); };
    var back = ahead.filter(function(p) { return !stays(p); }), kept = ahead.filter(stays);
    var parts = [], tip = [];
    if (pkgs.length) {
        parts.push(EW.escapeHtml(EW.tn(pkgs.length, '{n} update', '{n} updates')));
        tip.push(EW.t('Updates:'));
        pkgs.slice(0, 5).forEach(function(p) { tip.push(p.name + ' ' + p.from + ' \u2192 ' + p.to); });
        if (pkgs.length > 5) tip.push(EW.t('and {n} more', { n: pkgs.length - 5 }));
    }
    if (back.length) {
        parts.push(EW.escapeHtml(EW.tn(back.length, '{n} downgrade', '{n} downgrades')));
        tip.push(EW.t('Newer than in Stable, can return:'));
        back.forEach(function(p) { tip.push(p.name + ' ' + p.installed + ' \u2192 ' + p.stable); });
    }
    if (kept.length) {
        parts.push(EW.escapeHtml(EW.tn(kept.length, '{n} skipped', '{n} skipped')));
        tip.push(EW.t('Newer than in Stable, stay as they are:'));
        kept.forEach(function(p) { tip.push(p.name + ' ' + p.installed + ': ' + stays(p)); });
    }
    if (!parts.length) return '';
    return '<div class="ew-detail-label">' + EW.th('Packages') + '</div><div class="ew-detail-value">' +
        '<span data-ew-tip="' + EW.escapeHtml(tip.join('\n')) + '"><span class="ew-nowrap">' + parts.join(',</span> <span class="ew-nowrap">') + '</span></span></div>';
}

/** Put this field after the details of a card, before its version. They are drawn anew on every status. */
function carePackagesField(id) {
    var grid = document.getElementById('details-' + id);
    if (!grid || !_care.data) return;
    var html = _careSummary(id), item = grid.querySelector('.ew-packages');
    if (!html) {
        if (item) item.remove();
        return;
    }
    if (!item) {
        item = document.createElement('div');
        item.className = 'ew-detail-item ew-packages' + (id === CARE_ID ? ' ew-packages--care' : '');
        var version = grid.querySelector('.ew-version-badge');
        grid.insertBefore(item, version ? version.closest('.ew-detail-item') : null);
    }
    if (item._html === html) return;
    item._html = html;
    item.innerHTML = html;
}

/** Update block on the card of a service: versions and button, then progress and result. */
function _careServiceNote(id) {
    var place = 'card:' + id, pkgs = EW.updatesFor(_care.data, id), now = _carePlace(place);
    if (now.own) return now.html;
    var ahead = _careServiceAhead(id);
    if (!pkgs.length && !ahead) return now.html;
    var open = now.html + '<div class="ew-update-note__full">';
    if (!pkgs.length) return open + ahead + '</div>';
    var html = '<div class="ew-update-note__row"><span>' + EW.th('Update available:') + ' ' + pkgs.map(function(p) {
        return EW.escapeHtml(p.name + ' ' + p.from + ' \u2192 ' + p.to);
    }).join(', ') + '</span>';
    if (_care.confirm === place) html += '</div>' + _careConfirm(place, pkgs);
    else html += _careBtn('ask:' + place, _careCount(EW.t('Update'), pkgs), { primary: true }) + '</div>';
    return open + html + ahead + '</div>';
}

/** Names of the packages that would return to Stable together. */
function _careReturning(list) {
    return list.filter(function(p) { return p.action === 'back'; }).map(function(p) { return p.name; });
}

/** Why a package cannot return to Stable without the others. Empty: it can. */
function _careStays(p, together) {
    if (!p.stable) return EW.t('Not in Stable yet');
    var users = (p.needed_by || '').split(', ').filter(function(n) { return n && together.indexOf(n) === -1; });
    if (users.length) return EW.t('Cannot return: needed by {names}', { names: users.join(', ') });
    return p.action === 'back' ? '' : EW.t('Cannot return: pinned or needed by other packages');
}

/** The same card, packages that are newer than in Stable: versions and the way back. */
function _careServiceAhead(id) {
    var list = EW.aheadFor(_care.data, id);
    if (!list.length) return '';
    var names = _careReturning(list);
    // entware-care before 0.5.0 has no needed_by and can only return everything
    var back = list.filter(function(p) { return 'needed_by' in p && !_careStays(p, names); });
    var place = 'back:' + back.map(function(p) { return p.name; }).join(' ');
    var asking = back.length && _care.confirm === place;
    return '<div class="ew-update-note__row"><span class="ew-care-note">' + EW.th('Newer than in Stable') + ': ' + list.map(function(p) {
        var why = _careStays(p, names);
        return EW.escapeHtml(p.name + ' ' + p.installed + (p.stable ? ', stable: ' + p.stable : '') + (why ? ' (' + why + ')' : ''));
    }).join('; ') + '</span>' + (back.length && !asking ? _careBtn('ask:' + place, _careCount(EW.t('Return to stable'), back)) : '') + '</div>' +
        (asking ? _careConfirmBack(place, back) : '');
}

/** Question before a return to stable versions. */
function _careConfirmBack(place, pkgs) {
    return '<div class="ew-care-confirm"><div>' + EW.escapeHtml((pkgs.length > 1 ? EW.t('Older versions will be installed.') : EW.t('The older version will be installed.')) + ' ' + _careImpact(pkgs) +
        EW.t('Older versions may not know your newest settings. If something stops working, the current versions are restored automatically.') +
        (pkgs.some(function(p) { return p.name === 'webui'; }) ? ' ' + EW.t('WebUI will be older too, and this page may look different.') : '')) + '</div>' +
        '<div class="ew-care-actions">' + _careBtn('update:' + place, _careCount(EW.t('Return now'), pkgs), { primary: true }) +
        _careBtn('cancel', EW.t('Cancel')) + '</div></div>';
}

function renderServiceNotes() {
    EW.SERVICE_APIS.forEach(function(svc) {
        carePackagesField(svc.id);
        EW.saveSkeletonCount(svc.id, document.getElementById('details-' + svc.id));
        var note = document.getElementById('update-' + svc.id);
        if (!note) return;
        var html = _careServiceNote(svc.id);
        if (note._html === html) return;
        note._html = html;
        note.innerHTML = html;
    });
}

/** Installed versions that are newer than in the stable channel. */
function _careAhead(busy) {
    var list = _care.data.ahead || [], place = 'group:' + CARE_BACK;
    if (!list.length) return '';
    var back = list.filter(function(p) { return p.action === 'back'; });
    var asking = _care.confirm === place && back.length && !busy;
    var html = '<div class="ew-care-group__head ew-care-ahead"><div class="ew-care-note">' + EW.th('Newer than in Stable: {n}. These versions stay until Stable catches up.', { n: list.length }) + '</div>' +
        (back.length && !asking && !busy ? _careBtn('ask:' + place, _careCount(EW.t('Return to stable'), back)) : '') + '</div>';
    if (asking) html += _careConfirmBack(place, back);
    html += '<ul class="ew-care-list">';
    list.forEach(function(p) {
        // Packages without their own card have their button here
        var one = 'back:' + p.name, alone = back.length > 1 && EW.packageOwner(p.name) === CARE_ID && 'needed_by' in p && !_careStays(p, [p.name]);
        html += '<li><span class="ew-care-list__name">' + EW.escapeHtml(p.name) + '</span>' +
            '<span class="ew-care-list__ver">' + EW.escapeHtml(p.installed) + (p.stable ? ', stable: ' + EW.escapeHtml(p.stable) : '') + '</span>' +
            (p.action === 'back' ? '' : '<span class="ew-care-note">' + EW.escapeHtml(_careStays(p, [])) + '</span>') +
            (!alone || busy ? '' : '<div class="ew-care-list__more">' +
                (_care.confirm === one ? _careConfirmBack(one, [p]) : _careBtn('ask:' + one, EW.t('Return only this one'))) + '</div>') + '</li>';
    });
    return html + '</ul>';
}

function _careGroup(group) {
    var pkgs = group.packages || [], place = 'group:' + group.id, now = _carePlace(place);
    var asking = _care.confirm === place && !now.own;
    var html = '<section class="ew-care-group"><div class="ew-care-group__head"><div>' +
        '<div class="ew-care-group__title">' + EW.escapeHtml(group.title) + '</div>' +
        (group.id === 'kee' && _care.data.channel
            ? '<div class="ew-care-note">' + EW.th('Channel: {name}', { name: _care.data.channel === 'dev' ? 'Dev' : 'Stable' }) + '</div>' : '') +
        (pkgs.length ? '' : '<div class="ew-care-note">' + EW.th('Up to date') + '</div>') + '</div>' +
        (pkgs.length && !asking && !now.own
            ? _careBtn('ask:' + place, _careCount(EW.t('Update'), pkgs), { primary: true }) : '') +
        '</div>';

    html += now.html;
    if (pkgs.length && asking) html += _careConfirm(place, pkgs, group.warning);
    if (pkgs.length) {
        html += '<ul class="ew-care-list">';
        for (var i = 0; i < pkgs.length; i++) {
            var p = pkgs[i];
            html += '<li><span class="ew-care-list__name">' + EW.escapeHtml(p.name) + '</span>' +
                '<span class="ew-care-list__ver">' + EW.escapeHtml(p.from) + ' \u2192 ' + EW.escapeHtml(p.to) + '</span>' +
                (p.note ? '<span class="ew-care-note">' + EW.escapeHtml(p.note) + '</span>' : '') + '</li>';
        }
        html += '</ul>';
    }
    if (group.id === 'kee') html += _careAhead(now.own);
    return html + '</section>';
}

function _careHealth(items) {
    if (!items || !items.length) return '';
    var icons = { ok: '\u2713', warn: '!', fail: '\u2717' };
    var html = '<section class="ew-care-group"><div class="ew-care-group__title">' + EW.th('Health') + '</div><ul class="ew-care-health">';
    for (var i = 0; i < items.length; i++) {
        var it = items[i];
        var state = icons[it.state] ? it.state : 'warn';
        html += '<li><span class="ew-care-mark ew-care-mark--' + state + '">' + icons[state] + '</span><div>' +
            EW.escapeHtml(it.text) +
            (it.hint ? '<div class="ew-care-note">' + EW.escapeHtml(it.hint) + '</div>' : '') + '</div></li>';
    }
    return html + '</ul></section>';
}

// ── New default settings (like etc-update in Gentoo) ─────────────────────────

/** One side of a change: a radio button with the lines it leaves in the file. */
function _careConfigSide(ch, side, checked, disabled) {
    var sign = side === 'new' ? '+' : '-';
    var lines = ch.lines.filter(function(l) { return l.charAt(0) === sign; }).map(function(l) { return l.substring(1); });
    return '<label class="ew-care-side' + (checked ? ' ew-care-side--on' : '') + '">' +
        '<input type="radio" name="care-change-' + ch.id + '" data-care-change="' + ch.id + '" value="' + side + '"' +
        (checked ? ' checked' : '') + (disabled ? ' disabled' : '') + '>' +
        '<span class="ew-care-side__name">' + EW.th(side === 'new' ? 'New' : 'Current') + '</span>' +
        (lines.length ? '<pre class="ew-care-side__text">' + EW.escapeHtml(lines.join('\n')) + '</pre>'
            : '<span class="ew-care-side__text ew-care-note">' + EW.th(side === 'new' ? 'Remove these lines' : 'Do not add these lines') + '</span>') +
        '</label>';
}

function _careConfigReview(busy) {
    var cfg = _care.cfg;
    if (cfg.error) return '<div class="ew-care-confirm">' + EW.escapeHtml(cfg.error) + '</div>';
    if (!cfg.changes) return '<div class="ew-care-confirm">' + EW.th('Loading\u2026') + '</div>';
    var off = busy || cfg.busy;
    var total = cfg.changes.length, count = 0, removed = 0;
    var html = '<div class="ew-care-confirm"><div class="ew-care-note">' +
        (total > 1 ? EW.escapeHtml(EW.tn(total, 'The files differ in one place. Choose which version to keep.', 'The files differ in {n} places. Choose which version to keep in each.'))
            : EW.th('The files differ in one place. Choose which version to keep.')) + '</div>';
    cfg.changes.forEach(function(ch) {
        var isNew = !!cfg.picked[ch.id];
        var line = EW.th('Line {n}', { n: ch.line });
        html += '<div class="ew-care-change" role="radiogroup" aria-label="' + line + '"><div class="ew-care-note">' + line + '</div>' +
            _careConfigSide(ch, 'current', !isNew, off) + _careConfigSide(ch, 'new', isNew, off) + '</div>';
        if (!isNew) return;
        count++;
        ch.lines.forEach(function(l) { if (l.charAt(0) === '-') removed++; });
    });
    if (removed) {
        html += '<div class="ew-care-warn">' + EW.escapeHtml(EW.tn(removed, '{n} line of your file will be replaced or removed.', '{n} lines of your file will be replaced or removed.') + ' ' +
            EW.t('To keep your own settings, choose Current.')) + '</div>';
    }
    var label = !count ? EW.t('Keep current file') : (count === total ? EW.t('Use new file') : EW.t('Save: {current} current, {fresh} new', { current: total - count, fresh: count }));
    // The save button is last: its text changes, and the others must not move
    return html + '<div class="ew-care-actions">' +
        (total > 1 ? _careBtn('cfg-all:current', EW.t('All current'), { disabled: off }) + _careBtn('cfg-all:new', EW.t('All new'), { disabled: off }) : '') +
        _careBtn(count ? 'cfg-merge' : 'cfg-keep', label, { primary: true, disabled: off }) + '</div></div>';
}

function _careConfigs(files, busy) {
    if (!files || !files.length) return '';
    var html = '<section class="ew-care-group"><div class="ew-care-group__title">' + EW.th('New default settings') + '</div>' +
        '<div class="ew-care-note">' + EW.th('You changed these files, so the update kept them and saved the new versions next to them.') + '</div>' +
        '<ul class="ew-care-configs">';
    files.forEach(function(f) {
        var open = _care.cfg && _care.cfg.file === f.file;
        html += '<li><div class="ew-care-group__head"><div><div class="ew-care-list__name">' + EW.escapeHtml(f.file) + '</div>' +
            '<div class="ew-care-note">' + (f.added ? EW.th('Lines added: {added}, removed: {removed}', f)
                : EW.th('The new version only removes your lines. You can keep the current file')) + '</div></div>' +
            _careBtn('cfg-open:' + f.file, open ? EW.t('Close') : EW.t('Review')) + '</div>' + (open ? _careConfigReview(busy) : '') + '</li>';
    });
    return html + '</ul></section>';
}

/** @param {string} action - "diff" | "keep" | "merge" */
function careConfigPost(action) {
    var cfg = _care.cfg;
    cfg.busy = true;
    renderCare();
    carePost('configs', {
        action: action, file: cfg.file, sum: cfg.sum || '',
        changes: Object.keys(cfg.picked).filter(function(id) { return cfg.picked[id]; }).join(',')
    }).then(function(d) {
        cfg.busy = false;
        if (action === 'diff') {
            cfg.changes = d.changes;
            cfg.sum = d.sum;
        } else {
            _care.cfg = null;
            careNotice('configs', 'busy', EW.t('Settings saved'), action === 'keep' ? EW.t('Current file is kept: {file}', cfg) : EW.t('Changed: {file}. Restart the service or the router to apply.', cfg));
            fetchStatus(CARE_API + 'status?fresh=1', CARE_ID, true);
        }
        renderCare();
    }).catch(function(err) {
        cfg.busy = false;
        cfg.error = err.message;
        renderCare();
    });
}

document.addEventListener('change', function(e) {
    var id = e.target.getAttribute && e.target.getAttribute('data-care-change');
    if (!id || !_care.cfg) return;
    _care.cfg.picked[id] = e.target.value === 'new';
    renderCare();
    var box = document.querySelector('[data-care-change="' + id + '"]:checked');
    if (box) box.focus({ preventScroll: true });
});

function renderCare() {
    var el = document.getElementById('care-panel');
    if (!el || !_care.data || !_care.data.groups) return;

    var data = _care.data;
    var busy = careJobRunning() || '' in _care.sent;
    renderServiceNotes();
    var log = '';
    if (_care.logOpen) {
        log = '<pre class="ew-details-pre ew-care-log" tabindex="0">' + EW.escapeHtml(_care.logText || EW.t('Loading\u2026')) + '</pre>';
    }
    var sections = {
        job: careJobRunning() && !data.job.target ? _careJobBanner(data.job) : '',
        notice: _careNoticeBanner(''),
        actions: '<div class="ew-care-actions">' + _careBtn('check', EW.t('Check now'), { disabled: busy }) +
            _careBtn('log', _care.logOpen ? EW.t('Hide log') : EW.t('Show log')) + '</div>',
        log: log,
        kee: '', entware: '', core: '',
        saved: _careNoticeBanner('configs'),
        configs: _careConfigs(data.configs, busy),
        health: _careHealth(data.health)
    };
    data.groups.forEach(function(g) { sections[g.id] = _careGroup(g); });
    for (var id in sections) _careSection(el, id, sections[id]);
}

/**
 * Update one section, only if it has changed. The other elements stay in the
 * page: the browser keeps the scroll position by them. Nothing here may scroll
 * the page, so focus is restored with preventScroll.
 */
function _careSection(el, id, html) {
    var box = document.getElementById('care-sec-' + id);
    if (!box) {
        box = document.createElement('div');
        box.id = 'care-sec-' + id;
        el.appendChild(box);
    }
    if (box._html === html) return;
    box._html = html;

    var active = document.activeElement;
    var focused = active && box.contains(active) ? active.getAttribute('data-care') : null;
    var log = box.querySelector('.ew-care-log');
    var logTop = log ? log.scrollTop : 0;
    var atEnd = !log || log.scrollTop + log.clientHeight >= log.scrollHeight - 8;
    box.innerHTML = html;
    log = box.querySelector('.ew-care-log');
    if (log) log.scrollTop = atEnd ? log.scrollHeight : logTop;
    if (focused) {
        var btn = box.querySelector('[data-care="' + focused + '"]');
        if (btn) btn.focus({ preventScroll: true });
    }
}

document.addEventListener('click', function(e) {
    var btn = e.target.closest('[data-care]');
    if (!btn || btn.disabled) return;
    var action = btn.getAttribute('data-care');
    if (action === 'close-notice') {
        careNotice();
    } else if (action.indexOf('dismiss:') === 0) {
        careDismiss(action.substring(8));
    } else if (action === 'log') {
        _care.logOpen = !_care.logOpen;
        if (_care.logOpen) careFetchLog();
        renderCare();
    } else if (action.indexOf('cfg-open:') === 0) {
        var file = action.substring(9);
        if (_care.cfg && _care.cfg.file === file) {
            _care.cfg = null;
            renderCare();
        } else {
            _care.cfg = { file: file, changes: null, picked: {}, error: '', busy: false };
            careConfigPost('diff');
        }
    } else if (action.indexOf('cfg-all:') === 0) {
        _care.cfg.changes.forEach(function(ch) { _care.cfg.picked[ch.id] = action === 'cfg-all:new'; });
        renderCare();
    } else if (action === 'cfg-keep' || action === 'cfg-merge') {
        careConfigPost(action.substring(4));
    } else if (action === 'cancel') {
        _care.confirm = null;
        renderCare();
    } else if (action.indexOf('ask:') === 0) {
        _care.confirm = action.substring(4);
        renderCare();
        var yes = document.querySelector('[data-care="update:' + _care.confirm + '"]');
        if (yes) yes.focus({ preventScroll: true });
    } else if (action.indexOf('update:') === 0) {
        careUpdate(action.substring(7));
    } else if (action === 'check') {
        careCheck();
    }
});
