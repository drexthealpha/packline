import csv
import os

from packline import remap


def _rows(path):
    with open(path, newline="", encoding="utf-8-sig") as f:
        return list(csv.reader(f))


def test_every_contest_file_is_mapped(dataset):
    files = sorted(f for f in os.listdir(dataset) if f.endswith(".csv"))
    assert files == sorted(remap.LOAD_ORDER)
    assert set(remap.SPEC) == set(remap.LOAD_ORDER)


def test_headers_become_sc_data_columns(remapped):
    assert _rows(os.path.join(remapped, "purchaseOrders.csv"))[0] == [
        "uid", "SupplierId", "orderStatus", "orderPlacedDate", "shipToLocationId",
        "OrderValue", "orderCurrency", "requestedShipDate", "requestedDeliveryDate"]
    assert _rows(os.path.join(remapped, "productInventory.csv"))[0] == [
        "uid", "siteLocationId", "ProductId", "Quantity", "quantityUom", "expirationDate"]
    ss = _rows(os.path.join(remapped, "supplyShipments.csv"))[0]
    assert "deliveredDateTime" in ss and "committedTimeOfArrival" in ss


def test_columns_sc_data_lacks_are_dropped(remapped):
    assert "ImageUrl" not in _rows(os.path.join(remapped, "products.csv"))[0]
    assert "Type" not in _rows(os.path.join(remapped, "salesOrders.csv"))[0]


def test_row_counts_survive(dataset, remapped):
    for name in remap.LOAD_ORDER:
        src = [r for r in _rows(os.path.join(dataset, name))[1:] if any(c.strip() for c in r)]
        assert len(_rows(os.path.join(remapped, name))) - 1 == len(src), name


def test_boolean_column_becomes_bit(remapped):
    rows = _rows(os.path.join(remapped, "BOM.csv"))
    col = rows[0].index("isAlternate")
    assert {r[col] for r in rows[1:]} <= {"0", "1"}


def test_unknown_header_is_refused():
    import pytest
    with pytest.raises(ValueError):
        list(remap.remap_rows("carriers.csv", [["ID", "Name", "Surprise"], ["a", "b", "c"]]))
