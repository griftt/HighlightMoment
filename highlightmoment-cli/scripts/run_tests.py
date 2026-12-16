#!/usr/bin/env python3
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
raise SystemExit(
    subprocess.call([sys.executable, "-m", "pytest", "tests/unit", "-v", *sys.argv[1:]], cwd=ROOT)
)
