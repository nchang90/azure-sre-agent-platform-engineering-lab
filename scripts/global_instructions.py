#!/usr/bin/env python3
"""Merge the lab's rules into the agent's global instructions.

The rules sit in a marked block, so text an operator adds in the portal is kept.

Usage: global_instructions.py CURRENT.json OUT.json
    CURRENT.json  response from GET /api/v2/agent/customInstructions
    OUT.json      body for PUT; written only when a change is needed
Prints "changed" or "unchanged".
"""
import json
import re
import sys
from pathlib import Path

SOURCE = Path(__file__).resolve().parents[1] / "recipes/azmon-lawappinsights/config/global-instructions.txt"
BEGIN = "<!-- BEGIN lab-managed rules -->"
END = "<!-- END lab-managed rules -->"
MAX_BYTES = 16384


def merge(document):
    """Return the text to store, or None when the rules are already current."""
    if not isinstance(document, dict) or "instructions" not in document:
        raise ValueError("The response has no instructions field; refusing to overwrite unknown state.")
    current = (document["instructions"] or "").replace("\r", "")
    block = f"{BEGIN}\n{SOURCE.read_text(encoding='utf-8').strip()}\n{END}"
    if block in current:
        return None
    pattern = re.compile(re.escape(BEGIN) + ".*?" + re.escape(END), re.S)
    if pattern.search(current):
        merged = pattern.sub(lambda _: block, current, count=1)
    else:
        merged = f"{current.strip()}\n\n{block}".strip()
    if len(merged.encode("utf-8")) > MAX_BYTES:
        raise ValueError(f"Global instructions would exceed {MAX_BYTES} bytes.")
    return merged


def main(argv):
    if len(argv) != 3:
        sys.exit(__doc__)
    merged = merge(json.loads(Path(argv[1]).read_text(encoding="utf-8")))
    if merged is None:
        print("unchanged")
        return
    Path(argv[2]).write_text(json.dumps({"instructions": merged}), encoding="utf-8")
    print("changed")


if __name__ == "__main__":
    try:
        main(sys.argv)
    except (ValueError, OSError) as error:
        sys.exit(f"Global instructions: {error}")
