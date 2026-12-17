from pathlib import Path

import pytest

from highlightmoment_cli import cli
from highlightmoment_cli.domain import BoundingBox
from highlightmoment_cli.errors import HMError


def test_parse_rim_box_accepts_normalized_coordinates():
    box = cli.parse_rim_box("0.42,0.18,0.16,0.10")
    assert box == BoundingBox(0.42, 0.18, 0.16, 0.10)


def test_parse_rim_box_allows_whitespace():
    box = cli.parse_rim_box(" 0.4 , 0.1 , 0.2 , 0.05 ")
    assert box.x == pytest.approx(0.4)
    assert box.y == pytest.approx(0.1)
    assert box.width == pytest.approx(0.2)
    assert box.height == pytest.approx(0.05)


@pytest.mark.parametrize(
    "value",
    [
        "",
        "0.4,0.1,0.2",
        "0.4,0.1,0.2,0.1,0.5",
        "a,0.1,0.2,0.1",
        "nan,0.1,0.2,0.1",
        "inf,0.1,0.2,0.1",
        "-0.1,0.1,0.2,0.1",
        "0.4,-0.1,0.2,0.1",
        "0.4,0.1,0,0.1",
        "0.4,0.1,0.2,0",
        "0.4,0.1,0.004,0.1",
        "0.4,0.1,0.2,0.004",
        "0.9,0.1,0.2,0.1",
        "0.4,0.95,0.2,0.1",
    ],
)
def test_parse_rim_box_rejects_invalid_values(value: str):
    with pytest.raises(HMError) as exc:
        cli.parse_rim_box(value)
    assert exc.value.code.value == "INVALID_ARGUMENT"
    assert exc.value.hint


def test_parse_rim_box_rejects_boxes_outside_frame():
    with pytest.raises(HMError) as exc:
        cli.parse_rim_box("0.85,0.1,0.2,0.1")
    assert "rim-box" in exc.value.message or "--rim-box" in exc.value.message
