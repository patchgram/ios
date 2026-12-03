#import <Foundation/Foundation.h>

@interface DeviceSpecificEncryptionParameters : NSObject

@property (nonatomic, strong) NSData * _Nonnull key;
@property (nonatomic, strong) NSData * _Nonnull salt;

@end

@interface BuildConfig : NSObject

- (instancetype _Nonnull)initWithBaseAppBundleId:(NSString * _Nonnull)baseAppBundleId;

@property (nonatomic, readonly) int32_t apiId;
@property (nonatomic, strong, readonly) NSString * _Nonnull apiHash;
@property (nonatomic, readonly) bool isInternalBuild;
@property (nonatomic, readonly) bool isAppStoreBuild;
@property (nonatomic, readonly) int64_t appStoreId;
@property (nonatomic, strong, readonly) NSString * _Nonnull appSpecificUrlScheme;
@property (nonatomic, readonly) bool isICloudEnabled;
@property (nonatomic, readonly) bool isSiriEnabled;

/// Whether this process is signed with `entitlement`, read from its own code signature — the blob
/// the kernel hands out, which is what every framework that gates on an entitlement consults. A
/// provisioning profile says what the signature may carry, not what it does; after a re-sign the
/// two differ. Patchgram: a build re-signed with a free account's profile carries neither Siri,
/// nor app groups, nor push.
+ (bool)patchgramHasEntitlement:(NSString * _Nonnull)entitlement;

/// `com.apple.developer.siri` in this process's signature. SiriKit raises an Objective-C exception
/// — which Swift cannot catch — on any call a process without it makes, so every SiriKit entry
/// point checks this first. `isSiriEnabled` folds it in.
+ (bool)patchgramIsSiriEntitled;

+ (NSString * _Nullable)keychainAccessGroupForBaseAppBundleId:(NSString * _Nonnull)baseAppBundleId NS_SWIFT_NAME(keychainAccessGroup(baseAppBundleId:));

/// nil means a sealed database key exists but the keychain cannot be reached right now — before
/// the first unlock after a reboot, which is when the notification extension runs. The caller must
/// stop rather than carry on with some other key: the databases are encrypted with the sealed one,
/// and a process that opens them with anything else either rebuilds them empty or traps.
// `isMainApp` NO for every extension: only the app may mint or seal the key, and an extension that
// cannot read the sealed one gets nil rather than a key of its own.
+ (DeviceSpecificEncryptionParameters * _Nullable)deviceSpecificEncryptionParameters:(NSString * _Nonnull)rootPath baseAppBundleId:(NSString * _Nonnull)baseAppBundleId isMainApp:(BOOL)isMainApp;
- (NSData * _Nullable)bundleDataWithAppToken:(NSData * _Nullable)appToken tokenType:(NSString * _Nullable)tokenType tokenEnvironment:(NSString * _Nullable)tokenEnvironment signatureDict:(NSDictionary * _Nullable)signatureDict;

+ (void)getHardwareEncryptionAvailableWithBaseAppBundleId:(NSString * _Nonnull)baseAppBundleId completion:(void (^ _Nonnull)(NSData * _Nullable))completion;
+ (void)encryptApplicationSecret:(NSData * _Nonnull)secret baseAppBundleId:(NSString * _Nonnull)baseAppBundleId completion:(void (^ _Nonnull)(NSData * _Nullable, NSData * _Nullable))completion;
+ (void)decryptApplicationSecret:(NSData * _Nonnull)secret publicKey:(NSData * _Nonnull)publicKey baseAppBundleId:(NSString * _Nonnull)baseAppBundleId completion:(void (^ _Nonnull)(NSData * _Nullable, bool))completion;

@end
