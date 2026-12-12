/// One hourly humidity reading (forecast) for a warehouse, as ingested from the weather source.
Class Packline.HumidityReading Extends %Persistent
{

Property locationId As %String [ Required ];

/// Local time of the warehouse
Property readingTime As %TimeStamp [ Required ];

/// Outdoor relative humidity, %
Property rh As %Integer;

/// Outdoor dew point, degrees C
Property dewC As %Numeric(SCALE = 1);

/// Humidity of that air inside the warehouse, at the warehouse's temperature, %:
/// what the damp-air rule judges (packline/weather.py)
Property inRH As %Integer;

Property tempC As %Numeric(SCALE = 1);

/// Probability of precipitation, %
Property rainPct As %Integer;

Property source As %String;

Index LocTime On (locationId, readingTime) [ Unique ];

}
