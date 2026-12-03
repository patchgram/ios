from pathlib import Path
import subprocess
import tempfile
root = Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory(prefix='patchgram-calcmula-') as directory:
    folder = Path(directory)
    paths = [
        'submodules/TelegramCore/Sources/ChatInputContent/ChatInputContentModel.swift',
        'submodules/PatchgramChatFeatures/Sources/PatchgramCalcmulaMessage.swift',
        'submodules/PatchgramChatFeatures/Sources/PatchgramCalcmulaGiftConversion.swift',
        'submodules/TextFormat/Sources/CodeBlockMarkers.swift',
    ]
    sources = []
    for index, path in enumerate(paths):
        text = (root / path).read_text().replace('import Postbox\n', '').replace('import TelegramCore\n', '').replace('import TextFormat\n', '')
        source = folder / f'Source{index}.swift'
        source.write_text(text)
        sources.append(source)
    conversion = (root / 'submodules/TextFormat/Sources/ChatInputContentConversion.swift').read_text()
    # Compile both real conversion directions; unrelated rich-message fallback isn't used here.
    conversion = conversion[:conversion.index('/// Chat input content -> a sendable attributed string')] + conversion[conversion.index('public func chatInputRuns(fromAttributedString attributedText:'):]
    source = folder / 'Conversion.swift'
    source.write_text(conversion.replace('import TelegramCore\n', ''))
    sources.append(source)
    entities = (root / 'submodules/TextFormat/Sources/GenerateTextEntities.swift').read_text()
    entities = entities[entities.index('public func generateChatInputTextEntities('):entities.index('public func generateTextEntities(_ text:')]
    source = folder / 'Entities.swift'
    source.write_text('import Foundation\n' + entities)
    sources.append(source)
    attributes = (root / 'submodules/TextFormat/Sources/ChatTextInputAttributes.swift').read_text()
    quote = attributes[attributes.index('public final class ChatTextInputTextQuoteAttribute:'):]
    quote = quote[:quote.index('\n}\n') + 3]
    source = folder / 'QuoteAttribute.swift'
    source.write_text('import Foundation\n' + quote)
    sources += [source, root / 'Tests/PatchgramCalcmula/Stubs.swift', root / 'Tests/PatchgramCalcmula/main.swift']
    subprocess.run(['xcrun', 'swiftc', *map(str, sources), '-o', str(folder / 'test')], check=True)
    subprocess.run([str(folder / 'test')], check=True)
