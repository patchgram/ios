from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[2]
source = root / 'submodules/TelegramUI/Components/PeerInfo/ProfileLevelInfoScreen/Sources/PatchgramRatingDisplay.swift'
settings = (root / 'submodules/PatchgramPreferences/Sources/PatchgramSettings.swift').read_text()
keys = ['ratingDefaultView', 'ratingShowRemaining']
lines = settings.splitlines()
properties = '\n'.join(line for line in lines if any(f'public var {key}:' in line for key in keys))
decoding = '\n'.join(line for line in lines if any(f'self.{key} = ' in line for key in keys))
encoding = '\n'.join(line for line in lines if any(f'try container.encode(self.{key},' in line for key in keys))
coding_key = (root / 'submodules/TelegramCore/Sources/TelegramEngine/Utils/StringCodingKey.swift').read_text()
codec = coding_key + '''
struct RatingSettings: Codable, Equatable {
PROPERTIES
    init() {}
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
DECODING
    }
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
ENCODING
    }
}
'''.replace('PROPERTIES', properties).replace('DECODING', decoding).replace('ENCODING', encoding)
stubs = '''
struct TelegramStarRating { let stars: Int64 }
struct TelegramStarPendingRating { let rating: TelegramStarRating; let timestamp: Int32 }
'''
cases = '''
let current = TelegramStarRating(stars: 164500)
let pending = TelegramStarPendingRating(rating: TelegramStarRating(stars: 170000), timestamp: 200)
for own in [false, true] {
    for mode: Int32 in [0, 1] {
        assert(patchgramShouldPreviewFutureRating(isOwnRating: own, defaultView: mode, currentRating: current, pendingRating: pending, timestamp: 100) == (own && mode == 1))
    }
}
for pending in [nil, TelegramStarPendingRating(rating: current, timestamp: 200), TelegramStarPendingRating(rating: TelegramStarRating(stars: 100), timestamp: 200), TelegramStarPendingRating(rating: TelegramStarRating(stars: 170000), timestamp: 100)] {
    assert(!patchgramShouldPreviewFutureRating(isOwnRating: true, defaultView: 1, currentRating: current, pendingRating: pending, timestamp: 100))
}
for (stars, next, remaining, dollars): (Int64, Int64, Int64, String) in [(164500, 173000, 8500, "127.5"), (170000, 173000, 3000, "45.0"), (0, 1, 1, "0.1"), (0, 2, 2, "0.1"), (0, 7, 7, "0.2"), (0, 20, 20, "0.3"), (-100, 100, 200, "3.0"), (100, 100, 0, "0.0"), (101, 100, 0, "0.0")] {
    let value = patchgramRatingRemaining(stars: stars, nextLevelStars: next)!
    assert(value.stars == remaining && value.dollars == dollars, "\\(value) != \\(remaining), \\(dollars)")
}
assert(patchgramRatingRemaining(stars: 100, nextLevelStars: nil) == nil)
assert(patchgramRatingRemaining(stars: Int64.min, nextLevelStars: Int64.max) == nil)
let legacy = try JSONDecoder().decode(RatingSettings.self, from: Data("{}".utf8))
assert(legacy.ratingDefaultView == 0 && !legacy.ratingShowRemaining)
for mode: Int32 in [0, 1] {
    for show in [false, true] {
        var settings = RatingSettings()
        settings.ratingDefaultView = mode
        settings.ratingShowRemaining = show
        let restored = try JSONDecoder().decode(RatingSettings.self, from: JSONEncoder().encode(settings))
        assert(restored == settings)
    }
}
let unknown = try JSONDecoder().decode(RatingSettings.self, from: Data("{\\"ratingDefaultView\\":9}".utf8))
assert(unknown.ratingDefaultView == 0)
print("PASS: own/future/default/absent/expired/lower rating, Stars/USD edge cases, persisted round-trips and old config defaults")
'''
with tempfile.TemporaryDirectory(prefix='patchgram-rating-check-') as temp:
    main = Path(temp) / 'main.swift'
    main.write_text(source.read_text().replace('import TelegramCore', '') + stubs + codec + cases)
    binary = Path(temp) / 'checks'
    subprocess.run(['swiftc', str(main), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
