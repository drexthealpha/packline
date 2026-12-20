# Packline: more detail

The [README](../README.md) has the install, the walk and the Bonus Table. This page has the rest.

## Setup options

- Setup loads the data unjournaled, then turns journalling back on. `--stop`/`--start` keep the data; `--reset` deletes it; `--today` uses the server's date; `--live`, today's forecast; `--ipm` and `--registry` install with IPM, from this folder or from the registry.
- Setup copies the code: after any code change, run `./setup.sh` again: about 1 minute, keeping the data and compiling only the classes that changed. For `src/ui`, first run `npm ci && npm run build` there (Node.js 20.19+).


## How the numbers are worked out

- **Arrival chances:** a supplier's past deliveries in by each day; with few, pulled towards all suppliers' average (empirical Bayes).
  Error on held-back deliveries (Brier score, lower is better): 0.264 to 0.173 for overdue shipments, 0.056 unchanged otherwise.

## Humidity inside

- The chocolate room's 12 °C is the cool end of Callebaut's 12 to 18 °C.
- It is the worst case: no dehumidifier, outdoor air coming in 1.5 times an hour (EPA commercial mean); at 18 °C the same air is 64%, so the card says to warm the room.
- Checked against 3,290 measured hours of a real building ([UCI](https://doi.org/10.24432/C5VC8G)), it was 0.6 points low in the empty room, typically within 5. Rooms with people read up to 15 higher (people add water).

## Weather

- **Weather**: a real National Weather Service forecast issued 10 Dec for the warehouse, moved onto the contest week, as the contest data ends Fri 11 Dec.
  Live uses today's forecast, set in the **Settings** panel (sidebar, or `#/settings`); with no damp spell ahead the Plan says "No damp air forecast for the next 7 days".

## Community Idea

Weather says "Working" when the damp-air warning is current, or "Not working" when it rests on an older forecast; then press **Check the forecast now**.

## References

- [Contest data](https://github.com/isc-chlangle/sc-developer-contest-setup) (commit 90f15b9); [`DATASET.md`](DATASET.md).
- [SCO 2026.1 documentation](https://docs.intersystems.com/supplychain20261/csp/docbook/DocBook.UI.Page.cls).
- [NWS API](https://www.weather.gov/documentation/services-web-api); [UCI Appliances Energy Prediction](https://doi.org/10.24432/C5VC8G) (Candanedo 2017, CC BY 4.0: `tests/fixtures/uci-appliances-energy-hourly.csv`); [GCCA candy storage](https://www.gcca.org/system/files/Candy_4_0.pdf); [EPA air exchange](https://www.epa.gov/sites/default/files/2015-09/documents/efh-chapter19.pdf).
