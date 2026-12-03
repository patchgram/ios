#!/usr/bin/env python3
"""Build/run the actual patched Rust sources and verify drift rejection (no Cargo)."""
import argparse
import importlib.util
import os
import pathlib
import shutil
import subprocess
import tempfile

root = pathlib.Path(__file__).resolve().parents[2]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--rustc', default=os.environ.get('RUSTC', 'rustc'))
args = parser.parse_args()
spec = importlib.util.spec_from_file_location('policy', root / 'patch_resource_policy.py')
policy = importlib.util.module_from_spec(spec)
spec.loader.exec_module(policy)
with tempfile.TemporaryDirectory(prefix='tlottie-resource-policy-') as directory:
    directory = pathlib.Path(directory)
    generated = directory / 'bounded'
    inputs = (root / 'resource_policy.patch', root / 'resource_policy_sources.json', root / 'Tests/Rust/resource_policy.rs')
    policy.apply_patch(root / 'tlottie', generated, *inputs)
    # Identical inputs must produce byte-identical generated sources.
    second = directory / 'second'
    policy.apply_patch(root / 'tlottie', second, *inputs)
    for source in generated.rglob('*'):
        if source.is_file():
            assert source.read_bytes() == (second / source.relative_to(generated)).read_bytes()
    # Updating vendor source without refreshing/reviewing the policy must fail.
    changed = directory / 'changed'
    shutil.copytree(root / 'tlottie/src', changed / 'src')
    with (changed / 'src/composition/limits.rs').open('a') as source:
        source.write('\n// upstream drift\n')
    try:
        policy.apply_patch(changed, directory / 'must-not-exist', *inputs)
    except ValueError as error:
        assert 'policy source drift' in str(error)
    else:
        raise AssertionError('policy silently accepted upstream drift')
    assert not (directory / 'must-not-exist').exists()
    print('PASS: deterministic overlay and upstream drift rejection', flush=True)
    binary = directory / 'resource-policy-tests'
    subprocess.run([
        args.rustc, '--edition=2021', '--test', '-O',
        '--cfg', 'feature="cpu"', '--cfg', 'feature="std"', '--cfg', 'feature="c-api"',
        str(generated / 'src/lib.rs'), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary), '--test-threads=1'], check=True)
