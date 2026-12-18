/// A supplier call stays open until every order the call card asked about has an answer:
/// each PO owed by Fri 18 Dec and each shipment past its PO date. One call can answer several
/// at once, with a date for each or "on time as planned". Works on Prairie Crunch Snacks
/// (SUP-0005), whose card asks about 11 POs and 3 overdue shipments. The call line and its
/// answers are the test's own (the sandbox of Packline.Test.Case); the PO dates a call writes
/// are put back after each test.
/// Run with scripts/test-iris.sh.
Class Packline.Test.Call Extends Packline.Test.Case
{

Parameter SUP = "SUP-0005";

/// The sandbox's call line for the supplier (DOTEST-2026-12-11-call-SUP-0005).
Method Line() As %String
{
    quit ##class(Packline.Actions).Line()_"2026-12-11-call-"_..#SUP
}

/// The call line open, with no answers yet, as on a fresh install: the sandbox starts so.
Method Fresh()
{
    do $$$AssertEquals($extract(..Line(), 1, 7), "DOTEST-", "the test's own call line")
}

Method Post(body As %String, Output status As %Integer) As %DynamicObject
{
    quit ##class(Packline.Test.API).Call("POST", "/suppliers/"_..#SUP_"/call", body, .status, , "application/json")
}

Method LineStatus() As %String
{
    set line = ..Line()
    &sql(SELECT status INTO :st FROM SC_Data.Issue WHERE uid = :line)
    quit $get(st)
}

/// Calls still to make on the plan (the supplier card's callsLeft, the menu's count).
Method CallsLeft() As %Integer
{
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json())
    set it = b.cards.%GetIterator()
    while it.%GetNext(, .c) { return:c.kind="suppliers" +c.callsLeft }
    quit -1
}

Method TestOneDateKeepsTheCallOpen()
{
    do ..Fresh()
    set before = ..CallsLeft()
    set asks = ##class(%DynamicArray).%FromJSON(##class(Packline.Actions).Asks(..#SUP))
    do $$$AssertEquals(asks.%Size(), 14, "the card asks about 11 POs and 3 overdue shipments")
    set r = ..Post("{""ref"":""9c2e279b"",""date"":""2026-12-17""}", .code)
    do $$$AssertEquals(code, 200)
    do $$$AssertEquals(r.status, "open", "one PO answered: the call stays open")
    do $$$AssertEquals(r.answered_"/"_r.asked, "1/14")
    do $$$AssertEquals(r.left.%Size(), 13, "13 orders still to confirm")
    do $$$AssertEquals(..LineStatus(), "open", "SCO keeps the call line open")
    &sql(SELECT TO_CHAR(committedDeliveryDate,'YYYY-MM-DD') INTO :d FROM SC_Data.PurchaseOrder WHERE uid = '9c2e279b-358d-4d10-88ce-0f309e8a6ee4')
    do $$$AssertEquals(d, "2026-12-17", "the date is in SCO's PO")
    do $$$AssertEquals(..CallsLeft(), before, "the plan still counts the supplier")
    set line = ..Line()
    &sql(SELECT issueData INTO :raw FROM SC_Data.Issue WHERE uid = :line)
    set step = {}.%FromJSON(raw).nextStep
    do $$$AssertTrue(step [ "1 of 14 answered", step)
}

/// One call answers the rest: a new date for one shipment (named by its PO, as its label
/// reads), on time for one PO, and on time as planned for every other order.
Method TestOneCallAnswersSeveral()
{
    do ..Fresh()
    set before = ..CallsLeft()
    set r = ..Post("{""ref"":""9c2e279b"",""date"":""2026-12-17""}", .code)
    set r = ..Post("{""note"":""Rest as planned."",""answers"":[{""ref"":""26af9348"",""date"":""2026-12-16""},{""ref"":""714e5d52"",""onTime"":true}],""rest"":""onTime""}", .code)
    do $$$AssertEquals(code, 200)
    do $$$AssertEquals(r.answered_"/"_r.asked, "14/14", "every order answered")
    do $$$AssertEquals(r.status, "closed", "the call line is closed")
    do $$$AssertEquals(..LineStatus(), "closed")
    // The two shipments still past their date are still coming, never "on time".
    do $$$AssertTrue((r.note [ "On time as planned: 10 orders") && (r.note [ "Late, still coming, no new date: 4 Dec PO ($900) by FedEx, 7 Dec PO ($2,115) by DHL."), r.note)
    set line = ..Line()
    &sql(SELECT issueData INTO :raw FROM SC_Data.Issue WHERE uid = :line)
    do $$$AssertEquals({}.%FromJSON(raw).nextStep, "14 of 14 answered: nothing left to confirm.")
    do $$$AssertEquals(r.savedInSco.object, "SupplyShipment", "the shipment's new arrival is in SCO")
    do $$$AssertEquals(..CallsLeft(), before - 1, "one call fewer on the plan")
}

/// README step 4 as Sam does it: one new date, then a second call with only "Rest on time as
/// planned". The closed line's next step and the Issues page then read 14 of 14, not the
/// first call's "1 of 14 answered. Still to confirm" list.
Method TestSecondCallRestOnTimeLeavesCurrentText()
{
    do ..Fresh()
    set r = ..Post("{""ref"":""9c2e279b"",""date"":""2026-12-17""}", .code)
    do $$$AssertEquals(r.answered_"/"_r.asked, "1/14")
    set r = ..Post("{""rest"":""onTime""}", .code)
    do $$$AssertEquals(code, 200)
    do $$$AssertEquals(r.status, "closed", "the second call closes the line")
    do $$$AssertEquals(r.answered_"/"_r.asked, "14/14")
    do $$$AssertTrue((r.note [ "On time as planned: 10 orders") && (r.note [ "Late, still coming, no new date: 29 Nov PO ($1,230) by DHL"), r.note)
    set line = ..Line()
    &sql(SELECT issueData INTO :raw FROM SC_Data.Issue WHERE uid = :line)
    set step = {}.%FromJSON(raw).nextStep
    do $$$AssertEquals(step, "14 of 14 answered: nothing left to confirm.", "SCO's issue record")
    // The Issues page reads the same.
    set list = ##class(Packline.Test.API).Call("GET", "/issues", "", .code)
    set it = list.issues.%GetIterator(), row = ""
    while it.%GetNext(, .i) { if i.uid = ..Line() set row = i quit }
    do $$$AssertTrue($isobject(row), "the line is on the Issues page")
    do $$$AssertEquals(row.status, "closed")
    do $$$AssertTrue(row.nextStep '[ "Still to confirm", row.nextStep)
    do $$$AssertTrue(row.nextStep [ "14 of 14 answered", row.nextStep)
}

/// A bad answer is a 400 and nothing is logged or answered.
Method TestBadAnswers()
{
    do ..Fresh()
    set calls = ##class(Packline.Test.API).Calls(..#SUP)
    for body = "{""answers"":{""ref"":""9c2e279b""}}", "{""answers"":[{""ref"":""9c2e279b""}]}",
               "{""answers"":[{""ref"":""nope"",""onTime"":true}]}", "{""rest"":""late""}",
               "{""answers"":[{""ref"":""9c2e279b"",""date"":""2027-06-01""}]}" {
        set r = ..Post(body, .code)
        do $$$AssertEquals(code, 400, body_" is a 400")
    }
    do $$$AssertEquals(##class(Packline.Test.API).Calls(..#SUP), calls, "no call logged")
    do $$$AssertEquals(##class(Packline.Actions).Answers(..#SUP).%Size(), 0, "no answer recorded")
}

}
