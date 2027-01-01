#import <Foundation/Foundation.h>
static Class identityTestClass(NSString *name) {
    NSDictionary *classes = @{
        @"IMMessage": @"IdentityMessage", @"IMChatRegistry": @"IdentityRegistry",
        @"IMChatHistoryController": @"IdentityHistory", @"IMMessagePartChatItem": @"IdentityPart"
    };
    if (classes[name]) return NSClassFromString(classes[name]);
    if ([name hasPrefix:@"IM"] || [name hasPrefix:@"IDS"]) return Nil;
    return NSClassFromString(name);
}
#define NSClassFromString identityTestClass
#import "../../Sources/IMsgHelper/IMsgInjected.m"
#undef NSClassFromString

static id dispatchedMessage;
static NSString *loadedGUID;
static NSUInteger failures;
static BOOL omitGUID;
static BOOL identifierLookupAvailable;

@interface IdentityMessage : NSObject
@property NSString *guid;
@property NSAttributedString *text;
@property NSString *associatedGUID;
@property NSRange associatedRange;
@property long long associatedType;
@property NSString *associatedEmoji;
@end
@implementation IdentityMessage
+ (id)instantMessageWithAssociatedMessageContent:(NSAttributedString *)content
                           associatedMessageGUID:(NSString *)associatedGUID
                           associatedMessageType:(long long)type
                          associatedMessageRange:(NSRange)range
                          associatedMessageEmoji:(NSString *)emoji
                              messageSummaryInfo:(NSDictionary *)summary
                                threadIdentifier:(NSString *)threadIdentifier {
    IdentityMessage *message = [[self alloc] initWithText:content flags:0];
    message.associatedGUID = associatedGUID;
    message.associatedType = type;
    message.associatedRange = range;
    message.associatedEmoji = emoji;
    return message;
}
- (id)initWithText:(NSAttributedString *)text flags:(unsigned long long)flags {
    if ((self = [super init])) { self.guid = omitGUID ? nil : @"new-message-guid"; self.text = text; }
    return self;
}
- (id)initWithSender:(id)sender time:(NSDate *)time text:(NSAttributedString *)text
     messageSubject:(id)messageSubject fileTransferGUIDs:(NSArray *)transfers
              flags:(unsigned long long)flags error:(id)error guid:(NSString *)guid
            subject:(id)subject balloonBundleID:(id)balloon payloadData:(id)data
 expressiveSendStyleID:(id)effect {
    self = [self initWithText:text flags:flags];
    if (guid.length) self.guid = guid;
    return self;
}
- (id)initWithSender:(id)sender time:(NSDate *)time text:(NSAttributedString *)text
     messageSubject:(id)messageSubject fileTransferGUIDs:(NSArray *)transfers
              flags:(unsigned long long)flags error:(id)error guid:(NSString *)guid
            subject:(id)subject associatedMessageGUID:(NSString *)associatedGUID
 associatedMessageType:(long long)type associatedMessageRange:(NSRange)range
 messageSummaryInfo:(NSDictionary *)summary {
    self = [self initWithText:text flags:flags];
    self.associatedGUID = associatedGUID;
    self.associatedRange = range;
    return self;
}
@end

@interface IdentityPart : NSObject
@property NSInteger index;
@property NSRange messagePartRange;
@property (weak) id messageItem;
@end
@implementation IdentityPart
- (NSString *)text { return self.index == 0 ? @"first" : @"second"; }
@end

@interface IdentityBacking : NSObject
@property NSArray *parts;
@end
@implementation IdentityBacking
- (NSArray *)_newChatItems { return self.parts; }
@end

@interface IdentityParent : NSObject
@property IdentityBacking *backing;
@end
@implementation IdentityParent
- (id)_imMessageItem { return self.backing; }
- (NSAttributedString *)text { return [[NSAttributedString alloc] initWithString:@"first second"]; }
@end
static IdentityParent *parent;

@interface IdentityHistory : NSObject
@end
@implementation IdentityHistory
+ (id)sharedInstance { return [self new]; }
- (void)loadMessageWithGUID:(NSString *)guid completionBlock:(void (^)(id))completion {
    loadedGUID = guid;
    completion([guid isEqual:@"parent-guid"] ? parent : nil);
}
@end

@interface IdentityChat : NSObject
@end
@implementation IdentityChat
- (NSString *)guid { return @"iMessage;+;chat-test"; }
- (id)lastSentMessage {
    IdentityMessage *old = [IdentityMessage new];
    old.guid = @"old-message-guid";
    return old;
}
- (void)sendMessage:(id)message { dispatchedMessage = message; }
- (void)sendMessage:(id)message reason:(NSInteger)reason { [self sendMessage:message]; }
@end

@interface TypingChat : IdentityChat
@property(nonatomic, strong) NSString *typingGUID;
@property BOOL localUserIsTyping;
@property SEL missingSelector;
@property BOOL ignoreClear;
@property BOOL failClearReadback;
@property BOOL failRestore;
@property BOOL failSend;
@property NSString *replacementGUID;
@end
@implementation TypingChat
@synthesize typingGUID = _typingGUID;
- (NSString *)guid { return @"iMessage;-;direct-test"; }
- (BOOL)isGroupChat { return NO; }
- (BOOL)respondsToSelector:(SEL)selector {
    return selector != self.missingSelector && [super respondsToSelector:selector];
}
- (NSString *)typingGUID {
    if (self.failClearReadback && !_typingGUID) {
        [NSException raise:@"ReadFailure" format:@"synthetic typing GUID read failure"];
    }
    return _typingGUID;
}
- (void)setTypingGUID:(NSString *)guid {
    if (guid && self.failRestore) [NSException raise:@"RestoreFailure" format:@"synthetic restore failure"];
    if (guid || !self.ignoreClear) _typingGUID = guid;
}
- (void)sendMessage:(IdentityMessage *)message {
    if (self.failSend) [NSException raise:@"SendFailure" format:@"synthetic send failure"];
    message.guid = self.replacementGUID ?: self.typingGUID ?: message.guid;
    self.typingGUID = nil;
    [super sendMessage:message];
}
@end
static TypingChat *directChat;

@interface IdentityRegistry : NSObject
@end
@implementation IdentityRegistry
+ (id)sharedInstance { return [self new]; }
- (id)existingChatWithGUID:(NSString *)guid {
    if ([guid isEqual:directChat.guid]) return directChat;
    return [guid isEqual:@"iMessage;+;chat-test"] || [guid isEqual:@"any;+;group-test"]
        ? [IdentityChat new] : nil;
}
- (id)existingChatWithChatIdentifier:(NSString *)identifier {
    return identifierLookupAvailable && [identifier isEqual:@"identifier-only"]
        ? [IdentityChat new] : nil;
}
@end

static void check(BOOL condition, NSString *message) {
    if (!condition) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); failures++; }
}

static void testTrackedSendWhileTyping(void) {
    directChat = [TypingChat new];
    NSString *typing = NSUUID.UUID.UUIDString;
    NSString *attempt = NSUUID.UUID.UUIDString;
    NSDictionary *params = @{@"chatGuid": directChat.guid, @"message": @"tracked",
                             @"clientMessageGuid": attempt};
    directChat.localUserIsTyping = YES;
    directChat.typingGUID = typing;
    dispatchedMessage = nil;
    directChat.ignoreClear = YES;
    NSDictionary *blocked = handleSendMessage(0, params);
    check([blocked[@"delivery_disposition"] isEqual:@"not_started"] && !dispatchedMessage &&
          [blocked[@"error"] containsString:@"after the typing indicator clears"],
          @"If the typing GUID cannot be cleared the attempt is neither sent nor reserved");

    directChat.ignoreClear = NO;
    NSDictionary *tracked = handleSendMessage(1, params);
    check([((IdentityMessage *)dispatchedMessage).guid isEqual:attempt] &&
          [tracked[@"messageGuid"] isEqual:attempt],
          @"An active typing indicator cannot replace the tracked message GUID");
    check([directChat.typingGUID isEqual:typing], @"The original indicator can still be cancelled");

    dispatchedMessage = nil;
    NSDictionary *duplicate = handleSendMessage(2, params);
    check([duplicate[@"delivery_disposition"] isEqual:@"not_started"] && !dispatchedMessage &&
          [directChat.typingGUID isEqual:typing], @"A repeat neither dispatches nor consumes the indicator");

    NSDictionary *plain = handleSendMessage(3, @{@"chatGuid": directChat.guid, @"message": @"plain"});
    check([plain[@"messageGuid"] isEqual:typing] && !directChat.typingGUID,
          @"An untracked send still uses the typing indicator normally");

    directChat.typingGUID = typing;
    directChat.failSend = YES;
    NSDictionary *failed = handleSendMessage(4, @{@"chatGuid": directChat.guid, @"message": @"fail",
                                                 @"clientMessageGuid": NSUUID.UUID.UUIDString});
    check(![failed[@"success"] boolValue] && ![failed[@"delivery_disposition"] isEqual:@"not_started"] &&
          [directChat.typingGUID isEqual:typing], @"Dispatch exceptions restore the indicator and remain uncertain");

    directChat.failSend = NO;
    directChat.replacementGUID = NSUUID.UUID.UUIDString;
    NSDictionary *replaced = handleSendMessage(5, @{@"chatGuid": directChat.guid, @"message": @"rewrite",
                                                   @"clientMessageGuid": NSUUID.UUID.UUIDString});
    check([replaced[@"messageGuid"] isEqual:directChat.replacementGUID],
          @"The helper reports the outgoing GUID even if dispatch changed it");

    directChat.replacementGUID = nil;
    directChat.failRestore = YES;
    dispatchedMessage = nil;
    NSString *cleanupAttempt = NSUUID.UUID.UUIDString;
    NSDictionary *cleanup = processV2Envelope(@{
        @"id": @"restore-failure", @"action": @"send-message",
        @"params": @{@"chatGuid": directChat.guid, @"message": @"cleanup",
                     @"clientMessageGuid": cleanupAttempt}
    });
    check([((IdentityMessage *)dispatchedMessage).guid isEqual:cleanupAttempt] &&
          !directChat.typingGUID && [cleanup[@"data"][@"messageGuid"] isEqual:cleanupAttempt],
          @"A failed restore leaves the dispatched GUID available for RPC receipt verification");
}

static void testTrackedSendAfterTypingStops(void) {
    directChat = [TypingChat new];
    NSString *typing = NSUUID.UUID.UUIDString;
    directChat.typingGUID = typing;
    directChat.localUserIsTyping = NO;
    NSString *attempt = NSUUID.UUID.UUIDString;
    NSDictionary *params = @{@"chatGuid": directChat.guid, @"message": @"after stop",
                             @"clientMessageGuid": attempt};
    dispatchedMessage = nil;
    NSDictionary *result = handleSendMessage(1, params);
    check([((IdentityMessage *)dispatchedMessage).guid isEqual:attempt] &&
          [result[@"messageGuid"] isEqual:attempt] && [directChat.typingGUID isEqual:typing],
          @"A retained typing GUID cannot replace the attempt even when the typing flag is off");
}

static void testTrackedSendWithLimitedTypingAccess(void) {
    directChat = [TypingChat new];
    directChat.localUserIsTyping = YES;
    directChat.typingGUID = NSUUID.UUID.UUIDString;
    NSString *attempt = NSUUID.UUID.UUIDString;
    NSDictionary *params = @{@"chatGuid": directChat.guid, @"message": @"tracked",
                             @"clientMessageGuid": attempt};
    dispatchedMessage = nil;
    directChat.missingSelector = @selector(typingGUID);
    NSDictionary *unreadable = handleSendMessage(1, params);
    check([unreadable[@"delivery_disposition"] isEqual:@"not_started"] && !dispatchedMessage,
          @"Active typing with an unavailable getter blocks dispatch");

    directChat.missingSelector = @selector(setTypingGUID:);
    NSDictionary *readOnly = handleSendMessage(2, params);
    check([readOnly[@"delivery_disposition"] isEqual:@"not_started"] && !dispatchedMessage,
          @"A retained typing GUID requires a working setter");

    directChat.missingSelector = NULL;
    directChat.failClearReadback = YES;
    NSDictionary *unverified = handleSendMessage(3, params);
    check([unverified[@"delivery_disposition"] isEqual:@"not_started"] && !dispatchedMessage,
          @"A throwing getter during verification and cleanup cannot turn a refusal into an uncertain send");

    directChat.failClearReadback = NO;
    directChat.missingSelector = @selector(setTypingGUID:);
    directChat.typingGUID = nil;
    NSDictionary *absent = handleSendMessage(4, params);
    check([absent[@"messageGuid"] isEqual:attempt] && dispatchedMessage,
          @"A confirmed absent typing GUID needs no setter even if the typing flag is on");

    directChat.missingSelector = @selector(typingGUID);
    directChat.localUserIsTyping = NO;
    dispatchedMessage = nil;
    NSString *idleAttempt = NSUUID.UUID.UUIDString;
    NSDictionary *idle = handleSendMessage(5, @{@"chatGuid": directChat.guid, @"message": @"idle",
                                               @"clientMessageGuid": idleAttempt});
    check([idle[@"messageGuid"] isEqual:idleAttempt] && dispatchedMessage,
          @"An idle chat without typing GUID accessors keeps its existing send path");
}

int main(void) {
    @autoreleasepool {
        parent = [IdentityParent new];
        parent.backing = [IdentityBacking new];
        NSMutableArray *parts = [NSMutableArray array];
        for (NSInteger index = 0; index < 2; index++) {
            IdentityPart *part = [IdentityPart new];
            part.index = index;
            part.messagePartRange = NSMakeRange(index * 6, 5);
            part.messageItem = parent.backing;
            [parts addObject:part];
        }
        parent.backing.parts = parts;

        for (NSNumber *deferred in @[@NO, @YES]) {
            gHasSendMessageReason = deferred.boolValue;
            dispatchedMessage = nil;
            NSDictionary *result = handleSendMessage(1, @{
                @"chatGuid": @"iMessage;+;chat-test", @"message": @"hello", @"ddScan": deferred
            });
            check([result[@"success"] boolValue], @"Text send succeeds through the synthetic chat");
            check([result[@"messageGuid"] isEqual:@"new-message-guid"],
                  @"Acknowledgment identifies the constructed message, never stale chat history");
            if (deferred.boolValue) {
                check(dispatchedMessage == nil, @"Deferred acknowledgment precedes dispatch");
                [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
            }
            check([dispatchedMessage isKindOfClass:IdentityMessage.class], @"Only the fake transport receives the message");
        }
        for (NSString *reference in @[@"parent-guid", @"p:1/parent-guid"]) {
            loadedGUID = nil;
            dispatchedMessage = nil;
            NSDictionary *result = handleSendReaction(2, @{
                @"chatGuid": @"iMessage;+;chat-test", @"selectedMessageGuid": reference,
                @"reactionType": @"like", @"partIndex": [reference hasPrefix:@"p:"] ? @0 : @1
            });
            IdentityMessage *message = dispatchedMessage;
            check([result[@"success"] boolValue], @"Multipart reaction succeeds");
            check([message.associatedGUID isEqual:@"p:1/parent-guid"], @"Reaction retains the selected part reference");
            check(NSEqualRanges(message.associatedRange, NSMakeRange(6, 5)), @"Reaction range belongs to part one");
            check([loadedGUID isEqual:@"parent-guid"], @"History lookup uses the bare message GUID");
            check([result[@"messageGuid"] isEqual:message.guid], @"Reaction result identifies the newly dispatched message");
        }
        dispatchedMessage = nil;
        NSDictionary *missing = handleSendReaction(3, @{
            @"chatGuid": @"iMessage;+;chat-test", @"selectedMessageGuid": @"parent-guid",
            @"reactionType": @"remove-like", @"partIndex": @3
        });
        check(![missing[@"success"] boolValue] && dispatchedMessage == nil,
              @"An absent selected part must fail before sending");
        for (NSString *reference in @[@"parent-guid", @"p:1/parent-guid"]) {
            for (NSNumber *remove in @[@NO, @YES]) {
                dispatchedMessage = nil;
                NSDictionary *result = handleSendReaction(4, @{
                    @"chatGuid": @"iMessage;+;chat-test", @"selectedMessageGuid": reference,
                    @"emoji": @"🎉", @"remove": remove,
                    @"partIndex": [reference hasPrefix:@"p:"] ? @0 : @1
                });
                IdentityMessage *message = dispatchedMessage;
                NSString *body = remove.boolValue
                    ? @"Removed 🎉 from “second”" : @"Reacted 🎉 to “second”";
                check([result[@"success"] boolValue], @"Emoji reaction succeeds");
                check(message.associatedType == (remove.boolValue ? 3006 : 2006),
                      @"Emoji reaction uses the custom tapback type");
                check([message.associatedEmoji isEqual:@"🎉"], @"Emoji reaction carries its emoji");
                check([message.associatedGUID isEqual:@"p:1/parent-guid"],
                      @"Emoji reaction retains the selected part reference");
                check(NSEqualRanges(message.associatedRange, NSMakeRange(6, 5)),
                      @"Emoji reaction range belongs to part one");
                check([message.text.string isEqual:body], @"Emoji reaction body matches Messages");
                check([result[@"messageGuid"] isEqual:message.guid],
                      @"Emoji reaction result identifies the newly dispatched message");
            }
        }
        dispatchedMessage = nil;
        NSDictionary *missingEmoji = handleSendReaction(4, @{
            @"chatGuid": @"iMessage;+;chat-test", @"selectedMessageGuid": @"parent-guid",
            @"emoji": @"🎉", @"partIndex": @3
        });
        check(![missingEmoji[@"success"] boolValue] && dispatchedMessage == nil,
              @"An emoji reaction to an absent part must fail before sending");
        NSDictionary *both = handleSendReaction(4, @{
            @"chatGuid": @"iMessage;+;chat-test", @"selectedMessageGuid": @"parent-guid",
            @"emoji": @"🎉", @"reactionType": @"like"
        });
        check(![both[@"success"] boolValue] && dispatchedMessage == nil,
              @"An emoji and a classic kind together must fail before sending");
        for (NSString *target in @[@"group-test", @"identifier-only"]) {
            identifierLookupAvailable = YES;
            dispatchedMessage = nil;
            NSDictionary *group = handleSendMessage(5, @{
                @"chatGuid": target, @"message": @"group fixture"
            });
            check([group[@"success"] boolValue] && dispatchedMessage != nil,
                  @"Bare group identifiers resolve without a database or a visible conversation");
            check([group[@"chatGuid"] isEqual:@"iMessage;+;chat-test"],
                  @"Send acknowledgment returns the resolved canonical chat GUID");
        }
        for (NSString *target in @[@"missing-group", @"SMS;+;group-test", @"not-group-test"]) {
            dispatchedMessage = nil;
            NSDictionary *missingChat = handleSendMessage(6, @{
                @"chatGuid": target, @"message": @"must not send"
            });
            check(![missingChat[@"success"] boolValue] && dispatchedMessage == nil,
                  @"Absent or explicitly different chats never dispatch");
            check([missingChat[@"delivery_disposition"] isEqual:@"not_started"],
                  @"Missing chat is a proven pre-dispatch rejection");
        }
        NSString *attempt = @"a093f4f2-d812-4ca2-a2a3-575c114512ba";
        dispatchedMessage = nil;
        NSDictionary *tracked = processV2Envelope(@{
            @"id": @"tracked-fixture", @"action": @"send-message",
            @"params": @{@"chatGuid": @"group-test", @"message": @"tracked",
                         @"clientMessageGuid": attempt}
        });
        NSString *canonicalAttempt = attempt.uppercaseString;
        check([tracked[@"data"][@"messageGuid"] isEqual:canonicalAttempt]
                  && [((IdentityMessage *)dispatchedMessage).guid isEqual:canonicalAttempt],
              @"Tracked group send uses the canonical uppercase GUID through the v2 envelope");
        dispatchedMessage = nil;
        NSDictionary *rejected = processV2Envelope(@{
            @"id": @"missing-fixture", @"action": @"send-message",
            @"params": @{@"chatGuid": @"missing-group", @"message": @"tracked",
                         @"clientMessageGuid": @"b093f4f2-d812-4ca2-a2a3-575c114512ba"}
        });
        check([rejected[@"delivery_disposition"] isEqual:@"not_started"] && dispatchedMessage == nil,
              @"V2 preserves a tracked send's proven pre-dispatch rejection");
        testTrackedSendWhileTyping();
        testTrackedSendAfterTypingStops();
        testTrackedSendWithLimitedTypingAccess();
        dispatchedMessage = nil;
        NSDictionary *mentioned = handleSendMessage(7, @{
            @"chatGuid": @"iMessage;+;chat-test", @"message": @"hi Ann and Ben 👋",
            @"textFormatting": @[@{@"start": @3, @"length": @3, @"styles": @[@"bold"]}],
            @"mentions": @[
                @{@"start": @3, @"length": @3, @"handle": @"+15555550123"},
                @{@"start": @11, @"length": @3, @"handle": @"ben@example.com"}
            ]
        });
        NSAttributedString *mentionedText = ((IdentityMessage *)dispatchedMessage).text;
        NSRange annRange = NSMakeRange(0, 0);
        NSRange benRange = NSMakeRange(0, 0);
        check([mentioned[@"success"] boolValue], @"A send with mentions succeeds");
        check([[mentionedText attribute:@"__kIMMentionConfirmedMention" atIndex:3
                         effectiveRange:&annRange] isEqual:@"+15555550123"]
                  && NSEqualRanges(annRange, NSMakeRange(3, 3)),
              @"A phone mention marks exactly its range with the handle");
        check([[mentionedText attribute:@"__kIMMentionConfirmedMention" atIndex:11
                         effectiveRange:&benRange] isEqual:@"ben@example.com"]
                  && NSEqualRanges(benRange, NSMakeRange(11, 3)),
              @"An email mention marks exactly its range with the handle");
        check([mentionedText attribute:@"__kIMMentionConfirmedMention" atIndex:7
                        effectiveRange:NULL] == nil,
              @"Text between mentions carries no mention");
        check([[mentionedText attribute:@"__kIMTextBoldAttributeName" atIndex:3
                         effectiveRange:NULL] isEqual:@1],
              @"A mention keeps the style ranges sent with it");
        for (NSArray *mentions in @[
            @[@{@"start": @YES, @"length": @3, @"handle": @"+15555550123"}],
            @[@{@"start": @3.5, @"length": @3, @"handle": @"+15555550123"}],
            @[@{@"start": @3, @"length": @3.5, @"handle": @"+15555550123"}],
            @[@{@"start": @3, @"length": @3, @"handle": @"+15555550123", @"extra": @1}],
            @[@{@"start": @15, @"length": @3, @"handle": @"+15555550123"}],
            @[@{@"start": @3, @"length": @3}],
            @[@{@"start": @3, @"length": @3, @"handle": @""}],
            @[@{@"start": @3, @"length": @3, @"handle": @"+15555550123"},
              @{@"start": @5, @"length": @3, @"handle": @"ben@example.com"}],
            @[@"+15555550123"]
        ]) {
            dispatchedMessage = nil;
            NSDictionary *invalid = handleSendMessage(8, @{
                @"chatGuid": @"iMessage;+;chat-test", @"message": @"hi Ann and Ben",
                @"mentions": mentions
            });
            check(![invalid[@"success"] boolValue] && dispatchedMessage == nil,
                  @"A mention that cannot be marked stops the send");
            check([invalid[@"delivery_disposition"] isEqual:@"not_started"],
                  @"An unmarkable mention is a proven pre-dispatch rejection");
        }
        dispatchedMessage = nil;
        NSDictionary *multipartMention = handleSendMultipart(9, @{
            @"chatGuid": @"iMessage;+;chat-test",
            @"parts": @[
                @{@"text": @"first"},
                @{@"text": @"hi Ann",
                  @"mentions": @[@{@"start": @3, @"length": @3, @"handle": @"+15555550123"}]}
            ]
        });
        NSAttributedString *multipartText = ((IdentityMessage *)dispatchedMessage).text;
        NSRange partMentionRange = NSMakeRange(0, 0);
        check([multipartMention[@"success"] boolValue], @"A multipart send with mentions succeeds");
        check([[multipartText attribute:@"__kIMMentionConfirmedMention" atIndex:8
                          effectiveRange:&partMentionRange] isEqual:@"+15555550123"]
                  && NSEqualRanges(partMentionRange, NSMakeRange(8, 3)),
              @"A part's mention range is relative to that part's text");
        check([[multipartText attribute:@"__kIMMessagePartAttributeName" atIndex:8
                          effectiveRange:NULL] isEqual:@1],
              @"A mention stays inside its own message part");
        dispatchedMessage = nil;
        NSDictionary *multipartInvalid = handleSendMultipart(10, @{
            @"chatGuid": @"iMessage;+;chat-test",
            @"parts": @[@{@"text": @"hi",
                          @"mentions": @[@{@"start": @1, @"length": @3, @"handle": @"+15555550123"}]}]
        });
        check(![multipartInvalid[@"success"] boolValue] && dispatchedMessage == nil,
              @"A multipart mention outside its part stops the send");
        omitGUID = YES;
        NSDictionary *withoutGUID = handleSendMessage(4, @{
            @"chatGuid": @"iMessage;+;chat-test", @"message": @"hello"
        });
        check([withoutGUID[@"messageGuid"] isEqual:@""], @"An unavailable new GUID must never fall back to old history");
        fprintf(stdout, "Bridge message identity tests: %lu failure(s)\n", (unsigned long)failures);
        return failures ? 1 : 0;
    }
}
