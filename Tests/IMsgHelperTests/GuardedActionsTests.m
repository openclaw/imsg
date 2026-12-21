#import <Foundation/Foundation.h>
static Class guardTestClass(NSString *name) {
    NSDictionary *classes = @{
        @"IMChatRegistry": @"GuardRegistry", @"IMMessage": @"GuardMessage",
        @"IMChatHistoryController": @"GuardHistory", @"IMMessagePartChatItem": @"GuardPart"
    };
    if (classes[name]) return NSClassFromString(classes[name]);
    if ([name hasPrefix:@"IM"] || [name hasPrefix:@"IDS"]) return Nil;
    return NSClassFromString(name);
}
static void (^beforeEntryRename)(void);

static int raceEntryRename(const char *from, const char *to, unsigned int flags) {
    if (beforeEntryRename) beforeEntryRename();
    return renamex_np(from, to, flags);
}

#define renamex_np raceEntryRename
#define NSClassFromString guardTestClass
#import "../../Sources/IMsgHelper/IMsgInjected.m"
#undef NSClassFromString
#undef renamex_np

static NSString *const kChatGuid = @"iMessage;+;chat-guard-fixture";
static NSUInteger failures;
static NSMutableArray<NSString *> *imcoreCalls;
static NSUInteger fallbackLookups;
static NSString *currentRequestId;
static BOOL registryReturnsAnyChat;
static BOOL registryMissing;
static id replacementChat;
static BOOL recoverableAvailable = YES;
static BOOL throwRecoverable;
static BOOL parentHasThread = YES;
static BOOL storedMembership = YES;
static BOOL messageDropsThread;
static BOOL chatLacksSend;
static BOOL chatLacksDelete;
static void (^duringLoad)(void);

static void check(BOOL condition, NSString *message) {
    if (!condition) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); failures++; }
}

static NSString *guardFile(NSString *requestId, NSString *name) {
    return [[kRpcGuardDir stringByAppendingPathComponent:requestId] stringByAppendingPathComponent:name];
}

static BOOL exists(NSString *requestId, NSString *name) {
    return [NSFileManager.defaultManager fileExistsAtPath:guardFile(requestId, name)];
}

static void imcore(NSString *call) {
    check(currentRequestId && exists(currentRequestId, @"entered") && !exists(currentRequestId, @"permit"),
          [call stringByAppendingString:@": IMCore runs only after the permit is entered"]);
    [imcoreCalls addObject:call];
}

@interface GuardHandle : NSObject
@property NSString *ID;
@end
@implementation GuardHandle
@end

@interface GuardItem : NSObject
@property NSString *guid;
@property BOOL isFromMe;
@property NSArray *parts;
@end
@implementation GuardItem
- (NSArray *)_newChatItems { return self.parts; }
@end

@interface GuardPart : NSObject
@property NSInteger index;
@property NSRange messagePartRange;
@property NSString *partText;
@property (weak) GuardItem *messageItem;
@end
@implementation GuardPart
- (id)_item { return self.messageItem; }
- (id)message { return self.messageItem; }
- (NSString *)text { return self.partText ?: @"fixture text"; }
@end

@interface GuardParent : NSObject
@property GuardItem *item;
@end
@implementation GuardParent
- (id)_imMessageItem { return self.item; }
- (NSString *)threadIdentifier { return parentHasThread ? @"0:0:11:parent-guid" : nil; }
@end
static GuardParent *parent;

@interface GuardMessage : NSObject
@property NSString *guid;
@property (nonatomic) NSString *threadIdentifier;
@property id threadOriginator;
@end
@implementation GuardMessage
- (void)setThreadIdentifier:(NSString *)threadIdentifier {
    if (!messageDropsThread) _threadIdentifier = threadIdentifier;
}
- (id)initWithSender:(id)sender time:(NSDate *)time text:(NSAttributedString *)text
     messageSubject:(id)messageSubject fileTransferGUIDs:(NSArray *)transfers
              flags:(unsigned long long)flags error:(id)error guid:(NSString *)guid
            subject:(id)subject balloonBundleID:(id)balloon payloadData:(id)data
 expressiveSendStyleID:(id)effect {
    if ((self = [super init])) self.guid = guid.length ? guid : @"new-message-guid";
    return self;
}
- (id)initWithSender:(id)sender time:(NSDate *)time text:(NSAttributedString *)text
     messageSubject:(id)messageSubject fileTransferGUIDs:(NSArray *)transfers
              flags:(unsigned long long)flags error:(id)error guid:(NSString *)guid
            subject:(id)subject associatedMessageGUID:(NSString *)associatedGUID
 associatedMessageType:(long long)type associatedMessageRange:(NSRange)range
 messageSummaryInfo:(NSDictionary *)summary {
    if ((self = [super init])) self.guid = @"new-reaction-guid";
    return self;
}
@end

@interface GuardHistory : NSObject
@end
@implementation GuardHistory
+ (id)sharedInstance { return [self new]; }
- (void)loadMessageWithGUID:(NSString *)guid completionBlock:(void (^)(id))completion {
    if (duringLoad) duringLoad();
    completion([guid isEqual:@"parent-guid"] ? parent : nil);
}
@end

@interface GuardChat : NSObject
@property NSArray *participants;
@property NSArray *chatItems;
@property id threadRegistry;
@end
@implementation GuardChat
- (NSString *)guid { return kChatGuid; }
- (id)chatRegistry { return self.threadRegistry; }
- (BOOL)respondsToSelector:(SEL)selector {
    if (sel_isEqual(selector, @selector(deleteChatItems:)) && chatLacksDelete) return NO;
    if (sel_isEqual(selector, @selector(sendMessage:)) && chatLacksSend) return NO;
    return [super respondsToSelector:selector];
}
- (BOOL)hasStoredMessageWithGUID:(NSString *)guid {
    return storedMembership && [guid isEqual:@"parent-guid"];
}
- (void)markAllMessagesAsRead { imcore(@"read"); }
- (void)markLastMessageAsUnread { imcore(@"unread"); }
- (void)sendMessage:(id)message { imcore(@"send"); }
- (void)deleteChatItems:(NSArray *)items { imcore(@"delete-message"); }
- (void)editMessageItem:(id)item atPartIndex:(NSInteger)part withNewPartText:(id)text
    newPartTranslation:(id)translation backwardCompatabilityText:(id)compatibility {
    imcore(@"edit");
}
@end
static GuardChat *chat;

@interface GuardRegistry : NSObject
@end
@implementation GuardRegistry
+ (id)sharedInstance { return [self new]; }
- (id)existingChatWithGUID:(NSString *)guid {
    if (registryMissing || !(registryReturnsAnyChat || [guid isEqual:kChatGuid])) return nil;
    return replacementChat ?: chat;
}
- (id)existingChatWithChatIdentifier:(NSString *)identifier { fallbackLookups++; return chat; }
- (id)chatForIMHandle:(id)handle { fallbackLookups++; return chat; }
- (id)chatForIMHandles:(NSArray *)handles { fallbackLookups++; return chat; }
- (BOOL)respondsToSelector:(SEL)selector {
    if ([NSStringFromSelector(selector) hasPrefix:@"moveMessagesInChatsToRecentlyDeleted:"])
        return recoverableAvailable;
    return [super respondsToSelector:selector];
}
- (void)moveMessagesInChatsToRecentlyDeleted:(NSArray *)chats deleteDate:(NSDate *)date
                             synchronously:(BOOL)sync completionHandler:(id)completion {
    if (throwRecoverable) @throw [NSException exceptionWithName:@"test" reason:@"sync failed" userInfo:nil];
    if ([chats isEqual:@[chat]] && sync) imcore(@"recently-deleted");
}
- (void)_chat:(id)target sendMessage:(id)message {
    if (target == chat) imcore(@"registry-send");
}
- (void)deleteChat:(id)target { imcore(@"permanent"); }
- (void)_chat_remove:(id)target { imcore(@"permanent"); }
@end

static int failingSync(int fd) { (void)fd; return -1; }

static NSString *stagePermit(void) {
    NSString *requestId = NSUUID.UUID.UUIDString;
    [NSFileManager.defaultManager createDirectoryAtPath:[kRpcGuardDir stringByAppendingPathComponent:requestId]
                            withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions: @0700} error:nil];
    [NSData.data writeToFile:guardFile(requestId, @"permit") atomically:NO];
    return requestId;
}

static NSDictionary *baseParams(NSDictionary *extra) {
    NSMutableDictionary *params = [@{
        @"helperInstanceId": kHelperInstanceId, @"chatGuid": kChatGuid,
        @"expectedParticipants": @[@"fixture@example.invalid", @"+15555550100"]
    } mutableCopy];
    [params addEntriesFromDictionary:extra ?: @{}];
    return params;
}

static NSDictionary *run(NSString *requestId, NSString *action, NSDictionary *params) {
    currentRequestId = requestId;
    [imcoreCalls removeAllObjects];
    fallbackLookups = 0;
    return processV2Envelope(@{@"v": @2, @"id": requestId, @"action": action, @"params": params});
}

static void queueEnvelope(NSString *requestId, NSDictionary *envelope) {
    NSData *request = [NSJSONSerialization dataWithJSONObject:envelope options:0 error:nil];
    NSString *name = [requestId stringByAppendingPathExtension:@"json"];
    [NSFileManager.defaultManager removeItemAtPath:[kRpcOutDir stringByAppendingPathComponent:name] error:nil];
    check([request writeToFile:[kRpcInDir stringByAppendingPathComponent:name] atomically:NO],
          @"Queue request");
    currentRequestId = requestId;
    [imcoreCalls removeAllObjects];
    fallbackLookups = 0;
}

static NSDictionary *envelope(NSString *requestId, NSString *action, NSDictionary *params) {
    return @{@"v": @2, @"id": requestId, @"action": action, @"params": params};
}

static NSDictionary *outbox(NSString *requestId) {
    NSData *data = [NSData dataWithContentsOfFile:[kRpcOutDir stringByAppendingPathComponent:
        [requestId stringByAppendingString:@".json"]]];
    return data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
}

static NSDictionary *runQueued(NSString *requestId, NSString *action, NSDictionary *params) {
    queueEnvelope(requestId, envelope(requestId, action, params));
    scanV2Inbox();
    return outbox(requestId);
}

static void checkRefusal(NSString *requestId, NSDictionary *response, NSString *label) {
    check(![response[@"success"] boolValue], [label stringByAppendingString:@": refused"]);
    check([response[@"delivery_disposition"] isEqual:@"not_started"],
          [label stringByAppendingString:@": not_started"]);
    check(imcoreCalls.count == 0, [label stringByAppendingString:@": no IMCore call"]);
    check(fallbackLookups == 0, [label stringByAppendingString:@": no fallback chat lookup"]);
    check(exists(requestId, @"permit") && !exists(requestId, @"entered"),
          [label stringByAppendingString:@": permit untouched"]);
}

static void expectRefused(NSString *action, NSDictionary *params, NSString *label) {
    NSString *requestId = stagePermit();
    checkRefusal(requestId, runQueued(requestId, action, params), label);
}

static NSDictionary *tapbackParams(void) {
    return baseParams(@{@"selectedMessageGuid": @"parent-guid", @"reactionType": @"like"});
}
static NSDictionary *replyParams(void) {
    return baseParams(@{@"selectedMessageGuid": @"parent-guid", @"message": @"reply"});
}
static NSDictionary *editParams(void) {
    return baseParams(@{@"messageGuid": @"parent-guid", @"editedMessage": @"edited"});
}
static NSDictionary *deleteMessageParams(void) {
    return baseParams(@{@"messageGuid": @"parent-guid"});
}

static GuardChat *makeChat(NSArray<NSString *> *handleIds, NSArray *items) {
    GuardChat *made = [GuardChat new];
    made.chatItems = items;
    NSMutableArray *handles = [NSMutableArray array];
    for (NSString *handleId in handleIds) {
        GuardHandle *handle = [GuardHandle new];
        handle.ID = handleId;
        [handles addObject:handle];
    }
    made.participants = handles;
    return made;
}

static void checkUncertain(NSDictionary *response, NSString *label) {
    check(![response[@"success"] boolValue] && [response[@"delivery_disposition"] isEqual:@"may_have_completed"]
          && imcoreCalls.count == 0, label);
}

static void checkStatusJSON(BOOL ready) {
    NSDictionary *status = handleStatus(1, @{});
    NSData *bytes = [NSJSONSerialization dataWithJSONObject:status options:0 error:nil];
    NSString *json = [[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding];
    check([json containsString:ready ? @"\"guarded_actions\":true" : @"\"guarded_actions\":false"],
          @"Guard readiness is a live JSON boolean");
    check([json containsString:@"\"v2_ready\":true"], @"Ordinary v2 stays ready");
    check([json containsString:@"\"deleteChatRecoverable\":true"], @"Recoverable deletion is a JSON boolean");
    NSDictionary *decoded = [NSJSONSerialization JSONObjectWithData:bytes options:0 error:nil];
    for (NSString *key in decoded[@"selectors"]) {
        check(CFGetTypeID((__bridge CFTypeRef)decoded[@"selectors"][key]) == CFBooleanGetTypeID(),
              [key stringByAppendingString:@" must be a JSON boolean"]);
    }
}

static void setMode(NSString *path, mode_t mode) {
    struct stat st;
    check(chmod(path.fileSystemRepresentation, mode) == 0 && lstat(path.fileSystemRepresentation, &st) == 0
          && (st.st_mode & 07777) == mode, [NSString stringWithFormat:@"Set mode %04o", mode]);
}

int main(void) {
    @autoreleasepool {
        NSString *home = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        kRpcDir = [home stringByAppendingPathComponent:@".imsg-rpc"];
        kRpcInDir = [kRpcDir stringByAppendingPathComponent:@"in"];
        kRpcOutDir = [kRpcDir stringByAppendingPathComponent:@"out"];
        kRpcGuardDir = [kRpcDir stringByAppendingPathComponent:@"guard"];
        kCommandFile = [home stringByAppendingPathComponent:@".imsg-command.json"];
        startV2InboxWatcher();
        kHelperInstanceId = NSUUID.UUID.UUIDString;
        gHasEditMessageItemTranslation = YES;
        imcoreCalls = [NSMutableArray array];

        GuardItem *item = [GuardItem new];
        item.guid = @"parent-guid";
        item.isFromMe = YES;
        GuardPart *part = [GuardPart new];
        part.messageItem = item;
        part.messagePartRange = NSMakeRange(0, 12);
        item.parts = @[part];
        parent = [GuardParent new];
        parent.item = item;
        NSArray *roster = @[@"+15555550100", @"fixture@example.invalid"];
        chat = makeChat(roster, @[part]);
        NSArray *originalParticipants = chat.participants;

        NSDictionary *status = handleStatus(1, @{});
        check([status[@"helper_instance_id"] isEqual:kHelperInstanceId], @"Status reports the helper instance");
        check([status[@"guarded_action_names"] isEqual:guardedActionNames()], @"Status lists guarded actions");

        NSDictionary *cases = @{
            @"mark-chat-read-exact": @[baseParams(nil), @"markAllMessagesAsRead", @"read"],
            @"mark-chat-unread-exact": @[baseParams(nil), @"markLastMessageAsUnread", @"unread"],
            @"delete-chat-recoverable-exact": @[baseParams(nil),
                @"moveMessagesInChatsToRecentlyDeleted:deleteDate:synchronously:completionHandler:",
                @"recently-deleted"],
            @"delete-message-exact": @[deleteMessageParams(), @"deleteChatItems:", @"delete-message"],
            @"tapback-exact": @[tapbackParams(), @"sendMessage:", @"send"],
            @"send-reply-exact": @[replyParams(), @"sendMessage:", @"send"],
            @"edit-message-exact": @[editParams(),
                @"editMessageItem:atPartIndex:withNewPartText:newPartTranslation:backwardCompatabilityText:",
                @"edit"],
        };
        check(cases.count == guardedActionNames().count, @"Every guarded action has a positive case");
        for (NSString *action in cases) {
            NSArray *spec = cases[action];
            NSString *requestId = stagePermit();
            NSDictionary *response = run(requestId, action, spec[0]);
            NSString *label = [action stringByAppendingString:@" succeeds"];
            check([response[@"success"] boolValue], label);
            check([response[@"data"][@"method"] isEqual:spec[1]], [action stringByAppendingString:@" reports its method"]);
            check([response[@"data"][@"helper_instance_id"] isEqual:kHelperInstanceId],
                  [action stringByAppendingString:@" reports the helper instance"]);
            check([imcoreCalls isEqual:@[spec[2]]], [action stringByAppendingString:@" calls IMCore exactly once"]);
            check(exists(requestId, @"entered") && !exists(requestId, @"permit"),
                  [action stringByAppendingString:@" consumes the permit"]);

            NSDictionary *again = run(requestId, action, spec[0]);
            check(![again[@"success"] boolValue] && [again[@"delivery_disposition"] isEqual:@"may_have_completed"],
                  [action stringByAppendingString:@" replay may have completed"]);
            check(imcoreCalls.count == 0, [action stringByAppendingString:@" replay makes no IMCore call"]);
        }

        chat.threadRegistry = [GuardRegistry new];
        NSString *registryReply = stagePermit();
        NSDictionary *viaRegistry = run(registryReply, @"send-reply-exact", replyParams());
        check([viaRegistry[@"success"] boolValue] && [viaRegistry[@"data"][@"method"] isEqual:@"_chat:sendMessage:"]
                  && [imcoreCalls isEqual:@[@"registry-send"]],
              @"Reply reports the registry selector it invoked");
        chat.threadRegistry = nil;

        currentRequestId = nil;
        [imcoreCalls removeAllObjects];
        NSDictionary *legacy = dispatchAction(1, @"mark-chat-read-exact", baseParams(nil));
        check(![legacy[@"success"] boolValue] && imcoreCalls.count == 0, @"v1 path does not know guarded actions");
        NSString *unknownId = stagePermit();
        NSDictionary *unknown = run(unknownId, @"mark-chat-read-exactly", baseParams(nil));
        check(![unknown[@"success"] boolValue] && imcoreCalls.count == 0 && exists(unknownId, @"permit"),
              @"A near-miss action name is unknown and touches nothing");

        expectRefused(@"mark-chat-read-exact", baseParams(@{@"helperInstanceId": NSUUID.UUID.UUIDString}),
                      @"Swapped helper instance");
        NSMutableDictionary *noInstance = [baseParams(nil) mutableCopy];
        [noInstance removeObjectForKey:@"helperInstanceId"];
        expectRefused(@"mark-chat-read-exact", noInstance, @"Missing helper instance");
        expectRefused(@"delete-chat-recoverable-exact", baseParams(@{@"chatGuid": @"iMessage;-;+15555550199"}),
                      @"Chat absent from the registry");
        expectRefused(@"mark-chat-read-exact", baseParams(@{@"chatGuid": @"chat-guard-fixture"}),
                      @"Unqualified chat GUID");
        registryReturnsAnyChat = YES;
        expectRefused(@"mark-chat-read-exact", baseParams(@{@"chatGuid": @"SMS;+;chat-guard-fixture"}),
                      @"Registry answer for a different GUID");
        registryReturnsAnyChat = NO;
        expectRefused(@"mark-chat-read-exact", baseParams(@{@"expectedParticipants": @[@"+15555550100"]}),
                      @"Roster missing a member");
        expectRefused(@"mark-chat-read-exact", baseParams(@{@"expectedParticipants":
            @[@"+15555550100", @"fixture@example.invalid", @"+15555550101"]}), @"Roster with an extra member");
        expectRefused(@"mark-chat-read-exact", baseParams(@{@"expectedParticipants": @[]}), @"Empty roster");
        expectRefused(@"tapback-exact", baseParams(@{@"selectedMessageGuid": @"other-chat-guid",
                                                    @"reactionType": @"like"}), @"Tapback target in another chat");
        expectRefused(@"edit-message-exact", baseParams(@{@"editedMessage": @"edited"}), @"Edit without a target");
        parentHasThread = NO;
        expectRefused(@"send-reply-exact", replyParams(), @"Unresolvable reply thread");
        parentHasThread = YES;
        messageDropsThread = YES;
        expectRefused(@"send-reply-exact", replyParams(), @"Builder that drops the reply thread");
        messageDropsThread = NO;
        expectRefused(@"send-reply-exact", baseParams(@{@"selectedMessageGuid": @"parent-guid",
                                                       @"message": @"reply", @"ddScan": @YES}),
                      @"Deferred (ddScan) reply");
        item.isFromMe = NO;
        expectRefused(@"edit-message-exact", editParams(), @"Edit of a received message");
        item.isFromMe = YES;

        gHasEditMessageItemTranslation = NO;
        gHasEditMessageItem = YES;
        expectRefused(@"edit-message-exact", editParams(), @"Edit selector the chat does not implement");
        gHasEditMessageItemTranslation = YES;
        gHasEditMessageItem = NO;
        chatLacksSend = YES;
        expectRefused(@"tapback-exact", tapbackParams(), @"Tapback on a chat without sendMessage:");
        expectRefused(@"send-reply-exact", replyParams(), @"Reply on a chat without a send selector");
        chatLacksSend = NO;

        recoverableAvailable = NO;
        expectRefused(@"delete-chat-recoverable-exact", baseParams(nil), @"Permanent-only registry");
        recoverableAvailable = YES;

        GuardChat *twin = makeChat(roster, @[part]);
        NSDictionary *drifts = @{
            @"roster drift": ^{ chat.participants = makeChat(@[@"+15555550100"], nil).participants; },
            @"chat replaced": ^{ replacementChat = twin; },
            @"chat missing": ^{ registryMissing = YES; },
            @"message left the chat": ^{ storedMembership = NO; },
        };
        NSDictionary *loadingActions = @{
            @"tapback-exact": tapbackParams(), @"send-reply-exact": replyParams(),
            @"edit-message-exact": editParams(), @"delete-message-exact": deleteMessageParams(),
        };
        for (NSString *drift in drifts) {
            for (NSString *action in loadingActions) {
                duringLoad = drifts[drift];
                expectRefused(action, loadingActions[action],
                              [NSString stringWithFormat:@"%@ with %@ during load", action, drift]);
                duringLoad = nil;
                chat.participants = originalParticipants;
                replacementChat = nil;
                registryMissing = NO;
                storedMembership = YES;
            }
        }

        duringLoad = ^{ chatLacksDelete = YES; };
        expectRefused(@"delete-message-exact", deleteMessageParams(), @"Delete selector lost during load");
        duringLoad = nil;
        chatLacksDelete = NO;

        checkStatusJSON(YES);
        for (NSNumber *mode in @[@0755, @0777, @01700, @02700, @04700]) {
            for (NSNumber *root in @[@NO, @YES]) {
                NSString *requestId = stagePermit();
                NSString *dir = root.boolValue ? kRpcGuardDir : [kRpcGuardDir stringByAppendingPathComponent:requestId];
                setMode(dir, mode.unsignedShortValue);
                NSDictionary *response = runQueued(requestId, @"mark-chat-read-exact", baseParams(nil));
                checkRefusal(requestId, response, [NSString stringWithFormat:@"%@ mode %04o",
                                                  root.boolValue ? @"Root" : @"Request", mode.unsignedShortValue]);
                if (root.boolValue) checkStatusJSON(NO);
                setMode(dir, 0700);
            }
        }
        duringLoad = ^{ setMode(kRpcGuardDir, 01700); };
        expectRefused(@"delete-message-exact", deleteMessageParams(), @"Root changed during load");
        duringLoad = nil;
        setMode(kRpcGuardDir, 0700);

        NSString *prior = stagePermit();
        check([runQueued(prior, @"mark-chat-read-exact", baseParams(nil))[@"success"] boolValue],
              @"Enter before changing permissions");
        NSString *priorDir = [kRpcGuardDir stringByAppendingPathComponent:prior];
        NSString *hidden = stagePermit();
        for (NSString *dir in @[priorDir, kRpcGuardDir]) {
            setMode(dir, 0000);
            checkUncertain(runQueued(prior, @"mark-chat-read-exact", baseParams(nil)), @"Unreadable prior entry");
            if ([dir isEqual:kRpcGuardDir]) {
                checkUncertain(runQueued(hidden, @"mark-chat-read-exact", baseParams(nil)), @"Unreadable root");
                checkStatusJSON(NO);
            }
            setMode(dir, 0700);
        }
        check(exists(prior, @"entered") && exists(hidden, @"permit"), @"Unreadable paths preserve markers");

        NSString *link = [home stringByAppendingPathComponent:@"linked-rpc"];
        check(symlink(kRpcDir.fileSystemRepresentation, link.fileSystemRepresentation) == 0,
              @"Create a symlink above the guard root");
        NSString *savedRoot = kRpcGuardDir;
        kRpcGuardDir = [link stringByAppendingPathComponent:@"guard"];
        checkStatusJSON(NO);
        checkUncertain(runQueued(hidden, @"mark-chat-read-exact", baseParams(nil)), @"Symlink above guard root");
        kRpcGuardDir = savedRoot;
        NSString *linkedId = NSUUID.UUID.UUIDString;
        NSString *linkDir = [kRpcGuardDir stringByAppendingPathComponent:linkedId];
        check(symlink(hidden.fileSystemRepresentation, linkDir.fileSystemRepresentation) == 0,
              @"Create a symlink to a request directory");
        checkUncertain(runQueued(linkedId, @"mark-chat-read-exact", baseParams(nil)), @"Linked request directory");
        check(exists(hidden, @"permit"), @"Linked directories preserve permits");
        checkStatusJSON(YES);

        for (id version in @[NSNull.null, @1, @3, @"2", @YES, @2.5]) {
            NSString *freshId = stagePermit();
            for (NSString *requestId in @[freshId, prior]) {
                NSMutableDictionary *body = [envelope(requestId, @"mark-chat-read-exact", baseParams(nil)) mutableCopy];
                body[@"v"] = version == NSNull.null ? nil : version;
                queueEnvelope(requestId, body);
                scanV2Inbox();
                NSString *label = [NSString stringWithFormat:@"Invalid guarded version %@", version];
                if ([requestId isEqual:prior]) checkUncertain(outbox(requestId), label);
                else checkRefusal(requestId, outbox(requestId), label);
            }
        }
        NSMutableDictionary *floating = [envelope(stagePermit(), @"mark-chat-read-exact", baseParams(nil)) mutableCopy];
        floating[@"v"] = @2.0;
        checkRefusal(floating[@"id"], processV2Envelope(floating), @"Floating-point version");

        gGuardDirectorySync = failingSync;
        NSString *unsynced = stagePermit();
        NSDictionary *syncFailed = runQueued(unsynced, @"mark-chat-read-exact", baseParams(nil));
        gGuardDirectorySync = fsync;
        check(![syncFailed[@"success"] boolValue]
                  && [syncFailed[@"delivery_disposition"] isEqual:@"may_have_completed"],
              @"A sync failure after the rename may have completed");
        check(imcoreCalls.count == 0 && exists(unsynced, @"entered"), @"A sync failure makes no IMCore call");
        check([syncFailed[@"helper_instance_id"] isEqual:kHelperInstanceId]
                  && [syncFailed[@"method"] isEqual:@"markAllMessagesAsRead"],
              @"A failure after entry reports the helper instance and method");

        throwRecoverable = YES;
        NSString *thrown = stagePermit();
        NSDictionary *failed = runQueued(thrown, @"delete-chat-recoverable-exact", baseParams(nil));
        check(![failed[@"success"] boolValue] && [failed[@"delivery_disposition"] isEqual:@"may_have_completed"],
              @"A failure after entry may have completed");
        check(imcoreCalls.count == 0 && exists(thrown, @"entered"), @"Throwing recoverable delete makes no permanent call");
        throwRecoverable = NO;

        NSString *revoked = stagePermit();
        check(renamex_np(guardFile(revoked, @"permit").fileSystemRepresentation,
                         guardFile(revoked, @"revoked").fileSystemRepresentation, RENAME_EXCL) == 0,
              @"Revoke the permit");
        NSDictionary *afterRevoke = run(revoked, @"mark-chat-read-exact", baseParams(nil));
        check([afterRevoke[@"delivery_disposition"] isEqual:@"not_started"] && imcoreCalls.count == 0,
              @"Revoked permit is not started");
        check(!exists(revoked, @"entered"), @"Revoked permit is not entered");

        NSDictionary *unsafe = run(@"../guard-escape", @"mark-chat-read-exact", baseParams(nil));
        check([unsafe[@"delivery_disposition"] isEqual:@"not_started"] && imcoreCalls.count == 0,
              @"Non-UUID request id is refused");

        kGuardRootReady = NO;
        expectRefused(@"mark-chat-read-exact", baseParams(nil), @"Guard root not ready");
        kGuardRootReady = YES;

        NSString *clientGuid = NSUUID.UUID.UUIDString;
        NSDictionary *trackedReply = baseParams(@{@"selectedMessageGuid": @"parent-guid", @"message": @"reply",
                                                  @"clientMessageGuid": clientGuid});
        NSString *revokedReply = stagePermit();
        [NSFileManager.defaultManager removeItemAtPath:guardFile(revokedReply, @"permit") error:nil];
        check([run(revokedReply, @"send-reply-exact", trackedReply)[@"delivery_disposition"] isEqual:@"not_started"],
              @"Tracked reply without a permit is not started");
        NSDictionary *retried = run(stagePermit(), @"send-reply-exact", trackedReply);
        check([retried[@"success"] boolValue] && [retried[@"data"][@"messageGuid"] isEqual:clientGuid]
                  && imcoreCalls.count == 1,
              @"Retry with a fresh permit reuses the caller GUID");

        NSString *fileId = stagePermit();
        NSString *bodyId = stagePermit();
        NSDictionary *wrongId = envelope(bodyId, @"mark-chat-read-exact", baseParams(nil));
        queueEnvelope(fileId, wrongId);
        scanV2Inbox();
        checkRefusal(fileId, outbox(fileId), @"Mismatch on fresh request");
        queueEnvelope(prior, wrongId);
        scanV2Inbox();
        checkUncertain(outbox(prior), @"Mismatch after entry");
        setMode(priorDir, 0000);
        queueEnvelope(prior, wrongId);
        scanV2Inbox();
        checkUncertain(outbox(prior), @"Mismatch with unreadable entry");
        queueEnvelope(prior, @{@"id": prior, @"action": @"mark-chat-read-exact", @"params": baseParams(nil)});
        scanV2Inbox();
        checkUncertain(outbox(prior), @"Missing version with unreadable entry");
        setMode(priorDir, 0700);
        check(exists(bodyId, @"permit"), @"Mismatch preserves the body id's permit");

        NSUInteger revokesWon = 0, entriesWon = 0;
        for (NSString *action in cases) {
            NSArray *spec = cases[action];
            NSUInteger canceledBefore = revokesWon, enteredBefore = entriesWon;
            for (NSInteger round = 0; round < 40; round++) {
                NSString *raced = stagePermit();
                queueEnvelope(raced, envelope(raced, action, spec[0]));
                dispatch_semaphore_t go = dispatch_semaphore_create(0);
                dispatch_group_t group = dispatch_group_create();
                __block BOOL canceled = NO;
                dispatch_group_async(group, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                    dispatch_semaphore_wait(go, DISPATCH_TIME_FOREVER);
                    canceled = renamex_np(guardFile(raced, @"permit").fileSystemRepresentation,
                                          guardFile(raced, @"revoked").fileSystemRepresentation, RENAME_EXCL) == 0;
                });
                __block BOOL attemptedEntry = NO;
                beforeEntryRename = ^{
                    attemptedEntry = YES;
                    if (round != 1) dispatch_semaphore_signal(go);
                    if (round == 0) dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
                };
                scanV2Inbox();
                beforeEntryRename = nil;
                dispatch_semaphore_signal(go);
                dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
                check(attemptedEntry, [action stringByAppendingString:@" reached the entry rename"]);
                NSDictionary *response = outbox(raced);
                check(exists(raced, @"revoked") == canceled && exists(raced, @"entered") != canceled
                      && !exists(raced, @"permit"), [action stringByAppendingString:@" has exactly one winner"]);
                if (canceled) {
                    revokesWon++;
                    check([response[@"delivery_disposition"] isEqual:@"not_started"] && imcoreCalls.count == 0,
                          [action stringByAppendingString:@" revoke calls nothing"]);
                } else {
                    entriesWon++;
                    check([response[@"success"] boolValue] && [imcoreCalls isEqual:@[spec[2]]],
                          [action stringByAppendingString:@" entry runs exactly once"]);
                }
            }
            check(revokesWon > canceledBefore && entriesWon > enteredBefore,
                  [action stringByAppendingString:@" exercises both outcomes"]);
        }

        NSString *oldInstance = kHelperInstanceId;
        kHelperInstanceId = NSUUID.UUID.UUIDString;
        NSString *stale = stagePermit();
        NSDictionary *staleResponse = runQueued(stale, @"mark-chat-read-exact",
                                                baseParams(@{@"helperInstanceId": oldInstance}));
        checkRefusal(stale, staleResponse, @"Queued request for a replaced helper instance");
        NSString *fresh = stagePermit();
        NSDictionary *freshResponse = runQueued(fresh, @"mark-chat-read-exact", baseParams(nil));
        check([freshResponse[@"success"] boolValue] && [imcoreCalls isEqual:@[@"read"]]
                  && [freshResponse[@"data"][@"helper_instance_id"] isEqual:kHelperInstanceId],
              @"Queued request for the current instance runs once");

        NSString *orphanClaim = [kRpcInDir stringByAppendingPathComponent:
            [NSString stringWithFormat:@"%@.processing.%d", fresh, getpid()]];
        [NSData.data writeToFile:orphanClaim atomically:NO];
        scanV2Inbox();
        check(![NSFileManager.defaultManager fileExistsAtPath:orphanClaim], @"Orphaned claim is cleaned up");
        for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:kRpcInDir error:nil]) {
            [NSFileManager.defaultManager removeItemAtPath:[kRpcInDir stringByAppendingPathComponent:name] error:nil];
        }
        check(exists(fresh, @"entered") && !exists(fresh, @"permit"), @"Queue cleanup keeps the entered marker");
        kHelperInstanceId = NSUUID.UUID.UUIDString;
        for (NSString *instance in @[kHelperInstanceId, oldInstance]) {
            NSDictionary *replayed = runQueued(fresh, @"mark-chat-read-exact",
                                               baseParams(@{@"helperInstanceId": instance}));
            check(![replayed[@"success"] boolValue]
                      && [replayed[@"delivery_disposition"] isEqual:@"may_have_completed"]
                      && imcoreCalls.count == 0,
                  @"An entered request queued again after a restart may have completed and never reruns");
        }

        NSString *debugLogPath = [home stringByAppendingPathComponent:@".imsg-bridge.log"];
        kDebugLogFile = debugLogPath;
        kDebugLogRotated = [debugLogPath stringByAppendingString:@".1"];
        NSString *sentinel = @"TAPBACK_BODY_SENTINEL_9f3c";
        part.partText = sentinel;
        NSString *okTapback = stagePermit();
        NSDictionary *okTapbackResp = runQueued(okTapback, @"tapback-exact", tapbackParams());
        check([okTapbackResp[@"success"] boolValue] && [imcoreCalls isEqual:@[@"send"]],
              @"Guarded tapback succeeds with debug logging enabled");
        NSString *revokedTapback = stagePermit();
        check(renamex_np(guardFile(revokedTapback, @"permit").fileSystemRepresentation,
                         guardFile(revokedTapback, @"revoked").fileSystemRepresentation,
                         RENAME_EXCL) == 0,
              @"Revoke tapback permit exclusively");
        NSDictionary *revokedTapbackResp = runQueued(revokedTapback, @"tapback-exact", tapbackParams());
        check(![revokedTapbackResp[@"success"] boolValue]
                  && [revokedTapbackResp[@"delivery_disposition"] isEqual:@"not_started"]
                  && imcoreCalls.count == 0,
              @"Revoked guarded tapback returns not_started");
        chatLacksSend = YES;
        NSString *refusedTapback = stagePermit();
        NSDictionary *refusedTapbackResp = runQueued(refusedTapback, @"tapback-exact", tapbackParams());
        checkRefusal(refusedTapback, refusedTapbackResp, @"Refused guarded tapback without sendMessage:");
        chatLacksSend = NO;
        part.partText = nil;
        NSString *logText = [NSString stringWithContentsOfFile:debugLogPath
                                                      encoding:NSUTF8StringEncoding error:nil];
        check(logText.length > 0 && [logText containsString:@"handleSendReaction: target="]
                  && [logText containsString:@"handleSendReaction: dispatched"],
              @"Debug log recorded reaction diagnostics");
        check(![logText containsString:sentinel],
              @"Successful, revoked and refused tapbacks never write parent message text to debug log");
        kDebugLogFile = nil;
        kDebugLogRotated = nil;

        [rpcInboxTimer invalidate];
        rpcInboxTimer = nil;
        NSString *badHome = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        kCommandFile = [badHome stringByAppendingPathComponent:@".imsg-command.json"];
        kRpcDir = [badHome stringByAppendingPathComponent:@".imsg-rpc"];
        kRpcInDir = [kRpcDir stringByAppendingPathComponent:@"in"];
        kRpcOutDir = [kRpcDir stringByAppendingPathComponent:@"out"];
        kRpcGuardDir = [kRpcDir stringByAppendingPathComponent:@"guard"];
        [NSFileManager.defaultManager createDirectoryAtPath:kRpcDir withIntermediateDirectories:YES
                                                 attributes:@{NSFilePosixPermissions: @0700} error:nil];
        [NSData.data writeToFile:kRpcGuardDir atomically:NO];
        startV2InboxWatcher();
        check(rpcInboxTimer != nil && !kGuardRootReady, @"Bad guard root keeps the ordinary inbox watcher");
        check(![handleStatus(2, @{})[@"guarded_actions"] boolValue], @"Status reports guarded actions off");
        queueEnvelope(@"ordinary-status", @{@"id": @"ordinary-status", @"action": @"status"});
        scanV2Inbox();
        check([outbox(@"ordinary-status")[@"success"] boolValue], @"Ordinary v2 requests still run");
        NSString *blocked = NSUUID.UUID.UUIDString;
        NSDictionary *blockedResponse = runQueued(blocked, @"mark-chat-read-exact", baseParams(nil));
        checkUncertain(blockedResponse, @"A file in place of the root obscures prior entry");
        [rpcInboxTimer invalidate];
        rpcInboxTimer = nil;
        [NSFileManager.defaultManager removeItemAtPath:kRpcGuardDir error:nil];
        startV2InboxWatcher();
        check(kGuardRootReady && [handleStatus(3, @{})[@"guarded_actions"] boolValue],
              @"A sound guard root enables guarded actions");
        [rpcInboxTimer invalidate];
        rpcInboxTimer = nil;

        [NSFileManager.defaultManager removeItemAtPath:home error:nil];
        [NSFileManager.defaultManager removeItemAtPath:badHome error:nil];
        fprintf(stderr, "Guarded action tests: %lu failure(s); race won by revoke %lu, by entry %lu\n",
                (unsigned long)failures, (unsigned long)revokesWon, (unsigned long)entriesWon);
    }
    return failures ? 1 : 0;
}
