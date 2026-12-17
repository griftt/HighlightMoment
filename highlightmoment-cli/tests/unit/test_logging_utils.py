import io
import json
from pathlib import Path

from highlightmoment_cli.logging_utils import (
    HMLogger,
    ProgressThrottle,
    create_run_logger,
)


def test_creates_run_log_in_out_dir(tmp_path: Path):
    logger = create_run_logger(tmp_path)
    logger.info("analyzer", "started", frame_skip=3)
    logger.close()
    assert logger.log_path.parent == tmp_path / "logs"
    assert logger.log_path.name.startswith("analyze-")
    assert logger.log_path.suffix == ".log"
    text = logger.log_path.read_text(encoding="utf-8")
    assert "[INFO] [analyzer] started" in text
    assert "frame_skip=3" in text


def test_level_filter_and_error_stack(tmp_path: Path):
    log_file = tmp_path / "x.log"
    logger = HMLogger(log_file, level="warn")
    logger.info("m", "hidden")
    logger.warn("m", "shown")
    try:
        raise ValueError("boom")
    except ValueError as exc:
        logger.error("m", "failed", exc=exc)
    logger.close()
    text = log_file.read_text(encoding="utf-8")
    assert "hidden" not in text
    assert "shown" in text
    assert "Traceback" in text


def test_jsonl_format(tmp_path: Path):
    log_file = tmp_path / "x.jsonl"
    logger = HMLogger(log_file, jsonl=True)
    logger.info("analyzer", "progress", progress=0.5)
    logger.close()
    row = json.loads(log_file.read_text(encoding="utf-8").strip())
    assert row["level"] == "INFO"
    assert row["module"] == "analyzer"
    assert row["message"] == "progress"
    assert row["progress"] == 0.5
    assert "ts" in row


def test_progress_throttle():
    throttle = ProgressThrottle(min_interval=5.0)
    assert throttle.should_log(0.0) is True
    assert throttle.should_log(1.0) is False
    assert throttle.should_log(5.0) is True
    assert throttle.should_log(6.0) is False


def test_logger_writes_to_stream(tmp_path: Path):
    stream = io.StringIO()
    logger = HMLogger(tmp_path / "x.log", stream=stream)
    logger.info("analyzer", "progress", percent=50)
    logger.close()
    assert "progress" in stream.getvalue()
    assert "percent=50" in stream.getvalue()


def test_console_logger_writes_to_stream_without_file():
    stream = io.StringIO()
    logger = HMLogger(None, stream=stream)
    logger.info("cli", "analyze started", video="v.mp4")
    logger.close()
    assert logger.log_path is None
    assert "analyze started" in stream.getvalue()
    assert "video=v.mp4" in stream.getvalue()


def test_progress_throttle_wall_clock_heartbeat():
    throttle = ProgressThrottle(min_interval=5.0, min_wall_interval=2.0)
    assert throttle.should_log(0.0, now=0.0) is True
    assert throttle.should_log(1.0, now=1.0) is False
    assert throttle.should_log(1.5, now=2.1) is True


def test_logger_record_callback_receives_fields(tmp_path: Path):
    records = []
    logger = HMLogger(
        tmp_path / "x.log",
        record_callback=lambda level, module, message, fields: records.append(
            (level, module, message, fields)
        ),
    )
    logger.info("analyzer", "progress", percent=50, stage="detecting")
    logger.close()
    assert records
    level, module, message, fields = records[0]
    assert (level, module, message) == ("info", "analyzer", "progress")
    assert fields["stage"] == "detecting"
