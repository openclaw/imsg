#import <Foundation/Foundation.h>

static BOOL ignoreScheduleState;
static BOOL ignoreBodyData;
static BOOL loseWrappedBody;
static NSString *fixtureService;

static Class sendLaterClass(NSString *name) {
    if ([name isEqualToString:@"IMChatRegistry"] && fixtureService) return NSClassFromString(@"SendLaterRegistry");
    if ([name isEqualToString:@"IMMessageItem"]) return NSClassFromString(@"SendLaterItem");
    if ([name isEqualToString:@"IMMessage"]) return NSClassFromString(@"SendLaterMessage");
    if ([name hasPrefix:@"IM"] || [name hasPrefix:@"IDS"]) return Nil;
    return NSClassFromString(name);
}
#define NSClassFromString sendLaterClass
#import "../../Sources/IMsgHelper/IMsgInjected.m"
#undef NSClassFromString

static NSUInteger failures;

static void check(BOOL ok, NSString *message) {
    if (ok) {
        printf("OK: %s\n", message.UTF8String);
    } else {
        fprintf(stderr, "FAIL: %s\n", message.UTF8String);
        failures++;
    }
}

// Model item-first construction and the persistent payload read by imagent.
@interface SendLaterItem : NSObject
@property NSDate *time;
@property NSAttributedString *body;
@property (nonatomic) NSData *bodyData;
@property unsigned long long scheduleType;
@property (nonatomic) unsigned long long scheduleState;
@end
@implementation SendLaterItem
- (void)setScheduleState:(unsigned long long)value { _scheduleState = ignoreScheduleState ? 0 : value; }
- (void)setBodyData:(NSData *)value { _bodyData = ignoreBodyData ? nil : value; }
- (id)initWithSender:(id)sender time:(NSDate *)time body:(NSAttributedString *)body
         attributes:(id)attributes fileTransferGUIDs:(id)transfers
              flags:(unsigned long long)flags error:(id)error guid:(id)guid
   threadIdentifier:(id)thread {
    if ((self = [super init])) { _time = time; _body = body; }
    return self;
}
@end

@interface SendLaterMessage : NSObject
@property SendLaterItem *item;
@end
@implementation SendLaterMessage
+ (id)messageFromIMMessageItem:(SendLaterItem *)item sender:(id)sender subject:(id)subject {
    SendLaterMessage *message = [self new];
    message.item = item;
    if (loseWrappedBody) item.bodyData = nil;
    return message;
}
- (NSDate *)time { return self.item.time; }
- (NSAttributedString *)text { return self.item.body; }
- (NSData *)bodyData { return self.item.bodyData; }
- (unsigned long long)scheduleType { return self.item.scheduleType; }
- (unsigned long long)scheduleState { return self.item.scheduleState; }
- (id)_imMessageItem { return self.item; }
@end

@interface SendLaterRegistry : NSObject
@end
@implementation SendLaterRegistry
+ (id)sharedInstance { return [self new]; }
- (id)existingChatWithGUID:(NSString *)guid { return self; }
- (NSString *)guid { return @"iMessage;-;+15550000000"; }
- (id)account { return self; }
- (NSString *)serviceName { return fixtureService; }
@end

static void checkRefused(NSDictionary *params, NSString *error, NSString *message) {
    NSDictionary *response = handleSendMessage(1, params, nil);
    check([response[@"success"] isEqual:@NO] &&
          [response[@"error"] isEqualToString:error] &&
          [response[@"delivery_disposition"] isEqualToString:@"not_started"],
          message);
}

int main(void) {
    @autoreleasepool {
        NSString *chat = @"iMessage;-;+15550000000";
        NSTimeInterval now = [[NSDate date] timeIntervalSince1970];

        checkRefused(@{@"chatGuid": chat, @"message": @"late", @"sendAt": @(now - 60)},
                     @"sendAt must be in the future and at most 14 days ahead",
                     @"a delivery time in the past is refused before anything is built");
        checkRefused(@{@"chatGuid": chat, @"message": @"far", @"sendAt": @(now + 15 * 24 * 3600)},
                     @"sendAt must be in the future and at most 14 days ahead",
                     @"a delivery time past the two-week window is refused");
        checkRefused(@{@"chatGuid": chat, @"message": @"boom", @"sendAt": @(now + 600),
                       @"effectId": @"com.apple.MobileSMS.expressivesend.impact"},
                     @"Send Later supports text, formatting and a subject only",
                     @"a bubble effect with Send Later is refused");
        checkRefused(@{@"chatGuid": chat, @"message": @"hi", @"sendAt": @(now + 600),
                       @"selectedMessageGuid": @"PARENT"},
                     @"Send Later supports text, formatting and a subject only",
                     @"a reply with Send Later is refused");
        NSDictionary *badType = handleSendMessage(1, @{@"chatGuid": chat, @"sendAt": @"9am"}, nil);
        check([badType[@"error"] isEqualToString:@"Invalid send-message parameter types"],
              @"sendAt must be a number of seconds since 1970");

        for (NSNumber *invalid in @[@(NAN), @(INFINITY), @(-INFINITY)]) {
            checkRefused(@{@"chatGuid": chat, @"message": @"invalid", @"sendAt": invalid},
                         @"sendAt must be in the future and at most 14 days ahead",
                         @"non-finite delivery dates are refused");
        }

        NSDictionary *missingTime = dispatchAction(1, @"send-scheduled-message", @{@"chatGuid": chat});
        check([missingTime[@"delivery_disposition"] isEqualToString:@"not_started"],
              @"the scheduling action requires a delivery time");
        NSDictionary *wrongAction = dispatchAction(1, @"send-message",
            @{@"chatGuid": chat, @"message": @"later", @"sendAt": @(now + 600)});
        check([wrongAction[@"delivery_disposition"] isEqualToString:@"not_started"],
              @"ordinary sends cannot accept a scheduled delivery time");
        NSDictionary *pastScheduled = dispatchAction(1, @"send-scheduled-message",
            @{@"chatGuid": chat, @"message": @"late", @"sendAt": @(now - 60)});
        check([pastScheduled[@"error"] isEqualToString:@"sendAt must be in the future and at most 14 days ahead"],
              @"the scheduling action reaches the validated scheduled-message handler");

        NSDate *when = [NSDate dateWithTimeIntervalSince1970:1900000000];
        NSAttributedString *body = buildPlainAttributed(@"see you at nine", 0);
        SendLaterMessage *m = buildScheduledIMMessage(body, nil, when);
        check([m isKindOfClass:[SendLaterMessage class]], @"the builder returns an IMMessage");
        check([m.time isEqualToDate:when], @"the message time is the delivery date");
        check(m.scheduleType == 2 && m.scheduleState == 1,
              @"the message is marked scheduled (type 2, state 1) as Apple's constructor does");
        check([m.text.string isEqualToString:@"see you at nine"], @"the body is kept");
        check(m.bodyData.length > 0, @"the scheduled payload has persisted body data");

        fixtureService = @"SMS";
        checkRefused(@{@"chatGuid": chat, @"message": @"later", @"sendAt": @(now + 600)},
                     @"Send Later requires an iMessage chat",
                     @"the live SMS service is refused even with a stale iMessage GUID");
        fixtureService = nil;
        ignoreScheduleState = YES;
        check(buildScheduledIMMessage(body, nil, when) == nil,
              @"a framework that ignores the schedule marker cannot send immediately");

        ignoreScheduleState = NO;
        ignoreBodyData = YES;
        check(buildScheduledIMMessage(body, nil, when) == nil,
              @"a framework that drops body data refuses scheduling");
        ignoreBodyData = NO;
        loseWrappedBody = YES;
        check(buildScheduledIMMessage(body, nil, when) == nil,
              @"body data must survive the message wrap");

        if (failures) return 1;
        printf("SendLaterTests passed\n");
        return 0;
    }
}
