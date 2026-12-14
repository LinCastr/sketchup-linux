#!/usr/bin/env python3
"""Print 'HTTPS_URL MD5 FILE' for packages listed in the suite's Setup.xml.

Usage: manifest.py SETUP.XML FOLDER_NAME...
FOLDER_NAME is the <Folder Name=...> of the package: a language code such as 'pt-br',
or an add-on such as 'Scan Essentials for SketchUp'. Unknown names exit with status 1.
"""
import re
import sys
import xml.etree.ElementTree as ET
from urllib.parse import urlsplit, urlunsplit


def main(path, names):
    root = ET.parse(path).getroot()
    found = {}
    ns = root.tag[:root.tag.index('}') + 1] if root.tag.startswith('{') else ''
    for folder in root.iter(ns + 'Folder'):
        name = folder.get('Name')
        if name not in names:
            continue
        url = urlsplit(folder.get('Url') or '')
        if url.scheme not in ('http', 'https') or not url.hostname or url.username or url.password:
            continue
        for f in folder.iter(ns + 'File'):
            filename = f.get('Name') or ''
            checksum = (f.get('MD5') or '').lower()
            if not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._-]*\.msi', filename, re.IGNORECASE):
                continue
            if not re.fullmatch(r'[a-f0-9]{32}', checksum):
                continue
            package_path = url.path.rstrip('/') + '/' + filename
            secure_url = urlunsplit(('https', url.netloc, package_path, url.query, ''))
            if any(c.isspace() for c in secure_url):
                continue
            found[name] = f'{secure_url} {checksum} {filename}'
    for n in names:
        if n not in found:
            sys.exit(f'manifest: package "{n}" not found in {path}')
        print(found[n])


if __name__ == '__main__':
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2:])
