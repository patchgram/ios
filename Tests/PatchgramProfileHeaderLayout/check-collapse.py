from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parents[2]
s=(root/'submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoHeaderNode.swift').read_text()
a=s.index('        var expandedMinTitleY = ')
b=s.index('        if conceptCenteredExpandedTitle {\n            titleConstrainedSize.width = PeerInfoHeaderLayout.titleWidth',a)
block=s[a:b]
harness='''import Foundation
let UIScreenPixel: CGFloat = 1.0 / 3.0
enum WidthClass { case regular, compact }
struct Metrics { let widthClass: WidthClass }
enum PeerInfoHeaderButtonNode { static let conceptDiameter: CGFloat = 64 }
final class Harness {
 var isAvatarExpanded = false
 var isSettings = false
 var isMyProfile = false
 func current(_ expandedAvatarHeight: CGFloat, _ bottomInset: CGFloat, _ subtitleRowIsEmpty: Bool, _ hasConceptMediaRow: Bool, _ buttonKeys: [Int], _ measuredTitleHeight: CGFloat, _ expandedTitleScale: CGFloat, _ subtitleSize: CGSize, _ measuredUsernameSize: CGSize, _ conceptMediaRowHeight: CGFloat, _ avatarFrame: CGRect, _ statusBarHeight: CGFloat, _ titleLockOffset: CGFloat, _ metrics: Metrics, _ contentOffset: CGFloat) -> (CGFloat, CGFloat, CGFloat) {
 let isSettings = self.isSettings
 let isMyProfile = self.isMyProfile
 let titleMinScale: CGFloat = 0.6
 BLOCK
 let _ = conceptTitleScale
 return (titleOriginY,titleOffset,titleCollapseFraction)
 }
}
let harness=Harness()
var count=0
for expanded in [false,true] { for settings in [false,true] { for mine in [false,true] { for empty in [false,true] { for media in [false,true] { for buttons in [[],[1]] { for scale:CGFloat in [0.8,1] { for contentOffset:CGFloat in [-20,0,50,150,500] { for widthClass in [WidthClass.regular,WidthClass.compact] {
 harness.isAvatarExpanded=expanded;harness.isSettings=settings;harness.isMyProfile=mine
 let titleHeight:CGFloat=34,avatarHeight:CGFloat=600,bottom:CGFloat=48,statusBar:CGFloat=59,lock:CGFloat=16
 let subtitle=CGSize(width:100,height:empty ? 0 : 22),username=CGSize(width:80,height:20),avatar=CGRect(x:0,y:0,width:100,height:110)
 let actual=harness.current(avatarHeight,bottom,empty,media,buttons,titleHeight,scale,subtitle,username,40,avatar,statusBar,lock,Metrics(widthClass:widthClass),contentOffset)
 // Original vertical geometry, before title measurement moved earlier.
 let titleFrame: CGRect
 if expanded {
  let size=CGSize(width:100*scale,height:titleHeight*scale)
  var frame=CGRect(x:0,y:avatarHeight-bottom-58-UIScreenPixel+(empty ? 10 : 0),width:size.width,height:size.height)
  if !settings && !mine {
   frame.origin.y -= 83
   if media && !buttons.isEmpty {
    let statusBottom=max(frame.maxY+2+subtitle.height,frame.midY+username.height*0.5)
    let buttonsTop=avatarHeight-bottom-16-PeerInfoHeaderButtonNode.conceptDiameter
    frame.origin.y -= max(0,statusBottom+PeerInfoHeaderLayout.rowSpacing+40+16-buttonsTop)
   }
  }
  titleFrame=CGRect(x:0,y:frame.midY-titleHeight/2,width:100,height:titleHeight)
 } else { titleFrame=CGRect(x:0,y:avatar.maxY+9+(empty ? 11 : 0),width:100,height:titleHeight) }
 var offset=titleFrame.midY-statusBar-lock
 if case .regular = widthClass, !settings, !mine { offset -= 7 }
 precondition(abs(actual.0-titleFrame.minY)<0.0001)
 precondition(abs(actual.1 - -min(offset,contentOffset))<0.0001)
 precondition(abs(actual.2-max(0,min(1,contentOffset/offset)))<0.0001)
 count += 1
}}}}}}}}}
print("PASS: \\(count) expanded/classic/settings/media-row collapse geometry parity cases")
'''.replace(' BLOCK',block)
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'main.swift';p.write_text(harness)
 subprocess.run(['xcrun','swiftc',str(root/'submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoHeaderLayout.swift'),str(p),'-o',str(Path(d)/'tests')],check=True)
 subprocess.run([str(Path(d)/'tests')],check=True)
