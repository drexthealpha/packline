/// SCO Data Integration pipeline "Readings", business service: humidity readings taken inside
/// the warehouse into SCO's custom object ZoneReading. Its input is the readings, checked
/// already (packline.zones.readings_from), as a JSON list in an Ens.StringContainer; each
/// becomes a request message for the pipeline's business process, which maps it onto
/// ZoneReading through the DTL and saves it. It answers {"saved", "uids", "error"} as JSON in
/// an Ens.StringContainer, counting what SCO holds afterwards. No adapter: Packline.Zones.Save
/// calls it (Ens.Director.CreateBusinessService) for a reading typed in on the Weather page or
/// sent to POST /packline/zones/readings. Files come in through ReadingsFileService.
Class Packline.Integration.BS.ReadingsService Extends Ens.BusinessService
{

Parameter PROCESS = "Packline.Integration.BP.ReadingProcess";

Method OnProcessInput(pInput As %RegisteredObject, Output pOutput As %RegisteredObject) As %Status
{
    set pOutput = ##class(Ens.StringContainer).%New(..Send(pInput.StringValue))
    quit $$$OK
}

/// Sends each reading (a JSON list of ZoneReading rows) through the pipeline and answers what
/// SCO holds afterwards, as JSON {"saved", "uids", "error"}.
Method Send(rowsJson As %String) As %String
{
    set rows = ##class(%DynamicArray).%FromJSON(rowsJson), uids = [], saved = 0, err = ""
    set it = rows.%GetIterator()
    while it.%GetNext(, .r) {
        set m = ##class(Packline.Integration.Message.ReadingRequest).%New()
        for p = "uid", "zoneId", "zoneName", "locationId", "readingTime", "relativeHumidity", "temperatureC", "source" {
            set $property(m, p) = $select(r.%GetTypeOf(p) = "null": "", 1: r.%Get(p))
        }
        set sc = ..SendRequestSync(..#PROCESS, m, .ignored, 30)
        if $$$ISERR(sc) set err = $system.Status.GetErrorText(sc) quit
        do uids.%Push(r.uid)
        set:##class(SC.Data.ZoneReading).uidIndexExists(r.uid) saved = saved + 1
    }
    if err = "", saved < uids.%Size() set err = "SCO's Data Integration pipeline Readings saved "_saved_" of "_uids.%Size()_" readings; the production's event log says why"
    quit {"saved":(saved), "uids":(uids), "error":(err)}.%ToJSON()
}

}
