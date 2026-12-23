#import <BuildConfig/BuildConfig.h>
#import "submodules/BuildConfig/ApiCredentials.h"
#import <string.h>

#include <errno.h>
#include <fcntl.h>
#include <sys/file.h>
#include <unistd.h>

// Patchgram: `csops` lives in libsystem_kernel but its header, <sys/codesign.h>, is not shipped in
// the iOS SDK; here the entitlements blob is what is needed.
int csops(pid_t pid, unsigned int ops, void *useraddr, size_t usersize);
static const unsigned int patchgramCSOpsEntitlementsBlob = 7;  // CS_OPS_ENTITLEMENTS_BLOB
static const uint32_t patchgramEntitlementsBlobMagic = 0xfade7171u;  // CSM_ENTITLEMENTS_MAGIC

// The entitlements of the running process as the kernel sees them: the blob in its code signature.
// It is a BlobWrapper — big-endian magic, big-endian total length, then the XML plist — and csops
// returns 0 on success (the length is in the header, not the return value). A process without any
// entitlements leaves the zero-filled buffer untouched. Read once: a signature does not change
// while the process lives.
static NSDictionary *patchgramProcessEntitlements(void) {
    static NSDictionary *entitlements;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const size_t capacity = 65536;
        NSMutableData *buffer = [NSMutableData dataWithLength:capacity];
        (void)csops(getpid(), patchgramCSOpsEntitlementsBlob, buffer.mutableBytes, capacity);
        const uint8_t *bytes = buffer.bytes;
        uint32_t magic = ((uint32_t)bytes[0] << 24) | ((uint32_t)bytes[1] << 16) | ((uint32_t)bytes[2] << 8) | (uint32_t)bytes[3];
        uint32_t length = ((uint32_t)bytes[4] << 24) | ((uint32_t)bytes[5] << 16) | ((uint32_t)bytes[6] << 8) | (uint32_t)bytes[7];
        if (magic != patchgramEntitlementsBlobMagic || length <= 8 || length > capacity) {
            return;
        }
        NSData *xml = [buffer subdataWithRange:NSMakeRange(8, length - 8)];
        id plist = [NSPropertyListSerialization propertyListWithData:xml options:NSPropertyListImmutable format:NULL error:NULL];
        if ([plist isKindOfClass:[NSDictionary class]]) {
            entitlements = plist;
        }
    });
    return entitlements;
}

static NSString *telegramApplicationSecretKey = @"telegramApplicationSecretKey_v3";
// Patchgram: the Secure Enclave key that seals the database key. Its own tag, because the key
// above belongs to the passcode feature and is gated on user presence — this one has to work in
// the background, where the notification extension decrypts pushes with nobody to authenticate.
static NSString *patchgramDatabaseKeyTag = @"patchgram.databaseKey.v1";
API_AVAILABLE(ios(10))
@interface LocalPrivateKey : NSObject {
    SecKeyRef _privateKey;
    SecKeyRef _publicKey;
}

- (NSData * _Nullable)encrypt:(NSData * _Nonnull)data;
- (NSData * _Nullable)decrypt:(NSData * _Nonnull)data cancelled:(bool *)cancelled;

@end

@implementation LocalPrivateKey

- (instancetype _Nonnull)initWithPrivateKey:(SecKeyRef)privateKey publicKey:(SecKeyRef)publicKey {
    self = [super init];
    if (self != nil) {
        _privateKey = (SecKeyRef)CFRetain(privateKey);
        _publicKey = (SecKeyRef)CFRetain(publicKey);
    }
    return self;
}

- (void)dealloc {
    CFRelease(_privateKey);
    CFRelease(_publicKey);
}

- (NSData * _Nullable)getPublicKey {
    NSData *result = CFBridgingRelease(SecKeyCopyExternalRepresentation(_publicKey, nil));
    return result;
}

- (NSData * _Nullable)encrypt:(NSData * _Nonnull)data {
    if (data.length % 16 != 0) {
        return nil;
    }
    
    CFErrorRef error = NULL;
    NSData *cipherText = (NSData *)CFBridgingRelease(SecKeyCreateEncryptedData(_publicKey, kSecKeyAlgorithmECIESEncryptionCofactorX963SHA256AESGCM, (__bridge CFDataRef)data, &error));
    
    if (!cipherText) {
        __unused NSError *err = CFBridgingRelease(error);
        return nil;
    }
    
    return cipherText;
}

- (NSData * _Nullable)decrypt:(NSData * _Nonnull)data cancelled:(bool *)cancelled {    
    CFErrorRef error = NULL;
    NSData *plainText = (NSData *)CFBridgingRelease(SecKeyCreateDecryptedData(_privateKey, kSecKeyAlgorithmECIESEncryptionCofactorX963SHA256AESGCM, (__bridge CFDataRef)data, &error));
    
    if (!plainText) {
        __unused NSError *err = CFBridgingRelease(error);
        if (err.code == -2) {
            if (cancelled) {
                *cancelled = true;
            }
        }
        return nil;
    }
    
    return plainText;
}

@end

@interface BuildConfig () {
    NSData * _Nullable _bundleData;
    int32_t _apiId;
    NSString * _Nonnull _apiHash;
    NSMutableDictionary * _Nonnull _dataDict;
}

@end

@implementation DeviceSpecificEncryptionParameters

- (instancetype)initWithKey:(NSData * _Nonnull)key salt:(NSData * _Nonnull)salt {
    self = [super init];
    if (self != nil) {
        _key = key;
        _salt = salt;
    }
    return self;
}

@end

@implementation BuildConfig

+ (NSString *)bundleId {
    NSDictionary *query = [NSDictionary dictionaryWithObjectsAndKeys:
        (__bridge NSString *)kSecClassGenericPassword, (__bridge NSString *)kSecClass,
        @"bundleSeedID", kSecAttrAccount,
        @"", kSecAttrService,
        (id)kCFBooleanTrue, kSecReturnAttributes,
    nil];
    CFDictionaryRef result = nil;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, (CFTypeRef *)&result);
    if (status == errSecItemNotFound) {
        status = SecItemAdd((__bridge CFDictionaryRef)query, (CFTypeRef *)&result);
    }
    if (status != errSecSuccess) {
        return nil;
    }
    NSString *accessGroup = [(__bridge NSDictionary *)result objectForKey:(__bridge NSString *)kSecAttrAccessGroup];
    NSArray *components = [accessGroup componentsSeparatedByString:@"."];
    NSString *bundleSeedID = [[components objectEnumerator] nextObject];
    CFRelease(result);
    return bundleSeedID;
}

+ (instancetype _Nonnull)sharedBuildConfig {
    static BuildConfig *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[BuildConfig alloc] init];
    });
    return instance;
}


- (instancetype _Nonnull)initWithBaseAppBundleId:(NSString * _Nonnull)baseAppBundleId {
    self = [super init];
    if (self != nil) {
        _apiId = APP_CONFIG_API_ID;
        _apiHash = @(APP_CONFIG_API_HASH);
        
        _dataDict = [[NSMutableDictionary alloc] init];
        
        if (baseAppBundleId != nil) {
            _dataDict[@"bundleId"] = baseAppBundleId;
        }
    }
    return self;
}

- (NSData * _Nullable)bundleDataWithAppToken:(NSData * _Nullable)appToken tokenType:(NSString * _Nullable)tokenType tokenEnvironment:(NSString * _Nullable)tokenEnvironment signatureDict:(NSDictionary * _Nullable)signatureDict {
    NSMutableDictionary *dataDict = [[NSMutableDictionary alloc] initWithDictionary:_dataDict];
    if (appToken != nil) {
        dataDict[@"device_token"] = [appToken base64EncodedStringWithOptions:0];
        if (tokenType != nil) {
            dataDict[@"device_token_type"] = tokenType;
        }
        if (tokenEnvironment != nil) {
            dataDict[@"device_token_environment"] = tokenEnvironment;
        }
    }
    float tzOffset = [[NSTimeZone systemTimeZone] secondsFromGMT];
    dataDict[@"tz_offset"] = @((int)tzOffset);
    if (signatureDict != nil) {
        for (id<NSCopying> key in signatureDict.allKeys) {
            dataDict[key] = signatureDict[key];
        }
    }
    NSData *data = [NSJSONSerialization dataWithJSONObject:dataDict options:0 error:nil];
    return data;
}

- (int32_t)apiId {
    return _apiId;
}

- (NSString * _Nonnull)apiHash {
    return _apiHash;
}

- (bool)isInternalBuild {
    return APP_CONFIG_IS_INTERNAL_BUILD;
}

- (bool)isAppStoreBuild {
    return APP_CONFIG_IS_APPSTORE_BUILD;
}

- (int64_t)appStoreId {
    return APP_CONFIG_APPSTORE_ID;
}

- (NSString *)appSpecificUrlScheme {
    return @(APP_SPECIFIC_URL_SCHEME);
}

- (bool)isICloudEnabled {
    return APP_CONFIG_IS_ICLOUD_ENABLED;
}

- (bool)isSiriEnabled {
    // Patchgram: the build flag says Siri is a feature of this product; the signature says whether
    // this particular install may use it. Both, because SiriKit raises an Objective-C exception —
    // invisible to Swift — on any call from a process without the entitlement.
    return APP_CONFIG_IS_SIRI_ENABLED && [BuildConfig patchgramIsSiriEntitled];
}

+ (bool)patchgramHasEntitlement:(NSString * _Nonnull)entitlement {
    return patchgramProcessEntitlements()[entitlement] != nil;
}

+ (bool)patchgramIsSiriEntitled {
    return [self patchgramHasEntitlement:@"com.apple.developer.siri"];
}

+ (NSString * _Nullable)bundleSeedId {
    NSDictionary *query = [NSDictionary dictionaryWithObjectsAndKeys:
       (__bridge NSString *)kSecClassGenericPassword, (__bridge NSString *)kSecClass,
       @"bundleSeedID", kSecAttrAccount,
       @"", kSecAttrService,
       (id)kCFBooleanTrue, kSecReturnAttributes,
    nil];
    CFDictionaryRef result = nil;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, (CFTypeRef *)&result);
    if (status == errSecItemNotFound) {
        status = SecItemAdd((__bridge CFDictionaryRef)query, (CFTypeRef *)&result);
    }
    if (status != errSecSuccess) {
        return nil;
    }
    NSString *accessGroup = [(__bridge NSDictionary *)result objectForKey:(__bridge NSString *)kSecAttrAccessGroup];
    NSArray *components = [accessGroup componentsSeparatedByString:@"."];
    NSString *bundleSeedID = [[components objectEnumerator] nextObject];
    CFRelease(result);
    return bundleSeedID;
}

+ (NSString * _Nullable)keychainAccessGroupForBaseAppBundleId:(NSString * _Nonnull)baseAppBundleId {
    NSString *bundleSeedId = [self bundleSeedId];
    if (bundleSeedId.length == 0 || baseAppBundleId.length == 0) {
        return nil;
    }
    return [bundleSeedId stringByAppendingFormat:@".%@", baseAppBundleId];
}

+ (NSData * _Nullable)applicationSecretTag:(bool)isCheckKey {
    if (isCheckKey) {
        return [[telegramApplicationSecretKey stringByAppendingString:@"_check"] dataUsingEncoding:NSUTF8StringEncoding];
    } else {
        return [telegramApplicationSecretKey dataUsingEncoding:NSUTF8StringEncoding];
    }
}

+ (LocalPrivateKey * _Nullable)getApplicationSecretKey:(NSString * _Nonnull)baseAppBundleId isCheckKey:(bool)isCheckKey API_AVAILABLE(ios(10)) {
    NSString *bundleSeedId = [self bundleSeedId];
    if (bundleSeedId == nil) {
        return nil;
    }
    
    NSData *applicationTag = [self applicationSecretTag:isCheckKey];
    NSString *accessGroup = [bundleSeedId stringByAppendingFormat:@".%@", baseAppBundleId];
    
    NSDictionary *query = @{
        (id)kSecClass: (id)kSecClassKey,
        (id)kSecAttrApplicationTag: applicationTag,
        (id)kSecAttrKeyType: (id)kSecAttrKeyTypeECSECPrimeRandom,
        (id)kSecAttrAccessGroup: (id)accessGroup,
        (id)kSecReturnRef: @YES
    };
    SecKeyRef privateKey = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, (CFTypeRef *)&privateKey);
    if (status != errSecSuccess) {
        return nil;
    }
    
    SecKeyRef publicKey = SecKeyCopyPublicKey(privateKey);
    if (!publicKey) {
        if (privateKey) {
            CFRelease(privateKey);
        }
        return nil;
    }
    
    LocalPrivateKey *result = [[LocalPrivateKey alloc] initWithPrivateKey:privateKey publicKey:publicKey];
    
    if (publicKey) {
        CFRelease(publicKey);
    }
    if (privateKey) {
        CFRelease(privateKey);
    }
    
    return result;
}

+ (bool)removeApplicationSecretKey:(NSString * _Nonnull)baseAppBundleId isCheckKey:(bool)isCheckKey API_AVAILABLE(ios(10)) {
    NSString *bundleSeedId = [self bundleSeedId];
    if (bundleSeedId == nil) {
        return nil;
    }
    
    NSData *applicationTag = [self applicationSecretTag:isCheckKey];
    NSString *accessGroup = [bundleSeedId stringByAppendingFormat:@".%@", baseAppBundleId];
    
    NSDictionary *query = @{
        (id)kSecClass: (id)kSecClassKey,
        (id)kSecAttrApplicationTag: applicationTag,
        (id)kSecAttrKeyType: (id)kSecAttrKeyTypeECSECPrimeRandom,
        (id)kSecAttrAccessGroup: (id)accessGroup
    };
    OSStatus status = SecItemDelete((__bridge CFDictionaryRef)query);
    if (status != errSecSuccess) {
        return false;
    }
    return true;
}

+ (LocalPrivateKey * _Nullable)addApplicationSecretKey:(NSString * _Nonnull)baseAppBundleId isCheckKey:(bool)isCheckKey API_AVAILABLE(ios(10)) {
    NSString *bundleSeedId = [self bundleSeedId];
    if (bundleSeedId == nil) {
        return nil;
    }
    
    NSData *applicationTag = [self applicationSecretTag:isCheckKey];
    NSString *accessGroup = [bundleSeedId stringByAppendingFormat:@".%@", baseAppBundleId];
    
    SecAccessControlRef access;
    if (isCheckKey) {
        access = SecAccessControlCreateWithFlags(kCFAllocatorDefault, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, kSecAccessControlPrivateKeyUsage, NULL);
    } else {
        access = SecAccessControlCreateWithFlags(kCFAllocatorDefault, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, kSecAccessControlUserPresence | kSecAccessControlPrivateKeyUsage, NULL);
    }
    NSDictionary *attributes = @{
        (id)kSecAttrKeyType: (id)kSecAttrKeyTypeECSECPrimeRandom,
        (id)kSecAttrKeySizeInBits: @256,
        (id)kSecAttrTokenID: (id)kSecAttrTokenIDSecureEnclave,
        (id)kSecPrivateKeyAttrs: @{
            (id)kSecAttrIsPermanent: @YES,
            (id)kSecAttrApplicationTag: applicationTag,
            (id)kSecAttrAccessControl: (__bridge id)access,
            (id)kSecAttrAccessGroup: (id)accessGroup,
        },
    };
    
    CFErrorRef error = NULL;
    SecKeyRef privateKey = SecKeyCreateRandomKey((__bridge CFDictionaryRef)attributes, &error);
    if (!privateKey) {
        if (access) {
            CFRelease(access);
        }
        
        __unused NSError *err = CFBridgingRelease(error);
        return nil;
    }
    
    SecKeyRef publicKey = SecKeyCopyPublicKey(privateKey);
    if (!publicKey) {
        if (privateKey) {
            CFRelease(privateKey);
        }
        if (access) {
            CFRelease(access);
        }
        
        __unused NSError *err = CFBridgingRelease(error);
        return nil;
    }
    
    LocalPrivateKey *result = [[LocalPrivateKey alloc] initWithPrivateKey:privateKey publicKey:publicKey];
    
    if (publicKey) {
        CFRelease(publicKey);
    }
    if (privateKey) {
        CFRelease(privateKey);
    }
    if (access) {
        CFRelease(access);
    }
    
    return result;
}

// The keychain group the sealing key lives in: the app group, which every target that opens the
// shared container is already entitled to (`com.apple.security.application-groups`).
//
// It used to be the app's own group — `<team seed>.<bundle id>`, below — and that is reachable by
// the app alone: an extension's application-identifier ends in `.Share`, `.Widget`, and so on, so
// asking for the app's group answers errSecMissingEntitlement. Every extension therefore reported
// the key as unavailable and gave up, which is what made the share sheet come up blank.
+ (NSString * _Nonnull)patchgramKeychainAccessGroup:(NSString * _Nonnull)baseAppBundleId {
    return [@"group." stringByAppendingString:baseAppBundleId];
}

// A private group is exactly <App ID prefix>.<bundle ID>.
+ (bool)patchgramIsPrivateGroup:(NSString *)group baseAppBundleId:(NSString *)bundleId {
    if (![group isKindOfClass:NSString.class] || bundleId.length == 0) {
        return false;
    }
    NSRange separator = [group rangeOfString:@"."];
    return separator.location != NSNotFound && separator.location != 0
        && [[group substringFromIndex:NSMaxRange(separator)] isEqualToString:bundleId];
}

// Where the key was sealed before it moved to the app group. Read by the main app only, and only
// to re-seal it into the shared group.
+ (NSString * _Nullable)patchgramLegacyKeychainAccessGroup:(NSString * _Nonnull)baseAppBundleId {
    // A re-signed app can have a different default Keychain group. A generic
    // password found by bundleSeedId need not belong to the app's private group.
    NSString *identifier = patchgramProcessEntitlements()[@"application-identifier"];
    if ([self patchgramIsPrivateGroup:identifier baseAppBundleId:baseAppBundleId]) {
        return identifier;
    }
    NSString *bundleSeedId = [self bundleSeedId];
    if (bundleSeedId == nil) {
        return nil;
    }
    return [bundleSeedId stringByAppendingFormat:@".%@", baseAppBundleId];
}

// The enclave key that wraps the database key. Read-only lookup.
//
// `unavailable` separates "this device has never sealed a key" from "a key exists but we cannot
// reach it right now". Only the first may be answered by creating a new one: minting a key while
// the old one is merely unreachable orphans the database it was sealing. The keychain is
// unreachable before the first unlock after a reboot — and the notification extension calls this
// while the screen is locked — so the difference is not theoretical.
+ (LocalPrivateKey * _Nullable)patchgramDatabaseKey:(NSString * _Nullable)accessGroup unavailable:(bool * _Nullable)unavailable API_AVAILABLE(ios(10)) {
    if (unavailable != NULL) {
        *unavailable = false;
    }
    if (accessGroup == nil) {
        if (unavailable != NULL) {
            *unavailable = true;
        }
        return nil;
    }

    NSDictionary *query = @{
        (id)kSecClass: (id)kSecClassKey,
        (id)kSecAttrApplicationTag: [patchgramDatabaseKeyTag dataUsingEncoding:NSUTF8StringEncoding],
        (id)kSecAttrKeyType: (id)kSecAttrKeyTypeECSECPrimeRandom,
        (id)kSecAttrAccessGroup: (id)accessGroup,
        (id)kSecReturnRef: @YES
    };
    SecKeyRef privateKey = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, (CFTypeRef *)&privateKey);
    if (status != errSecSuccess) {
        // errSecItemNotFound is the only answer that means "never sealed". Everything else —
        // interaction not allowed before first unlock, a keychain that is not up yet — means the
        // key is there and we simply cannot use it at this moment. errSecMissingEntitlement is not
        // "later" either: this build is not entitled to the group at all (an install re-signed with a
        // profile that has no app group), so nothing was ever sealed there by it. Counting it as
        // unavailable left such an install unable to create its first key, stuck on the storage
        // error. Minting stays guarded by the account-storage checks of the caller.
        if (status != errSecItemNotFound && status != errSecMissingEntitlement && unavailable != NULL) {
            *unavailable = true;
        }
        return nil;
    }
    SecKeyRef publicKey = SecKeyCopyPublicKey(privateKey);
    if (!publicKey) {
        CFRelease(privateKey);
        if (unavailable != NULL) {
            *unavailable = true;
        }
        return nil;
    }
    LocalPrivateKey *result = [[LocalPrivateKey alloc] initWithPrivateKey:privateKey publicKey:publicKey];
    CFRelease(publicKey);
    CFRelease(privateKey);
    return result;
}

// Creates it. `AfterFirstUnlockThisDeviceOnly` rather than the passcode-gated class the key above
// uses: the private half still never leaves the enclave and never leaves this device, but it stays
// usable while the screen is locked, which is where pushes are decrypted.
+ (LocalPrivateKey * _Nullable)patchgramAddDatabaseKey:(NSString * _Nullable)accessGroup API_AVAILABLE(ios(10)) {
    if (accessGroup == nil) {
        return nil;
    }
    return [self patchgramCreateDatabaseKey:accessGroup];
}

// For an install re-signed with a profile of another app id, which is granted neither named group:
// the Keychain puts the key into the group the signature does grant.
+ (LocalPrivateKey * _Nullable)patchgramAddDatabaseKeyToDefaultGroup API_AVAILABLE(ios(10)) {
    return [self patchgramCreateDatabaseKey:nil];
}

// Every sealing key this signature can reach, whatever its group. Reads only.
+ (NSArray<LocalPrivateKey *> * _Nonnull)patchgramGrantedDatabaseKeys API_AVAILABLE(ios(10)) {
    NSDictionary *query = @{
        (id)kSecClass: (id)kSecClassKey,
        (id)kSecAttrApplicationTag: [patchgramDatabaseKeyTag dataUsingEncoding:NSUTF8StringEncoding],
        (id)kSecAttrKeyType: (id)kSecAttrKeyTypeECSECPrimeRandom,
        (id)kSecMatchLimit: (id)kSecMatchLimitAll,
        (id)kSecReturnRef: @YES
    };
    CFTypeRef found = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)query, &found) != errSecSuccess || found == NULL) {
        return @[];
    }
    NSMutableArray<LocalPrivateKey *> *keys = [[NSMutableArray alloc] init];
    for (id item in (NSArray *)CFBridgingRelease(found)) {
        SecKeyRef privateKey = (__bridge SecKeyRef)item;
        SecKeyRef publicKey = SecKeyCopyPublicKey(privateKey);
        if (publicKey) {
            [keys addObject:[[LocalPrivateKey alloc] initWithPrivateKey:privateKey publicKey:publicKey]];
            CFRelease(publicKey);
        }
    }
    return keys;
}

// nil names no group, which is the Keychain's own choice: the first one the signature grants.
+ (LocalPrivateKey * _Nullable)patchgramCreateDatabaseKey:(NSString * _Nullable)accessGroup API_AVAILABLE(ios(10)) {
#if TARGET_OS_SIMULATOR
    // The simulator has no enclave. Keep the software wrapping key in its Keychain.
    SecAccessControlCreateFlags flags = 0;
#else
    SecAccessControlCreateFlags flags = kSecAccessControlPrivateKeyUsage;
#endif
    SecAccessControlRef access = SecAccessControlCreateWithFlags(kCFAllocatorDefault, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, flags, NULL);
    if (access == NULL) {
        return nil;
    }
    NSMutableDictionary *privateKeyAttributes = [@{
        (id)kSecAttrIsPermanent: @YES,
        (id)kSecAttrApplicationTag: [patchgramDatabaseKeyTag dataUsingEncoding:NSUTF8StringEncoding],
        (id)kSecAttrAccessControl: (__bridge id)access,
    } mutableCopy];
    if (accessGroup != nil) {
        privateKeyAttributes[(id)kSecAttrAccessGroup] = accessGroup;
    }
    NSDictionary *attributes = @{
        (id)kSecAttrKeyType: (id)kSecAttrKeyTypeECSECPrimeRandom,
        (id)kSecAttrKeySizeInBits: @256,
#if !TARGET_OS_SIMULATOR
        (id)kSecAttrTokenID: (id)kSecAttrTokenIDSecureEnclave,
#endif
        (id)kSecPrivateKeyAttrs: privateKeyAttributes,
    };

    CFErrorRef error = NULL;
    SecKeyRef privateKey = SecKeyCreateRandomKey((__bridge CFDictionaryRef)attributes, &error);
    CFRelease(access);
    if (!privateKey) {
        __unused NSError *err = CFBridgingRelease(error);
        return nil;
    }
    SecKeyRef publicKey = SecKeyCopyPublicKey(privateKey);
    if (!publicKey) {
        CFRelease(privateKey);
        return nil;
    }
    LocalPrivateKey *result = [[LocalPrivateKey alloc] initWithPrivateKey:privateKey publicKey:publicKey];
    CFRelease(publicKey);
    CFRelease(privateKey);
    return result;
}
// Reads whatever copy of the database key this device has, and — in the app — leaves every copy an
// older or newer build knows how to open.
//
// The key and salt of every account database on this device. It used to be written here in the
// clear, which made the whole of Telegram's encryption worth exactly as much as the file
// permissions on one 48-byte file: copy it together with the container and the auth keys inside are
// readable forever, since MTProto keys do not rotate. It is now sealed with a Secure Enclave key,
// whose private half is generated inside the chip and cannot be read out of it, so a sealed file is
// worthless anywhere but on this device.
//
// There are two sealed copies, because the key lives in two keychain access groups and a build only
// reaches one of them:
//
//   .tempkeyEncrypted        sealed in the app's own group — what every build up to 35 reads, and
//                            the only file they know about. Kept current so a rollback still opens
//                            the accounts.
//   .tempkeyEncryptedShared  sealed in the app group's keychain group — the only one an extension
//                            can reach, since an extension's application-identifier is not the
//                            app's. Build 36 put this sealing into .tempkeyEncrypted instead, which
//                            is why rolling back from it lost every account: build 35 found its own
//                            key, could not open the file with it, and minted a fresh key over the
//                            only copy that opened the databases.
//
// An install re-signed with a profile of another app id is granted neither group. Its key lives in
// whichever group the signature does grant, and seals .tempkeyEncrypted. With no Keychain at all the
// key stays in .tempkey, as it did before the sealing: refusing to start would lock the user out of
// accounts this very file opens. Such an install is sealed on the first launch that can do it.
//
// Hence: read every combination of key and file, and never mint a new key while a sealed file
// exists that we simply could not open — a wrong key silently resets the account manager, and that
// is not recoverable, while refusing is.
+ (DeviceSpecificEncryptionParameters * _Nullable)deviceSpecificEncryptionParameters:(NSString * _Nonnull)rootPath baseAppBundleId:(NSString * _Nonnull)baseAppBundleId isMainApp:(BOOL)isMainApp {
    NSFileManager *fileManager = [NSFileManager defaultManager];
    if (isMainApp && ![fileManager createDirectoryAtPath:rootPath withIntermediateDirectories:true attributes:nil error:nil]) {
        return nil;
    }
    NSString *plaintextPath = [rootPath stringByAppendingPathComponent:@".tempkey"];
    NSString *legacyPath = [rootPath stringByAppendingPathComponent:@".tempkeyEncrypted"];
    NSString *sharedPath = [rootPath stringByAppendingPathComponent:@".tempkeyEncryptedShared"];

    NSString *sharedGroup = [self patchgramKeychainAccessGroup:baseAppBundleId];
    NSString *legacyGroup = [self patchgramLegacyKeychainAccessGroup:baseAppBundleId];

    LocalPrivateKey *sharedKey = nil;
    LocalPrivateKey *legacyKey = nil;
    bool sharedUnavailable = false;
    bool legacyUnavailable = false;
    if (@available(iOS 10, *)) {
        sharedKey = [self patchgramDatabaseKey:sharedGroup unavailable:&sharedUnavailable];
        // Only the app is entitled to its own group; an extension asking for it gets
        // errSecMissingEntitlement, which is exactly the "cannot use the key" answer.
        if (isMainApp) {
            legacyKey = [self patchgramDatabaseKey:legacyGroup unavailable:&legacyUnavailable];
        }
    }

    bool sealedFileExists = [fileManager fileExistsAtPath:sharedPath] || [fileManager fileExistsAtPath:legacyPath];

    NSData *resultData = nil;
    if (@available(iOS 10, *)) {
        // In likelihood order: what this build writes, what build 36 wrote, what builds up to 35
        // wrote. The last pairing is only paranoia, and costs one failed decrypt.
        resultData = [self patchgramUnsealDatabaseKey:sharedKey path:sharedPath];
        if (resultData == nil) {
            resultData = [self patchgramUnsealDatabaseKey:sharedKey path:legacyPath];
        }
        if (resultData == nil) {
            resultData = [self patchgramUnsealDatabaseKey:legacyKey path:legacyPath];
        }
        if (resultData == nil) {
            resultData = [self patchgramUnsealDatabaseKey:legacyKey path:sharedPath];
        }
    }

    // A team transfer may retain explicit access to the prior private group.
    // Only try signed groups for this exact bundle, and only against existing
    // authenticated wrappers. Never create a key in a previous team's group.
    if (isMainApp && sealedFileExists && resultData == nil) {
        NSArray *groups = patchgramProcessEntitlements()[@"keychain-access-groups"];
        if ([groups isKindOfClass:NSArray.class]) {
            for (NSString *group in groups) {
                if (![self patchgramIsPrivateGroup:group baseAppBundleId:baseAppBundleId] || [group isEqual:legacyGroup] || [group isEqual:sharedGroup]) {
                    continue;
                }
                LocalPrivateKey *previous = [self patchgramDatabaseKey:group unavailable:NULL];
                resultData = [self patchgramUnsealDatabaseKey:previous path:legacyPath] ?: [self patchgramUnsealDatabaseKey:previous path:sharedPath];
                if (resultData != nil) {
                    break;
                }
            }
        }
    }

    if (@available(iOS 10, *)) {
        // Re-signed with another app id: the key is in a group named after neither bundle. Opening
        // the file authenticates it, so any reachable key with our tag may be tried.
        if (isMainApp && sealedFileExists && resultData == nil) {
            for (LocalPrivateKey *granted in [self patchgramGrantedDatabaseKeys]) {
                resultData = [self patchgramUnsealDatabaseKey:granted path:legacyPath] ?: [self patchgramUnsealDatabaseKey:granted path:sharedPath];
                if (resultData != nil) {
                    break;
                }
            }
        }
    }

    if (resultData == nil && sealedFileExists) {
        // An old plaintext key may belong to a different generation. It must not replace encrypted
        // keys just because they are temporarily inaccessible.
        return nil;
    }

    if (resultData == nil && isMainApp) {
        // From before the sealing, or from a device where the enclave was never usable.
        NSData *plaintextData = [NSData dataWithContentsOfFile:plaintextPath];
        if (plaintextData != nil && plaintextData.length == 32 + 16) {
            resultData = plaintextData;
        } else if (isMainApp && plaintextData != nil && plaintextData.length == 32) {
            // A key from before the salt was added to the file.
            NSMutableData *upgraded = [[NSMutableData alloc] initWithLength:32 + 16];
            int result = SecRandomCopyBytes(kSecRandomDefault, upgraded.length, [upgraded mutableBytes]);
            if (result != errSecSuccess) { return nil; }
            [plaintextData getBytes:upgraded.mutableBytes length:32];
            resultData = upgraded;
        }
    }

    if (resultData == nil) {
        // An extension never mints the key: the app owns it, and a key written here would be one
        // the databases were not encrypted with. The caller shows an "open the app first" state.
        if (!isMainApp) {
            return nil;
        }
        // Never infer a fresh installation from missing keychain entries. A restored container or
        // a changed signing group can have all the accounts and none of the accessible enclave keys.
        // Preserve that container for recovery instead of minting a key over the old session data.
        NSError *directoryError = nil;
        NSArray<NSString *> *rootContents = [fileManager contentsOfDirectoryAtPath:rootPath error:&directoryError];
        bool hasAccountStorage = false;
        for (NSString *name in rootContents) {
            if ([name hasPrefix:@"account-"] || [name isEqualToString:@"accounts-metadata"]) {
                hasAccountStorage = true;
                break;
            }
        }
        if (sealedFileExists || sharedUnavailable || legacyUnavailable || hasAccountStorage || directoryError != nil || [fileManager fileExistsAtPath:plaintextPath]) {
            return nil;
        }

        NSMutableData *randomData = [[NSMutableData alloc] initWithLength:32 + 16];
        int result = SecRandomCopyBytes(kSecRandomDefault, randomData.length, [randomData mutableBytes]);
        if (result != errSecSuccess) { return nil; }
        resultData = randomData;
    }

    // Sealing is the app's job as well: an extension hands back what it read and touches nothing.
    if (isMainApp) {
        if (@available(iOS 10, *)) {
            if (sharedKey == nil && !sharedUnavailable) {
                [self patchgramAddDatabaseKey:sharedGroup];
            }
            if (legacyKey == nil && !legacyUnavailable) {
                [self patchgramAddDatabaseKey:legacyGroup];
            }
            // A re-signed app may have only its private Keychain group. Verify a persisted
            // wrapper with a fresh Keychain lookup before retiring the legacy plaintext key.
            sharedKey = [self patchgramDatabaseKey:sharedGroup unavailable:NULL];
            legacyKey = [self patchgramDatabaseKey:legacyGroup unavailable:NULL];
            bool sealedShared = [self patchgramSealDatabaseKey:resultData key:sharedKey path:sharedPath];
            bool sealedLegacy = [self patchgramSealDatabaseKey:resultData key:legacyKey path:legacyPath];
            bool sealed = sealedShared || sealedLegacy || [self patchgramSealWithGrantedDatabaseKey:resultData path:legacyPath];
            // Create a key only when the Keychain answered: one that is out of reach may hold ours.
            if (!sealed && !sharedUnavailable && !legacyUnavailable && [self patchgramAddDatabaseKeyToDefaultGroup] != nil) {
                sealed = [self patchgramSealWithGrantedDatabaseKey:resultData path:legacyPath];
            }
            if (!sealed) {
                // Nothing can seal it here. Keep the key readable; rewriting it only when it is new
                // (a fresh install, or a salt just added) so a good file is never touched. A key that
                // came out of a sealed file stays there and is never written in the clear.
                if (!sealedFileExists && ![[NSData dataWithContentsOfFile:plaintextPath] isEqualToData:resultData]
                    && (![resultData writeToFile:plaintextPath options:NSDataWritingAtomic error:nil] || ![[NSData dataWithContentsOfFile:plaintextPath] isEqualToData:resultData])) {
                    return nil;
                }
            } else if ([fileManager fileExistsAtPath:plaintextPath] && ![fileManager removeItemAtPath:plaintextPath error:nil]) {
                return nil;
            }
        } else {
            return nil;
        }
    }

    NSData *key = [resultData subdataWithRange:NSMakeRange(0, 32)];
    NSData *salt = [resultData subdataWithRange:NSMakeRange(32, 16)];
    return [[DeviceSpecificEncryptionParameters alloc] initWithKey:key salt:salt];
}

// Seals with a key read back from the Keychain, never with one that was only just created: what
// matters is that the next launch finds it.
+ (bool)patchgramSealWithGrantedDatabaseKey:(NSData * _Nonnull)data path:(NSString * _Nonnull)path API_AVAILABLE(ios(10)) {
    NSArray<LocalPrivateKey *> *keys = [self patchgramGrantedDatabaseKeys];
    for (LocalPrivateKey *key in keys) {
        if ([[self patchgramUnsealDatabaseKey:key path:path] isEqualToData:data]) {
            return true;
        }
    }
    for (LocalPrivateKey *key in keys) {
        if ([self patchgramSealDatabaseKey:data key:key path:path]) {
            return true;
        }
    }
    return false;
}

// nil for anything that is not a key we can use: no key, no file, a file sealed with another key.
+ (NSData * _Nullable)patchgramUnsealDatabaseKey:(LocalPrivateKey * _Nullable)key path:(NSString * _Nonnull)path API_AVAILABLE(ios(10)) {
    if (key == nil) {
        return nil;
    }
    NSData *encryptedData = [NSData dataWithContentsOfFile:path];
    if (encryptedData == nil) {
        return nil;
    }
    bool cancelled = false;
    NSData *decryptedData = [key decrypt:encryptedData cancelled:&cancelled];
    if (decryptedData != nil && decryptedData.length == 32 + 16) {
        return decryptedData;
    }
    return nil;
}

// Read back before trusting it: an enclave that seals but cannot open leaves no way back into the
// accounts, and this file may be the only copy of the key by the time anything reads it.
+ (bool)patchgramSealDatabaseKey:(NSData * _Nonnull)data key:(LocalPrivateKey * _Nullable)key path:(NSString * _Nonnull)path API_AVAILABLE(ios(10)) {
    if (key == nil) {
        return false;
    }
    if ([[self patchgramUnsealDatabaseKey:key path:path] isEqualToData:data]) {
        return true;
    }
    NSData *encryptedData = [key encrypt:data];
    if (encryptedData == nil) {
        return false;
    }
    bool cancelled = false;
    NSData *verifyData = [key decrypt:encryptedData cancelled:&cancelled];
    if (verifyData == nil || ![verifyData isEqualToData:data]) {
        return false;
    }
    return [encryptedData writeToFile:path options:NSDataWritingAtomic error:nil]
        && [[self patchgramUnsealDatabaseKey:key path:path] isEqualToData:data];
}

+ (dispatch_queue_t)encryptionQueue {
    static dispatch_queue_t instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = dispatch_queue_create("encryptionQueue", 0);
    });
    return instance;
}

+ (void)getHardwareEncryptionAvailableWithBaseAppBundleId:(NSString * _Nonnull)baseAppBundleId completion:(void (^)(NSData * _Nullable))completion {
    dispatch_async([self encryptionQueue], ^{
        LocalPrivateKey *checkKey = [self getApplicationSecretKey:baseAppBundleId isCheckKey:true];
        if (checkKey != nil) {
            NSData *sampleData = [checkKey encrypt:[NSData data]];
            if (sampleData == nil) {
                [self removeApplicationSecretKey:baseAppBundleId isCheckKey:false];
                [self removeApplicationSecretKey:baseAppBundleId isCheckKey:true];
            } else {
                NSData *decryptedData = [checkKey decrypt:sampleData cancelled: nil];
                if (decryptedData == nil) {
                    [self removeApplicationSecretKey:baseAppBundleId isCheckKey:false];
                    [self removeApplicationSecretKey:baseAppBundleId isCheckKey:true];
                }
            }
        } else {
            [self removeApplicationSecretKey:baseAppBundleId isCheckKey:false];
            [self removeApplicationSecretKey:baseAppBundleId isCheckKey:true];
        }
        
        LocalPrivateKey *privateKey = [self getApplicationSecretKey:baseAppBundleId isCheckKey:false];
        if (privateKey == nil) {
            [self removeApplicationSecretKey:baseAppBundleId isCheckKey:false];
            [self removeApplicationSecretKey:baseAppBundleId isCheckKey:true];
            privateKey = [self addApplicationSecretKey:baseAppBundleId isCheckKey:false];
            privateKey = [self addApplicationSecretKey:baseAppBundleId isCheckKey:true];
        }
        completion([privateKey getPublicKey]);
    });
}

+ (void)encryptApplicationSecret:(NSData * _Nonnull)secret baseAppBundleId:(NSString * _Nonnull)baseAppBundleId completion:(void (^)(NSData * _Nullable, NSData * _Nullable))completion {
    dispatch_async([self encryptionQueue], ^{
        LocalPrivateKey *privateKey = [self getApplicationSecretKey:baseAppBundleId isCheckKey:false];
        if (privateKey == nil) {
            [self removeApplicationSecretKey:baseAppBundleId isCheckKey:false];
            [self removeApplicationSecretKey:baseAppBundleId isCheckKey:true];
            privateKey = [self addApplicationSecretKey:baseAppBundleId isCheckKey:false];
            privateKey = [self addApplicationSecretKey:baseAppBundleId isCheckKey:true];
        }
        if (privateKey == nil) {
            completion(nil, nil);
            return;
        }
        NSData *result = [privateKey encrypt:secret];
        completion(result, [privateKey getPublicKey]);
    });
}

+ (void)decryptApplicationSecret:(NSData * _Nonnull)secret publicKey:(NSData * _Nonnull)publicKey baseAppBundleId:(NSString * _Nonnull)baseAppBundleId completion:(void (^)(NSData * _Nullable, bool))completion {
    dispatch_async([self encryptionQueue], ^{
        LocalPrivateKey *privateKey = [self getApplicationSecretKey:baseAppBundleId isCheckKey:false];
        if (privateKey == nil) {
            completion(nil, false);
            return;
        }
        if (privateKey == nil) {
            completion(nil, false);
            return;
        }
        NSData *currentPublicKey = [privateKey getPublicKey];
        if (currentPublicKey == nil) {
            completion(nil, false);
            return;
        }
        if (![publicKey isEqualToData:currentPublicKey]) {
            completion(nil, false);
            return;
        }
        bool cancelled = false;
        NSData *result = [privateKey decrypt:secret cancelled:&cancelled];
        completion(result, cancelled);
    });
}

@end
