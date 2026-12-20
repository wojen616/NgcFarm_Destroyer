"""Checks of build_addon.py on small made-up addons (run by the release workflow first)."""
import hashlib
import json
from pathlib import Path
import shutil
import sys
import tempfile
import unittest
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
import build_addon as b  # noqa: E402

SHA = 'a' * 40


class BuildAddonTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name) / 'Demo'
        (self.root / 'Media').mkdir(parents=True)
        (self.root / 'tools').mkdir()
        self.write('Demo.toc', '## Interface: 16001\n## Title: Demo\n## Version: 1.2.3\n'
                   '## IconTexture: Interface\\AddOns\\Demo\\Media\\icon\n\nCore.lua\nUI\\Frame.lua\n')
        self.write('Core.lua', 'local x = "Interface\\\\AddOns\\\\Demo\\\\Media\\\\icon.tga"\n')
        self.write('UI/Frame.lua', 'return 1\n')
        self.write('Media/icon.tga', 'tga')
        self.write('Media/source.png', 'png')
        self.write('LICENSE', 'MIT')
        self.write('tools/build.py', 'print(1)')
        self.write('README.md', 'readme')
        self.out = Path(self.tmp.name) / 'dist'

    def write(self, rel, text):
        path = self.root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding='utf-8')

    def build(self, **kw):
        return b.build(self.root, 'Demo', SHA, self.out, **kw)

    def test_package_has_only_addon_files(self):
        info = self.build()
        self.assertEqual(info['tag'], 'build-1.2.3-aaaaaaa')
        self.assertEqual(info['file'], 'Demo-1.2.3-aaaaaaa.zip')
        data = (self.out / info['file']).read_bytes()
        self.assertEqual(info['sha256'], hashlib.sha256(data).hexdigest())
        with zipfile.ZipFile(self.out / info['file']) as z:
            self.assertEqual(z.namelist(), ['Demo/Demo.toc', 'Demo/Core.lua', 'Demo/UI/Frame.lua',
                                            'Demo/Media/icon.tga', 'Demo/LICENSE'])
        line = (self.out / (info['file'] + '.sha256')).read_text()
        self.assertEqual(line, f'{info["sha256"]}  {info["file"]}\n')
        self.assertEqual(json.loads((self.out / 'Demo-1.2.3-aaaaaaa.json').read_text())['files'],
                         info['files'])

    def test_reproducible(self):
        first = (self.out / self.build()['file']).read_bytes()
        shutil.rmtree(self.out)
        self.assertEqual(first, (self.out / self.build()['file']).read_bytes())

    def test_bindings_included(self):
        self.write('Bindings.xml', '<Bindings></Bindings>')
        self.assertIn('Demo/Bindings.xml', self.build()['files'])

    def assertBuildFails(self, text, **kw):
        with self.assertRaises(b.BuildError) as caught:
            self.build(**kw)
        self.assertIn(text, str(caught.exception))
        self.assertFalse(any(self.out.glob('*.zip.sha256')))

    def test_missing_listed_file(self):
        (self.root / 'UI/Frame.lua').unlink()
        self.assertBuildFails('file missing')

    def test_wrong_case(self):
        (self.root / 'UI/Frame.lua').rename(self.root / 'UI/frame.lua')
        self.assertBuildFails('file missing')

    def test_bad_version(self):
        self.write('Demo.toc', '## Interface: 16001\n## Title: Demo\n## Version: dev\nCore.lua\n')
        self.assertBuildFails('## Version')

    def test_no_interface(self):
        self.write('Demo.toc', '## Title: Demo\n## Version: 1.0.0\nCore.lua\n')
        self.assertBuildFails('## Interface')

    def test_unsafe_path(self):
        self.write('Demo.toc', '## Interface: 1\n## Title: D\n## Version: 1.0.0\n..\\x.lua\n')
        self.assertBuildFails('unsafe path')

    def test_duplicate(self):
        self.write('Demo.toc', '## Interface: 1\n## Title: D\n## Version: 1.0.0\nCore.lua\ncore.lua\n')
        self.assertBuildFails('listed twice')

    def test_license_required(self):
        (self.root / 'LICENSE').unlink()
        self.assertBuildFails('LICENSE missing')

    def test_missing_texture(self):
        self.write('Core.lua', 'local x = "Interface\\\\AddOns\\\\Demo\\\\Media\\\\gone"\n')
        self.assertBuildFails('not in the package')

    def test_runtime_prefix_allowed(self):
        self.write('Core.lua', 'local p = "Interface\\\\AddOns\\\\Demo\\\\Media\\\\" .. n\n'
                               'local g = "Interface\\\\AddOns\\\\Demo\\\\Media\\\\ic" .. s\n')
        self.build()

    def test_bad_xml(self):
        self.write('Bindings.xml', '<Bindings>')
        self.assertBuildFails('XML')

    @unittest.skipUnless(shutil.which('luac5.1') or shutil.which('luac'), 'no luac')
    def test_lua_syntax_error(self):
        self.write('Core.lua', 'local = 1\n')
        self.assertBuildFails('Lua syntax error')

    def test_toc_name_must_match(self):
        with self.assertRaises(b.BuildError):
            b.build(self.root, 'Other', SHA, self.out)

    def test_name_from_the_only_toc(self):
        self.assertEqual(b.main(['--root', str(self.root), '--sha', SHA, '--out', str(self.out)]), 0)
        self.assertTrue((self.out / 'Demo-1.2.3-aaaaaaa.zip').exists())
        self.write('Other.toc', '## Interface: 1\n')
        self.assertEqual(b.main(['--root', str(self.root), '--sha', SHA, '--out', str(self.out)]), 1)

    def test_full_sha_required(self):
        with self.assertRaises(b.BuildError):
            b.build(self.root, 'Demo', 'abc1234', self.out)


if __name__ == '__main__':
    unittest.main()
