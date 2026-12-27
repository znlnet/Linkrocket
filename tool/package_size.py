"""Summarize the compressed and uncompressed sizes of local APK or ZIP files."""
from pathlib import Path
import argparse
from zipfile import ZipFile

def report(path):
    total = path.stat().st_size
    with ZipFile(path) as archive:
        items = sorted(archive.infolist(), key=lambda item: -item.compress_size)
        print(f"{path.name}  {total:,} bytes, expanded {sum(i.file_size for i in items):,} bytes")
        print("Packed MB   Full MB    Share    Member")
        for item in items[:20]:
            print(f"{item.compress_size/1e6:9.3f} {item.file_size/1e6:9.3f} {item.compress_size/total:8.1%}    {item.filename}")

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("packages", type=Path, nargs="+")
    for package in parser.parse_args().packages:
        report(package)
