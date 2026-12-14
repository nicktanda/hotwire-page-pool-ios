// Runs in the web page in both the Android and iOS apps.
//
// Tells the app what the page says about itself, and keeps a page the app has
// kept open up to date when the user comes back to it. The page marks itself:
//
//   <meta name="page-pool-enabled" content="true">  the site has the pool on.
//   <meta name="session-owner" content="...">       whose session the page shows.
//   <meta name="page-pool" content="skip">          don't keep this page once left.
//   <meta name="page-pool-refresh" content="morph"> safe to refresh in place.
//   <meta name="page-pool-preload" content="/a /b"> pages the app loads ahead while quiet.
//
// A page that stopped its live updates while out of sight marks itself with
// data-live-updates-missed on <html>, so it refreshes when it's next shown.
//
// Which visits leave the page, and what back does, is in page-pool-navigation.js.

(function() {
    if (!window.PagePool || window.__pagePoolInitialized) return;
    window.__pagePoolInitialized = true;

    var CHANGED_KEY = 'page-pool-changed-at';
    // The version the app gives in its user agent as "page-pool: N". Each
    // request sends it too, as the user agent doesn't always reach the site.
    var CONTRACT_VERSION = (String((window.navigator && window.navigator.userAgent) || '').match(/page-pool: (\d+)/) || [])[1];
    var FIRST_SHOW_REFRESH_WAIT_MS = 10000;
    var LAZY_FRAMES_START_MS = 250;
    var MISSED_ATTRIBUTE = 'data-live-updates-missed';
    var MISSED_UPDATES_CHECK_AFTER_MS = 1500;
    var REFRESH_IN_PLACE_AFTER_MS = 15000;
    var RELOAD_AFTER_MS = 30000;
    var FORM_CONTROLS = 'input, textarea, select';
    var TEXT_ENTRY_TYPES = ['', 'text', 'search', 'email', 'tel', 'url', 'number', 'password', 'date', 'time', 'datetime-local', 'month', 'week'];
    var loadedAt = Date.now();
    var edited = new Set();
    var typed = new Set();
    var refreshingInPlace = false;
    var refreshingUrl = null;
    var reportedTyping = null;

    function meta(name) {
        var element = document.querySelector('meta[name="' + name + '"]');
        return element ? element.content : null;
    }

    // A page in the app's scope that Turbo loaded without a session-owner marker comes from a site without the
    // pool, as after a rollback, so the pool is turned off. The site's other pages never have the markers.
    function siteConfig() {
        var content = meta('page-pool-config');
        if (!content) return null;
        try {
            return JSON.parse(content);
        } catch (error) {
            return null;
        }
    }

    function configured(key, fallback) {
        var config = siteConfig();
        if (!config || typeof config[key] !== 'number' || config[key] < 0) return fallback;
        return config[key];
    }

    function inAppScope() {
        var scope = typeof PagePool.scope === 'string' ? PagePool.scope : '';
        return scope !== '' && window.location.pathname.indexOf(scope) === 0;
    }

    function report(loaded) {
        if (window.__pagePoolInvalidated) return;
        // A stand-in page, such as the service worker's offline page, neither changes the session nor switches the pool off.
        if (meta('page-pool-quiet') !== null) return;
        var owner = meta('session-owner');
        if (owner === null) {
            if (loaded === true && inAppScope()) PagePool.pageLoaded('', true, false);
            return;
        }
        var config = meta('page-pool-config');
        if (config !== null && PagePool.configure) PagePool.configure(config);
        PagePool.pageLoaded(owner, meta('page-pool') !== 'skip', meta('page-pool-enabled') === 'true');
        listPreloads();
    }

    // Sent even when empty, so a page without the list, as when loading ahead is switched off, clears it.
    function listPreloads() {
        if (window.__pagePoolInvalidated || meta('page-pool-quiet') !== null || meta('session-owner') === null) return;
        if (PagePool.preload) PagePool.preload(meta('page-pool-preload') || '');
    }

    function changedAt() {
        try {
            return Number(window.localStorage.getItem(CHANGED_KEY)) || 0;
        } catch (error) {
            return 0;
        }
    }

    function rememberChange() {
        try {
            window.localStorage.setItem(CHANGED_KEY, String(Date.now()));
        } catch (error) {
            return;
        }
    }

    // --- What the user is in the middle of ---

    // Records the form fields the user has changed. Values a page's own scripts
    // set don't count, or the page would never refresh.
    function noteEdit(event) {
        if (event.isTrusted === false || !event.target || !event.target.matches) return;
        if (!event.target.matches(FORM_CONTROLS)) return;
        edited.add(event.target);
        if (isTextEntry(event.target)) {
            typed.add(event.target);
            reportTyping();
        }
    }

    function countsAsUserValue(control) {
        return control.type !== 'hidden' && !control.closest('[data-turbo-permanent]');
    }

    // Whether a field holds typing that would be lost with the page: text, or a
    // picked date or time. A ticked box or chosen option is usually saved as it
    // changes, so it doesn't keep the page alive, though it still stops the page
    // refreshing under the user.
    function isTextEntry(control) {
        if (control.matches('textarea')) return true;
        return control.matches('input') && TEXT_ENTRY_TYPES.indexOf(String(control.type || '').toLowerCase()) !== -1;
    }

    // On a page that missed live updates, only a changed field that still holds something counts, as a messaging page's
    // message box keeps focus after sending, which would otherwise stop the page ever catching up.
    function inUse(control) {
        if (!countsAsUserValue(control)) return false;
        if (missedLiveUpdates()) return edited.has(control) && holdsSomething(control);
        return control === document.activeElement || edited.has(control);
    }

    function holdsSomething(control) {
        return !isTextEntry(control) || String(control.value || '') !== '';
    }

    // Tells the app whether this page holds typing the user hasn't sent, so it
    // keeps the page. Every new page reports once, so the app forgets any typing
    // the page it replaced had.
    function reportTyping() {
        var typing = Array.from(typed).some(function(control) {
            return control.isConnected !== false && countsAsUserValue(control);
        });
        if (typing === reportedTyping) return;
        reportedTyping = typing;
        PagePool.typing(typing);
    }

    // A dialog only counts when it's shown, as the peek panel and many of the site's dialogs stay on the page hidden.
    function dialogOpen() {
        if (document.querySelector('dialog[open]')) return true;
        var shown = Array.prototype.some.call(document.querySelectorAll('[role="dialog"], [aria-modal="true"]'), rendered);
        return shown || dialogOpenWithin(document);
    }

    // Older web views without checkVisibility count anything laid out, which still leaves out display: none.
    function rendered(element) {
        if (typeof element.checkVisibility === 'function') return element.checkVisibility({ checkVisibilityCSS: true, visibilityProperty: true });
        return Boolean(element.getClientRects) && element.getClientRects().length > 0;
    }

    // A dialog drawn inside a component's shadow root is out of reach of the page's selectors, so every
    // shadow root is looked in, whichever component it belongs to. Only a dialog actually shown counts,
    // so a component keeping one open but hidden doesn't stop its page refreshing.
    function dialogOpenWithin(root) {
        return Array.prototype.some.call(root.querySelectorAll('*'), function(element) {
            var inside = element.shadowRoot;
            if (!inside) return false;
            return Array.prototype.some.call(inside.querySelectorAll('dialog[open]'), rendered) || dialogOpenWithin(inside);
        });
    }

    function userIsBusy() {
        var controls = document.body ? document.body.querySelectorAll(FORM_CONTROLS) : [];
        return Array.prototype.some.call(controls, inUse) ||
            Boolean(document.activeElement && document.activeElement.isContentEditable) ||
            dialogOpen();
    }

    // --- Keeping the page fresh ---

    function missedLiveUpdates() {
        return document.documentElement.hasAttribute(MISSED_ATTRIBUTE);
    }

    function outOfDate(limit) {
        return missedLiveUpdates() || changedAt() > loadedAt || Date.now() - loadedAt >= limit;
    }

    var shownAt = 0;
    var missedCheck = null;
    // Set once the page has refreshed after missing updates, so being shown just after doesn't refresh it again.
    var caughtUp = false;
    var refreshWhenSettled = false;
    var firstShowWait = null;
    // Set when a page loaded ahead couldn't refresh yet, as the person left or the device was offline.
    var refreshOwed = false;
    // Set when the app was asked to reload the page for the refresh it owed, so the refresh is owed again if turned down.
    var reloadWasOwed = false;
    // Set while the page the person asked for loads behind this one, so this one doesn't refresh on its way out.
    var leaving = false;

    // The app calls this each time it brings this page back on screen. A page
    // that is out of date refreshes itself, unless the user is busy on it or
    // the device is offline. A page loaded ahead, shown for the first time,
    // always refreshes once its frames have loaded. "page-pool:shown" lets the
    // site start what it held back while out of sight, such as a chat widget.
    window.__pagePoolShown = function(firstShow) {
        window.__pagePoolLoadingAhead = false;
        leaving = false;
        shownAt = Date.now();
        try {
            document.dispatchEvent(new CustomEvent('page-pool:shown'));
        } catch (error) {
            // The rest still runs without it.
        }
        // A field the user typed in may have gone since, as when a dialog closes.
        reportTyping();
        // The app only takes the list from the page on screen, and a page that loaded behind sent it before coming forward.
        listPreloads();
        // A first-show refresh still waiting says so itself once it has run.
        if (refreshIfOutOfDate(firstShow) || refreshWhenSettled) return;
        sayWhetherFinishedAgain();
    };

    // The app counts a page brought back as loading until it says again. A page reloading leaves that to its new document.
    function sayWhetherFinishedAgain() {
        reportedSettled = null;
        checkSettledSoon();
    }

    // The app calls this with true as a load starts behind this page, and with false if that load is called off
    // and this page stays, which then makes any refresh it still owes.
    window.__pagePoolLeaving = function(isLeaving) {
        leaving = isLeaving === true;
        if (leaving) {
            // A reload the app agreed to just before may not happen, so a page that stays checks again.
            caughtUp = false;
            cancelMissedCheck();
            return stopWaitingToRefresh();
        }
        if (document.hidden) return;
        if (refreshOwed && window.Turbo) refreshOnceSettled();
        checkMissedUpdatesSoon();
    };

    // The app calls this when it turns down a reload it had agreed to, as when a tap started a load behind just after.
    window.__pagePoolReloadTurnedDown = function() {
        caughtUp = false;
        if (reloadWasOwed) refreshOwed = true;
        reloadWasOwed = false;
        sayWhetherFinishedAgain();
    };

    // Answers whether the page refreshed itself.
    function refreshIfOutOfDate(firstShow) {
        if (meta('session-owner') === null || leaving) return false;

        if ((firstShow === true || refreshOwed) && window.Turbo) {
            refreshOnceSettled();
            return false;
        }
        if (!navigator.onLine || caughtUp) return false;

        // Checked before whether the user is busy, which has to walk the whole page.
        var limit = refreshesInPlace() ? configured('refreshInPlaceAfterMs', REFRESH_IN_PLACE_AFTER_MS) : configured('reloadAfterMs', RELOAD_AFTER_MS);
        if (!outOfDate(limit) || userIsBusy()) return false;
        return refresh();
    }

    function refreshesInPlace() {
        return meta('page-pool-refresh') === 'morph' && Boolean(window.Turbo);
    }

    // A page that hasn't said it is safe to refresh in place is loaded again by the app. Answers whether it refreshed,
    // as the app turns down a reload while a page loads behind this one.
    function refresh() {
        if (!refreshesInPlace()) return PagePool.reloadPage() !== false;
        refreshInPlace();
        return true;
    }

    function cancelMissedCheck() {
        if (missedCheck) clearTimeout(missedCheck);
        missedCheck = null;
    }

    // The app only says a page is shown when it comes forward or after a long time away, so a page that missed
    // live updates while briefly out of sight checks for itself.
    function checkMissedUpdatesSoon() {
        cancelMissedCheck();
        // A visit under way, as when the app reuses this web view, fetches the page fresh anyway.
        if (!missedLiveUpdates() || refreshOwed || visiting || leaving) return;
        var visibleAt = Date.now();
        missedCheck = setTimeout(function() {
            missedCheck = null;
            // The app said it's shown around when it came back, which has checked already.
            if (document.hidden || visiting || shownAt >= visibleAt - MISSED_UPDATES_CHECK_AFTER_MS) return;
            reportTyping();
            caughtUp = refreshIfOutOfDate(false);
        }, MISSED_UPDATES_CHECK_AFTER_MS);
    }

    function refreshInPlace() {
        // Not finished until the refresh has loaded, however long Turbo takes to start it.
        visiting = true;
        refreshingInPlace = true;
        refreshingUrl = window.location.href;
        PagePool.refreshingInPlace();
        // Without Turbo's saved copy of the page, the iOS app doesn't swap a
        // screenshot in over the page while it refreshes.
        var cacheKey = new URL(refreshingUrl);
        cacheKey.hash = '';
        Turbo.session.view.snapshotCache.evict(cacheKey.href);
        Turbo.visit(refreshingUrl, { action: 'replace' });
    }

    function refreshOnceSettled() {
        refreshOwed = true;
        refreshWhenSettled = true;
        if (firstShowWait) clearTimeout(firstShowWait);
        firstShowWait = setTimeout(refreshNowSettled, FIRST_SHOW_REFRESH_WAIT_MS);
        // Lazy frames start loading a moment after the page can be seen, so they're given that moment first.
        setTimeout(checkSettledSoon, LAZY_FRAMES_START_MS);
    }

    function refreshNowSettled() {
        if (!refreshWhenSettled) return;
        stopWaitingToRefresh();
        if (document.hidden) return;
        // Still owed offline, or when the app turns the reload down, and the page says it has finished as it is.
        if (!navigator.onLine) return sayWhetherFinishedAgain();
        refreshOwed = false;
        if (userIsBusy()) return sayWhetherFinishedAgain();
        if (refresh()) {
            reloadWasOwed = !refreshesInPlace();
            return;
        }
        refreshOwed = true;
        sayWhetherFinishedAgain();
    }

    function stopWaitingToRefresh() {
        refreshWhenSettled = false;
        if (firstShowWait) clearTimeout(firstShowWait);
        firstShowWait = null;
    }

    document.addEventListener('visibilitychange', function() {
        if (document.hidden) {
            caughtUp = false;
            leaving = false;
            cancelMissedCheck();
            return stopWaitingToRefresh();
        }
        // The app says again that the page is being left as it comes back, which may arrive before this.
        if (leaving) return;
        if (refreshOwed && window.Turbo) refreshOnceSettled();
        checkMissedUpdatesSoon();
    });
    document.addEventListener('turbo:visit', function() {
        refreshOwed = false;
        stopWaitingToRefresh();
        cancelMissedCheck();
    });

    function lazyFramesLoading() {
        return Boolean(document.querySelector('turbo-frame[busy]'));
    }

    // Keeps what the user is typing when a refresh arrives while they type.
    document.addEventListener('turbo:before-morph-element', function(event) {
        if (!refreshingInPlace) return;
        var element = event.detail && event.detail.currentElement;
        if (!element || !event.detail.newElement) return;
        var typing = element.matches && element.matches(FORM_CONTROLS) && inUse(element);
        if (typing || (element === document.activeElement && element.isContentEditable)) event.preventDefault();
    });

    document.addEventListener('input', noteEdit, true);
    document.addEventListener('change', noteEdit, true);

    // Another visit overtakes a refresh in place, so a failure after that
    // belongs to the visit and shows as normal.
    document.addEventListener('turbo:visit', function(event) {
        if (!refreshingInPlace || (event.detail && event.detail.url === refreshingUrl)) return;
        refreshingInPlace = false;
        refreshingUrl = null;
        PagePool.refreshEnded();
    });

    // After each load the page reports itself again. The pool's own refresh
    // keeps what the user typed; any other load starts with nothing typed.
    document.addEventListener('turbo:load', function() {
        loadedAt = Date.now();
        caughtUp = false;
        // A load while on screen, with live updates running again, has caught up.
        if (!document.hidden) document.documentElement.removeAttribute(MISSED_ATTRIBUTE);
        if (!refreshingInPlace) {
            edited = new Set();
            typed = new Set();
        }
        refreshingInPlace = false;
        refreshingUrl = null;
        reportTyping();
        report(true);
    });

    // A form sent from this page may have changed what other kept pages show.
    // The app loads the next page fresh, and the rest refresh themselves as they
    // come back on screen.
    document.addEventListener('turbo:submit-end', function(event) {
        if (!event.detail.success) return;
        var controls = event.target && event.target.elements;
        if (controls) {
            Array.prototype.forEach.call(controls, function(control) {
                edited.delete(control);
                typed.delete(control);
            });
        }
        reportTyping();
        if (event.detail.formSubmission.isSafe) return;
        rememberChange();
        PagePool.dataChanged();
    });

    // Requests made while the app loads this page ahead say so, so the site
    // keeps notices and a chat widget for the page in view. Only same-site requests
    // are marked, as another site would have to allow the header first.
    document.addEventListener('turbo:before-fetch-request', function(event) {
        var headers = event.detail && event.detail.fetchOptions && event.detail.fetchOptions.headers;
        if (!headers || !toThisSite(event.detail.url)) return;
        if (CONTRACT_VERSION) headers['X-Page-Pool-Contract'] = CONTRACT_VERSION;
        if (window.__pagePoolLoadingAhead === true) headers['X-Page-Pool'] = 'ahead';
    });

    function toThisSite(url) {
        if (!url) return true;
        try {
            return new URL(String(url), window.location.href).origin === window.location.origin;
        } catch (error) {
            return false;
        }
    }

    // Turbo asks for a full reload after a deploy, which the app makes itself, as Hotwire's goes to the last page Hotwire
    // visited. Hotwire adds its adapter after this script, so the stand-in goes in as each visit starts.
    function handReloadsToTheApp() {
        var adapter = window.turboNative;
        if (!adapter || adapter.__pagePoolReloads || typeof adapter.pageInvalidated !== 'function' || !PagePool.pageInvalidated) return;
        var reload = adapter.pageInvalidated;
        adapter.pageInvalidated = function() {
            if (PagePool.pageInvalidated(window.location.href)) {
                window.__pagePoolInvalidated = true;
                return;
            }
            return reload.apply(adapter, arguments);
        };
        adapter.__pagePoolReloads = true;
    }

    document.addEventListener('turbo:visit', handReloadsToTheApp);

    // A page can announce a change made some other way, such as a setting saved
    // in the background, and it counts the same.
    document.addEventListener('page-pool:changed', function() {
        rememberChange();
        PagePool.dataChanged();
    });

    // A page can announce that every page's look changed, such as dark mode, which pages out of sight can't follow while
    // their web view holds them still, so the app lets them go and loads them again. Older apps don't know how.
    document.addEventListener('page-pool:look-changed', function() {
        if (PagePool.lookChanged) PagePool.lookChanged();
    });

    // The server redirecting the page after a change made outside a form counts
    // as a change too.
    document.addEventListener('turbo:before-stream-render', function(event) {
        var stream = event.target;
        if (!stream || !stream.getAttribute || stream.getAttribute('action') !== 'redirectTop') return;
        rememberChange();
        PagePool.dataChanged();
    });

    // Called when a visit fails. It ends a refresh in place, so the page keeps
    // what it showed.
    window.__pagePoolVisitFailed = function() {
        refreshingInPlace = false;
        refreshingUrl = null;
        caughtUp = false;
        visiting = false;
        checkSettledSoon();
    };

    // The app waits for the page on screen to finish loading, frames and all,
    // before it loads anything out of sight.

    // Turbo only marks a frame complete when its answer has something to show,
    // so a frame with any answer, or whose request failed, counts as loaded.
    var answeredFrames = new WeakSet();

    // The script runs as the page starts, on both apps, so it hears every frame's answer.
    function stillLoading(frame) {
        return frame.hasAttribute('busy') || !answeredFrames.has(frame);
    }

    function noteAnswered(event) {
        var frame = event.target;
        if (frame && frame.tagName === 'TURBO-FRAME') answeredFrames.add(frame);
    }

    document.addEventListener('turbo:before-fetch-response', noteAnswered);
    document.addEventListener('turbo:fetch-request-error', noteAnswered);

    var SETTLE_CHECK_AFTER_MS = 50;
    var visiting = false;
    var reportedSettled = null;
    var settleWork = null;

    function settledNow() {
        if (visiting) return false;
        // A disabled frame doesn't load, so it never holds the page up.
        return !Array.prototype.some.call(document.querySelectorAll('turbo-frame[src]:not([complete]):not([loading="lazy"]):not([disabled])'), stillLoading);
    }

    function reportSettled(settled) {
        if (settled === reportedSettled || !PagePool.pageSettled) return;
        reportedSettled = settled;
        PagePool.pageSettled(settled);
    }

    // Checked a moment after each load, since Turbo marks a frame complete just after it says it has loaded.
    function checkSettledSoon() {
        try {
            if (settleWork) clearTimeout(settleWork);
            settleWork = setTimeout(function() {
                settleWork = null;
                try {
                    var settled = settledNow();
                    reportSettled(settled);
                    if (settled && refreshWhenSettled && !lazyFramesLoading()) refreshNowSettled();
                } catch (error) {
                    return;
                }
            }, SETTLE_CHECK_AFTER_MS);
        } catch (error) {
            settleWork = null;
        }
    }

    document.addEventListener('turbo:visit', function() {
        visiting = true;
        try {
            reportSettled(false);
        } catch (error) {
            return;
        }
    });
    document.addEventListener('turbo:load', function() {
        visiting = false;
        checkSettledSoon();
    });
    document.addEventListener('turbo:frame-load', checkSettledSoon);
    document.addEventListener('turbo:before-fetch-response', checkSettledSoon);
    document.addEventListener('turbo:fetch-request-error', checkSettledSoon);
    document.addEventListener('turbo:frame-missing', checkSettledSoon);

    // The app calls this before a visit out of sight. Turbo waits for a view
    // transition to end before it renders, and one nobody sees may never end,
    // so they're off until the page loads, or for a while at most.
    var VIEW_TRANSITIONS_BACK_AFTER_MS = 10000;
    var transitionsBack = null;

    window.__pagePoolSkipViewTransitions = function() {
        if (transitionsBack || !document.startViewTransition) return;
        document.startViewTransition = undefined;
        transitionsBack = setTimeout(restoreViewTransitions, VIEW_TRANSITIONS_BACK_AFTER_MS);
    };

    function restoreViewTransitions() {
        if (!transitionsBack) return;
        clearTimeout(transitionsBack);
        transitionsBack = null;
        delete document.startViewTransition;
    }

    document.addEventListener('turbo:load', restoreViewTransitions);

    // The app may add this script after the page's first turbo:load, and after Hotwire's adapter, so it reports
    // and hands reloads over now too. Reporting twice does no harm.
    reportTyping();
    report();
    handReloadsToTheApp();
    if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', checkSettledSoon);
    } else {
        checkSettledSoon();
    }
})();
