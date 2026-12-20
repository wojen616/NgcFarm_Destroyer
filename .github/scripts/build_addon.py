#!/usr/bin/env python3
"""Build, check and describe the release package of one WoW addon from its TOC.

Same file in every NGC addon repository. Python standard library only.

The package holds only what the game loads:
  <Name>/<Name>.toc, every file the TOC lists (Lua/XML), Bindings.xml when the
  addon has one (the game loads it by name), the textures, sounds and fonts in
  Media/, and LICENSE. Tests, tools, release/, docs and local files never go in.

Checks (any failure exits non-zero, so the workflow publishes nothing):
  TOC: UTF-8, ## Interface, ## Title, ## Version (X.Y.Z), file names safe, every
       listed file present with exact case, no duplicates, only .lua/.xml.
  Lua: luac -p (Lua 5.1, as the game) on every listed Lua file when luac is found
       (--require-luac makes a missing luac an error).
  XML: well-formed (TOC-listed files and Bindings.xml).
  Media: every literal Interface\\AddOns\\<Name>\\... path in the code or TOC points
       to a file in the package; IconTexture too.
  Package: re-read after writing; exact entry list, CRC test, TOC inside equals
       the source TOC, no paths outside <Name>/.

Outputs in --out:
  <Name>-<version>-<sha7>.zip, <zip>.sha256 ("<hex>  <zip name>"),
  <Name>-<version>-<sha7>.json (name, version, commit, tag, file, sha256, size,
  interface, files), notes.md (release text).
With GITHUB_OUTPUT set, also writes name/version/tag/zip/sha256 there.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET
import zipfile

MEDIA_EXT = {'.tga', '.blp', '.ogg', '.mp3', '.wav', '.ttf', '.otf', '.m2'}
VERSION_RE = re.compile(r'^\d+\.\d+\.\d+(?:[-.][0-9A-Za-z.-]+)?$')
NAME_RE = re.compile(r'^[A-Za-z0-9_][A-Za-z0-9_.-]*$')
FIXED_TIME = (1980, 1, 1, 0, 0, 0)  # reproducible archives: same commit -> same bytes


class BuildError(Exception):
    pass


def fail(message):
    raise BuildError(message)


def exact_file(root, relative):
    """True only if every path part exists with exactly this case (Linux/Deck are case-sensitive)."""
    current = root
    for part in PurePosixPath(relative).parts:
        try:
            names = os.listdir(current)
        except OSError:
            return False
        if part not in names:
            return False
        current = current / part
    return current.is_file() and not current.is_symlink()


def safe_relative(raw, what):
    path = raw.replace('\\', '/')
    pure = PurePosixPath(path)
    if (not path or path.startswith('/') or ':' in path or '..' in pure.parts
            or any(p.startswith('.') for p in pure.parts) or '//' in path):
        fail(f'{what}: unsafe path {raw!r}')
    return pure.as_posix()


def parse_toc(root, name):
    toc_path = root / f'{name}.toc'
    if not exact_file(root, f'{name}.toc'):
        fail(f'{name}.toc not found (the TOC must be named like the repository)')
    raw = toc_path.read_bytes()
    try:
        text = raw.decode('utf-8-sig')
    except UnicodeDecodeError:
        fail(f'{name}.toc is not UTF-8')
    meta, files, seen = {}, [], set()
    for number, line in enumerate(text.splitlines(), 1):
        line = line.strip()
        if not line:
            continue
        if line.startswith('##'):
            key, sep, value = line[2:].partition(':')
            if sep:
                meta[key.strip()] = value.strip()
            continue
        if line.startswith('#'):
            continue
        rel = safe_relative(line, f'{name}.toc line {number}')
        if PurePosixPath(rel).suffix.lower() not in ('.lua', '.xml'):
            fail(f'{name}.toc line {number}: only .lua and .xml files can be listed: {line!r}')
        if rel.casefold() in seen:
            fail(f'{name}.toc line {number}: listed twice: {line!r}')
        seen.add(rel.casefold())
        if not exact_file(root, rel):
            fail(f'{name}.toc line {number}: file missing (or different letter case): {line!r}')
        files.append(rel)
    if not re.fullmatch(r'\d+(?:\s*,\s*\d+)*', meta.get('Interface', '')):
        fail(f'{name}.toc: ## Interface missing or not a number')
    if not meta.get('Title'):
        fail(f'{name}.toc: ## Title missing')
    version = meta.get('Version', '')
    if not VERSION_RE.fullmatch(version):
        fail(f'{name}.toc: ## Version must look like 1.2.3, found {version!r}')
    if not files:
        fail(f'{name}.toc lists no files')
    return raw, meta, version, files


def collect(root, name, toc_files, require_license):
    files = [f'{name}.toc'] + list(toc_files)
    extras = []
    if exact_file(root, 'Bindings.xml'):
        extras.append('Bindings.xml')
    media = root / 'Media'
    if media.is_dir():
        for path in sorted(media.rglob('*')):
            if path.is_symlink():
                fail(f'symlink in Media: {path.relative_to(root).as_posix()}')
            if path.is_file() and path.suffix.lower() in MEDIA_EXT:
                rel = safe_relative(path.relative_to(root).as_posix(), 'Media')
                extras.append(rel)
    licenses = [n for n in ('LICENSE', 'LICENSE.md', 'LICENSE.txt') if exact_file(root, n)]
    if require_license and not licenses:
        fail('LICENSE missing (required in every package)')
    extras += licenses
    for rel in extras:
        if rel.casefold() not in {f.casefold() for f in files}:
            files.append(rel)
    return files


def check_lua(root, files, require_luac):
    luac = shutil.which('luac5.1') or shutil.which('luac')
    if not luac:
        if require_luac:
            fail('luac (Lua 5.1) not found for the syntax check')
        print('warning: luac not found, Lua syntax not checked', file=sys.stderr)
        return
    version = subprocess.run([luac, '-v'], capture_output=True, text=True)
    if '5.1' not in (version.stdout + version.stderr) and require_luac:
        fail('luac is not Lua 5.1 (the game uses Lua 5.1)')
    lua = [str(root / f) for f in files if f.lower().endswith('.lua')]
    result = subprocess.run([luac, '-p', *lua], capture_output=True, text=True)
    if result.returncode:
        fail('Lua syntax error: ' + (result.stderr or result.stdout).strip())


def check_xml(root, files):
    for rel in files:
        if rel.lower().endswith('.xml'):
            try:
                ET.parse(root / rel)
            except ET.ParseError as error:
                fail(f'{rel}: XML not well-formed: {error}')


def check_media_refs(root, name, files, meta):
    """Literal texture/sound paths into this addon must exist in the package."""
    packaged = {f.casefold() for f in files}
    stems = {}
    for f in files:
        p = PurePosixPath(f)
        stems.setdefault(str(p.with_suffix('')).casefold(), f)
    pattern = re.compile(r'Interface(?:\\\\|\\|/)+AddOns(?:\\\\|\\|/)+' + re.escape(name)
                         + r'((?:\\\\|\\|/)[^"\'\s|:\]]*)', re.IGNORECASE)
    sources = [f for f in files if f.lower().endswith(('.lua', '.xml', '.toc'))]
    problems = []
    for rel in sources:
        text = (root / rel).read_text(encoding='utf-8-sig', errors='replace')
        for match in pattern.finditer(text):
            ref = re.sub(r'(\\\\|\\|/)+', '/', match.group(1)).strip('/')
            if not ref or match.group(1).endswith(('\\', '/')):
                continue  # folder prefix joined at run time
            key = ref.casefold()
            if key in packaged or key in stems:
                continue
            if any(p.startswith(key) for p in packaged):
                continue  # name prefix completed at run time (e.g. grade_ .. "gold")
            problems.append(f'{rel}: {match.group(0)}')
    icon = meta.get('IconTexture')
    if icon and not re.match(r'^\d+$', icon):
        m = pattern.search(icon)
        if not m:
            problems.append(f'{name}.toc: IconTexture outside this addon: {icon}')
    if problems:
        fail('paths into the addon that are not in the package:\n  ' + '\n  '.join(sorted(set(problems))))


def write_zip(root, name, files, target):
    with zipfile.ZipFile(target, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        for rel in files:
            info = zipfile.ZipInfo(f'{name}/{rel}', date_time=FIXED_TIME)
            info.external_attr = 0o100644 << 16
            info.compress_type = zipfile.ZIP_DEFLATED
            archive.writestr(info, (root / rel).read_bytes(), compresslevel=9)


def verify_zip(root, name, files, target, toc_raw, version):
    expected = [f'{name}/{rel}' for rel in files]
    with zipfile.ZipFile(target) as archive:
        if archive.testzip() is not None:
            fail('package CRC check failed')
        entries = [i.filename for i in archive.infolist()]
        if entries != expected:
            fail('package entries differ from the expected list')
        for info in archive.infolist():
            if info.is_dir() or (info.external_attr >> 16) & 0o170000 == 0o120000:
                fail(f'unexpected entry type: {info.filename}')
            if archive.read(info) != (root / info.filename[len(name) + 1:]).read_bytes():
                fail(f'package content differs from the repository: {info.filename}')
        if archive.read(f'{name}/{name}.toc') != toc_raw:
            fail('TOC in the package differs')
        inner = archive.read(f'{name}/{name}.toc').decode('utf-8-sig')
        found = re.search(r'^##\s*Version\s*:\s*(\S+)', inner, re.MULTILINE)
        if not found or found.group(1) != version:
            fail('version in the packaged TOC differs')


def changelog_section(root, version):
    path = root / 'CHANGELOG.md'
    if not path.is_file():
        return ''
    lines = path.read_text(encoding='utf-8', errors='replace').splitlines()
    out, inside = [], False
    for line in lines:
        if line.startswith('#'):
            if inside:
                break
            if re.search(r'(?<![\d.])' + re.escape(version) + r'(?![\d.])', line):
                inside = True
                continue
        if inside:
            out.append(line)
    return '\n'.join(out).strip()


def build(root, name, sha, out, require_luac=False, require_license=True):
    if not NAME_RE.fullmatch(name):
        fail(f'bad addon name {name!r}')
    if not re.fullmatch(r'[0-9a-f]{40}', sha or ''):
        fail('--sha must be the full 40-character commit id')
    toc_raw, meta, version, toc_files = parse_toc(root, name)
    files = collect(root, name, toc_files, require_license)
    check_lua(root, files, require_luac)
    check_xml(root, files)
    check_media_refs(root, name, files, meta)
    short = sha[:7]
    tag = f'build-{version}-{short}'
    base = f'{name}-{version}-{short}'
    out.mkdir(parents=True, exist_ok=True)
    target = out / f'{base}.zip'
    write_zip(root, name, files, target)
    verify_zip(root, name, files, target, toc_raw, version)
    data = target.read_bytes()
    digest = hashlib.sha256(data).hexdigest()
    (out / f'{base}.zip.sha256').write_text(f'{digest}  {target.name}\n', encoding='ascii', newline='\n')
    info = dict(format=1, name=name, version=version, commit=sha, tag=tag, file=target.name,
                sha256=digest, size=len(data), interface=meta['Interface'],
                files=[f'{name}/{rel}' for rel in files])
    (out / f'{base}.json').write_text(json.dumps(info, indent=2) + '\n', encoding='utf-8', newline='\n')
    notes = [f'{meta["Title"]} {version}, build of commit {sha}.', '',
             f'Install: unpack `{target.name}` into `Interface/AddOns` (it holds the `{name}` folder).',
             f'SHA-256: `{digest}`', '']
    section = changelog_section(root, version)
    if section:
        notes += ['## Changes in ' + version, '', section, '']
    (out / 'notes.md').write_text('\n'.join(notes), encoding='utf-8', newline='\n')
    print(f'{target.name}: {len(files)} files, {len(data)} bytes, sha256 {digest}')
    github_output = os.environ.get('GITHUB_OUTPUT')
    if github_output:
        with open(github_output, 'a', encoding='utf-8') as stream:
            stream.write(f'name={name}\nversion={version}\ntag={tag}\nzip={target.name}\nsha256={digest}\n'
                         f'title={meta["Title"]} {version} ({short})\n')
    return info


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument('--root', type=Path, default=Path('.'))
    parser.add_argument('--name', help='addon name (default: the only <Name>.toc in --root)')
    parser.add_argument('--sha', required=True, help='full commit id being built')
    parser.add_argument('--out', type=Path, default=Path('dist'))
    parser.add_argument('--require-luac', action='store_true')
    parser.add_argument('--no-license', action='store_true', help='do not require LICENSE')
    args = parser.parse_args(argv)
    root = args.root.resolve()
    name = args.name
    if not name:
        # The addon is named by its TOC (the repository may be named otherwise, e.g. NgcFarm_Destroyer).
        tocs = sorted(p.stem for p in root.glob('*.toc'))
        if len(tocs) != 1:
            print(f'ERROR: expected exactly one .toc in {root}, found {tocs}', file=sys.stderr)
            return 1
        name = tocs[0]
    try:
        build(root, name, args.sha, args.out, args.require_luac, not args.no_license)
    except BuildError as error:
        print(f'::error::{name}: {error}' if os.environ.get('GITHUB_ACTIONS') else f'ERROR {name}: {error}',
              file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
