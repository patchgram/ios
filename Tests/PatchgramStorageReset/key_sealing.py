"""Exercise the production key wrappers with ephemeral EC keys and simulated signing groups."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = (root / 'submodules/BuildConfig/Sources/BuildConfig.m').read_text()
header = (root / 'submodules/BuildConfig/PublicHeaders/BuildConfig/BuildConfig.h').read_text()
test = '#import <Foundation/Foundation.h>\n#import <Security/Security.h>\n'
test += header[header.index('@interface DeviceSpecific'):header.index('@interface BuildConfig')]
test += source[source.index('@interface LocalPrivateKey'):source.index('@interface BuildConfig ()')]
test += source[source.index('@implementation DeviceSpecific'):source.index('@implementation BuildConfig')]
test += '''
static LocalPrivateKey *availableKey;
static int mintAttempts;
static NSDictionary *entitlements;
static NSDictionary *patchgramProcessEntitlements(void) { return entitlements; }
static LocalPrivateKey *previousKey;
static LocalPrivateKey *privateKey;
// The keychain without a group named: what the signature grants, and what it would let us create.
static NSArray *grantedKeys;
static LocalPrivateKey *creatableKey;
static bool missingEntitlement;

@interface Test : NSObject
@end
@implementation Test
+ (NSString *)patchgramKeychainAccessGroup:(NSString *)base { return @"shared"; }
+ (NSString *)bundleSeedId { return @"FALLBACK"; }
'''
test += source[source.index('+ (bool)patchgramIsPrivateGroup:'):source.index('// The enclave key that wraps')]
test += '''
+ (LocalPrivateKey *)patchgramDatabaseKey:(NSString *)group unavailable:(bool *)unavailable {
    if (unavailable) *unavailable = availableKey == nil && !missingEntitlement;
    if ([group isEqual:@"PREVIOUS.test"]) return previousKey;
    if ([group isEqual:@"CURRENT.test"]) return privateKey;
    return [group isEqual:@"shared"] ? availableKey : nil;
}
+ (LocalPrivateKey *)patchgramAddDatabaseKey:(NSString *)group { mintAttempts++; return nil; }
+ (NSArray *)patchgramGrantedDatabaseKeys { return grantedKeys ?: @[]; }
+ (LocalPrivateKey *)patchgramAddDatabaseKeyToDefaultGroup {
    mintAttempts++;
    if (creatableKey) grantedKeys = @[creatableKey];
    return creatableKey;
}
'''
test += source[source.index('+ (DeviceSpecificEncryptionParameters * _Nullable)deviceSpecificEncryptionParameters'):source.index('+ (dispatch_queue_t)encryptionQueue')]
test += '''
@end
static LocalPrivateKey *fresh(void) {
    SecKeyRef priv = SecKeyCreateRandomKey((__bridge CFDictionaryRef)@{(id)kSecAttrKeyType:(id)kSecAttrKeyTypeECSECPrimeRandom, (id)kSecAttrKeySizeInBits:@256}, NULL);
    assert(priv);
    SecKeyRef pub = SecKeyCopyPublicKey(priv);
    LocalPrivateKey *key = [[LocalPrivateKey alloc] initWithPrivateKey:priv publicKey:pub];
    CFRelease(priv);
    CFRelease(pub);
    return key;
}
int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *root = [NSString stringWithUTF8String:argv[1]];
        NSString *raw = [root stringByAppendingPathComponent:@".tempkey"];
        NSString *wrapped = [root stringByAppendingPathComponent:@".tempkeyEncryptedShared"];
        NSData *bytes = [NSMutableData dataWithLength:48];
        assert([bytes writeToFile:raw atomically:YES]);
        #define LOAD(main) [Test deviceSpecificEncryptionParameters:root baseAppBundleId:@"test" isMainApp:main]
        // The keychain is out of reach for now: the key on disk still opens the accounts, nothing
        // is created and nothing is changed, so a later launch can seal it.
        assert(!LOAD(NO));
        assert([LOAD(YES).key isEqual:[bytes subdataWithRange:NSMakeRange(0,32)]]);
        assert(!mintAttempts);
        assert([[NSData dataWithContentsOfFile:raw] isEqual:bytes]);
        LocalPrivateKey *original = fresh();
        availableKey = original;
        DeviceSpecificEncryptionParameters *migrated = LOAD(YES);
        assert(migrated && [migrated.key isEqual:[bytes subdataWithRange:NSMakeRange(0,32)]]);
        assert(![[NSFileManager defaultManager] fileExistsAtPath:raw]);
        assert([LOAD(NO).key isEqual:migrated.key]);
        NSData *saved = [NSData dataWithContentsOfFile:wrapped];
        assert(saved && ![saved isEqual:bytes]);
        availableKey = fresh();
        assert(!LOAD(YES));
        assert([[NSData dataWithContentsOfFile:wrapped] isEqual:saved]);
        availableKey = original;
        assert([LOAD(YES).key isEqual:migrated.key]);
        root = [root stringByAppendingPathComponent:@"new"];
        assert(LOAD(YES).key.length == 32);
        assert(![[NSFileManager defaultManager] fileExistsAtPath:[root stringByAppendingPathComponent:@".tempkey"]]);
        // Previous signing group is accepted only with the same bundle and an explicit grant.
        entitlements = @{@"application-identifier": @"CURRENT.test"};
        assert(![Test patchgramIsPrivateGroup:@"PREVIOUS.another.test" baseAppBundleId:@"test"]);
        assert([[Test patchgramLegacyKeychainAccessGroup:@"test"] isEqual:@"CURRENT.test"]);
        availableKey = nil;
        privateKey = fresh();
        previousKey = fresh();
        root = [root stringByAppendingPathComponent:@"transfer"];
        assert([[NSFileManager defaultManager] createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:NULL]);
        NSString *oldPath = [root stringByAppendingPathComponent:@".tempkeyEncrypted"];
        assert([Test patchgramSealDatabaseKey:bytes key:previousKey path:oldPath]);
        NSData *originalWrapper = [NSData dataWithContentsOfFile:oldPath];
        mintAttempts = 0;
        assert(!LOAD(YES));
        assert(!mintAttempts && [[NSData dataWithContentsOfFile:oldPath] isEqual:originalWrapper]);
        entitlements = @{@"application-identifier": @"CURRENT.test", @"keychain-access-groups": @[@"PREVIOUS.test"]};
        assert(!LOAD(NO));
        assert([LOAD(YES).key isEqual:migrated.key]);
        previousKey = nil;
        assert([LOAD(YES).key isEqual:migrated.key]);

        // Re-signed with a profile for another app id: neither named group is granted.
        #define NEW_ROOT(name) root = [[NSString stringWithUTF8String:argv[1]] stringByAppendingPathComponent:name]; \
            assert([[NSFileManager defaultManager] createDirectoryAtPath:[root stringByAppendingPathComponent:@"accounts-metadata"] withIntermediateDirectories:YES attributes:nil error:NULL]); \
            raw = [root stringByAppendingPathComponent:@".tempkey"]; oldPath = [root stringByAppendingPathComponent:@".tempkeyEncrypted"];
        #define EXISTS(path) [[NSFileManager defaultManager] fileExistsAtPath:path]
        NSData *expected = [bytes subdataWithRange:NSMakeRange(0,32)];
        entitlements = @{@"application-identifier": @"CURRENT.other", @"keychain-access-groups": @[@"CURRENT.other"]};
        availableKey = nil; privateKey = nil; previousKey = nil; missingEntitlement = true;

        // The group the signature does grant seals the key, and the plaintext goes.
        NEW_ROOT(@"resigned");
        creatableKey = fresh();
        assert([bytes writeToFile:raw atomically:YES]);
        assert([LOAD(YES).key isEqual:expected]);
        assert(!EXISTS(raw) && EXISTS(oldPath));
        mintAttempts = 0;
        NSData *sealedOnce = [NSData dataWithContentsOfFile:oldPath];
        assert([LOAD(YES).key isEqual:expected]);
        assert([[NSData dataWithContentsOfFile:oldPath] isEqual:sealedOnce]);
        // Other granted keys with the same tag are tried, not just the first.
        grantedKeys = @[fresh(), creatableKey];
        assert([LOAD(YES).key isEqual:expected]);
        assert([[NSData dataWithContentsOfFile:oldPath] isEqual:sealedOnce]);
        // Only a key that cannot open the file: refuse, and keep the file.
        grantedKeys = @[fresh()];
        mintAttempts = 0;
        assert(!LOAD(YES));
        assert(!mintAttempts && [[NSData dataWithContentsOfFile:oldPath] isEqual:sealedOnce]);

        // No keychain at all: the plaintext key keeps working, unchanged.
        NEW_ROOT(@"nokeychain");
        grantedKeys = nil; creatableKey = nil;
        assert([bytes writeToFile:raw atomically:YES]);
        assert([LOAD(YES).key isEqual:expected]);
        assert([[NSData dataWithContentsOfFile:raw] isEqual:bytes] && !EXISTS(oldPath));
        // A key from before the salt keeps the salt it was given once.
        assert([expected writeToFile:raw atomically:YES]);
        NSData *salt = LOAD(YES).salt;
        assert(salt.length == 16 && [LOAD(YES).salt isEqual:salt] && [LOAD(YES).key isEqual:expected]);
        // Accounts without any key are still refused.
        assert([[NSFileManager defaultManager] removeItemAtPath:raw error:NULL]);
        assert(!LOAD(YES) && !EXISTS(raw));
        // A fresh install keeps the one key it made.
        root = [root stringByAppendingPathComponent:@"fresh"];
        NSData *made = LOAD(YES).key;
        assert(made.length == 32 && [LOAD(YES).key isEqual:made]);
        // Once a keychain is granted, the same key is sealed.
        creatableKey = fresh();
        assert([LOAD(YES).key isEqual:made]);
        assert(!EXISTS([root stringByAppendingPathComponent:@".tempkey"]));
        puts("PASS: sealing, legacy migration, key unavailable, wrong device, reopen, fresh install, explicit group transfer, re-signed install, no keychain");
    }
}
'''
with tempfile.TemporaryDirectory() as directory:
    path = Path(directory)
    source_file = path / 'test.m'
    source_file.write_text(test)
    subprocess.run([
        'xcrun', 'clang', '-fobjc-arc', '-framework', 'Foundation', '-framework', 'Security',
        source_file, '-o', path / 'test',
    ], check=True)
    subprocess.run([path / 'test', path], check=True)
