(function() {
    if (!window.turboNative || !window.PagePool || window.__pagePoolVisitsInitialized) return;
    window.__pagePoolVisitsInitialized = true;

    var adapter = window.turboNative;

    function switchedOn() {
        var element = document.querySelector('meta[name="page-pool-enabled"]');
        return element !== null && element.content === 'true';
    }

    function inAppScope(location) {
        var url = new URL(location.toString());
        if (url.origin !== window.location.origin) return false;
        var scope = PagePool.scope;
        return typeof scope === 'string' && scope !== '' && url.pathname.indexOf(scope) === 0;
    }

    function samePage(location, action) {
        if (!window.Turbo) return false;
        if (Turbo.navigator.locationWithActionIsSamePage(location, action)) return true;
        return Boolean(Turbo.navigator.location && Turbo.navigator.location.href === location.href);
    }

    var visitFailed = adapter.visitRequestFailedWithStatusCode.bind(adapter);
    adapter.visitRequestFailedWithStatusCode = function(visit, statusCode) {
        if (PagePool.visitFailed) PagePool.visitFailed(visit.location.toString());
        if (window.__pagePoolVisitFailed) window.__pagePoolVisitFailed();
        visitFailed(visit, statusCode);
    };

    var visitProposed = adapter.visitProposedToLocation.bind(adapter);
    adapter.visitProposedToLocation = function(location, options) {
        if (!switchedOn() || !window.Turbo || samePage(location, options.action) || !inAppScope(location)) {
            visitProposed(location, options);
            return;
        }
        if (window.__pagePoolVisit && window.__pagePoolVisit(location, options)) return;
        adapter.visitLocationWithOptionsAndRestorationIdentifier(location, options, Turbo.navigator.restorationIdentifier);
    };
})();
