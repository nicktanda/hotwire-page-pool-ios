// Gives the page window.PagePool, the same interface the Android app gives its
// pages, so page-pool.js and page-pool-navigation.js can be the same file on
// both. Those scripts ask questions they need answered straight away, such as
// whether the app will take a visit, but an iOS page can only post the app a
// message, not wait for a reply. So the app pushes its latest answers to every
// page whenever they change, and this script answers from them.

(function() {
    if (window.PagePool) return;

    var state = { current: false, pendingLoad: false, switchedOn: false, canGoBack: false, justLeftFor: 0, scope: '' };

    // A page that a finished load just pushed off screen still takes a tap made just before.
    var justLeftUntil = 0;

    function post(message) {
        window.webkit.messageHandlers.pagePool.postMessage(message);
    }

    function onScreen() {
        return state.current || Date.now() < justLeftUntil;
    }

    function isAppUrl(url) {
        var origin = window.__pagePoolAppOrigin || '';
        try {
            return origin !== '' && new URL(String(url), window.location.href).origin === origin;
        } catch (error) {
            return false;
        }
    }

    window.PagePool = {
        get scope() {
            return typeof state.scope === 'string' ? state.scope : '';
        },

        configure: function(json) {
            post({ action: 'configure', json: String(json) });
        },

        __setState: function(next) {
            state = next;
            justLeftUntil = next.justLeftFor > 0 ? Date.now() + next.justLeftFor : 0;
        },

        navigate: function(url) {
            if (!state.switchedOn || !onScreen() || !isAppUrl(url)) return false;
            post({ action: 'navigate', url: String(url) });
            return true;
        },

        // With the pool on, the app takes every back from the page on screen, even
        // with nothing behind it: iOS can't clear a web view's history, so anything
        // older in it belongs to a page the web view held before.
        back: function() {
            if (!state.switchedOn || !onScreen()) return false;
            post({ action: 'back' });
            return true;
        },

        // Null when the app wouldn't take a back from this page, which then
        // goes back in its own history.
        canGoBack: function() {
            if (!state.switchedOn || !onScreen()) return null;
            return state.canGoBack;
        },

        cancelLoad: function() {
            if (!state.switchedOn || !onScreen() || !state.pendingLoad) return false;
            post({ action: 'cancelLoad' });
            return true;
        },

        abandonLoad: function() {
            if (!state.switchedOn || !state.current || !state.pendingLoad) return;
            post({ action: 'abandonLoad' });
        },

        pageLoaded: function(owner, keep, enabled) {
            post({ action: 'pageLoaded', owner: String(owner), keep: Boolean(keep), enabled: Boolean(enabled) });
        },

        refreshingInPlace: function() {
            post({ action: 'refreshingInPlace' });
        },

        refreshEnded: function() {
            post({ action: 'refreshEnded' });
        },

        typing: function(typing) {
            post({ action: 'typing', typing: Boolean(typing) });
        },

        pageSettled: function(settled) {
            post({ action: 'pageSettled', settled: Boolean(settled) });
        },

        dataChanged: function() {
            post({ action: 'dataChanged' });
        },

        lookChanged: function() {
            post({ action: 'lookChanged' });
        },

        visitFailed: function(url) {
            post({ action: 'failed', url: String(url) });
        },

        // Answers whether the app will load the page again, which it only does for the page on screen, and not while
        // a page loads behind it.
        reloadPage: function() {
            if (!state.current || state.pendingLoad) return false;
            post({ action: 'reloadPage' });
            return true;
        },

        // Answers whether the app takes the full reload Turbo asks for after a deploy, which it does for the app's own
        // pages while the pool is on, as Hotwire's own reload of a hidden page goes to the address its screen was opened for.
        pageInvalidated: function(url) {
            if (!state.switchedOn || !isAppUrl(url)) return false;
            post({ action: 'pageInvalidated', url: String(url) });
            return true;
        },

        preload: function(paths) {
            post({ action: 'preload', paths: String(paths) });
        }
    };

    // A new document starts without the app's answers, so it asks for them.
    post({ action: 'started' });

    // Tells the app where the page landed after each load, since most visits
    // happen inside the page, where Hotwire never hears of them. Registered
    // before page-pool.js's own listener, so this report arrives first.
    // A page being reloaded after Turbo invalidated it says nothing, because
    // the visit Turbo finishes with still shows the old page.
    document.addEventListener('turbo:load', function() {
        if (window.__pagePoolInvalidated) return;
        post({ action: 'loaded', url: window.location.href });
    });
})();
