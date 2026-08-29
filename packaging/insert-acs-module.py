#!/usr/bin/env python3
"""Insert plugins/storage/volume/alletra-mp into an ACS plugins/pom.xml if missing."""
from pathlib import Path
import sys

pom = Path(sys.argv[1] if len(sys.argv) > 1 else "plugins/pom.xml")
text = pom.read_text()
if "storage/volume/alletra-mp" in text:
    sys.exit(0)
needle = "<module>storage/volume/primera</module>"
insert = needle + "\n        <module>storage/volume/alletra-mp</module>"
if needle not in text:
    sys.stderr.write(f"{pom}: no primera module line to insert after\n")
    sys.exit(1)
pom.write_text(text.replace(needle, insert, 1))
print(f"inserted alletra-mp module in {pom}")
