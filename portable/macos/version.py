"""Release identity shared with the menu controller and Actions."""
from pathlib import Path
import re

VERSION = Path(__file__).with_name("VERSION").read_text().strip()
if not re.fullmatch(r"(?:0|[1-9][0-9]{0,3})(?:\.(?:0|[1-9][0-9]?)){2}", VERSION):
    raise ValueError("Expected major.minor.patch")
major, minor, patch = map(int, VERSION.split("."))
# Keep the build number increasing from 6 in 0.2.4.
BUILD = f"{major + 7}.{minor}.{patch}"
