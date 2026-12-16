#import <XCTest/XCTest.h>

#import <MtProtoKit/MTApiEnvironment.h>

@interface MTApiEnvironmentDeviceNameTests : XCTestCase
@end

@implementation MTApiEnvironmentDeviceNameTests

- (MTApiEnvironment *)makeEnvironment {
    MTApiEnvironment *environment = [[MTApiEnvironment alloc] initWithDeviceModelName:nil];
    environment.apiId = 7;
    environment.layer = @(42);
    environment.langPack = @"ios";
    environment.disableUpdates = true;
    environment.accessHostOverride = @"host";
    environment = [environment withUpdatedLangPackCode:@"ru"];
    environment = [environment withUpdatedSystemCode:[@"code" dataUsingEncoding:NSUTF8StringEncoding]];
    return environment;
}

/// A changed hash is what makes both engines send `initConnection` again.
- (void)testNewNameChangesOnlyTheNameAndTheHash {
    MTApiEnvironment *environment = [self makeEnvironment];
    MTApiEnvironment *renamed = [environment withUpdatedDeviceModelName:@"My phone"];

    XCTAssertEqualObjects(renamed.deviceModel, @"My phone");
    XCTAssertNotEqualObjects(renamed.apiInitializationHash, environment.apiInitializationHash);
    XCTAssertEqual(renamed.apiId, environment.apiId);
    XCTAssertEqualObjects(renamed.layer, environment.layer);
    XCTAssertEqualObjects(renamed.langPack, environment.langPack);
    XCTAssertEqualObjects(renamed.langPackCode, @"ru");
    XCTAssertEqualObjects(renamed.systemCode, environment.systemCode);
    XCTAssertEqualObjects(renamed.accessHostOverride, @"host");
    XCTAssertTrue(renamed.disableUpdates);
}

/// The proxy, the language and the app data are updated later, each on a copy.
- (void)testNameSurvivesLaterUpdates {
    MTApiEnvironment *renamed = [[self makeEnvironment] withUpdatedDeviceModelName:@"My phone"];

    XCTAssertEqualObjects([renamed withUpdatedLangPackCode:@"en"].deviceModel, @"My phone");
    XCTAssertEqualObjects([renamed withUpdatedSocksProxySettings:nil].deviceModel, @"My phone");
    XCTAssertEqualObjects([renamed withUpdatedNetworkSettings:nil].deviceModel, @"My phone");
    XCTAssertEqualObjects([renamed withUpdatedSystemCode:nil].deviceModel, @"My phone");
    XCTAssertEqualObjects(((MTApiEnvironment *)[renamed copy]).deviceModel, @"My phone");
}

- (void)testNilRestoresTheDevicesOwnName {
    MTApiEnvironment *environment = [self makeEnvironment];
    MTApiEnvironment *restored = [[environment withUpdatedDeviceModelName:@"My phone"] withUpdatedDeviceModelName:nil];

    XCTAssertEqualObjects(restored.deviceModel, environment.deviceModel);
    XCTAssertEqualObjects(restored.apiInitializationHash, environment.apiInitializationHash);
}

@end
