#!/usr/bin/env python3
"""Execute production pane/cell visibility and playback code without iOS frameworks."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
base = root / "submodules/TelegramUI/Components/PeerInfo"
container = (base / "PeerInfoScreen/Sources/PeerInfoPaneContainerNode.swift").read_text()
pane = (base / "PeerInfoVisualMediaPaneNode/Sources/PeerInfoGiftsPaneNode.swift").read_text()
list_source = (base / "PeerInfoVisualMediaPaneNode/Sources/GiftsListView.swift").read_text()
renderer = (root / "submodules/PatchgramLegacyUI/Sources/PatchgramRedo3DView.swift").read_text()


def method(source, signature, optional=False):
    if signature not in source and optional:
        return ""
    start = source.index(signature)
    opening = source.index("{", start)
    depth = 1
    end = opening + 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[opening + 1:end - 1]


start = container.index("        for (key, pane) in self.currentPanes {", container.index("var updatedCurrentIndex"))
end = container.index("                let paneCompletion:", start)
layout = container[start:end] + "                _ = paneTransition\n                _ = adjustedFrame\n            }\n        }\n"
start = list_source.index("                if let itemView = visibleItem.view {")
end = list_source.index("                    if itemView.superview == nil {", start)
new_cell = list_source[start:end] + "                    _ = itemView\n                }\n"
fixture = (Path(__file__).parent / "main.swift").read_text()
for name, body in {
    "LAYOUT": layout,
    "PANE_VISIBILITY": method(pane, "public func updateIsVisible(_ visible: Bool)", optional=True),
    "LIST_VISIBILITY": method(list_source, "func updateIsVisible(_ visible: Bool)", optional=True),
    "CELL_VISIBILITY": method(list_source, "private func updateRedoVisibility(itemView: UIView)", optional=True),
    "NEW_CELL": new_cell,
    "PLAYBACK": method(renderer, "private func updatePlayback()"),
}.items():
    fixture = fixture.replace("// " + name, body)
with tempfile.TemporaryDirectory(prefix="redo-visibility-") as temporary:
    swift = Path(temporary) / "main.swift"
    swift.write_text(fixture)
    subprocess.run(["xcrun", "swift", str(swift)], check=True)
