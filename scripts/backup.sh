#!/bin/bash
# Backs up the notes to the file named, and checks the copy: same files, text, creation dates and last changed dates.
# The pax format matters: the default format does not keep creation dates, which notes without an ID in their name use as their link ID.
set -euo pipefail
notes="$HOME/Library/CloudStorage/Dropbox/Offshoot"; backup="$1"; copy="${2:-/tmp/verify}"
[ ! -e "$backup" ] || { echo "$backup already exists"; exit 1; }
tar --format pax -czf "$backup" -C "$(dirname "$notes")" Offshoot
rm -rf "$copy"; mkdir -p "$copy"; tar -xzf "$backup" -C "$copy"
diff -rq "$copy/Offshoot" "$notes"
python3 - "$notes" "$copy/Offshoot" <<'P'
import os, sys
a, b = sys.argv[1:]
names = [f for f in os.listdir(a) if f.endswith(".offshoot")]
wrong = [f for f in names if any(abs(getattr(os.stat(f"{a}/{f}"), k) - getattr(os.stat(f"{b}/{f}"), k)) >= 1 for k in ("st_birthtime", "st_mtime"))]
if wrong: sys.exit(f"dates differ: {wrong}")
print(len(names), "notes backed up, text and dates checked")
P
