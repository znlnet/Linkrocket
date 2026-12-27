"""Use the same local renderer as the standalone preview, but load the portable entry point."""
from pathlib import Path
from runpy import run_path
import os

# Explicit opt-in prevents replacing the regular preview with the desktop controller.
if not (Path('build/web/main.dart.js').exists() and b'rocketSession' in Path('build/web/main.dart.js').read_bytes()):
    raise SystemExit('Build lib/portable.dart first')
os.environ['LINKROCKET_PORTABLE']='1'
run_path('tool/package_preview.py')
