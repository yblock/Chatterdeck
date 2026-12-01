"""Syntax-checks the addon's Lua with a real Lua 5.1 parser (pip install lupa).

    python tools/check_lua.py            checks Chatterdeck/*.lua
    python tools/check_lua.py FILE ...   checks the given files
"""
import sys
from pathlib import Path

from lupa import lua51

ROOT = Path(__file__).resolve().parents[1]
files = sys.argv[1:] or sorted(str(p) for p in (ROOT / "Chatterdeck").glob("*.lua"))
check = lua51.LuaRuntime().eval("function(s, n) local f, e = loadstring(s, n); return e end")
failed = False
for name in files:
    error = check(Path(name).read_text(encoding="utf-8"), name)
    print(("ERROR " + error) if error else ("ok " + name))
    failed = failed or bool(error)
sys.exit(1 if failed else 0)
