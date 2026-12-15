"""Derive release metadata from the checked-out version, without third-party actions."""
import json
import os
import re
import urllib.error
import urllib.request
from pathlib import Path


def release_is_complete(repository, tag, token):
    """Return True only when the tag has a published release with every asset."""
    url = f'https://api.github.com/repos/{repository}/releases/tags/{tag}'
    request = urllib.request.Request(
        url,
        headers={'Authorization': 'Bearer ' + token,
                 'Accept': 'application/vnd.github+json', 'User-Agent': 'iris-ci'})
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            release = json.load(response)
    except urllib.error.HTTPError as error:
        if error.code == 404:
            return False
        raise
    required = {
        'IRIS-windows.zip',
        'IRIS-windows-installer.exe',
        'IRIS-android-armeabi-v7a.apk',
        'IRIS-android-arm64-v8a.apk',
        'IRIS-android-x86_64.apk',
    }
    assets = {
        asset.get('name')
        for asset in release.get('assets', [])
        if asset.get('state') == 'uploaded' and asset.get('size', 0) > 0
    }
    return not release.get('draft', False) and required.issubset(assets)


def main():
    match = re.search(r'^version:\s*([0-9]+\.[0-9]+\.[0-9]+(?:-[A-Za-z0-9.-]+)?)(?:\+[0-9]+)?\s*$',
                      Path('pubspec.yaml').read_text(encoding='utf-8'), re.MULTILINE)
    if not match:
        raise SystemExit('Invalid or missing pubspec version')
    tag = 'v' + match[1]
    repository = os.environ['GH_REPO']
    request = urllib.request.Request(
        f'https://api.github.com/repos/{repository}/git/ref/tags/{tag}',
        headers={'Authorization': 'Bearer ' + os.environ['GH_TOKEN'],
                 'Accept': 'application/vnd.github+json', 'User-Agent': 'iris-ci'})
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            json.load(response)
        exists = release_is_complete(repository, tag, os.environ['GH_TOKEN'])
        if exists:
            print(f'{tag} already exists with a complete release; leaving it unchanged.')
        else:
            print(f'{tag} exists but its release is missing or incomplete; rerun will repair it.')
    except urllib.error.HTTPError as error:
        if error.code != 404:
            raise
        exists = False
    with Path(os.environ['GITHUB_OUTPUT']).open('a', encoding='utf-8') as output:
        output.write(f'tag={tag}\nexists={str(exists).lower()}\nprerelease={str("-" in tag).lower()}\n')
    print('Build commit:', os.environ['BUILD_SHA'])


if __name__ == '__main__':
    main()
