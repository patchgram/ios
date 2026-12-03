#!/usr/bin/env python3
"""Run the production redactor against immutable API payload stand-ins."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = (root / 'submodules/TelegramCore/Sources/PatchgramEmbedData.swift').read_text()
start = source.index('private func patchgramRemovePhoneNumbers')
end = source.index('\n/// The boxed bytes', start)
method = source[start:end].replace('private func', 'func', 1)
# Immutable fields model the new upstream API boundary. Distinct sentinels catch dropped/swapped data.
fields = ['flags2', 'id', 'accessHash', 'firstName', 'lastName', 'username', 'photo', 'status',
          'botInfoVersion', 'restrictionReason', 'botInlinePlaceholder', 'langCode', 'emojiStatus',
          'usernames', 'storiesMaxId', 'color', 'profileColor', 'botActiveUsers', 'botVerificationIcon',
          'sendPaidMessagesStars', 'linkedCommunityId']
props = '\n'.join('        let '+field+': Int' for field in fields[:6]) + '\n        let phone: String?\n' + '\n'.join('        let '+field+': Int' for field in fields[6:])
values = [field+': '+str(i+100) for i, field in enumerate(fields)]
args = ', '.join(values[:6] + ['phone: \"test-phone\"'] + values[6:])
asserts = '\n'.join(f'check(clean.{field} == original.{field}, "changed {field}")' for field in fields)
swift = '''import Foundation
func check(_ condition: Bool, _ message: String) {
    if !condition { print("FAIL: " + message); exit(1) }
}
enum Api {
    enum User: Equatable {
        struct Cons_user: Equatable {
            let flags: Int32
PROPS
        }
        case user(Cons_user)
        case userEmpty(Int)
    }
}
METHOD
let original = Api.User.Cons_user(flags: (1 << 4) | (1 << 10), ARGS)
let empty = Api.User.userEmpty(7)
let nilPhoneWithFlag = Api.User.Cons_user(flags: (1 << 4) | (1 << 10), NIL_PHONE_ARGS)
let redactedNilPhone = patchgramRemovePhoneNumbers([.user(nilPhoneWithFlag)])
guard case let .user(cleanNilPhone) = redactedNilPhone[0] else { fatalError("lost nil-phone user") }
check(cleanNilPhone.phone == nil && cleanNilPhone.flags == 1 << 10, "nil phone must clear stale presence flag")
check(nilPhoneWithFlag.flags & (1 << 4) != 0, "nil-phone source flags mutated")
let users = [Api.User.user(original), empty]
let sanitized = patchgramRemovePhoneNumbers(users)
check(sanitized.count == 2 && sanitized[1] == empty, "changed empty user or order")
guard case let .user(clean) = sanitized[0] else { fatalError("lost user") }
check(clean.phone == nil && (clean.flags & (1 << 4)) == 0, "phone data or presence flag escaped redaction")
check(clean.flags == original.flags & ~(1 << 4), "unrelated flags changed")
ASSERTS
check(original.phone == "test-phone" && (original.flags & (1 << 4)) != 0, "mutated shared source response")
check(patchgramRemovePhoneNumbers(sanitized) == sanitized, "redaction is not idempotent")
check(patchgramRemovePhoneNumbers([]).isEmpty, "empty response changed")
print("PASS: immutable API users redact phone+flag, preserve every other field/order and leave source intact")
'''.replace('PROPS', props).replace('METHOD', method).replace('NIL_PHONE_ARGS', args.replace('phone: \"test-phone\"', 'phone: nil')).replace('ARGS', args).replace('ASSERTS', asserts)
with tempfile.TemporaryDirectory(prefix='patchgram-embed-privacy-') as directory:
    main = Path(directory) / 'main.swift'
    main.write_text(swift)
    subprocess.run(['xcrun', 'swift', str(main)], check=True)
