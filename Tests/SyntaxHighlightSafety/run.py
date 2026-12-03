from pathlib import Path
import subprocess
import tempfile
root = Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory(prefix='patchgram-syntax-safety-') as directory:
    binary = Path(directory) / 'tests'
    sources = ['SyntaxHighlighter.cpp', 'LanguageTree.cpp', 'TokenList.cpp', 'Highlight.cpp']
    library = root / 'third-party/libprisma/Sources'
    command = ['xcrun', 'clang++', '-std=c++17', '-O1', '-I' + str(root / 'third-party/boost_regex/include'), '-I' + str(library), str(root / 'Tests/SyntaxHighlightSafety/main.cpp'), *map(str, [library / name for name in sources]), '-o', str(binary)]
    subprocess.run(command, check=True)
    subprocess.run([str(binary), str(root / 'third-party/libprisma/Resources/grammars.dat')], check=True, timeout=20)
