import json

from packline.__main__ import main


def test_board_html_embeds_the_data(remapped, tmp_path, weather_payload):
    wx = tmp_path / "wx.json"
    wx.write_text(json.dumps(weather_payload))
    out = tmp_path / "board.html"
    assert main(["board", "--data", remapped, "--weather", str(wx), "--html", str(out)]) == 0
    html = out.read_text()
    assert "window.BOARD = {" in html and "Prairie Crunch Snacks" in html
    assert "./assets/" not in html            # script and styles inlined: opens with no server


def test_lot_command(remapped, capsys):
    assert main(["lot", "PART004", "--data", remapped]) == 0
    assert json.loads(capsys.readouterr().out)["lot"]["expirationDate"] == "2027-01-04"
