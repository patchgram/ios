#!/usr/bin/env python3
"""Exercise the production ReadingContext loop with deterministic decoder results.

Only the codec/media boundary is replaced. The private production loop is extracted
verbatim, so malformed-stream tests run without building a second app/module.
The full iOS build and real-media playback validate the actual decoder separately.
"""
import os
import pathlib
import subprocess
import tempfile

repo = pathlib.Path(__file__).resolve().parents[2]
source = (repo / 'submodules/TelegramUI/Components/BatchVideoRendering/Sources/BatchVideoRenderingContext.swift').read_text()
start = source.index('    private final class ReadingContext {')
end = source.index('    private final class TargetContext {', start)
with tempfile.TemporaryDirectory(prefix='patchgram-gif-loop-') as directory:
    directory = pathlib.Path(directory)
    main = directory / 'main.swift'
    main.write_text((repo / 'Tests/BatchVideoRendering/Stubs.swift').read_text() + '\n' + source[start:end] + '\n' + (repo / 'Tests/BatchVideoRendering/Cases.swift').read_text())
    env = dict(os.environ, DEVELOPER_DIR='/Applications/Xcode.app/Contents/Developer')
    subprocess.run(['xcrun', 'swiftc', str(main), '-o', str(directory / 'tests')], env=env, check=True)
    for scenario in ['normal', 'empty', 'empty-after-loop', 'error', 'waiting', 'open-failure']:
        try:
            subprocess.run([str(directory / 'tests'), scenario], check=True, timeout=3)
        except subprocess.TimeoutExpired:
            raise SystemExit(f'FAIL: {scenario}: decoder loop failed to terminate within 3 seconds')
