"""Run Wowconomist's Lua unit tests on a real Lua 5.1 runtime (lupa).

Usage:  py -I tests/run_tests.py [path-to-dir-containing-lupa]
Install once:  py -m pip install lupa   (or pip --target <dir> lupa and pass <dir>)
"""
import os
import sys

if len(sys.argv) > 1:
    sys.path.insert(0, sys.argv[1])

from lupa import lua51  # noqa: E402

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__))).replace("\\", "/")
lua = lua51.LuaRuntime(unpack_returned_tuples=True)
lua.globals().WC_ROOT = root
failures = lua.execute('return dofile(WC_ROOT .. "/tests/run.lua")')
sys.exit(1 if failures else 0)
