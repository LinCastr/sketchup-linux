#!/usr/bin/env python3
"""Print 'URL MD5 FILE' for downloadable packages listed in the suite's Setup.xml.

Usage: manifest.py SETUP.XML FOLDER_NAME...
FOLDER_NAME is the <Folder Name=...> of the package: a language code such as 'pt-br',
or an add-on such as 'Scan Essentials for SketchUp'. Unknown names exit with status 1.
"""
import sys
import xml.etree.ElementTree as ET


def main(path, names):
    root = ET.parse(path).getroot()
    found = {}
    ns = root.tag[:root.tag.index('}') + 1] if root.tag.startswith('{') else ''
    for folder in root.iter(ns + 'Folder'):
        name, url = folder.get('Name'), folder.get('Url') or ''
        if name in names and url.startswith('http'):
            for f in folder.iter(ns + 'File'):
                found[name] = f'{url.rstrip("/")}/{f.get("Name")} {f.get("MD5").lower()} {f.get("Name")}'
    for n in names:
        if n not in found:
            sys.exit(f'manifest: package "{n}" not found in {path}')
        print(found[n])


if __name__ == '__main__':
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2:])
