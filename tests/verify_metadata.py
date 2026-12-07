#!/usr/bin/env python3
"""Portable metadata consistency checks; does not replace Windows COM tests."""
from __future__ import annotations

import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CATALOG = json.loads((ROOT / "adapters" / "adapters.json").read_text(encoding="utf-8"))
IDL = (ROOT / "native" / "idl" / "TerminalHandoff.idl").read_text(encoding="utf-8")
PS = (ROOT / "utb.ps1").read_text(encoding="utf-8")
CPP = (ROOT / "native" / "src" / "BridgeHost.cpp").read_text(encoding="utf-8")
PROXY = (ROOT / "native" / "src" / "proxy_dllmain.c").read_text(encoding="utf-8")

GUID_RE = re.compile(r"^\{[0-9A-Fa-f]{8}-(?:[0-9A-Fa-f]{4}-){3}[0-9A-Fa-f]{12}\}$")

ids = [entry["id"] for entry in CATALOG["adapters"]]
assert len(ids) == len(set(ids)), "duplicate adapter id"
assert CATALOG["protocol"] == "ITerminalHandoff3"

for entry in CATALOG["adapters"]:
    if entry["clsid"] is not None:
        assert GUID_RE.match(entry["clsid"]), f"invalid CLSID for {entry['id']}"

required = {
    "terminal handoff IID": "6F23DA90-15C5-4203-9DB0-64E73F1B1B00",
    "default terminal marker IID": "746E6BC0-AB05-4E38-AB14-71E86763141F",
}
for label, guid in required.items():
    assert guid in IDL, f"{label} missing from IDL"
    assert guid in PS, f"{label} missing from manager"

bridge = "{DC2577AE-DA61-4AA1-8327-88AEF2BB1D21}"
proxy = "{D440045D-68E5-4902-9895-A16D0F1ED8C1}"
assert bridge in PS and bridge in CPP, "bridge CLSID mismatch"
assert proxy in PS, "proxy CLSID missing from manager"
assert "0xD440045D, 0x68E5, 0x4902" in PROXY, "proxy CLSID bytes mismatch"

windows_terminal = next(entry for entry in CATALOG["adapters"] if entry["id"] == "windows-terminal")
assert windows_terminal["clsid"] == "{E12CFF52-A866-4C77-9A90-F570A7AA2C6B}"
assert windows_terminal["consoleClsid"] == "{2EACA947-7F5F-4CFA-BA87-8F7FBEEFBE69}"

windows_terminal_preview = next(entry for entry in CATALOG["adapters"] if entry["id"] == "windows-terminal-preview")
assert windows_terminal_preview["clsid"] == "{86633F1F-6454-40EC-89CE-DA4EBA977EE2}"
assert windows_terminal_preview["consoleClsid"] == "{06EC847C-C0A5-46B8-92CB-7C92F6E35CD5}"

windows_terminal_canary = next(entry for entry in CATALOG["adapters"] if entry["id"] == "windows-terminal-canary")
assert windows_terminal_canary["clsid"] == "{1706609C-A4CE-4C0D-B7D2-C19BF66398A5}"
assert windows_terminal_canary["consoleClsid"] == "{A854D02A-F2FE-44A5-BB24-D03F4CF830D4}"
assert "ConsoleClsid = [string]$match.consoleClsid" in PS
assert next(entry for entry in CATALOG["adapters"] if entry["id"] == "tabby")["clsid"] is None

print("UTB metadata checks passed.")
print(f"Adapters listed: {len(CATALOG['adapters'])}")
print("Windows-only COM build/runtime tests are still required.")
