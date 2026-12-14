// The app keeps recently visited pages open, each in its own WebView, so the
// user can go back to them straight away. This script decides when the user
// is moving to a different page, which the app should open, and when they
// are staying on this one.
//
// When the user taps a link to a different page, the app opens it and keeps
// this page open underneath. When the link only changes something on this
// page, such as the week shown on a roster, the page handles it itself.
//
// When the user goes back while a page they tapped is still loading, the
// load is cancelled and they stay where they are. Otherwise the page first
// steps back through anything they changed on it, such as the weeks they
// moved through, and once there is nothing left, the app shows the page they
// were on before.
//
// None of this happens unless the site has turned the feature on for this
// page. Pages say so, and say which addresses count as the same page, with:
//
//   <meta name="page-pool-enabled" content="true">
//   <meta name="page-pool-scope" content="/mobile_app/schedules/me">
//
// page-pool.js does the rest: it tells the app about the page, and refreshes
// a page the app has kept open when the user comes back to it.

(function() {
    if (!window.PagePool || window.__pagePoolNavigationInitialized) return;
    window.__pagePoolNavigationInitialized = true;

    function meta(name) {
        var element = document.querySelector('meta[name="' + name + '"]');
        return element ? element.content : null;
    }

    // --- Visits ---

    // Whether two paths are the same page: the same path, or both within the
    // scope the page declares, as each week of a roster is.
    function withinThisPage(path, other) {
        if (path === other) return true;
        var scope = meta('page-pool-scope');
        if (!scope) return false;
        var base = scope.replace(/\/$/, '');
        var within = function(p) { return p === base || p.indexOf(base + '/') === 0; };
        return within(path) && within(other);
    }

    function switchedOn() {
        return meta('page-pool-enabled') === 'true';
    }

    // The user moved on within this page, so a page still loading behind it is
    // cancelled. Otherwise it would come forward over what they chose.
    function cancelLoadBehind() {
        PagePool.abandonLoad();
    }

    document.addEventListener('turbo:submit-start', cancelLoadBehind);

    // Called by turbo-navigation.js for each visit. A plain forward visit to
    // another page is handed to the pool, which opens it in its own WebView;
    // anything else stays in this page. Returns true when the pool took it.
    window.__pagePoolVisit = function(location, options) {
        var advance = (options.action || 'advance') === 'advance' && !options.response;
        var otherPage = !withinThisPage(new URL(location.toString()).pathname, window.location.pathname);
        if (switchedOn() && advance && otherPage && PagePool.navigate(location.toString())) return true;
        cancelLoadBehind();
        return false;
    };

    // --- Back ---

    // Counts the visits made within this page, such as moving between weeks.
    // They add to the WebView's own history, so back steps through them before
    // leaving the page. Going to another page, or the pool reusing this
    // WebView, starts the count again.
    var inPageSteps = 0;
    var loadedPath = window.location.pathname;

    document.addEventListener('turbo:load', function() {
        loadedPath = window.location.pathname;
    });

    window.addEventListener('popstate', function() {
        inPageSteps = Math.max(0, inPageSteps - 1);
    });

    document.addEventListener('turbo:visit', function(event) {
        var action = event.detail.action;
        if (action === 'restore') return;

        var samePath = withinThisPage(new URL(event.detail.url).pathname, loadedPath);
        if (!samePath) {
            inPageSteps = 0;
        } else if (action === 'advance') {
            inPageSteps += 1;
        }
    });

    window.__resetInPageSteps = function() {
        inPageSteps = 0;
    };

    // Back, from the system or from the page header's javascript:history.back()
    // arrow, goes through here so both behave the same.
    var historyBack = history.back.bind(history);
    history.back = function() {
        if (switchedOn() && PagePool.cancelLoad()) return;
        if (inPageSteps > 0) {
            historyBack();
            return;
        }
        if (switchedOn() && PagePool.back()) return;
        historyBack();
    };

    // Whether back has anywhere to go: a step within this page, or a page the
    // app has behind it. The site's back arrow follows its own link when it
    // doesn't, as for a page opened from a notification. With the pool off the
    // page's own history is the whole trail, so this doesn't answer.
    window.__pagePoolCanGoBack = function() {
        if (!switchedOn() || !PagePool.canGoBack) return null;
        var pageBehind = PagePool.canGoBack();
        if (pageBehind === null) return null;
        return inPageSteps > 0 || pageBehind;
    };

    // The app calls this when it took a back but then had no page to go back
    // to, so the page's own history handles it.
    window.__pagePoolHistoryBack = historyBack;
})();
