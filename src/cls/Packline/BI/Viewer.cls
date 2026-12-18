/// The IRIS BI dashboard viewer as Packline opens it: IRIS's own viewer, unchanged, but quiet
/// about the server calls it makes while the page is being left. On leaving, each pivot of the
/// viewer asks the server to drop its last result (%DeepSee.Component.pivotTable
/// onunloadHandler, DeleteLastResult); the browser refuses requests at that moment, and Zen
/// then reports "Http object request failed, unable to process HyperEvent" for each, in an
/// alert the browser blocks and logs as a console error. While the page is being left such an
/// error is dropped; at any other time it is shown as before (onServerMethodError).
Class Packline.BI.Viewer Extends %DeepSee.UserPortal.DashboardViewer
{

/// Zen's page runs its unload handlers from window.onbeforeunload: the page notes first that it
/// is being left, then runs Zen's handler as before.
ClientMethod onloadHandler() [ Language = javascript ]
{
	var ret = this.invokeSuper('onloadHandler', arguments);
	// The Packline pages' theme (next-themes keeps it in localStorage as packline.theme, same origin): in dark the
	// dashboard turns dark too (packline-bi.css, html.packline-dark).
	try {
		var t = window.localStorage.getItem('packline.theme');
		if (t == 'dark' || ((!t || t == 'system') && window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches)) {
			document.documentElement.className += ' packline-dark';
		}
	} catch (e) {}
	// Keeps the shared session while the dashboard is open (Packline.Setup SESSIONTIMEOUT).
	window.setInterval(function () { var r = new XMLHttpRequest(); r.open('GET', '/packline/me'); r.send(); }, 60000);
	var page = this, zenLeave = window.onbeforeunload;
	if (typeof zenLeave == 'function') {
		window.onbeforeunload = function () {
			page.packlineLeaving = true;
			// The page stays when leaving is cancelled: errors count again shortly after.
			window.setTimeout(function () { page.packlineLeaving = false; }, 3000);
			return zenLeave.apply(this, arguments);
		};
	}
	return ret;
}

/// On a phone the dashboard (laid out for a laptop: a phone draws it about 40% of its size) opens
/// Packline's phone page of the same figures instead (#/warehouse), which links back here with
/// FULL=1 for anyone who wants this page on the phone anyway.
Method %OnDrawHTMLHead() As %Status
{
	write "<script>if (window.screen && window.screen.width < 768 && location.search.indexOf('FULL=1') < 0) location.replace('/packline/#/warehouse');</script>",!
	quit ##super()
}

/// The charts draw through Packline.BI.SVGPage: IRIS's chart page without its empty unload
/// handler, which Chrome refuses with a console error per chart.
Method %OnAfterCreatePage() As %Status
{
	set sc = ##super()
	quit:$$$ISERR(sc) sc
	set i = ""
	for {
		set i = $order(..%Components(i), 1, c)
		quit:i=""
		if $isobject(c), c.%IsA("%ZEN.SVGComponent.svgFrame"), c.svgPage = "" set c.svgPage = "Packline.BI.SVGPage"
	}
	quit sc
}

/// The dashboard is laid out at least 880 px tall: in a shorter window its tables keep every row
/// (at 1280 x 900 in a browser the supplier total and the last rows were cut off) and
/// the page scrolls instead.
ClientMethod onAdjustSizes(load, contentWidth, contentHeight) [ Language = javascript ]
{
	var h = Math.max(contentHeight, 880);
	var ret = this.invokeSuper('onAdjustSizes', [load, contentWidth, h]);
	// The viewer's content box hides what does not fit: it scrolls instead.
	var box = document.getElementById('contentsInner');
	if (box) box.style.overflowY = (h > contentHeight) ? 'auto' : '';
	return ret;
}

ClientMethod onServerMethodError(err, errObject) [ Language = javascript ]
{
	if (this.packlineLeaving) return true;
	return this.invokeSuper('onServerMethodError', arguments);
}

}
