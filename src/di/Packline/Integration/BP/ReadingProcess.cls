/// SCO Data Integration pipeline "Readings", business process: opens the ZoneReading with the
/// request's uid (zone and hour) or makes a new one, runs the DTL onto it and saves it. A
/// reading SCO does not take is logged in the production's event log; the business service
/// counts what SCO holds afterwards and says so.
Class Packline.Integration.BP.ReadingProcess Extends Ens.BusinessProcessBPL [ ClassType = persistent ]
{

XData BPL [ XMLNamespace = "http://www.intersystems.com/bpl" ]
{
<process language='objectscript' request='Packline.Integration.Message.ReadingRequest' height='2000' width='2000' >
<sequence xend='200' yend='400' >
  <scope name='Transform and save ZoneReading' xpos='200' ypos='250' >
    <code name='Transform and save' xpos='200' ypos='350' >
      <![CDATA[
        Set tTarget = ##class(SC.Data.ZoneReading).uidIndexOpen(request.uid)
        If '$IsObject(tTarget) { Set tTarget = ##class(SC.Data.ZoneReading).%New() }
        Set status = ##class(Packline.Integration.DTL.ReadingTransformation).Transform(request, .tTarget)
        If $$$ISOK(status) { Set status = tTarget.%Save() }
        If $$$ISERR(status) { Throw ##class(%Exception.StatusException).CreateFromStatus(status) }
      ]]>
    </code>
    <faulthandlers>
      <catchall xpos='200' ypos='450' >
        <code name='Log skipped reading' xpos='200' ypos='550' >
          <![CDATA[
            Do ##class(Ens.Util.Log).LogError($classname(), "OnFailure", "Reading not saved - "_$System.Status.GetErrorText(..%Context.%LastError))
          ]]>
        </code>
      </catchall>
    </faulthandlers>
  </scope>
</sequence>
</process>
}

Storage Default
{
<Type>%Storage.Persistent</Type>
}

}
