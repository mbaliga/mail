import QtQuick 2.12
import QtWebEngine 1.5

// The message as its sender made it, in a view that can only draw: no scripts, no plugins, no storage, nothing
// from this phone's files, and every link handed to the browser. The page arrives with the sanitiser's work done
// and its own policy on what may load (core/src/html.rs).
WebEngineView {
    id: view
    property string page
    signal link(string url)
    profile: WebEngineProfile { offTheRecord: true; httpCacheType: WebEngineProfile.NoCache; persistentCookiesPolicy: WebEngineProfile.NoPersistentCookies }
    settings.javascriptEnabled: false
    settings.pluginsEnabled: false
    settings.localStorageEnabled: false
    settings.localContentCanAccessFileUrls: false
    settings.localContentCanAccessRemoteUrls: false
    settings.errorPageEnabled: false
    settings.hyperlinkAuditingEnabled: false
    settings.touchIconsEnabled: false
    onPageChanged: loadHtml(page, "about:blank")
    onNavigationRequested: {
        if (request.navigationType === WebEngineNavigationRequest.LinkClickedNavigation) {
            request.action = WebEngineNavigationRequest.IgnoreRequest
            view.link(String(request.url))
        }
    }
    onNewViewRequested: view.link(String(request.requestedUrl))
    onContextMenuRequested: request.accepted = true
    onFeaturePermissionRequested: grantFeaturePermission(securityOrigin, feature, false)
}
