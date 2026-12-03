#!/usr/bin/env python3
"""Apply the fork's bounded-resource policy to the exact pinned upstream sources.

The generated tree is shared by the app and Rust tests. Hashes and exact hunk
matching deliberately reject upstream drift rather than silently weakening a
safety check. The vendor checkout is never modified.
"""
import argparse
import hashlib
import json
import pathlib
import re
import shutil


def apply_patch(source_root, output_root, patch_path, manifest_path, tests_path):
    manifest = json.loads(manifest_path.read_text())
    for name, expected in manifest['sha256'].items():
        actual = hashlib.sha256((source_root / name).read_bytes()).hexdigest()
        if actual != expected:
            raise ValueError(f"tlottie {manifest['revision']} policy source drift: {name}")

    lines = patch_path.read_text().splitlines(keepends=True)
    index = 0
    replacements = {}
    while index < len(lines):
        if not lines[index].startswith('--- a/') or not lines[index + 1].startswith('+++ b/'):
            raise ValueError('invalid policy patch header')
        name = lines[index][6:].strip()
        if lines[index + 1][6:].strip() != name or name not in manifest['sha256']:
            raise ValueError('unexpected policy patch path')
        original = (source_root / name).read_text().splitlines(keepends=True)
        result = []
        consumed = 0
        index += 2
        while index < len(lines) and lines[index].startswith('@@'):
            match = re.fullmatch(r'@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@.*\n', lines[index])
            if match is None:
                raise ValueError('invalid policy hunk')
            start = int(match[1]) - 1
            if start < consumed:
                raise ValueError('overlapping policy hunks')
            result.extend(original[consumed:start])
            consumed = start
            removed = added = 0
            index += 1
            while index < len(lines) and lines[index][:1] in (' ', '-', '+') and not lines[index].startswith('--- a/'):
                operation, value = lines[index][0], lines[index][1:]
                if operation in (' ', '-'):
                    if consumed >= len(original) or original[consumed] != value:
                        raise ValueError(f'policy hunk no longer matches: {name}:{consumed + 1}')
                    consumed += 1
                    removed += 1
                if operation in (' ', '+'):
                    result.append(value)
                    added += 1
                index += 1
            if removed != int(match[2] or 1) or added != int(match[4] or 1):
                raise ValueError('policy hunk length mismatch')
        result.extend(original[consumed:])
        replacements[name] = ''.join(result)

    if set(replacements) != set(manifest['sha256']):
        raise ValueError('policy patch does not cover the manifest')
    for source in (source_root / 'src').rglob('*'):
        if source.is_file():
            destination = output_root / source.relative_to(source_root)
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source, destination)
    for name, content in replacements.items():
        (output_root / name).write_text(content)
    shutil.copyfile(tests_path, output_root / 'src/patchgram_policy_tests.rs')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('crate_root', type=pathlib.Path)
    parser.add_argument('output_root', type=pathlib.Path)
    parser.add_argument('patch', type=pathlib.Path)
    parser.add_argument('manifest', type=pathlib.Path)
    parser.add_argument('tests', type=pathlib.Path)
    args = parser.parse_args()
    apply_patch(args.crate_root.parent.parent, args.output_root, args.patch, args.manifest, args.tests)
