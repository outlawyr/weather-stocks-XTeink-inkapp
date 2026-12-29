"""Packs the app as dist/weather-stock-VERSION.xtapp. Run bundle.py first."""
import json
import sys
from pathlib import Path

here = Path(__file__).resolve().parent
sys.path.insert(0, str(here / 'tools'))
import xtpack  # noqa: E402

version = json.loads((here / 'manifest.json').read_text(encoding='utf-8'))['version']
xtpack.pack(str(here), str(here / 'dist' / f'weather-stock-{version}.xtapp'))
