/// SCO Data Integration pipeline "Weather", business process: opens the WeatherReading with the
/// request's uid (or makes a new one), runs the DTL onto it and saves it. A row that fails is
/// logged in the production's event log and skipped; the rest of the file goes on.
Class Packline.Integration.BP.WeatherProcess Extends Ens.BusinessProcessBPL [ ClassType = persistent ]
{

XData BPL [ XMLNamespace = "http://www.intersystems.com/bpl" ]
{
<process language='objectscript' request='Packline.Integration.Message.WeatherRequest' height='2000' width='2000' >
<sequence xend='200' yend='400' >
  <scope name='Transform and save WeatherReading' xpos='200' ypos='250' >
    <code name='Transform and save' xpos='200' ypos='350' >
      <![CDATA[
        Set tTarget = ##class(SC.Data.WeatherReading).uidIndexOpen(request.uid)
        If '$IsObject(tTarget) { Set tTarget = ##class(SC.Data.WeatherReading).%New() }
        Set status = ##class(Packline.Integration.DTL.WeatherTransformation).Transform(request, .tTarget)
        If $$$ISOK(status) { Set status = tTarget.%Save() }
        If $$$ISERR(status) { Throw ##class(%Exception.StatusException).CreateFromStatus(status) }
      ]]>
    </code>
    <faulthandlers>
      <catchall xpos='200' ypos='450' >
        <code name='Log skipped row' xpos='200' ypos='550' >
          <![CDATA[
            Do ##class(Ens.Util.Log).LogError($classname(), "OnFailure", "Skipped forecast row - "_$System.Status.GetErrorText(..%Context.%LastError))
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
