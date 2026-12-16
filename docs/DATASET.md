# Data card: Packline's own dataset

**In one line:** 468 generated hourly humidity and temperature readings, one per hour for 3
warehouse zones over the 156-hour forecast week (Fri 11 Dec 06:00 to Thu 17 Dec 17:00), in
`sample-data/zone-readings.csv`; setup loads them into SCO's custom object `ZoneReading`, and
Sam sees them on **Weather**, under **Readings inside**, **Sample readings (468 generated)**.

**They are generated sample readings, not a real site's sensors.** The contest data has orders,
stock and suppliers, but nothing about the air in the warehouse. These rows extend it: they
show what zone sensors in a climate-controlled store would read during the contest week, so
the sensor path has data on a fresh install.

## How the readings are made

`scripts/make-sample-readings.py` runs `src/python/packline/samples.py` and writes the file.
The same file comes out every run (a fixed random seed); `tests/test_samples.py` checks the
file in the repo is what the method makes. For each hour of the forecast and each zone:

| Step | What it does | Source |
|---|---|---|
| 1 Outdoor air | Temperature and dew point for the hour | The National Weather Service hourly forecast for the warehouse's coordinates (from the contest's `locations.csv`), issued Thu 10 Dec 2026: `tests/fixtures/nws-hourly-ctp-109-38-2026-12-10.json`, moved onto the contest week as the app's recorded mode moves it (`mock/weather_mock.py`) |
| 2 Air inside | The water in the inside air follows the outdoor air, as in the app's own estimate: one well-mixed room, the outdoor air replacing it 1.5 times an hour | US EPA, Exposure Factors Handbook 2011, chapter 19 (1.5 air changes an hour, non-residential buildings); ASHRAE Handbook, Fundamentals, chapter 16 (the mass balance) |
| 3 Zone temperature | Chocolate room: Sam's set point (12 °C by default); candy and cookie aisles: 18 °C | Callebaut, "Confectionery shelf life: good storage practices": "The ideal temperature for storing pure chocolate is between 12 and 18°C". The aisles' 18 °C, the warm end of that range, is an assumption: the GCCA candy manual says "There are no critical temperatures at which any type of candy must or must not be held." |
| 4 Humidity at that temperature | The inside air's relative humidity at the zone's temperature (Magnus formula, WMO constants) | WMO Guide to Instruments and Methods of Observation, annex 4.B |
| 5 Dehumidifier | Held at 55% or less | Global Cold Chain Alliance, Commodity Storage Manual, Candy: "Candies must be stored in rooms where the relative humidity (RH) can be accurately controlled"; its storage tables are for candies "held at 50-55% RH". 55% is the top of that band |
| 6 Sensor error | Plus or minus up to 2 points, drawn evenly, then rounded | Sensirion SHT31 humidity sensor: typical accuracy 2 %RH |

If Sam's set point is not 12 °C, setup (and a change in **Settings**) makes the samples again with
the same method at that temperature, as the estimate follows it.

## The file

`sample-data/zone-readings.csv`, 468 rows plus a header:

| Column | Meaning |
|---|---|
| `zone` | `CANDY`, `COOKIE` or `CHOC` |
| `zoneName` | Candy aisle, Cookie aisle, Chocolate room |
| `time` | start of the hour, warehouse local time, e.g. `2026-12-11 06:00` |
| `humidity` | relative humidity, % |
| `temperatureC` | the zone's temperature, °C |

## How setup loads it, and what the app does with it

- `Packline.Zones.LoadSamples` (called by `Packline.Setup`) writes the rows into `SC_Data.ZoneReading`
  with `source` = `sample` and uids such as `SAMPLE-CHOC-2026121107`. A rerun replaces them; real
  readings are never touched.
- **Weather** shows them folded under **Readings inside** with the line "Generated sample readings,
  not a real site's sensors. They raise no issue.", a low-to-high range per zone, and the chocolate
  room's sample beside the estimate: the sample peaks at 57%, the estimate (which assumes no
  dehumidifier) at 94%.
- **They count for nothing.** They never replace the estimate for an hour, never raise a damp-air
  issue (they are left out of `SC_Data.InsideHumidity`, which SCO's KPI `WarehouseHumidityHigh`
  reads) and never calibrate a zone. Only real readings do that: a sensor's
  (`POST /packline/zones/readings`) or a meter reading Sam types in on **Weather**. So a
  "measured" damp-air issue always rests on a real reading.

## The other custom objects Packline adds

| Object | One row | Rows on a fresh install |
|---|---|---|
| `SC_Data.WeatherReading` | one forecast hour at the warehouse, loaded by an SCO Data Integration pipeline (`src/di`) from api.weather.gov, or the recorded forecast above | 156 |
| `SC_Data.InsideHumidity` | one hour of estimated humidity inside, or a real reading: what SCO's damp-air KPI reads | one per forecast hour |

## ZoneReading columns

| Column | Meaning |
|---|---|
| `uid` | zone and hour, e.g. `CANDY-2026121108`; a sample's starts with `SAMPLE-` |
| `zoneId`, `zoneName` | the zone |
| `locationId` | the warehouse, `LOC-WARE-001` in the contest's `locations.csv` |
| `readingTime` | start of the hour, warehouse local time |
| `relativeHumidity` | % in the zone |
| `temperatureC` | optional for real readings; with 12 hours of them a zone is calibrated (`src/python/packline/fit.py`) |
| `source` | `sensor`, `meter` (a handheld meter reading typed in), or `sample` (generated, this dataset) |

Licence: the code and the generated file are MIT, as the repository. The forecast data is from
the US National Weather Service (public domain).
