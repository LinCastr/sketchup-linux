"""Shared 2027 profile. Update only owned files and individual registry values."""
import argparse
import fcntl
import json
import os
from pathlib import Path
import re
import shutil
import tempfile
from xml.sax.saxutils import escape

LIB = Path(__file__).resolve().parent
DARK = LIB.parent / 'dark-mode'
DESKTOP = r'Control Panel\\Desktop'
FONT = r'Software\\Wine\\Fonts'
SUB = r'Software\\Microsoft\\Windows NT\\CurrentVersion\\FontSubstitutes'


def write(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as f:
        f.write(data)
        temp = Path(f.name)
    try:
        if path.exists():
            shutil.copymode(path, temp)
        temp.replace(path)
    finally:
        temp.unlink(missing_ok=True)


def registry(data, section, changes, previous):
    header = re.compile(rb'^\[' + re.escape(section.encode()) + rb'\][^\n]*\n(?:#time=[^\n]*\n)?', re.M)
    match = header.search(data)
    if not match:
        data = data.rstrip(b'\n') + b'\n\n[' + section.encode() + b']\n\n\n'
        match = header.search(data)
    start = match.end()
    end = start if data[start:start+1] == b'\n' else data.find(b'\n\n', start)
    if end < 0:
        raise ValueError('Unexpected registry layout')
    block = data[start:end].splitlines()
    for key, value in changes.items():
        prefix = ('"' + key + '"=').encode()
        old = [line for line in block if line.startswith(prefix)]
        if len(old) > 1:
            raise ValueError('Duplicate registry entry: ' + key)
        prior = old[0][len(prefix):].decode() if old else None
        if prior == value:
            continue
        previous[key] = prior
        if old:
            block.remove(old[0])
        if value is not None:
            block.append(prefix + value.encode())
    separator = b'\n' if block and end == start and data[start:start+2] != b'\n\n' else b''
    return data[:start] + b'\n'.join(block) + separator + data[end:]


def safe(root, path):
    if not path.is_relative_to(root) or path.resolve() != path:
        raise ValueError('Unexpected path: ' + str(path))
    return path


def run(root, backup, restore=False, dark=True, fresh=False):
    root = root.absolute()
    if root.resolve() != root or not (root / 'drive_c').is_dir():
        raise ValueError('Expected a local Wine prefix')
    app = safe(root, root / 'drive_c/users' / os.environ['USER'] / 'AppData')
    if not (app / 'Roaming').is_dir():
        raise ValueError('Missing Windows user profile')
    base = app / 'Roaming/SketchUp/SketchUp 2027/SketchUp'
    plugins = base / 'Plugins'
    prefs = safe(root, app / 'Local/SketchUp/SketchUp 2027/SketchUp/PrivatePreferences.json')
    state = backup / 'profile.json'
    if state.exists():
        plan = json.loads(state.read_text())
        if plan['prefix'] != str(root):
            raise ValueError('Wrong backup')
        if not restore:
            print('Profile already applied. Restore before changing it.')
            return
    elif restore:
        raise ValueError('No active backup')
    else:
        backup.mkdir(mode=0o700, parents=True, exist_ok=False)
        plan = dict(prefix=str(root), files=[], registry=[], legacy=[], vcb=None, dark=dark, fresh=fresh)
    if restore:
        for name, section, values in plan['registry']:
            path = safe(root, root / name)
            write(path, registry(path.read_bytes(), section, values, {}))
        if prefs.exists() and plan.get('dark', True) and not plan.get('fresh'):
            doc = json.loads(prefs.read_bytes())
            options = doc.get('This Computer Only', {}).get('Preferences', {})
            key = 'VCBShowTypedInputBackground'
            if key in options:
                if plan['vcb'] is None:
                    del options[key]
                else:
                    options[key] = plan['vcb']
                write(prefs, json.dumps(doc, ensure_ascii=False, indent=4).encode())
        for name in reversed(plan['files']):
            path = safe(root, root / name)
            saved = backup / 'original' / name
            if path.exists():
                dst = backup / 'removed' / name
                dst.parent.mkdir(parents=True, exist_ok=True)
                shutil.move(path, dst)
            if saved.exists():
                shutil.copy2(saved, path)
        for name in plan['legacy']:
            src = backup / 'legacy' / name
            if src.exists():
                dst = safe(root, plugins / name)
                if dst.exists():
                    raise ValueError('Legacy path occupied')
                shutil.move(src, dst)
        state.rename(backup / 'restored.json')
        return
    if prefs.exists():
        plan['vcb'] = json.loads(prefs.read_bytes()).get('This Computer Only', {}).get('Preferences', {}).get('VCBShowTypedInputBackground')
    files = {plugins / '000_sketchup_linux_startup.rb': (LIB / '000_sketchup_linux_startup.rb').read_bytes()}
    if dark:
        for src in [DARK / 'sketchup_dark_mode.rb', *(DARK / 'sketchup_dark_mode').rglob('*')]:
            if src.is_file():
                files[plugins / src.relative_to(DARK)] = src.read_bytes()
        files[plugins / 'sketchup_dark_mode/LICENSE'] = (DARK / 'LICENSE').read_bytes()
        cfg = safe(root, base / 'sketchup_dark_mode_config.json')
        settings = json.loads(cfg.read_bytes()) if cfg.exists() else {}
        settings.update(dark_mode_enabled=True, theme='default', auto_sync_windows=False)
        files[cfg] = json.dumps(settings, indent=2).encode()
        legacy = plugins / 'lc_dark_viewport.rb'
        if legacy.exists() and 'module LcDarkViewport' not in safe(root, legacy).read_text():
            raise ValueError('Unknown viewport extension')
        for name in ('lc_dark_viewport.rb', 'lc_dark_viewport'):
            if safe(root, plugins / name).exists():
                plan['legacy'].append(name)
    if fresh:
        if prefs.exists():
            raise ValueError('Fresh profile requires an unused preferences path')
        system_fonts = Path('/usr/share/fonts')
        ttf = system_fonts / 'TTF'
        if (ttf / 'OpenSans-SemiBold.ttf').is_file():
            regular = safe(root, root / '.sketchup-linux/regular')
            regular.mkdir()
            for font in ttf.iterdir():
                if font.is_file() and not font.name.startswith('OpenSans-Condensed'):
                    (regular / font.name).symlink_to(font)
            dirs = [regular] + [d for d in sorted(system_fonts.iterdir()) if d.is_dir() and d != ttf]
            xml = ['<?xml version="1.0"?>', '<!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">',
                   '<fontconfig><include>/etc/fonts/fonts.conf</include><reset-dirs/>']
            xml.extend('<dir>' + escape(str(d)) + '</dir>' for d in dirs)
            xml.append('<dir>/usr/local/share/fonts</dir><dir>~/.local/share/fonts</dir><dir>~/.fonts</dir></fontconfig>')
            files[root / '.sketchup-linux/fonts.conf'] = ('\n'.join(xml) + '\n').encode()
        options = dict(UseFastFeedback=False, SelectedGPU='SystemDefaultGPU',
                       DefaultTemplate27='C:/Program Files/SketchUp/SketchUp 2027/SketchUp/Resources/en-US/Templates/Temp01a - Simple.skp')
        if (root / '.sketchup-linux/vkd3d').exists():
            options.update(AAMethod=4, UseNewRenderer=True, TryNewRenderer=False)
        doc = {}
        local = doc.setdefault('This Computer Only', {})
        local.setdefault('Preferences', {}).update(options)
        local.setdefault("ToolbarSettings", {})["LargeIcons"] = True
        files[prefs] = json.dumps(doc, indent=4).encode()
    for path, data in files.items():
        safe(root, path)
        name = str(path.relative_to(root))
        if path.exists():
            if path.read_bytes() == data:
                continue
            dest = backup / 'original' / name
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(path, dest)
        plan['files'].append(name)
    updates = {}
    for name, section, values in [
            ('user.reg', DESKTOP, {'FontSmoothingGamma': 'dword:00000578', 'WheelScrollLines': '"4"', 'LogPixels': 'dword:00000060'}),
            ('user.reg', FONT, {'LogPixels': 'dword:00000060'}),
            ('system.reg', SUB, {'Open Sans': '"Open Sans SemiBold"'})]:
        path = safe(root, root / name)
        data = updates.get(path, path.read_bytes())
        old = {}
        updates[path] = registry(data, section, values, old)
        if old:
            plan['registry'].append([name, section, old])
    for path in updates:
        for match in re.finditer(rb'^\[([^\n]+)\][^\n]*\n((?:[^\n]+\n)+)', updates[path], re.M):
            condensed = {x.decode(): None for x in re.findall(rb'^"(Open Sans Condensed [^"]+)"=.*OpenSans-Condensed', match[2], re.M)}
            if condensed:
                section = match[1].decode()
                old = {}
                updates[path] = registry(updates[path], section, condensed, old)
                plan['registry'].append([path.name, section, old])
    write(state, json.dumps(plan, indent=2).encode())
    try:
        for name in plan['legacy']:
            (backup / 'legacy').mkdir(exist_ok=True)
            shutil.move(plugins / name, backup / 'legacy' / name)
        for name in plan['files']:
            write(root / name, files[root / name])
        for path, data in updates.items():
            if path.read_bytes() != data:
                write(path, data)
    except Exception:
        run(root, backup, restore=True, dark=dark)
        raise


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('prefix', type=Path)
    parser.add_argument('backup', type=Path)
    parser.add_argument('--restore', action='store_true')
    parser.add_argument('--fresh', action='store_true')
    parser.add_argument('--no-dark-mode', action='store_true')
    args = parser.parse_args()
    os.umask(0o077)
    fd = os.open(args.prefix, os.O_RDONLY | os.O_DIRECTORY)
    fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    for proc in Path('/proc').glob('[0-9]*/comm'):
        try:
            if proc.read_text().strip() in ('wineserver', 'wineserver64'):
                if b'WINEPREFIX=' + os.fsencode(args.prefix.resolve()) in (proc.parent / 'environ').read_bytes().split(b'\0'):
                    raise SystemExit('Close Wine before changing the profile')
        except (FileNotFoundError, PermissionError, ProcessLookupError):
            continue
    run(args.prefix, args.backup, args.restore, not args.no_dark_mode, args.fresh)
