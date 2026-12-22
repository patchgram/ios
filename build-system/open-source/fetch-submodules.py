#!/usr/bin/env python3
"""Downloads the third-party repositories the open-source tree is built with.

The open-source repository uses SHA-256 objects, so it cannot record these (SHA-1) repositories as git submodules.
submodules.json pins each one to a commit instead; this script checks that exact commit out at its path.
wallet-engine is not in the list: its sources are part of the tree (third-party/wallet-engine/SOURCE.md).
"""

import argparse
import concurrent.futures
import json
import os
import subprocess
import sys

BASE_PATH = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))


def git(path, *arguments):
    # Outer git variables (a hook's GIT_DIR) must not redirect these commands to the enclosing repository.
    environment = {key: value for key, value in os.environ.items() if not key.startswith('GIT_')}
    environment['GIT_TERMINAL_PROMPT'] = '0'
    result = subprocess.run(['git', '-C', path, *arguments], capture_output=True, text=True, env=environment)
    if result.returncode != 0:
        raise RuntimeError('git {} failed in {}:\n{}'.format(arguments[0], path, result.stderr.strip()))
    return result.stdout.strip()


def fetch(entry, root):
    path = os.path.join(root, entry['path'])
    commit = entry['commit']
    if os.path.exists(os.path.join(path, '.git')):
        if git(path, 'rev-parse', 'HEAD') == commit:
            return 'already at {} {}'.format(commit[:10], entry['path'])
        raise RuntimeError('{} is already checked out at another commit'.format(entry['path']))
    if os.path.isdir(path) and os.listdir(path):
        raise RuntimeError('{} exists and is not a git checkout'.format(entry['path']))
    os.makedirs(path, exist_ok=True)
    git(path, 'init', '--quiet', '--object-format=sha1')
    for attempt in range(3):
        try:
            git(path, 'fetch', '--quiet', '--depth=1', entry['url'], commit)
            break
        except RuntimeError:
            if attempt == 2:
                raise
    git(path, 'checkout', '--quiet', '--detach', commit)
    if git(path, 'rev-parse', 'HEAD') != commit:
        raise RuntimeError('{} did not check out {}'.format(entry['path'], commit))
    return 'fetched {} {}'.format(commit[:10], entry['path'])


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--root', default=BASE_PATH, help='The tree to fill in (default: this repository).')
    arguments = parser.parse_args()

    with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'submodules.json')) as file:
        entries = json.load(file)

    failed = False
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as executor:
        for future in concurrent.futures.as_completed([executor.submit(fetch, entry, arguments.root) for entry in entries]):
            try:
                print(future.result(), flush=True)
            except RuntimeError as error:
                print('error: {}'.format(error), file=sys.stderr, flush=True)
                failed = True
    sys.exit(1 if failed else 0)


if __name__ == '__main__':
    main()
