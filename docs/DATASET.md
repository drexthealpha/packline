# Data card: Packline's own dataset

**In one line:** three files in `sample-data/` that extend the contest data: a lot number and a
bin for each of its 120 inventory lots (setup writes them into SCO's own `SC_Data.ProductInventory`,
whose `lotNumber` and `locationNumber` the contest leaves empty), the warehouse's 4 zones, and 468
generated hourly humidity readings for 3 zones over the forecast week (setup loads them into SCO's
custom object `ZoneReading`). Sam sees them on the **Lots** page (each lot's bin), in card 2's
Details (which zone the damp air reaches, and how many lots are stored there) and on **Weather**
(**Sample readings (468)**).

**All of it is generated sample data, not a real site's records or sensors.** It is made by a
documented method from the contest data, a real weather forecast and published storage figures,
and labelled as sample data wherever Sam sees it.

## The files

| File | Rows | What one row is |
|---|---|---|
| `zones.csv` | 4 | a zone: id, name, temperature, what it stores, the source of the temperature |
| `lot-locations.csv` | 120 | a contest lot (`productInventory.csv` id): its lot number and bin |
| `zone-readings.csv` | 468 | one hour in one zone with a sensor: humidity %, temperature °C |

`scripts/make-dataset.py` writes `lot-locations.csv` and `zone-readings.csv` with
`src/python/packline/samples.py`; `zones.csv` is written by hand. The same files come out every
run (a fixed random seed); `tests/test_samples.py` checks the files in the repo are what the
method makes.

## How each file is made

**zones.csv.** Chocolate room (`CHOC`): Sam's set point, 12 °C by default, the cool end of
"between 12 and 18°C" for chocolate (Callebaut, "Confectionery shelf life: good storage
practices"). Candy aisle, cookie aisle and dry goods aisle: 18 °C, the warm end of that range.
That is an assumption: the Global Cold Chain Alliance's candy manual says "There are no critical
temperatures at which any type of candy must or must not be held."

**lot-locations.csv.** From the contest's `productInventory.csv` and `products.csv`:

- zone by product category: Chocolate to the chocolate room, Candy to the candy aisle, Cookies to the
  cookie aisle, and a product named "Chocolate ..." (the chocolate-covered pretzels) to the chocolate
  room; everything else (nuts, snacks, cocoa mix, packaging) to the dry goods aisle;
- bin: `<zone>-<n>`, numbered within each zone in product, then expiry order (`CHOC-01` ...);
- lot number: `L<expiry as YYMMDD>-<product number><n>` (`L270104-041` for Gingerbread Cookies, PART004).

**zone-readings.csv.** For each hour of the National Weather Service hourly forecast for the
warehouse's coordinates (from the contest's `locations.csv`), issued Thu 10 Dec 2026
(`tests/fixtures/nws-hourly-ctp-109-38-2026-12-10.json`, moved onto the contest week as the app's
recorded mode moves it), and each zone with a sensor:

| Step | What it does | Source |
|---|---|---|
| 1 Air inside | The water in the inside air follows the outdoor air, as in the app's own estimate: one well-mixed room, the outdoor air replacing it 1.5 times an hour | US EPA, Exposure Factors Handbook 2011, chapter 19; ASHRAE Handbook, Fundamentals, chapter 16 (the mass balance) |
| 2 Humidity at the zone's temperature | Relative humidity of that air at the zone's temperature (zones.csv), Magnus formula | WMO Guide to Instruments and Methods of Observation, annex 4.B |
| 3 Dehumidifier | Only when Sam's dehumidifier setting is on: held at 55% or less. Off by default, as the estimate assumes | Global Cold Chain Alliance, Commodity Storage Manual, Candy: "Candies must be stored in rooms where the relative humidity (RH) can be accurately controlled"; its tables are for candies "held at 50-55% RH" |
| 4 Sensor error | Plus or minus up to 2 points, drawn evenly, then rounded | Sensirion SHT31 humidity sensor: typical accuracy 2 %RH |

When Sam's set point or dehumidifier setting is not the default, setup (and a change in
**Settings**) makes the readings again with the same method, so the readings and the estimate
keep one set of assumptions.

## How setup loads it, and what the app does with it

- `Packline.Zones.LoadLots` (called by `Packline.Setup`) writes each lot's number and bin into
  `SC_Data.ProductInventory.lotNumber` and `locationNumber`; a lot that has its own values keeps them.
- `Packline.Zones.LoadSamples` writes the readings into `SC_Data.ZoneReading` with `source` = `sample`
  and uids such as `SAMPLE-CHOC-2026121107`; a rerun replaces them, real readings are never touched.
- **Card 2 and the damp-air SOP** (`samples.exposure`): the spell's peak at the chocolate room's
  temperature is carried to each zone's own temperature (the same water in the air). On the recorded
  forecast: "Damp air reaches the chocolate room (12 °C, about 94%): 21 lots, 30,337 units", while
  the 18 °C aisles stay at 64% or less, under the 65% line. The SOP's impact on the damp-air issue in
  SCO says the same.
- **Lots**: the next lot and each line of a pick plan show the lot's bin and number, labelled
  "Lot numbers and bins are Packline's sample data"; the next-lot API's pick plan says
  "lot ... in bin ..." (`find`).
- **Weather**: the readings, folded under **Readings inside**, labelled "Generated sample readings,
  not a real site's sensors. They raise no issue.", with the chocolate room's sample beside the
  estimate. They never replace the estimate for an hour, never raise a damp-air issue (they are left
  out of `SC_Data.InsideHumidity`, which SCO's KPI `WarehouseHumidityHigh` reads) and never calibrate
  a zone. Only real readings do that: a sensor's (`POST /packline/zones/readings`) or a meter reading
  Sam types in, so a "measured" damp-air issue always rests on a real reading.

## The other custom objects Packline adds

| Object | One row | Rows on a fresh install |
|---|---|---|
| `SC_Data.WeatherReading` | one forecast hour at the warehouse, loaded by an interoperability pipeline in SCO's production (`src/di`) from api.weather.gov, or the recorded forecast above | 156 |
| `SC_Data.InsideHumidity` | one hour of estimated humidity inside, or a real reading: what SCO's damp-air KPI reads | one per forecast hour |
| `SC_Data.ZoneReading` | one hourly reading in a zone: `source` is `sensor`, `meter` (typed in from a handheld meter) or `sample` (this dataset) | 468 samples |

Licence: the code and the generated files are MIT, as the repository. The forecast data is from
the US National Weather Service (public domain).
