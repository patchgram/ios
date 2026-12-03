from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parents[2]
source=(root/'submodules/PatchgramSettingsUI/Sources/PatchgramNavigationTitleView.swift').read_text()
start=source.index('struct PatchgramHeroNavigationState {')
end=source.index('\n}\n',start)+3
state=source[start:end]
peer=(root/'submodules/ItemListPeerItem/Sources/ItemListPeerItem.swift').read_text()
start=peer.index('currentSwitchNode.frame = ')+len('currentSwitchNode.frame = ')
frame=peer[start:peer.index('\n',start)]
fixture='''import Foundation
STATE
func check(_ c: Bool,_ message:String) { precondition(c,message) }
var state = PatchgramHeroNavigationState()
check(state.alpha == 0, "header must initially be transparent")
state.update(titleMaxY: nil, navigationBottom: 88)
check(state.alpha == 0, "unloaded initial hero stays transparent")
state.update(titleMaxY: 160, navigationBottom: 88)
check(state.alpha == 0, "hero remains below header")
state.update(titleMaxY: 88, navigationBottom: 88)
check(state.alpha == 0, "fade starts only after hero disappears")
state.update(titleMaxY: 78, navigationBottom: 88)
check(state.alpha == 0.5, "halfway fade")
state.update(titleMaxY: nil, navigationBottom: 88)
check(state.alpha == 1, "scrolled-away loaded hero reveals the header")
state.update(titleMaxY: 40, navigationBottom: 88)
check(state.alpha == 1, "fully collapsed header")
state.update(titleMaxY: 160, navigationBottom: 88)
check(state.alpha == 0, "return to top restores transparent header")
struct Params { let width:CGFloat;let leftInset:CGFloat;let rightInset:CGFloat }
for width:CGFloat in [320,390,428,768] {
 for inset:CGFloat in [0,16,24] {
  let params=Params(width:width,leftInset:inset,rightInset:inset)
  let switchSize=CGSize(width:51,height:31)
  let contentSize=CGSize(width:width,height:44)
  let revealOffset:CGFloat=0
  let frame=FRAME
  check((frame.origin.x + frame.size.width) == width-inset-15, "peer switch must align with standard settings switch")
  check((frame.origin.y + frame.size.height / 2) == 21.5, "switch stays vertically centered on pixel grid")
 }
}
print("PASS: hero header fade/restoration and account switch alignment across widths/insets")
'''.replace('STATE',state).replace('FRAME',frame)
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'main.swift';p.write_text(fixture);subprocess.run(['xcrun','swift',str(p)],check=True)
