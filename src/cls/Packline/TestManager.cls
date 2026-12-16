/// Runs Packline's ObjectScript tests (scripts/test-iris.sh, and IPM's test phase through
/// module.xml's ManagerClass). It is IRIS's own %UnitTest.Manager with one check changed.
///
/// After each test, %UnitTest.Manager reports a severity-3 ("fatal") line in messages.log as a
/// failure of that test. In this image its check finds every such line in the file, however old,
/// so after any restart of IRIS (./setup.sh --stop then --start, or docker kill) the startup's
/// "SSL/TLS, X.509 Certificate(s) have expired" lines failed every test. Here a test fails only
/// for a severity-3 line written while it ran: the lines after the size messages.log had when
/// the test began, read from that byte on.
Class Packline.TestManager Extends %UnitTest.Manager
{

/// IRIS's checks after a test, without its messages.log check, which is done here instead.
Method CleanupSpecificProcVals(ByRef procVals As %String, kill As %String = 0) As %Status
{
    set size = $get(procVals("MessageLogFileSize"))
    kill procVals("MessageLogFileSize")
    set sc = ##super(.procVals, kill)
    quit:size="" sc
    set file = ##class(%SYSTEM.Util).ManagerDirectory()_"messages.log"
    set sc = $$$ADDSC(sc, ..FatalSince(file, size, .now))
    // The next test starts from here.
    set procVals("MessageLogFileSize") = now
    quit sc
}

/// The severity-3 lines written to the log file after its first `from` bytes, each as an
/// error; now: the file's size at the end of the read.
ClassMethod FatalSince(file As %String, from As %Integer, Output now As %Integer) As %Status
{
    set sc = $$$OK, now = ##class(%File).GetFileSize(file)
    // A smaller file is a new log (rotated): it is read from its start.
    set:now<from from = 0
    quit:now=from sc
    set s = ##class(%Stream.FileBinary).%New()
    $$$QuitOnError(s.LinkToFile(file))
    do s.MoveTo(from + 1)
    set text = s.Read(now - from)
    for i = 1:1:$length(text, $char(10)) {
        set line = $zstrip($piece(text, $char(10), i), ">", $char(13))
        // 12/16/26-14:15:47:540 (1062) 3 [Utility.Event] ...: the third field is the severity.
        if (line ? 2N1"/"2N1"/"2N1"-"2N1":"2N1":"2N1":"3N.E) && ($piece(line, " ", 3) = 3) {
            set sc = $$$ADDSC(sc, $$$ERROR($$$GeneralError, "Fatal error logged in messages.log during the test: "_line))
        }
    }
    quit sc
}

}
