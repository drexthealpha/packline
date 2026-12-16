/// Packline.TestManager fails a test for a severity-3 line written to messages.log while it
/// ran, and not for one already there (IRIS writes two at every start, so after a restart IRIS's
/// own check failed every test). Checked on a log file of the test's own.
/// Run with scripts/test-iris.sh.
Class Packline.Test.LogCheck Extends Packline.Test.Case
{

Method TestOnlyLinesWrittenDuringTheTestCount()
{
    set file = ##class(%File).TempFilename("log")
    set f = ##class(%Stream.FileCharacter).%New()
    do f.LinkToFile(file)
    do f.WriteLine("12/16/26-14:15:47:539 (1062) 3 [Utility.Event] 1 SSL/TLS, X.509 Certificate(s) have expired.")
    do f.WriteLine("12/16/26-14:15:48:001 (1062) 0 [Utility.Event] Startup complete")
    do $$$AssertStatusOK(f.%Save())
    set start = ##class(%File).GetFileSize(file)
    // Nothing new: the startup's fatal line does not count.
    do $$$AssertStatusOK(##class(Packline.TestManager).FatalSince(file, start, .now), "an old fatal line is not the test's")
    do $$$AssertEquals(now, start)
    // A fatal line written during the test counts, once; a plain line does not.
    do f.MoveToEnd()
    do f.WriteLine("12/16/26-15:00:00:000 (2001) 1 [Generic.Event] a warning")
    // IRIS's notices about its expired certificate authorities, written a moment after a
    // start, can land during a test: they never count.
    do f.WriteLine("12/16/26-15:00:00:500 (1052) 3 [Utility.Event] 1 SSL/TLS, X.509 Certificate(s) have expired. See messages.log for details.")
    do f.WriteLine("12/16/26-15:00:00:501 (1052) 3 [Utility.Event] Certificate 1164660820 Issuer CN=Entrust Root Certification Authority (Subject CN=Entrust) expired 19 days ago (2026-11-27).")
    do f.WriteLine("12/16/26-15:00:01:000 (2001) 3 [Generic.Event] the test broke something")
    do $$$AssertStatusOK(f.%Save())
    set sc = ##class(Packline.TestManager).FatalSince(file, start, .now)
    do $$$AssertStatusNotOK(sc, "a fatal line written during the test fails it")
    set text = $system.Status.GetErrorText(sc)
    do $$$AssertTrue(text [ "the test broke something", text)
    do $$$AssertTrue(text '[ "Certificate", "and names only the test's line, not the certificate notices")
    do $$$AssertEquals(now, ##class(%File).GetFileSize(file))
    // A log that got smaller (rotated) is read from its start.
    do $$$AssertStatusNotOK(##class(Packline.TestManager).FatalSince(file, now + 1000, .now), "a rotated log is read from its start")
    kill f
    do ##class(%File).Delete(file)
}

}
