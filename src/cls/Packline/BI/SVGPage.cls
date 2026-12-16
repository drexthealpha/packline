/// The page inside each chart of the IRIS BI dashboard, as Packline opens it: IRIS's own chart
/// page, drawn by IRIS unchanged, less one attribute. IRIS puts onunload="zenUnload();" on each
/// chart's root svg element; zenUnload is empty in IRIS's page, and Chrome no longer allows
/// unload handlers, so it logged "Permissions policy violation: unload is not allowed in this
/// document" once per chart. Packline.BI.Viewer points its chart frames here.
Class Packline.BI.SVGPage Extends %ZEN.SVGComponent.svgPage
{

/// IRIS's page, written to a string first (the Out labels below), then sent without the
/// unload attribute.
ClassMethod OnPage() As %Status
{
	new %PacklineOut
	set %PacklineOut = "", io = $io, err = ""
	set mnemonic = ##class(%Library.Device).GetMnemonicRoutine(), redirected = ##class(%Library.Device).ReDirectIO()
	use io::("^"_$zname)
	do ##class(%Library.Device).ReDirectIO(1)
	try { set sc = ##super() } catch e { set err = e }
	do ##class(%Library.Device).ReDirectIO(redirected)
	if mnemonic '= "" { use io::("^"_mnemonic) } else { use io }
	write $replace(%PacklineOut, "onunload=""zenUnload();""", "")
	throw:$isobject(err) err
	quit sc
}

/// Where OnPage's output goes while IRIS draws the page (the device's redirection labels).
ClassMethod Out() [ Internal, Private, ProcedureBlock = 0 ]
{
wstr(s) set %PacklineOut = %PacklineOut_s quit
wchr(c) set %PacklineOut = %PacklineOut_$char(c) quit
wnl set %PacklineOut = %PacklineOut_$char(13, 10) quit
wff set %PacklineOut = %PacklineOut_$char(12) quit
wtab(n) set %PacklineOut = %PacklineOut_$char(32) quit
rstr(len, time) quit ""
rchr(time) quit ""
}

}
