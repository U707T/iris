"""Check that every hand-maintained version string matches pubspec.yaml.

The release tag comes from `pubspec.yaml`, but the Inno Setup installer reads
`#define MyAppVersion` and the MSIX package reads `msix_config.msix_version`.
A missed edit ships a release whose tag, "Apps & features" version and MSIX
manifest disagree - the updater then offers "an update" that installs a package
with the old version number. This check needs no build, so it runs in
`analyze-and-test` before anything is packaged.
"""
import re
import sys
from pathlib import Path

VERSION_RE = r'[0-9]+\.[0-9]+\.[0-9]+(?:-[A-Za-z0-9.-]+)?'


def read_pubspec_version(text):
    match = re.search(rf'^version:\s*({VERSION_RE})(?:\+[0-9]+)?\s*$', text,
                      re.MULTILINE)
    if not match:
        raise ValueError('pubspec.yaml: missing or invalid `version:`')
    return match.group(1)


def read_msix_version(text):
    lines = text.splitlines()
    for index, line in enumerate(lines):
        if line.startswith('msix_config:'):
            for following in lines[index + 1:]:
                if following and not following.startswith((' ', '\t')):
                    break
                match = re.match(r'\s+msix_version:\s*([0-9][0-9.]*)\s*$',
                                 following)
                if match:
                    return match.group(1)
            break
    raise ValueError('pubspec.yaml: missing `msix_config.msix_version`')


def read_inno_version(text):
    match = re.search(r'^#define\s+MyAppVersion\s+"([^"]+)"\s*$', text,
                      re.MULTILINE)
    if not match:
        raise ValueError('inno.iss: missing `#define MyAppVersion`')
    return match.group(1)


def expected_msix_version(version):
    # MSIX requires four numeric parts; pubspec carries three (plus an optional
    # build number, which is not part of the store manifest version).
    parts = version.split('-')[0].split('.')
    return '.'.join(parts + ['0'] * (4 - len(parts)))


def changelog_problem(version, changelog_text):
    body = []
    found = False
    for line in changelog_text.splitlines():
        if line.startswith(f'## v{version}'):
            found = True
            continue
        if found and line.startswith('## '):
            break
        if found:
            body.append(line)
    if not found:
        return f'CHANGELOG.md: missing `## v{version}` section'
    if not '\n'.join(body).strip():
        return f'CHANGELOG.md: `## v{version}` section is empty'
    return None


def problems(pubspec_text, inno_text, changelog_text):
    """Return a list of human-readable mismatches (empty list = consistent)."""
    found = []
    try:
        version = read_pubspec_version(pubspec_text)
    except ValueError as error:
        return [str(error)]
    try:
        msix = read_msix_version(pubspec_text)
    except ValueError as error:
        found.append(str(error))
        msix = None
    try:
        inno = read_inno_version(inno_text)
    except ValueError as error:
        found.append(str(error))
        inno = None

    if inno is not None and inno != version:
        found.append(f'inno.iss: MyAppVersion "{inno}" != pubspec {version}')
    if msix is not None:
        expected = expected_msix_version(version)
        if msix != expected:
            found.append(
                f'pubspec.yaml: msix_config.msix_version "{msix}" != "{expected}"')
    problem = changelog_problem(version, changelog_text)
    if problem:
        found.append(problem)
    return found


def main(root='.'):
    base = Path(root)
    found = problems(
        (base / 'pubspec.yaml').read_text(encoding='utf-8'),
        (base / 'inno.iss').read_text(encoding='utf-8'),
        (base / 'CHANGELOG.md').read_text(encoding='utf-8'),
    )
    if found:
        for problem in found:
            print(f'Error: {problem}')
        return 1
    print('Version strings are consistent:', read_pubspec_version(
        (base / 'pubspec.yaml').read_text(encoding='utf-8')))
    return 0


if __name__ == '__main__':
    sys.exit(main())
