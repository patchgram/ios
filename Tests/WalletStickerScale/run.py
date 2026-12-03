#!/usr/bin/env python3
from pathlib import Path
import subprocess
import tempfile
root = Path(__file__).resolve().parents[2]

def block(source, marker):
    start = source.index(marker)
    brace = source.index('{', start)
    depth = 1
    end = brace + 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}')
        end += 1
    return source[start:end]
models = (root/'submodules/WalletContext/Sources/WalletModels.swift').read_text()
model = block(models, '    struct CardSticker: Codable')
coordinator = (root/'submodules/TelegramUI/Components/Wallet/WalletScreen/Sources/WalletGiftStickerCoordinator.swift').read_text()
scale = block(coordinator, '    private static func validScale(').replace('private static', 'static')
outgoing = (root/'submodules/TelegramCore/Sources/TelegramEngine/Wallet/WalletCard.swift').read_text()
start = outgoing.index('        let c = sticker.coordinates', outgoing.index('guard stickers.allSatisfy'))
end = outgoing.index('\n    }) else', start)
outgoing = outgoing[start:end].replace('let c = sticker.coordinates', 'let c = coordinates')
incoming = (root/'submodules/WalletContext/Sources/WalletCardStickers.swift').read_text()
start = incoming.index('        let c = serverSticker.coordinates')
end = incoming.index('        let gift = ', start)
incoming = incoming[start:end].replace('let c = serverSticker.coordinates', 'let c = coordinates').replace('return nil', 'return false') + 'return true'
wire = block((root/'submodules/WalletContext/Sources/WalletCardStickers.swift').read_text(), '    var serverSticker: WalletCard.InputSticker')
prefix = '''import Foundation
import CoreGraphics
public enum WalletContext {
 public struct Collectible: Codable, Equatable, Sendable {
  public enum Kind: String, Codable, Sendable { case gift }
  public var kind: Kind = .gift
  public let address: String
 }
 public struct CardGiftStyle: Codable, Equatable, Sendable {}
 __MODEL__
}
func walletCollectibleAddressKey(_ address: String) -> String { address }
enum Editor { __SCALE__ }
struct Coordinates {
 let x: Double; let y: Double; let width: Double; let height: Double; let rotation: Double; let cornerRadius: Double?
 init(x: Double = 50, y: Double = 50, width: Double, height: Double, rotation: Double = 0, cornerRadius: Double? = nil) {
  self.x = x; self.y = y; self.width = width; self.height = height; self.rotation = rotation; self.cornerRadius = cornerRadius
 }
}
enum WalletCard { struct InputSticker { let coordinates: Coordinates; let nftAddress: String } }
extension WalletContext.CardSticker { __WIRE__ }

func canSend(_ coordinates: Coordinates) -> Bool { __OUTGOING__ }
func canImport(_ coordinates: Coordinates) -> Bool { __INCOMING__ }
'''.replace('__MODEL__', model).replace('__SCALE__', scale).replace('__OUTGOING__', outgoing).replace('__INCOMING__', incoming).replace('__WIRE__', wire)
cases = '''
for scale: Double in [0.01, 0.38, 1, 1.11, 2, 5, 10, 100] {
 precondition(Editor.validScale(CGFloat(scale)) == CGFloat(scale))
 for version: Int? in [nil, 1, 2] {
  for aspect: Double in [0.2, 1, 3] {
   let sticker = WalletContext.CardSticker(gift: .init(address: "gift"), x: 0.5, y: 0.5, angle: 0, scale: scale, geometryVersion: version, aspectRatio: aspect)
   let fitted = sticker.fittingTelegramCard()
   precondition(fitted.scale <= scale && fitted.scale > 0)
   precondition(fitted.fittingTelegramCard() == fitted)
   precondition(WalletContext.CardSticker.validated([sticker]) == [fitted])
   let restored = try! JSONDecoder().decode(WalletContext.CardSticker.self, from: JSONEncoder().encode(fitted))
   precondition(restored == fitted)
   let coordinates = sticker.serverSticker.coordinates
   precondition(coordinates.width > 0 && coordinates.width <= 100 && coordinates.height > 0 && coordinates.height <= 100)
   precondition(abs(coordinates.height / coordinates.width - 370.0 / 220 * aspect) < 0.000001)
   precondition(canSend(coordinates) && canImport(coordinates))
  }
 }
}
for invalid: Double in [0, -1, .infinity, -.infinity, .nan] {
 precondition(Editor.validScale(CGFloat(invalid)) == 1)
 let sticker = WalletContext.CardSticker(gift: .init(address: "gift"), x: 0.5, y: 0.5, angle: 0, scale: invalid, geometryVersion: 1)
 precondition(WalletContext.CardSticker.validated([sticker]).isEmpty)
 precondition(!canSend(Coordinates(width: invalid, height: 50)))
 precondition(!canImport(Coordinates(width: 50, height: invalid)))
}
precondition(!canImport(Coordinates(width: 101, height: 50)))
precondition(!canSend(Coordinates(width: 50, height: 101)))
print("PASS: free gesture scaling; proportional committed geometry, persisted layouts and server payloads fit stock Telegram across versions/aspects")
'''
with tempfile.TemporaryDirectory(prefix='wallet-sticker-scale-') as directory:
    path = Path(directory)/'main.swift'
    path.write_text(prefix + cases)
    binary = Path(directory)/'tests'
    subprocess.run(['swiftc', str(path), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
for path in [root/'submodules/WalletContext/Sources/WalletModels.swift', root/'submodules/WalletContext/Sources/WalletCardStickers.swift', root/'submodules/TelegramCore/Sources/TelegramEngine/Wallet/WalletCard.swift', root/'submodules/TelegramUI/Components/Wallet/WalletScreen/Sources/WalletGiftStickerCoordinator.swift']:
    subprocess.run(['swiftc', '-frontend', '-parse', str(path)], check=True)
