/// Runs Packline's ObjectScript tests (scripts/test-iris.sh, and IPM's test phase through
/// module.xml's Invoke of RunModule). It is IRIS's own %UnitTest.Manager with one check changed.
///
/// After each test, %UnitTest.Manager reports a severity-3 ("fatal") line in messages.log as a
/// failure of that test. In this image its check finds every such line in the file, however old,
/// so after any restart of IRIS (./setup.sh --stop then --start, or docker kill) the startup's
/// "SSL/TLS, X.509 Certificate(s) have expired" lines failed every test. Here a test fails only
/// for a severity-3 line written while it ran: the lines after the size messages.log had when
/// the test began (kept per test in ^||PacklineLogSize), read from that byte on. IRIS writes its
/// expired-certificate notices (its bundled list of certificate authorities) a moment after it
/// starts, so they can land while a test runs; they say nothing about the test and never count.
Class Packline.TestManager Extends %UnitTest.Manager
{

/// IPM's test phase (module.xml's Invoke, zpm "packline test -only"): Packline's tests from
/// <root>tests/iris, under this manager; an error when any test fails. (The IPM release Packline
/// installs, 0.10, cannot name a manager class on a UnitTest resource.)
ClassMethod RunModule(root As %String) As %Status
{
    set ^UnitTestRoot = ##class(%File).NormalizeDirectory(root_"tests/iris")
    set sc = ..RunTest(, "/nodelete")
    quit:$$$ISERR(sc) sc
    &sql(SELECT MAX(ID) INTO :id FROM %UnitTest_Result.TestInstance)
    &sql(SELECT COUNT(*) INTO :failed FROM %UnitTest_Result.TestSuite WHERE TestInstance = :id AND Status = 0)
    quit:+$get(failed) $$$ERROR($$$GeneralError, "Packline's tests FAILED (test run "_id_"); the failures are listed above")
    quit $$$OK
}

/// The run starts at messages.log's present size; each test then moves it on.
ClassMethod RunTest(testspec As %String, qspec As %String, ByRef userparam) As %Status
{
    set ^||PacklineLogSize = ##class(%File).GetFileSize(..LogFile())
    quit ##super(.testspec, .qspec, .userparam)
}

ClassMethod LogFile() As %String
{
    quit ##class(%SYSTEM.Util).ManagerDirectory()_"messages.log"
}

/// IRIS's checks after a test, without its messages.log check, which is done here instead.
Method CleanupSpecificProcVals(ByRef procVals As %String, kill As %String = 0) As %Status
{
    set check = ($get(procVals("MessageLogFileSize")) '= "")
    kill procVals("MessageLogFileSize")
    set sc = ##super(.procVals, kill)
    quit:'check sc
    set file = ..LogFile(), from = $get(^||PacklineLogSize, ##class(%File).GetFileSize(file))
    set sc = $$$ADDSC(sc, ..FatalSince(file, from, .now))
    // The next test starts from here.
    set ^||PacklineLogSize = now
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
        // IRIS's notices about its own expired certificate authorities are no test's doing.
        continue:(line [ "X.509 Certificate(s) have expired")||((line [ "] Certificate ") && (line [ " expired "))
        if (line ? 2N1"/"2N1"/"2N1"-"2N1":"2N1":"2N1":"3N.E) && ($piece(line, " ", 3) = 3) {
            set sc = $$$ADDSC(sc, $$$ERROR($$$GeneralError, "Fatal error logged in messages.log during the test: "_line))
        }
    }
    quit sc
}

}
