from pathlib import Path

from highlightmoment_cli.decision.cache import DecisionCache, cache_key, file_sha256


def test_cache_key_depends_on_all_inputs():
    base = cache_key("abc", "gemini-decision-2", "v1", "high")
    assert base == cache_key("abc", "gemini-decision-2", "v1", "high")
    assert base != cache_key("abd", "gemini-decision-2", "v1", "high")
    assert base != cache_key("abc", "other", "v1", "high")
    assert base != cache_key("abc", "gemini-decision-2", "v2", "high")
    assert base != cache_key("abc", "gemini-decision-2", "v1", "low")


def test_cache_put_get_and_reload(tmp_path: Path):
    cache = DecisionCache(tmp_path)
    assert cache.get("missing") is None
    cache.put("k", {"probability": 0.9, "outcome": "made_goal"})
    assert cache.get("k") == {"probability": 0.9, "outcome": "made_goal"}
    reloaded = DecisionCache(tmp_path)
    assert reloaded.get("k") == {"probability": 0.9, "outcome": "made_goal"}
    # get returns a copy so callers cannot mutate cached state
    value = reloaded.get("k")
    value["probability"] = 0.0
    assert reloaded.get("k")["probability"] == 0.9


def test_cache_survives_corrupt_file(tmp_path: Path):
    (tmp_path / "cache.json").write_text("{not json", encoding="utf-8")
    cache = DecisionCache(tmp_path)
    assert cache.get("k") is None
    cache.put("k", {"probability": 0.5})
    assert DecisionCache(tmp_path).get("k") == {"probability": 0.5}


def test_file_sha256(tmp_path: Path):
    path = tmp_path / "clip.mp4"
    path.write_bytes(b"hello")
    assert file_sha256(path) == file_sha256(path)
    assert len(file_sha256(path)) == 64
