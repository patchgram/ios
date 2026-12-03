from pathlib import Path
import re,subprocess,tempfile
root=Path(__file__).resolve().parents[2]
stack=(root/'submodules/TelegramUI/Components/ContextControllerImpl/Sources/ContextControllerActionsStackNode.swift').read_text()
line=next(x for x in stack.splitlines() if 'self.contentContainer.update(size: size, cornerRadius:' in x)
expr=line.split('tintColor: ',1)[1].rsplit(', transition:',1)[0]
glass=(root/'submodules/TelegramUI/Components/GlassBackgroundComponent/Sources/GlassBackgroundComponent.swift').read_text()
start=glass.index('    private static func flatFillColor(')
end=glass.index('\n    }',start)+6
fill=glass[start:end].replace('private static','static')
fixture='''import Foundation
struct UIColor: Equatable { let alpha:Double; init(white:Double,alpha:Double) { self.alpha=alpha }; static let clear=UIColor(white:0,alpha:0) }
enum PatchgramDesign { static var isLegacyDesignEnabled=false }
enum GlassBackgroundView {
 enum Style { case clear, `default` }
 struct TintColor { enum Kind { case clear,panel,custom(style:Style,color:UIColor) }; let kind:Kind }
FILL
}
for legacy in [true,false] {
 PatchgramDesign.isLegacyDesignEnabled=legacy
 for usesClearGlass in [true,false] {
  let tint=EXPR
  if legacy {
   for dark in [true,false] {
    precondition(GlassBackgroundView.flatFillColor(tintColor:tint,isDark:dark)==nil,"modern fallback must not cover 12.0 background")
   }
  } else if usesClearGlass {
   guard case .custom(.clear,.clear)=tint.kind else { fatalError("modern clear glass changed") }
  } else {
   guard case .panel=tint.kind else { fatalError("modern panel changed") }
  }
 }
}
print("PASS: legacy stack has no extra flat cover; Stock/New tint selection is unchanged")
'''.replace('FILL',fill).replace('EXPR',expr)
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'main.swift';p.write_text(fixture)
 subprocess.run(['xcrun','swift',str(p)],check=True)
# The legacy backdrop itself must retain the 12.0 modal/inline/additional blur policy.
calls=re.findall(r'legacyBackgroundView.updateColor\(color: (.*?), enableBlur: (true|false), forceKeepBlur: (true|false),',stack)
expected=[('presentationData.theme.contextMenu.backgroundColor','false','false'),('presentationData.theme.contextMenu.backgroundColor','true','true'),('presentationData.theme.contextMenu.backgroundColor.withMultipliedAlpha(0.5)','true','true')]
assert calls==expected,calls
# An explicitly supplied 12.0 checkout verifies the reference directly, without requiring it in CI.
import sys
if len(sys.argv)>1:
 reference=Path(sys.argv[1])/'submodules/ContextUI/Sources/ContextControllerActionsStackNode.swift'
 original=reference.read_text()
 reference_calls=re.findall(r'self.backgroundNode.updateColor\(color: (.*?), enableBlur: (true|false), forceKeepBlur: (true|false),',original)
 assert calls==reference_calls,(calls,reference_calls)
 print('PASS: legacy background colors and all three blur policies match supplied 12.0 source')
container=(root/'submodules/TelegramUI/Components/ContextControllerImpl/Sources/ContextActionsContainerNode.swift').read_text()
assert container.count('self.containerNode.backgroundColor = presentationData.theme.contextMenu.backgroundColor')==2
assert 'patchgramActionsContainerFillColor' not in container
print('PASS: initial/theme-update fallback also preserves the original translucent tint')
