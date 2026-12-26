// entware-care.js — "Entware Care" tab: available updates, update progress,
// rollback result, health checks and log. A front end for the entware-care CLI.
// Depends on: shared.js (EW), app.js (fetchStatus) at call time.
"use strict";

var CARE_ID = 'entware-care';
var CARE_API = '/api/entware-care/';
var CARE_BACK = 'downgrade';    // target of the return to stable versions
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
    confirm: null,      // place waiting for confirmation: "group:<id>" or "card:<service>"
    notice: null,       // short message: { place, kind, title, text }
    noticeTimer: null,
    // Requested, not in the status yet: target ('' = check) -> true while the
    // request is on its way, false when the router has taken it
    sent: {},
    groupOf: {},        // package -> group id, remembered after the update
    lostSince: 0,       // status requests fail since (ms), 0 = connected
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
 * @returns {boolean} true = handled here, keep the card as is
 */
function careConnectionLost() {
    if (!careJobRunning()) return false;
    if (!_care.lostSince) _care.lostSince = Date.now();
    var waiting = Date.now() - _care.lostSince < CARE_RECONNECT_MAX;
    renderCare();
    return waiting;
}

/** Red counts on the tabs. */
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
    fetch(CARE_API + 'log', { cache: 'no-store' })
        .then(function(r) { return r.json(); })
        .then(function(d) {
            _care.logText = d.output || 'The log is empty.';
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
    return fetch(CARE_API + action, opts).then(function(r) {
        if (r.status === 401) throw new Error('Session expired. Sign in to the router and try again.');
        return r.json();
    }).then(function(d) {
        if (!d.ok) throw new Error(d.output || d.error || 'The router refused the request.');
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
        else careNotice('', 'error', 'Could not start', err.message);
    });
}

/** Start an update. During another one it waits for its turn on the router. */
function careUpdate(place) {
    var id = place.substring(place.indexOf(':') + 1);
    var target = place.indexOf('card:') === 0
        ? EW.updatesFor(_care.data, id).map(function(p) { return p.name; }).join(' ') : id;
    _care.confirm = null;
    if (!target) return;
    if (target === CARE_BACK) place = 'group:kee';   // its messages are shown there
    if (_care.notice && _care.notice.place === place) careNotice();
    _care.sent[target] = true;
    renderCare();
    (target === CARE_BACK ? carePost(CARE_BACK) : carePost('update', { target: target })).then(function() { _care.sent[target] = false; carePoller.start(); }).catch(function(err) {
        delete _care.sent[target];
        careNotice(place, 'error', 'Could not start', err.message);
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
        (opts.close ? '<button class="ew-care-banner__close" data-care="' + opts.close + '" aria-label="Close">\u2715</button>' : '') +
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
            (cls === 'done' ? '\u2713' : (cls === 'active' ? CARE_SPINNER : '')) + '</span>' + CARE_STEPS[i].label + '</li>';
    }
    return html + '</ol>';
}

/** Progress of the running job. */
function _careJobBanner(job) {
    if (_care.lostSince) {
        return Date.now() - _care.lostSince < CARE_RECONNECT_MAX
            ? _careBanner('busy', 'WebUI is restarting\u2026', 'This is part of the update. The page will reconnect automatically.', { spin: true })
            : _careBanner('error', 'WebUI is not responding', 'If the update did not work, the router will restore the previous versions automatically. Reload this page in a few minutes.');
    }
    if (!job.target && job.step === 'check') return _careBanner('busy', 'Checking for updates\u2026', '', { spin: true });
    if (job.step === 'rollback') return _careBanner('caution', 'Restoring previous versions\u2026', job.message, { spin: true });
    if (job.target === CARE_BACK) return _careBanner('busy', 'Returning to stable versions\u2026', '', { extra: _careProgress(job) });
    var packages = _careIsGroup(job.target) ? '' : ' ' + job.target.split(' ').join(', ');
    return _careBanner('busy', 'Updating' + packages + '\u2026', '', { extra: _careProgress(job) });
}

/** Result of an update. Stays until closed or solved: an update may fail at night. */
function _careResultBanner(res) {
    var names = !res.target || _careIsGroup(res.target) ? '' : ': ' + res.target.split(' ').join(', ');
    var opts = res.closable ? { close: 'dismiss:' + res.target } : {};
    if (res.state === 'rolled_back') return _careBanner('caution', (res.target === CARE_BACK ? 'Return to stable failed' : 'Update failed') + names, res.message, opts);
    if (res.state === 'not_started') return _careBanner('caution', (res.target === CARE_BACK ? 'Not returned to stable' : 'Not updated') + names, res.message, opts);
    if (res.state === 'failed') return _careBanner('error', 'Needs your attention' + names, res.message, opts);
    return '';
}

function _careIsGroup(target) {
    return target === 'kee' || target === 'entware' || target === 'core' || target === CARE_BACK;
}

/**
 * Does an update belong to this place? A target is a group or package names.
 * A group also shows the updates of its single packages, and a card shows the
 * update of the whole group while its own packages are waiting in it.
 */
function _careIsHere(place, target) {
    if (!target) return false;
    var id = place.substring(place.indexOf(':') + 1), first = target.split(' ')[0];
    if (place.indexOf('group:') === 0) {
        return target === id || (target === CARE_BACK && id === 'kee') || (!_careIsGroup(target) && (_care.groupOf[first] || 'kee') === id);
    }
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
        html += _careBanner('wait', (_careIsGroup(t) ? 'Waiting' : 'Waiting: ' + t.split(' ').join(', ')),
            'Starts after the current update.', { close: 'dismiss:' + t });
    });
    Object.keys(_care.sent).filter(here).forEach(function(t) {
        mine(t);
        html += _careBanner('busy', 'Starting\u2026', '', { spin: true });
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

/** Question before an update. */
function _careConfirm(place, pkgs, warning) {
    return '<div class="ew-care-confirm"><div>' + EW.escapeHtml(warning ||
        'Internet and DNS may drop for a minute. If something stops working, the previous versions are restored automatically.') + '</div>' +
        '<div class="ew-care-actions">' + _careBtn('update:' + place, _careCount('Update now', pkgs), { primary: true }) +
        _careBtn('cancel', 'Cancel') + '</div></div>';
}

/** Update block on the card of a service: versions and button, then progress and result. */
function _careServiceNote(id) {
    var place = 'card:' + id, pkgs = EW.updatesFor(_care.data, id), now = _carePlace(place);
    if (now.own || !pkgs.length) return now.html;
    var html = '<div class="ew-update-note__row"><span>Update available: ' + pkgs.map(function(p) {
        return EW.escapeHtml(p.name + ' ' + p.from + ' \u2192 ' + p.to);
    }).join(', ') + '</span>';
    if (_care.confirm === place) return now.html + html + '</div>' + _careConfirm(place, pkgs);
    return now.html + html + _careBtn('ask:' + place, _careCount('Update', pkgs), { primary: true }) + '</div>';
}

function renderServiceNotes() {
    EW.SERVICE_APIS.forEach(function(svc) {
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
    var html = '<div class="ew-care-group__head ew-care-ahead"><div class="ew-care-note">Newer than in Stable: ' + list.length +
        '. These versions stay until Stable catches up.</div>' +
        (back.length && !asking && !busy ? _careBtn('ask:' + place, _careCount('Return to stable', back)) : '') + '</div>';
    if (asking) {
        html += '<div class="ew-care-confirm"><div>Older versions will be installed and services restarted. Internet and DNS may drop for a minute. ' +
            'Older versions may not know your newest settings. If something stops working, the current versions are restored automatically.' +
            (back.some(function(p) { return p.name === 'webui'; }) ? ' WebUI will be older too, and this card may look different.' : '') + '</div>' +
            '<div class="ew-care-actions">' + _careBtn('update:' + place, _careCount('Return now', back), { primary: true }) +
            _careBtn('cancel', 'Cancel') + '</div></div>';
    }
    html += '<ul class="ew-care-list">';
    list.forEach(function(p) {
        html += '<li><span class="ew-care-list__name">' + EW.escapeHtml(p.name) + '</span>' +
            '<span class="ew-care-list__ver">' + EW.escapeHtml(p.installed) + (p.stable ? ', stable: ' + EW.escapeHtml(p.stable) : '') + '</span>' +
            (p.action === 'back' ? '' : '<span class="ew-care-note">' +
                (p.stable ? 'Cannot return: pinned or needed by other packages' : 'Not in Stable yet') + '</span>') + '</li>';
    });
    return html + '</ul>';
}

function _careGroup(group) {
    var pkgs = group.packages || [], place = 'group:' + group.id, now = _carePlace(place);
    var asking = _care.confirm === place && !now.own;
    var html = '<section class="ew-care-group"><div class="ew-care-group__head"><div>' +
        '<div class="ew-care-group__title">' + EW.escapeHtml(group.title) + '</div>' +
        (group.id === 'kee' && _care.data.channel
            ? '<div class="ew-care-note">Channel: ' + (_care.data.channel === 'dev' ? 'Dev' : 'Stable') + '</div>' : '') +
        (pkgs.length ? '' : '<div class="ew-care-note">Up to date</div>') + '</div>' +
        (pkgs.length && !asking && !now.own
            ? _careBtn('ask:' + place, _careCount('Update', pkgs), { primary: true }) : '') +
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
    var html = '<section class="ew-care-group"><div class="ew-care-group__title">Health</div><ul class="ew-care-health">';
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
        '<span class="ew-care-side__name">' + (side === 'new' ? 'New' : 'Current') + '</span>' +
        (lines.length ? '<pre class="ew-care-side__text">' + EW.escapeHtml(lines.join('\n')) + '</pre>'
            : '<span class="ew-care-side__text ew-care-note">' + (side === 'new' ? 'Remove these lines' : 'Do not add these lines') + '</span>') +
        '</label>';
}

function _careConfigReview(busy) {
    var cfg = _care.cfg;
    if (cfg.error) return '<div class="ew-care-confirm">' + EW.escapeHtml(cfg.error) + '</div>';
    if (!cfg.changes) return '<div class="ew-care-confirm">Loading\u2026</div>';
    var off = busy || cfg.busy;
    var total = cfg.changes.length, count = 0, removed = 0;
    var html = '<div class="ew-care-confirm"><div class="ew-care-note">' +
        (total > 1 ? 'The files differ in ' + total + ' places. Choose which version to keep in each.' : 'The files differ in one place. Choose which version to keep.') + '</div>';
    if (total > 1) {
        html += '<div class="ew-care-actions">' + _careBtn('cfg-all:current', 'All current', { disabled: off }) +
            _careBtn('cfg-all:new', 'All new', { disabled: off }) + '</div>';
    }
    cfg.changes.forEach(function(ch) {
        var isNew = !!cfg.picked[ch.id];
        html += '<div class="ew-care-change" role="radiogroup" aria-label="Line ' + ch.line + '"><div class="ew-care-note">Line ' + ch.line + '</div>' +
            _careConfigSide(ch, 'current', !isNew, off) + _careConfigSide(ch, 'new', isNew, off) + '</div>';
        if (!isNew) return;
        count++;
        ch.lines.forEach(function(l) { if (l.charAt(0) === '-') removed++; });
    });
    if (removed) {
        html += '<div class="ew-care-warn">' + (removed === 1 ? '1 line' : removed + ' lines') +
            ' of your file will be replaced or removed. To keep your own settings, choose Current.</div>';
    }
    var label = !count ? 'Keep current file' : (count === total ? 'Use new file' : 'Save: ' + (total - count) + ' current, ' + count + ' new');
    return html + '<div class="ew-care-actions">' +
        _careBtn(count ? 'cfg-merge' : 'cfg-keep', label, { primary: true, disabled: off }) + '</div></div>';
}

function _careConfigs(files, busy) {
    if (!files || !files.length) return '';
    var html = '<section class="ew-care-group"><div class="ew-care-group__title">New default settings</div>' +
        '<div class="ew-care-note">You changed these files, so the update kept them and saved the new versions next to them.</div>' +
        '<ul class="ew-care-configs">';
    files.forEach(function(f) {
        var open = _care.cfg && _care.cfg.file === f.file;
        html += '<li><div class="ew-care-group__head"><div><div class="ew-care-list__name">' + EW.escapeHtml(f.file) + '</div>' +
            '<div class="ew-care-note">' + (f.added ? 'Lines added: ' + f.added + ', removed: ' + f.removed
                : 'The new version only removes your lines. You can keep the current file') + '</div></div>' +
            _careBtn('cfg-open:' + f.file, open ? 'Close' : 'Review') + '</div>' + (open ? _careConfigReview(busy) : '') + '</li>';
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
            careNotice('configs', 'busy', 'Settings saved', action === 'keep' ? 'Current file is kept: ' + cfg.file : 'Changed: ' + cfg.file + '. Restart the service or the router to apply.');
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
        log = '<pre class="ew-details-pre ew-care-log" tabindex="0">' + EW.escapeHtml(_care.logText || 'Loading\u2026') + '</pre>';
    }
    var sections = {
        job: careJobRunning() && !data.job.target ? _careJobBanner(data.job) : '',
        notice: _careNoticeBanner(''),
        actions: '<div class="ew-care-actions">' + _careBtn('check', 'Check now', { disabled: busy }) +
            _careBtn('log', _care.logOpen ? 'Hide log' : 'Show log') + '</div>',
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
