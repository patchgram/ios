#!/usr/bin/env python3
"""Exercise the actual alert geometry and TextFieldComponent height clamp."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = (root / 'submodules/TelegramUI/Components/AlertComponent/AlertMultilineInputFieldComponent/Sources/AlertMultilineInputFieldComponent.swift').read_text()
text_field = (root / 'submodules/TelegramUI/Components/TextFieldComponent/Sources/TextFieldComponent.swift').read_text()
setup = source[source.index('            let backgroundPaddingValue:'):source.index('            let returnKeyAction: (() -> Void)?', source.index('            let backgroundPaddingValue:'))]
size = source[source.index('            var size: CGSize'):source.index('            let backgroundSize = self.background.update(', source.index('            var size: CGSize'))]
frame = source[source.index('            let textFieldTextInset:'):source.index('            if let textFieldView = self.textField.view {', source.index('            let textFieldTextInset:'))]
measurement = next(line.strip() for line in text_field.splitlines() if 'let size = CGSize(width: availableSize.width, height: min(textHeight, availableSize.height))' in line)
measurement = measurement.replace('let size =', 'let textFieldSize =').replace('availableSize.width', 'fieldAvailableSize.width').replace('availableSize.height', 'fieldAvailableSize.height')
fixture = (Path(__file__).parent / 'main.swift').read_text()
with tempfile.TemporaryDirectory(prefix='patchgram-legacy-alert-') as temporary:
    main = Path(temporary) / 'main.swift'
    main.write_text(fixture.replace('// PRODUCTION_SETUP', setup).replace('// PRODUCTION_MEASUREMENT', measurement).replace('// PRODUCTION_SIZE', size).replace('// PRODUCTION_FRAME', frame))
    binary = Path(temporary) / 'test'
    subprocess.run(['xcrun', 'swiftc', str(main), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
