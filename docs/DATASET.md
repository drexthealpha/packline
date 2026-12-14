# Data card: zone sensor readings

Packline's own dataset, made for this entry. It extends the CrunchCo contest data with what
that data does not have: humidity measured inside the warehouse.

| | |
|---|---|
| What | Hourly readings from four humidity sensors inside the CrunchCo Distribution Center (`LOC-WARE-001`) |
| Period | Fri 4 Dec 2026 07:00 to Fri 11 Dec 2026 07:00 (168 hourly readings, the last at 06:00), warehouse local time |
| Rows | 672: 4 zones x 168 hours |
| Made by | `src/python/packline/zones.py` (`generate`, seed 11); `PYTHONPATH=src/python python3 -m packline zones --out DIR` writes `DIR/zoneReadings.csv` |
| Checksum | sha256 `8ab48d10200b702ac06cb4376955a3b507480d299a045c06577a388965131a72` (checked by `tests/test_zones.py`) |
| Loaded by | `setup.sh` and `./setup.sh --ipm` (`Packline.Setup.Run` calls `Packline.Zones.Load`): the custom object `ZoneReading` is defined in SCO's data model, then the file is loaded into `SC_Data.ZoneReading` |
| Used by | `GET /packline/zones` and the Weather page's "Zone sensors" table |
| Licence | Same as the repository (MIT) |

## Columns

| Column | Type | Meaning |
|---|---|---|
| `uid` | string | zone and hour, e.g. `CANDY-2026120910` |
| `zoneId` | string | `DOCK`, `CANDY`, `COOKIE`, `CHOC` |
| `zoneName` | string | Receiving dock, Candy aisle, Cookie aisle, Chocolate room |
| `locationId` | string | `LOC-WARE-001`, the warehouse in the contest's `locations.csv` |
| `readingTime` | datetime | start of the hour, `YYYY-MM-DD HH:MM:SS`, local time |
| `relativeHumidity` | integer | % measured in the zone |
| `temperatureC` | number | air temperature in the zone, °C |

## How it is made

The readings are synthetic, not measured. Each zone has a base humidity and takes a share of
the damp that comes in at the dock, plus noise from a seeded random number generator:

- Dock doors open for receiving on weekdays 07:00 to 15:00: the dock takes 10% more.
- A warm, wet front on Wed 9 Dec, 10:00 to 15:00: the dock takes another 20%.
- The candy aisle, next to the dock, takes 60% of that extra; the cookie aisle 35%; the
  chocolate room, kept cool, 10%.

So the week holds one damp spell in a storage zone (the candy aisle, Wed 9 Dec, 10:00 to
15:00), and the dock is damp during receiving hours. Packline judges the zones with the same
rule as the forecast (60% or more for 3 hours, `^Packline("HumidityThreshold")`).

## Limits

- Made-up numbers with a simple story, for the contest; not a model of real sensors.
- `readingTime` is warehouse local time (EST, UTC-5). SCO's REST API for the object
  (`/api/SC/scdata/v1/zonereadings`) treats DateTime as UTC and marks it `Z`; Packline reads it with SQL.
- One week, one warehouse, four zones. It ends where the contest data ends (11 Dec 2026),
  the today every page uses (a live forecast is moved onto that week too).
