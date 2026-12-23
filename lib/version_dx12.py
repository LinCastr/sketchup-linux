"""Apply the 2027 DX12 stack to one side-by-side SketchUp installation."""
import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile

DLLS = ('d3d12.dll', 'd3d12core.dll', 'dxgi.dll', 'd3d11.dll')
OPTIONS = dict(UseNewRenderer=True, TryNewRenderer=False, AAMethod=4,
               UseFastFeedback=False, SelectedGPU='SystemDefaultGPU',
               CountOfNewRenderersOnProbation=0)
BLOCK = '''if [[ ${SU_DXVK:-1} == 0 ]]; then
    WINEDLLOVERRIDES+=";d3d12,d3d12core,dxgi,d3d11=b"
else
    WINEDLLOVERRIDES+=";d3d12,d3d12core,dxgi,d3d11=n"
    export DISABLE_LSFGVK=1
    if [[ ${SU_VSYNC:-0} != 1 ]]; then
        export VKD3D_SWAPCHAIN_PRESENT_MODE="${VKD3D_SWAPCHAIN_PRESENT_MODE:-IMMEDIATE}"
    fi
fi
'''


def digest(data):
    return hashlib.sha256(data).hexdigest()


def write(path, data, mode=0o600):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as f:
        tmp = Path(f.name)
        f.write(data)
    try:
        tmp.chmod(mode)
        tmp.replace(path)
    finally:
        tmp.unlink(missing_ok=True)


def run(root, year, restore):
    state = root / '.sketchup-linux/versions' / year
    app = root / 'drive_c/Program Files/SketchUp' / ('SketchUp ' + year)
    if year != '2024':
        app /= 'SketchUp'
    source = root / 'drive_c/Program Files/SketchUp/SketchUp 2027/SketchUp'
    launcher = state / ('sketchup' + year)
    prefs = (root / 'drive_c/users' / os.environ['USER'] / 'AppData/Local/SketchUp'
             / ('SketchUp ' + year) / 'SketchUp/PrivatePreferences.json')
    backup = state / 'dx12-backup.json'
    for path in [launcher, prefs, backup, *(app / n for n in DLLS)]:
        if path.resolve() != path or not path.is_relative_to(root):
            raise ValueError('Unexpected path: ' + str(path))
    if not (app / 'SketchUp.exe').is_file():
        raise ValueError('Expected an installed version')
    doc = json.loads(prefs.read_bytes()) if prefs.exists() else {}
    options = doc.setdefault('This Computer Only', {}).setdefault('Preferences', {})
    script = launcher.read_text()
    if restore:
        if not backup.exists():
            return
        saved = json.loads(backup.read_text())
        for name, sha in saved['added'].items():
            path = app / name
            if path.exists() and digest(path.read_bytes()) != sha:
                raise ValueError('Refusing to remove changed library: ' + name)
        if script not in (saved['script'], saved['script'].replace('args=()\n', BLOCK + 'args=()\n')):
            raise ValueError('Launcher changed since setup')
        write(launcher, saved['script'].encode(), saved['mode'])
        for key in OPTIONS:
            if key in saved['previous']:
                options[key] = saved['previous'][key]
            else:
                options.pop(key, None)
        if prefs.exists():
            if not saved['prefs'] and doc == {'This Computer Only': {'Preferences': {}}}:
                prefs.unlink()
            else:
                write(prefs, json.dumps(doc, indent=4, ensure_ascii=False).encode())
        for name in saved['added']:
            (app / name).unlink(missing_ok=True)
        backup.unlink()
        return

    files = {}
    for name in DLLS:
        src = source / name
        if src.resolve() != src or not src.is_file():
            raise ValueError('Install 2027 with --vkd3d before adding other versions')
        data = src.read_bytes()
        dest = app / name
        if dest.exists():
            if dest.read_bytes() != data:
                raise ValueError('Refusing to overwrite ' + str(dest))
        else:
            files[name] = data
    if script.count('args=()\n') != 1:
        raise ValueError('Unrecognized launcher')
    new = script if BLOCK in script else script.replace('args=()\n', BLOCK + 'args=()\n')
    subprocess.run(['bash', '-n'], input=new, text=True, check=True)
    if not backup.exists():
        saved = dict(script=script, mode=launcher.stat().st_mode & 0o777,
                     previous={k: options[k] for k in OPTIONS if k in options},
                     prefs=prefs.exists(), added={n: digest(v) for n, v in files.items()})
        write(backup, json.dumps(saved, indent=2).encode())
    else:
        saved = json.loads(backup.read_text())
        if any(saved['added'].get(n) != digest(v) for n, v in files.items()):
            raise ValueError('Unexpected missing library')
    for name, data in files.items():
        write(app / name, data)
    if script != new:
        write(launcher, new.encode(), saved['mode'])
    if any(options.get(k) != v for k, v in OPTIONS.items()):
        options.update(OPTIONS)
        write(prefs, json.dumps(doc, indent=4, ensure_ascii=False).encode())


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('prefix', type=Path)
    parser.add_argument('year', choices=['2024', '2025', '2026'])
    parser.add_argument('--restore', action='store_true')
    args = parser.parse_args()
    root = args.prefix.resolve(strict=True)
    if (root / '.sketchup-linux/owner').read_text().strip() != str(root):
        raise SystemExit('Wrong prefix')
    os.environ['WINEPREFIX'] = str(root)
    subprocess.run(['timeout', '2', 'wineserver', '-w'], check=True)
    fd = os.open(root / '.sketchup-linux/versions' / args.year, os.O_RDONLY | os.O_DIRECTORY)
    fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    run(root, args.year, args.restore)
