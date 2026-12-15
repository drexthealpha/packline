"""The arrival chances are checked on deliveries they did not see: each delivery in the contest
data is scored against the 20 its supplier made before its day (forecast.backtest). Evening a
supplier's few cases out with every supplier's (forecast.pool) must do no worse than its own
counts alone, by the Brier score (mean squared gap between chance and outcome, 0 is perfect)."""
from packline import forecast


def test_evened_out_chances_are_no_worse_on_held_out_deliveries(data):
    got = forecast.backtest(data, "2026-12-11")
    due, over = got["due"], got["overdue"]
    # Every delivery with 5 or more before it, at each day late from 0 to 6: 11,305 scores.
    assert due["n"] == 11305 and over["n"] == 3715
    assert due["evened"] <= due["own"] == 0.056
    # Overdue chances lean on few cases (2 of 5): evened out, the score falls by a third.
    assert (over["own"], over["evened"]) == (0.2636, 0.1732)


def test_the_weight_on_the_contest_data(data):
    """On Fri 11 Dec the six suppliers' late rates (0 to 55% of their last 20) differ far beyond
    chance, so the all-supplier record counts as about 2.6 deliveries: a supplier's own 20
    outweigh it, its 5 late ones much less."""
    recs = forecast.records(data, "2026-12-11")
    assert forecast.pool(recs)["weight"] == 2.56


def test_beta_points_match_known_values():
    """The range comes from the beta distribution: Beta(1, 1) is flat, so its 10% and 90%
    points are 0.1 and 0.9; Beta(2, 2)'s median is 0.5."""
    assert abs(forecast.beta_point(0.1, 1, 1) - 0.1) < 1e-6 and abs(forecast.beta_point(0.9, 1, 1) - 0.9) < 1e-6
    assert abs(forecast.beta_point(0.5, 2, 2) - 0.5) < 1e-6
    assert abs(forecast.beta_cdf(0.5, 2, 5) - 57 / 64) < 1e-9      # P(X <= 1/2) for Beta(2, 5) is 57/64
    assert forecast.chance_range(0, 3) is None
