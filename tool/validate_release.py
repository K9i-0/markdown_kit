#!/usr/bin/env python3
"""Validate a release tag and optionally extract release notes from CHANGELOG.md."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys

PACKAGES = {'markdown_kit': '.'}
DEMO_URL = 'https://k9i-0.github.io/markdown_kit/'


def extract_changelog_section(changelog: str, version: str) -> str:
    heading = re.search(
        r'^## ' + re.escape(version) + r'\s*$',
        changelog,
        re.M,
    )
    if not heading:
        raise ValueError(f"CHANGELOG.md needs a '## {version}' section")
    rest = changelog[heading.end():]
    next_heading = re.search(r'^##\s+', rest, re.M)
    body = rest[:next_heading.start()] if next_heading else rest
    body = body.strip()
    if not body:
        raise ValueError(f"CHANGELOG.md section '## {version}' is empty")
    return body


def validate(tag: str, notes_file: str | None = None) -> dict[str, str]:
    package, separator, version = tag.rpartition('-v')
    if not separator or package not in PACKAGES:
        raise ValueError('Expected a package-v<version> tag for this repository')
    if not re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+(?:[-+][0-9A-Za-z.-]+)*', version):
        raise ValueError('Invalid release version')
    directory = Path(PACKAGES[package])
    match = re.search(
        r'^version:\s*([^\s#]+)',
        (directory / 'pubspec.yaml').read_text(encoding='utf-8'),
        re.M,
    )
    actual = match.group(1).strip('"\'') if match else None
    if actual != version:
        raise ValueError(f'Tag version {version} differs from pubspec version {actual}')
    changelog = (directory / 'CHANGELOG.md').read_text(encoding='utf-8')
    section = extract_changelog_section(changelog, version)
    result = subprocess.run(
        ['git', 'merge-base', '--is-ancestor', 'HEAD', 'origin/main'],
        check=False,
    )
    if result.returncode != 0:
        raise ValueError('The tagged commit must already be on origin/main')
    if notes_file:
        footer = (
            f'https://pub.dev/packages/{package}/versions/{version}'
            f' · Demo: {DEMO_URL}'
        )
        Path(notes_file).write_text(f'{section}\n\n{footer}\n', encoding='utf-8')
    return {'package': package, 'version': version, 'dir': str(directory)}


def main() -> None:
    parser = argparse.ArgumentParser(
        description='Validate a release tag and optionally write release notes.',
    )
    parser.add_argument('tag', nargs='?', help='Release tag (defaults to $TAG)')
    parser.add_argument(
        '--notes-file',
        help='Write formatted GitHub Release notes to this file',
    )
    args = parser.parse_args()
    tag = args.tag if args.tag is not None else os.environ['TAG']
    try:
        result = validate(tag, notes_file=args.notes_file)
    except (KeyError, OSError, ValueError) as error:
        sys.exit(str(error))
    if output := os.environ.get('GITHUB_OUTPUT'):
        with open(output, 'a', encoding='utf-8') as file:
            for key, value in result.items():
                file.write(f'{key}={value}\n')
    print(json.dumps(result))


if __name__ == '__main__':
    main()
