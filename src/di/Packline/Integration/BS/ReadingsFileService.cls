/// SCO Data Integration pipeline "Readings", file source: polls the readings folder (setup
/// makes it: /external/readings-in in the SCO container, ^Packline("ReadingsDir")) for CSV
/// files, as a sensor logger or a meter log exports them: a header row (zone, time, humidity;
/// temperatureC and source if there), one reading per row. Each file is checked whole
/// (packline.zones.readings_from_csv: one bad row loads nothing), then every reading goes
/// through the same message, DTL and business process as ReadingsService's. The file is moved
/// to the folder's loaded/ subfolder either way; what happened to it is kept for the Weather
/// page (^Packline("ReadingsFile")) and, if it failed, logged in the production's event log.
Class Packline.Integration.BS.ReadingsFileService Extends Packline.Integration.BS.ReadingsService
{

Parameter ADAPTER = "EnsLib.File.InboundAdapter";

Method OnInit() As %Status
{
    set dir = $get(^Packline("ReadingsDir"))
    set:dir'="" ..Adapter.FilePath = dir, ..Adapter.ArchivePath = dir_"loaded/"
    set ..Adapter.FileSpec = "*.csv"
    quit $$$OK
}

Method OnProcessInput(pInput As %RegisteredObject, Output pOutput As %RegisteredObject) As %Status
{
    // pInput: the file, as the File inbound adapter hands it (a character stream).
    set name = ##class(%File).GetFilename(pInput.Attributes("Filename"))
    set text = "", out = {}
    do pInput.Rewind()
    while 'pInput.AtEnd { set text = text_pInput.Read(32000) }
    set checked = ##class(%DynamicObject).%FromJSON(##class(Packline.Zones).FromCsv(text))
    if checked.error '= "" {
        set out = {"saved":0, "error":(checked.error)}
    } else {
        set out = ##class(%DynamicObject).%FromJSON(..Send(checked.rows.%ToJSON()))
        do ##class(Packline.Zones).Fed(out.uids.%ToJSON())
    }
    do:out.error'="" ##class(Ens.Util.Log).LogError($classname(), "OnProcessInput", name_": "_out.error)
    set ^Packline("ReadingsFile") = {"file":(name), "at":($zdatetime($horolog, 3, 2)), "saved":(out.saved), "error":(out.error)}.%ToJSON()
    quit $$$OK
}

}
