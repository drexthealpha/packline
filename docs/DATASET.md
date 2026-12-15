# Data card: Packline's additions to the CrunchCo data

The contest data has orders, stock and suppliers, but nothing about the air in or around the
warehouse. Packline adds three custom objects to SCO's data model (through SCO's data model API),
so Sam's third problem, damp air, rests on data SCO holds. **No row in them is made up**: the
forecast is real National Weather Service data, the inside humidity is worked out from it, and
the zone sensor table stays empty until a real sensor sends readings.

| Object | What one row is | Where it comes from | Rows on a fresh install |
|---|---|---|---|
| `SC_Data.WeatherReading` | one forecast hour at the warehouse: humidity, temperature, dew point, chance of rain | api.weather.gov for the warehouse's coordinates in the contest's `locations.csv`, loaded hourly by an SCO Data Integration pipeline in SCO's production (`src/di`: business service, HTTP business operation, message, DTL, business process). The recorded mode replays a forecast recorded on Thu 10 Dec 2026 (`tests/fixtures/nws-hourly-ctp-109-38-2026-12-10.json`, served by `mock/weather_mock.py`) | 156 |
| `SC_Data.InsideHumidity` | one hour of estimated humidity inside: forecast air at the chocolate room set point (12 °C, the cool end of the 12–18 °C chocolate storage range; a setting), or a sensor's reading | `Packline.Humidity` (`src/python/packline/weather.py`, `zones.py`); the cube `PacklineDampAir` and the issue KPI `WarehouseHumidityHigh` read it | one per forecast hour |
| `SC_Data.ZoneReading` | one hourly humidity reading in a warehouse zone, from a sensor or typed in from a handheld meter | `POST /packline/zones/readings` (`Packline.Zones.Save`). **Setup loads none**: the contest asks for a weather source, not sensors | 0 |

## ZoneReading columns

| Column | Type | Meaning |
|---|---|---|
| `uid` | string | zone and hour, e.g. `CANDY-2026121108`; a second reading for the hour replaces the first |
| `zoneId` | string | any zone id; `DOCK`, `CANDY`, `COOKIE`, `CHOC` get names (the dock holds no stock and raises nothing) |
| `locationId` | string | the warehouse, `LOC-WARE-001` in the contest's `locations.csv` |
| `readingTime` | datetime | start of the hour, warehouse local time |
| `relativeHumidity` | integer | % in the zone |
| `temperatureC` | number | optional; with 12 hours of them a zone is calibrated (`src/python/packline/fit.py`) |
| `source` | string | `sensor` (the default), or `meter`: a handheld humidity meter's reading Sam typed in on the Weather page |

A reading for a storage zone, from a sensor or a handheld meter, counts for its hour instead of the forecast estimate;
three damp readings in a row raise that zone's own SCO issue. The README's "Own dataset" step
sends three.

Licence: the code that makes these rows is MIT, as the repository. The forecast data is from the
US National Weather Service (public domain).
