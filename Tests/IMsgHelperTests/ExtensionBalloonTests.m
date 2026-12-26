#import <Foundation/Foundation.h>

static Class extensionBalloonClass(NSString *name) {
    NSDictionary *classes = @{
        @"IMChatHistoryController": @"BalloonHistory", @"IMMessagePartChatItem": @"BalloonPart"
    };
    if (classes[name]) return NSClassFromString(classes[name]);
    if ([name hasPrefix:@"IM"] || [name hasPrefix:@"IDS"]) return Nil;
    return NSClassFromString(name);
}
#define NSClassFromString extensionBalloonClass
#import "../../Sources/IMsgHelper/IMsgInjected.m"
#undef NSClassFromString

static NSUInteger failures;
static id currentMessage;

@interface BalloonItem : NSObject
@property BOOL isFromMe;
@property NSString *balloonBundleID;
@property NSArray *parts;
@end
@implementation BalloonItem
- (NSArray *)_newChatItems { return self.parts; }
@end

@interface BalloonPart : NSObject
@property NSInteger index;
@property id messageItem;
@end
@implementation BalloonPart
- (id)message { return self.messageItem; }
@end

@interface BalloonParent : NSObject
@property id backing;
@end
@implementation BalloonParent
- (id)_imMessageItem { return self.backing; }
@end

@interface BalloonHistory : NSObject
@end
@implementation BalloonHistory
+ (id)sharedInstance { return [self new]; }
- (void)loadMessageWithGUID:(NSString *)guid completionBlock:(void (^)(id))completion {
    completion(currentMessage);
}
@end

@interface BalloonChat : NSObject
@property BOOL stored;
@end
@implementation BalloonChat
- (BOOL)hasStoredMessageWithGUID:(NSString *)guid { return self.stored; }
@end

static void check(BOOL ok, NSString *message) {
    if (ok) {
        printf("OK: %s\n", message.UTF8String);
    } else {
        fprintf(stderr, "FAIL: %s\n", message.UTF8String);
        failures++;
    }
}

static NSString *const kPrefix = @"com.apple.messages.MSMessageExtensionBalloonPlugin:";
static NSString *const kTeamBalloon =
    @"com.apple.messages.MSMessageExtensionBalloonPlugin:ABCDE12345:com.example.app.messages";

static NSDictionary *unarchive(NSData *data) {
    NSKeyedUnarchiver *u = [[NSKeyedUnarchiver alloc] initForReadingFromData:data error:nil];
    u.requiresSecureCoding = NO;
    id root = [u decodeObjectForKey:NSKeyedArchiveRootObjectKey];
    return [root isKindOfClass:[NSDictionary class]] ? root : nil;
}

static void testBalloonIDs(void) {
    check(isThirdPartyExtensionBalloonID(kTeamBalloon), @"third-party balloon id accepted");
    NSDictionary<NSString *, NSString *> *refused = @{
        @"Apple system team": [kPrefix stringByAppendingString:@"0000000000:com.apple.messages.Polls"],
        @"com.apple bundle": [kPrefix stringByAppendingString:@"ABCDE12345:com.apple.Passbook.ext"],
        @"com.apple bundle, mixed case": [kPrefix stringByAppendingString:@"ABCDE12345:Com.Apple.x"],
        @"no bundle": [kPrefix stringByAppendingString:@"ABCDE12345"],
        @"empty bundle": [kPrefix stringByAppendingString:@"ABCDE12345:"],
        @"empty team": [kPrefix stringByAppendingString:@":com.example.app"],
        @"extra colon": [kPrefix stringByAppendingString:@"ABCDE12345:com.example:app"],
        @"not an extension balloon": @"com.apple.messages.URLBalloonProvider",
    };
    for (NSString *name in refused) {
        check(!isThirdPartyExtensionBalloonID(refused[name]),
              [NSString stringWithFormat:@"refused: %@", name]);
    }
}

static void testEnvelope(void) {
    NSURL *url = [NSURL URLWithString:@"data:;base64,eyJ2IjoxfQ=="];
    NSUUID *session = [NSUUID UUID];
    NSDictionary *env = unarchive(archiveExtensionBalloonEnvelope(
        url, session, @"Example", @"Approve?", nil, @"2 flights", nil, NULL));
    NSSet *expected = [NSSet setWithArray:@[@"URL", @"sessionIdentifier", @"an", @"userInfo",
                                            @"ldtext", @"layoutClass", @"liveLayoutInfo"]];
    check([[NSSet setWithArray:env.allKeys] isEqualToSet:expected], @"envelope keys");
    check([env[@"URL"] isEqual:url], @"URL round-trips");
    check([env[@"sessionIdentifier"] isEqual:session], @"session round-trips");
    check([env[@"ldtext"] isEqualToString:@"Approve?"], @"ldtext is the summary");
    check([env[@"userInfo"][@"caption"] isEqualToString:@"Approve?"], @"caption defaults to summary");
    check([env[@"userInfo"][@"subcaption"] isEqualToString:@"2 flights"], @"subcaption kept");
    check([env[@"userInfo"] count] == 6, @"six template keys");
    NSDictionary *live = unarchive(env[@"liveLayoutInfo"]);
    check([live[@"layoutClass"] isEqualToString:@"MSMessageLiveLayout"], @"live layout info");

    NSDictionary *plain = unarchive(archiveExtensionBalloonEnvelope(
        url, session, @"Example", @"Approve?", @"Ready", nil, nil, NULL));
    check([plain[@"userInfo"][@"caption"] isEqualToString:@"Ready"], @"explicit caption kept");
    NSDictionary *expectedUserInfo = @{
        @"caption": @"Ready",
        @"subcaption": @"",
        @"secondary-subcaption": @"",
        @"tertiary-subcaption": @"",
        @"image-title": @"",
        @"image-subtitle": @"",
    };
    check([plain[@"userInfo"] isEqual:expectedUserInfo], @"unused template entries are present and empty");
}

static NSData *iconImage(NSBitmapImageFileType type, NSInteger width, NSInteger height) {
    NSBitmapImageRep *rep =
        [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                pixelsWide:width
                                                pixelsHigh:height
                                             bitsPerSample:8
                                           samplesPerPixel:3
                                                  hasAlpha:NO
                                                  isPlanar:NO
                                            colorSpaceName:NSDeviceRGBColorSpace
                                               bytesPerRow:0
                                              bitsPerPixel:0];
    memset(rep.bitmapData, 0x80, (size_t)(rep.bytesPerRow * height));
    return [rep representationUsingType:type properties:@{}];
}

static NSString *encodedIcon(NSData *data, NSUInteger length) {
    NSMutableData *padded = [data mutableCopy];
    if (length) padded.length = length;
    return [padded base64EncodedStringWithOptions:0];
}

static NSSet<NSString *> *archivedClassNames(NSData *archive) {
    NSDictionary *plist = [NSPropertyListSerialization propertyListWithData:archive
                                                                    options:0
                                                                     format:NULL
                                                                      error:NULL];
    NSMutableSet *names = [NSMutableSet set];
    for (id object in plist[@"$objects"]) {
        if ([object isKindOfClass:[NSDictionary class]] && object[@"$classname"]) {
            [names addObject:object[@"$classname"]];
        }
    }
    return names;
}

static void testEnvelopeAppIcon(void) {
    NSURL *url = [NSURL URLWithString:@"data:;base64,eyJ2IjoxfQ=="];
    NSUUID *session = [NSUUID UUID];
    NSData *icon = extensionBalloonAppIcon(encodedIcon(iconImage(NSBitmapImageFileTypeJPEG, 60, 60), 0));
    NSData *plainArchive = archiveExtensionBalloonEnvelope(
        url, session, @"Example", @"Approve?", nil, nil, nil, NULL);
    NSData *iconArchive = archiveExtensionBalloonEnvelope(
        url, session, @"Example", @"Approve?", nil, nil, icon, NULL);
    NSDictionary *plain = unarchive(plainArchive);
    NSMutableDictionary *rest = [unarchive(iconArchive) mutableCopy];

    check(icon.length && [rest[@"ai"] isEqualToData:icon], @"app icon bytes are archived under ai");
    check(plain && !plain[@"ai"], @"no ai key without an app icon");
    [rest removeObjectForKey:@"ai"];
    check([rest isEqualToDictionary:plain], @"app icon changes nothing else in the envelope");
    check([archivedClassNames(iconArchive) isEqualToSet:archivedClassNames(plainArchive)],
          @"app icon keeps the archived container classes");
}

static void testAppIconValidation(void) {
    NSData *jpeg = iconImage(NSBitmapImageFileTypeJPEG, 60, 60);
    NSData *png = iconImage(NSBitmapImageFileTypePNG, 60, 60);
    check([extensionBalloonAppIcon(encodedIcon(jpeg, 0)) isEqualToData:jpeg], @"JPEG icon accepted");
    check([extensionBalloonAppIcon(encodedIcon(png, 0)) isEqualToData:png], @"PNG icon accepted");
    check(extensionBalloonAppIcon(encodedIcon(jpeg, 16 * 1024)) != nil, @"16 KB icon accepted");
    check(extensionBalloonAppIcon(encodedIcon(iconImage(NSBitmapImageFileTypePNG, 1024, 1), 0)) != nil,
          @"1024-pixel icon accepted");
    NSDictionary<NSString *, id> *refused = @{
        @"over 16 KB": encodedIcon(jpeg, 16 * 1024 + 1),
        @"too wide": encodedIcon(iconImage(NSBitmapImageFileTypePNG, 1025, 1), 0),
        @"too tall": encodedIcon(iconImage(NSBitmapImageFileTypePNG, 1, 1025), 0),
        @"TIFF": encodedIcon(iconImage(NSBitmapImageFileTypeTIFF, 8, 8), 0),
        @"text": encodedIcon([@"not an image" dataUsingEncoding:NSUTF8StringEncoding], 0),
        @"invalid base64": @"***",
        @"empty": @"",
        @"not a string": @1,
        @"null": [NSNull null],
    };
    for (NSString *name in refused) {
        check(!extensionBalloonAppIcon(refused[name]),
              [NSString stringWithFormat:@"icon refused: %@", name]);
    }
}

static void expectError(NSDictionary *params, NSString *error, NSString *name) {
    NSDictionary *response = handleSendBalloon(1, params);
    BOOL ok = [response[@"success"] isEqual:@NO] && [response[@"error"] isEqualToString:error]
        && [response[@"delivery_disposition"] isEqualToString:@"not_started"];
    check(ok, ok ? name : [NSString stringWithFormat:@"%@ (got %@)", name, response[@"error"]]);
}

static void testRefusals(void) {
    NSDictionary *base = @{
        @"chatGuid": @"iMessage;-;example",
        @"balloonBundleID": kTeamBalloon,
        @"url": @"data:;base64,e30=",
        @"appName": @"Example",
        @"summary": @"Hi",
    };
    NSDictionary *(^with)(NSDictionary *) = ^NSDictionary *(NSDictionary *changes) {
        NSMutableDictionary *p = [base mutableCopy];
        [p addEntriesFromDictionary:changes];
        return p;
    };
    expectError(base, @"Balloon IMMessage initializer unavailable on this macOS",
                @"control: a valid request passes every refusal");
    expectError(with(@{@"balloonBundleID": [kPrefix stringByAppendingString:
                           @"0000000000:com.apple.messages.Polls"]}),
                @"balloonBundleID must be a third-party extension id", @"Polls balloon id refused");
    expectError(with(@{@"summary": @"  "}), @"Missing summary", @"blank summary refused");
    expectError(with(@{@"appName": @""}), @"Missing appName", @"empty app name refused");
    expectError(with(@{@"sessionIdentifier": @"nope"}), @"sessionIdentifier must be a UUID",
                @"non-UUID session refused");
    expectError(with(@{@"url": @"data:,{\"v\": 1}"}), @"Missing or invalid url",
                @"URL with invalid characters refused, not re-encoded");
    expectError(with(@{@"chatGuid": @" "}), @"Missing chatGuid", @"blank chat refused");
    expectError(with(@{@"url": @""}), @"Missing or invalid url", @"empty url refused");
    expectError(with(@{@"appIcon": encodedIcon(iconImage(NSBitmapImageFileTypeJPEG, 60, 60), 0)}),
                @"Balloon IMMessage initializer unavailable on this macOS",
                @"control: a valid app icon passes every refusal");
    expectError(with(@{@"appIcon": @"bm90IGFuIGltYWdl"}),
                @"appIcon must be a small JPEG or PNG image", @"non-image app icon refused");
    expectError(with(@{@"appIcon": [NSNull null]}),
                @"appIcon must be a small JPEG or PNG image", @"null app icon refused, not dropped");
}

static void testReplaceTarget(void) {
    BalloonItem *item = [BalloonItem new];
    BalloonPart *part = [BalloonPart new];
    part.messageItem = item;
    item.parts = @[part];
    BalloonParent *parent = [BalloonParent new];
    parent.backing = item;
    currentMessage = parent;
    BalloonChat *chat = [BalloonChat new];
    NSString *(^targetError)(void) = ^NSString *(void) {
        return extensionBalloonReplaceTargetError((IMChat *)chat, @"orig", kTeamBalloon);
    };

    chat.stored = YES;
    item.isFromMe = YES;
    item.balloonBundleID = kTeamBalloon;
    check(targetError() == nil, @"own balloon from the same extension can be replaced");

    chat.stored = NO;
    check([targetError() isEqualToString:@"replaceMessageGuid is not in this chat: orig"],
          @"balloon from another chat refused");
    chat.stored = YES;

    item.isFromMe = NO;
    check([targetError() isEqualToString:@"replaceMessageGuid must be a message you sent"],
          @"received balloon refused");
    item.isFromMe = YES;

    item.balloonBundleID = [kPrefix stringByAppendingString:@"ABCDE12345:com.example.other"];
    check([targetError() isEqualToString:@"replaceMessageGuid is not a balloon from this extension"],
          @"balloon from another extension refused");
    item.balloonBundleID = nil;
    check([targetError() isEqualToString:@"replaceMessageGuid is not a balloon from this extension"],
          @"plain message refused");

    BalloonPart *unknown = [BalloonPart new];
    unknown.messageItem = [NSObject new];
    currentMessage = unknown;
    check([targetError() isEqualToString:@"replaceMessageGuid must be a message you sent"],
          @"unknown sender fails closed");
}

int main(void) {
    @autoreleasepool {
        testBalloonIDs();
        testEnvelope();
        testEnvelopeAppIcon();
        testAppIconValidation();
        testRefusals();
        testReplaceTarget();
    }
    if (failures) {
        fprintf(stderr, "%lu failure(s)\n", (unsigned long)failures);
        return 1;
    }
    return 0;
}
