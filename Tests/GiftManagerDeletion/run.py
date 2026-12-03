from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[2]
source = (root/'submodules/TelegramUI/Components/PeerInfo/PeerInfoVisualMediaPaneNode/Sources/PatchgramGiftManagerScreen.swift').read_text()
def block(marker):
    a=source.index(marker); b=source.index('{',a); depth=1; end=b+1
    while depth:
        depth+=(source[end]=='{')-(source[end]=='}');end+=1
    return source[a:end].replace('private func','func')
fixture='''import Foundation
enum Ref: Hashable { case peer(Int, Int), message(Int) }
struct GenericGift { let availability: Int? }
enum Gift { case generic(GenericGift), unique }
enum ProfileGiftsContext { enum State { struct StarGift {
 let gift: Gift; let reference: Ref?; let convertStars: Int64?; let date: Int32; let isRefunded: Bool
} } }
struct Account { let peerId: Int }
struct Context { let account: Account }
struct Component { let peerId: Int; let context: Context }
func giftManagerCurrentTime() -> Int32 { 10000 }
func giftManagerConvertPeriod(context: Context) -> Int32 { 1000 }
struct Fixture {
 var component: Component? = Component(peerId: 1, context: Context(account: Account(peerId: 1)))
 var canDeleteOwnedGifts = true
 __CONVERT__
 __DELETE__
}
func gift(_ value: Gift = .generic(GenericGift(availability: nil)), ref: Ref? = .peer(1, 1), date: Int32 = 8999, stars: Int64? = 10, refunded: Bool = false) -> ProfileGiftsContext.State.StarGift {
 .init(gift: value, reference: ref, convertStars: stars, date: date, isRefunded: refunded)
}
var f = Fixture()
precondition(f.deletableGifts([gift()]).count == 1)
precondition(f.deletableGifts([gift(date: 9001)]).isEmpty)
precondition(f.deletableGifts([gift(date: 9000)]).count == 1)
precondition(f.deletableGifts([gift(stars: nil)]).count == 1)
precondition(f.deletableGifts([gift(.unique)]).isEmpty)
precondition(f.deletableGifts([gift(.generic(GenericGift(availability: 50)))]).isEmpty)
precondition(f.deletableGifts([gift(refunded: true)]).isEmpty)
precondition(f.deletableGifts([gift(ref: nil)]).isEmpty)
precondition(f.deletableGifts([gift(ref: .peer(2,1))]).isEmpty)
precondition(f.deletableGifts([gift(ref: .message(1))]).count == 1)
f.canDeleteOwnedGifts = false
precondition(f.deletableGifts([gift()]).isEmpty)
f.component = Component(peerId: 2, context: Context(account: Account(peerId: 1)))
f.canDeleteOwnedGifts = true
precondition(f.deletableGifts([gift(ref: .peer(2,1))]).count == 1)
precondition(f.deletableGifts([gift(ref: .message(1))]).isEmpty)
print("PASS: conversion expiry, boundary, ordinary/unlimited/refunded/reference restrictions, owner and channel-creator permissions")
'''.replace('__CONVERT__',block('        private func convertibleGifts(')).replace('__DELETE__',block('        private func deletableGifts('))
with tempfile.TemporaryDirectory(prefix='gift-manager-deletion-') as tmp:
    p=Path(tmp);(p/'main.swift').write_text(fixture)
    subprocess.run(['swiftc',str(p/'main.swift'),'-o',str(p/'checks')],check=True)
    subprocess.run([str(p/'checks')],check=True)
