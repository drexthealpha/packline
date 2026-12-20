# Packline: more detail

The [README](../README.md) has the install, the walk and the Bonus Table. This page has the rest.

## Setup options

- Setup loads the data unjournaled, then turns journalling back on. `--stop`/`--start` keep the data; `--reset` deletes it; `--today` uses the server's date; `--live`, today's forecast.
- Setup copies the code: after any code change, run `./setup.sh` again: about 1 minute, keeping the data and compiling only the classes that changed. For `src/ui`, first run `npm ci && npm run build` there (Node.js 20.19+).


## How the numbers are worked out

- **Arrival chances:** a supplier's past deliveries in by each day; with few, pulled towards all suppliers' average (empirical Bayes).
  Error on held-back deliveries (Brier score, lower is better): 0.264 to 0.173 for overdue shipments, 0.056 unchanged otherwise.

## References

- [Contest data](https://github.com/isc-chlangle/sc-developer-contest-setup) (commit 90f15b9); [`DATASET.md`](DATASET.md).
- [SCO 2026.1 documentation](https://docs.intersystems.com/supplychain20261/csp/docbook/DocBook.UI.Page.cls).
- [NWS API](https://www.weather.gov/documentation/services-web-api); [UCI Appliances Energy Prediction](https://doi.org/10.24432/C5VC8G) (Candanedo 2017, CC BY 4.0: `tests/fixtures/uci-appliances-energy-hourly.csv`); [GCCA candy storage](https://www.gcca.org/system/files/Candy_4_0.pdf); [EPA air exchange](https://www.epa.gov/sites/default/files/2015-09/documents/efh-chapter19.pdf).
