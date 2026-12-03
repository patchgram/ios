from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parents[2]
s=(root/'submodules/ShareController/Sources/SharePeersContainerNode.swift').read_text()
start=s.index('    private func calculateMetrics(');i=s.index('{',start)+1;depth=1
while depth:
 depth+=(s[i]=='{')-(s[i]=='}');i+=1
method=s[start:i].replace('private func','func',1)
fixture='''import Foundation
struct UIEdgeInsets { let top: CGFloat; let left: CGFloat; let bottom: CGFloat; let right: CGFloat }
struct ShareLayout {
 var entries: [Int]
 var extendedInitialReveal: Bool
 var useGlassDesign: Bool
 METHOD
}
var checks = 0
for width: CGFloat in [320, 390, 440, 768] {
 for count in [0, 1, 5, 20] {
  for extended in [false, true] {
   let size = CGSize(width: width, height: 720)
   let native = ShareLayout(entries: Array(0..<count), extendedInitialReveal: extended, useGlassDesign: false).calculateMetrics(size: size, additionalBottomInset: 60, isEmbedded: false)
   let custom = ShareLayout(entries: Array(0..<count), extendedInitialReveal: extended, useGlassDesign: true).calculateMetrics(size: size, additionalBottomInset: 60, isEmbedded: false)
   precondition(native.itemWidth == custom.itemWidth && custom.itemWidth > 0, "appearance changed recipient grid width")
   precondition(native.topInset >= 0 && custom.topInset >= 0 && custom.topInset < size.height, "recipient rows are outside sheet")
   if count == 1 {
    precondition(custom.topInset > native.topInset, "custom sheet must reveal its compact recipient layout")
   }
   let embedded = ShareLayout(entries: Array(0..<count), extendedInitialReveal: extended, useGlassDesign: true).calculateMetrics(size: size, additionalBottomInset: 60, isEmbedded: true)
   precondition(embedded.topInset == 136 && embedded.itemWidth > 0, "native embedded recipient grid must remain visible")
   checks += 2
  }
 }
}
print("PASS: \\(checks) stock/custom share layout checks")
'''.replace('METHOD',method)
with tempfile.TemporaryDirectory(prefix='native-share-layout-') as t:
 p=Path(t);(p/'main.swift').write_text(fixture);subprocess.run(['xcrun','swiftc',str(p/'main.swift'),'-o',str(p/'checks')],check=True);subprocess.run([str(p/'checks')],check=True)
