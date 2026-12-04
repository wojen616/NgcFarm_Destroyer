"""Run tools/test_destroyer.lua (mocked WoW API) under Lua through lupa: python3 -m unittest tools/test_destroyer.py"""
import os
import pathlib
import unittest

from lupa.lua51 import LuaRuntime  # WoW runs Lua 5.1

ROOT = pathlib.Path(__file__).resolve().parent.parent


class DestroyerTest(unittest.TestCase):
    def test_lua_suite(self):
        os.chdir(ROOT)
        lua = LuaRuntime(unpack_returned_tuples=True)
        passed, total, failed = lua.execute((ROOT / 'tools' / 'test_destroyer.lua').read_text(encoding='utf-8'))
        print(f'\n{passed}/{total} Lua tests passed')
        self.assertEqual(passed, total, failed)


if __name__ == '__main__':
    unittest.main()
