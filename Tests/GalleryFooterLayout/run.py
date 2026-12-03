#!/usr/bin/env python3
"""Exercise actual legacy gallery constraints, including the reported -95 width."""
from pathlib import Path
import re
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
path = root / 'submodules/GalleryUI/Sources/ChatItemGalleryFooterContentNode.swift'
source = path.read_text()
legacy = source.split('private func updateLegacyLayout(', 1)[1].split('override func updateLayout(', 1)[0]
patterns = {
    'author': r'authorNameNode.measure\(CGSize\(width: (.*?), height:',
    'date': r'dateNode.measure\(CGSize\(width: (.*?), height:',
    'caption': r'let constrainSize = CGSize\(width: (.*?), height:',
    'scrubber': r'let scrubberFrame = .*CGSize\(width: (.*?), height:',
}
expressions = {name: re.search(pattern, legacy).group(1) for name, pattern in patterns.items()}
checks = '\n'.join(f'check({expression}, "{name}")' for name, expression in expressions.items())
fixture = '''import Foundation
var failures = 0
for width: CGFloat in [0, 1, 9, 97, 192, 320, 430, 932, 1024] {
 for leftInset: CGFloat in [0, 44, 200] {
  for rightInset: CGFloat in [0, 44, 200] {
   for buttonsSideInset: CGFloat in [44, 88] {
    let sideInset: CGFloat = 8 + leftInset
    func check(_ value: CGFloat, _ name: String) {
     if !value.isFinite || value < 1 {
      if failures == 0 { print("FAIL: \\(name) width=\\(value), container=\\(width)") }
      failures += 1
     }
    }
''' + checks + '''
   }
  }
 }
}
if failures > 0 { exit(1) }
print("PASS: 162 legacy layouts / 648 valid caption, author, date and scrubber widths")
'''
with tempfile.TemporaryDirectory(prefix='gallery-footer-layout-') as directory:
    file = Path(directory) / 'main.swift'
    file.write_text(fixture)
    subprocess.run(['swift', str(file)], check=True)
subprocess.run(['swiftc', '-frontend', '-parse', str(path)], check=True)
