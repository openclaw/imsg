#import <Foundation/Foundation.h>

// No IMCore in the test process, so a request that passes validation stops at
// the initializer check. Each refusal below asserts its own error, and the
// control asserts that a valid request gets past every refusal. The replace
// target check runs against stand-ins for the history controller and items.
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

// Keys Messages stores when an extension sends with MSConversation sendMessage:.
static void testEnvelope(void) {
    NSURL *url = [NSURL URLWithString:@"data:;base64,eyJ2IjoxfQ=="];
    NSUUID *session = [NSUUID UUID];
    NSDictionary *env = unarchive(archiveExtensionBalloonEnvelope(
        url, session, @"Example", @"Approve?", nil, @"2 flights", NULL));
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
        url, session, @"Example", @"Approve?", @"Ready", nil, NULL));
    check([plain[@"userInfo"][@"caption"] isEqualToString:@"Ready"], @"explicit caption kept");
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
        testRefusals();
        testReplaceTarget();
    }
    if (failures) {
        fprintf(stderr, "%lu failure(s)\n", (unsigned long)failures);
        return 1;
    }
    return 0;
}
