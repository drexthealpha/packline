/// SCO Data Integration pipeline "Weather", business service: the file source. It polls the
/// pipeline's folder (Packline.WeatherIntegration.Folder) for the forecast CSV, reads each row
/// after the header into a request message and sends it to the pipeline's business process.
/// The file stays in place and is read once per write (the adapter keeps a record of each
/// file and its time). Once the file is read it records the file's number, which
/// Packline.WeatherIntegration.Load waits for.
Class Packline.Integration.BS.WeatherService Extends Ens.BusinessService
{

Parameter ADAPTER = "EnsLib.File.InboundAdapter";

Method OnInit() As %Status
{
    Set ..Adapter.FilePath = ##class(Packline.WeatherIntegration).Folder()
    Set ..Adapter.FileSpec = ##class(Packline.WeatherIntegration).#FILE
    Set ..Adapter.DeleteFromServer = 0
    Quit $$$OK
}

Method OnProcessInput(pInput As %FileCharacterStream, Output pOutput As %RegisteredObject) As %Status
{
    Set tSC = $$$OK
    Set tResponse = ""
    Set tSeq = $Get(^Packline("WeatherDI", "sent"))
    Try {
        Set tHeaderDone = 0
        While 'pInput.AtEnd {
            Set tLine = $ZStrip(pInput.ReadLine(), "<>WC")
            Continue:tLine=""
            If 'tHeaderDone { Set tHeaderDone = 1  Continue }
            Set tRequest = ##class(Packline.Integration.Message.WeatherRequest).%New()
            Set tRequest.uid = $ZStrip($Piece(tLine, ",", 1), "<>WC")
            Set tRequest.locationId = $ZStrip($Piece(tLine, ",", 2), "<>WC")
            Set tRequest.readingTime = $ZStrip($Piece(tLine, ",", 3), "<>WC")
            Set tRequest.relativeHumidity = $ZStrip($Piece(tLine, ",", 4), "<>WC")
            Set tRequest.temperatureC = $ZStrip($Piece(tLine, ",", 5), "<>WC")
            Set tRequest.dewPointC = $ZStrip($Piece(tLine, ",", 6), "<>WC")
            Set tRequest.rainPct = $ZStrip($Piece(tLine, ",", 7), "<>WC")
            Set tRequest.source = $ZStrip($Piece(tLine, ",", 8), "<>WC")
            Set tSC = ..SendRequestSync("Packline.Integration.BP.WeatherProcess", tRequest, .tResponse)
            Quit:$$$ISERR(tSC)
        }
        Set:($IsObject(tResponse)) pOutput = tResponse
    } Catch ex {
        Set tSC = ex.AsStatus()
    }
    Set ^Packline("WeatherDI", "done") = tSeq
    Quit tSC
}

}
