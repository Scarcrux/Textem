"""Where a staged update archive is downloaded from.

Archives are GitHub Release assets (not files in docs/), so each release no
longer adds ~3 MB of binary to the repository. The appcast itself stays at
https://textem.scarcrux.com/updates/appcast.xml. Tag scheme matches existing
releases: 1.0b9 -> v1.0.0-beta.9, 1.0 -> v1.0.0, 1.2.3 -> v1.2.3.
"""
import re
import sys

def release_tag(short_version: str) -> str:
    m = re.fullmatch(r'(\d+)\.(\d+)(?:\.(\d+))?(?:b([1-9]\d*))?', short_version)
    if not m:
        raise ValueError(f'Unsupported version {short_version!r}')
    major, minor, patch, beta = m.groups()
    tag = f'v{major}.{minor}.{patch or 0}'
    return tag + (f'-beta.{beta}' if beta else '')

def download_prefix(short_version: str) -> str:
    return f'https://github.com/Scarcrux/Textem/releases/download/{release_tag(short_version)}/'

if __name__ == '__main__':
    print(download_prefix(sys.argv[1]))
