#pragma mark - Guarded Exact Actions

static id safelyReadObjectSelector(id object, SEL selector);

typedef NS_ENUM(NSInteger, GuardEntryState) {
    GuardEntryAbsent,
    GuardEntryEntered,
    GuardEntryUnobservable,
};

@interface IMsgGuard : NSObject
@property (nonatomic, copy) NSString *requestId;
@property (nonatomic, copy) NSString *instanceId;
@property (nonatomic, copy) id chatGuid;
@property (nonatomic, copy) id expectedParticipants;
@property (nonatomic, copy) NSString *targetGuid;
@property (nonatomic, strong) id chat;
@property (nonatomic, copy) NSString *method;
@property (nonatomic, copy) NSString *error;
@property (nonatomic, assign) BOOL entered;
@property (nonatomic, assign) GuardEntryState priorEntry;
@end

@implementation IMsgGuard
@end

static BOOL kGuardRootReady = NO;

static int (*gGuardDirectorySync)(int) = fsync;

static id findExactExistingChat(id chatGuid, id expectedParticipants, NSString **outErr);

static NSArray<NSString *> *guardedActionNames(void) {
    return @[@"mark-chat-read-exact", @"mark-chat-unread-exact",
             @"delete-chat-recoverable-exact", @"delete-message-exact",
             @"tapback-exact", @"send-reply-exact", @"edit-message-exact"];
}

static BOOL guardRequestIdIsSafe(NSString *requestId) {
    return [requestId isKindOfClass:[NSString class]] && requestId.length == 36
        && [[NSUUID alloc] initWithUUIDString:requestId] != nil;
}

static NSString *guardMarkerPath(NSString *requestId, NSString *name) {
    return [[kRpcGuardDir stringByAppendingPathComponent:requestId]
        stringByAppendingPathComponent:name];
}

static GuardEntryState probeGuardEntry(NSString *requestId, BOOL *canEnter) {
    if (canEnter) *canEnter = NO;
    if (!guardRequestIdIsSafe(requestId)) return GuardEntryAbsent;
    RPCDirectoryState root = rpcDirectoryState(kRpcGuardDir);
    if (root != RPCDirectorySecure && root != RPCDirectoryWrongMode) return GuardEntryUnobservable;
    RPCDirectoryState dir = rpcDirectoryState([kRpcGuardDir stringByAppendingPathComponent:requestId]);
    if (dir == RPCDirectoryMissing && root == RPCDirectorySecure) return GuardEntryAbsent;
    if (dir != RPCDirectorySecure && dir != RPCDirectoryWrongMode) return GuardEntryUnobservable;

    struct stat st;
    if (lstat(guardMarkerPath(requestId, @"entered").fileSystemRepresentation, &st) == 0) {
        return GuardEntryEntered;
    }
    if (errno != ENOENT) return GuardEntryUnobservable;
    if (root == RPCDirectorySecure && dir == RPCDirectorySecure) {
        if (canEnter) *canEnter = kGuardRootReady;
    } else if (lstat(guardMarkerPath(requestId, @"permit").fileSystemRepresentation, &st) != 0
               || !S_ISREG(st.st_mode) || st.st_uid != getuid()) {
        return GuardEntryUnobservable;
    }
    return GuardEntryAbsent;
}

static NSString *guardRefusalDisposition(NSString *requestId) {
    return probeGuardEntry(requestId, NULL) == GuardEntryAbsent ? @"not_started" : @"may_have_completed";
}

static BOOL checkGuardEntry(IMsgGuard *guard) {
    BOOL canEnter = NO;
    guard.priorEntry = probeGuardEntry(guard.requestId, &canEnter);
    if (canEnter) return YES;
    if (!guardRequestIdIsSafe(guard.requestId)) guard.error = @"Guarded request id is not a UUID";
    else if (guard.priorEntry == GuardEntryEntered) guard.error = @"Guarded request was already entered";
    else if (guard.priorEntry == GuardEntryUnobservable) guard.error = @"Cannot verify prior guard entry";
    else guard.error = @"Guard directory is missing or unsafe";
    return NO;
}

static BOOL consumeGuardPermit(IMsgGuard *guard) {
    if (!kHelperInstanceId.length || ![guard.instanceId isEqualToString:kHelperInstanceId]) {
        guard.error = @"helperInstanceId does not match this helper";
        return NO;
    }
    if (!checkGuardEntry(guard)) return NO;
    NSString *requestId = guard.requestId;
    NSString *dir = [kRpcGuardDir stringByAppendingPathComponent:requestId];
    NSString *permit = guardMarkerPath(requestId, @"permit");
    NSString *entered = guardMarkerPath(requestId, @"entered");
    if (renamex_np(permit.fileSystemRepresentation, entered.fileSystemRepresentation,
                   RENAME_EXCL) != 0) {
        int renameErrno = errno;
        if (renameErrno == EEXIST) guard.priorEntry = GuardEntryEntered;
        guard.error = renameErrno == ENOENT
            ? @"Guard permit is missing, revoked or already used"
            : [NSString stringWithFormat:@"Could not consume guard permit (errno=%d)", renameErrno];
        return NO;
    }
    guard.entered = YES;
    int fd = open(dir.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_NOFOLLOW);
    BOOL durable = fd >= 0 && gGuardDirectorySync(fd) == 0;
    if (fd >= 0) close(fd);
    if (!durable) {
        guard.error = @"Could not make the guard entry durable; action was not dispatched";
        return NO;
    }
    debugLog(@"guard entered id=%@", requestId);
    return YES;
}

static BOOL guardEnter(IMsgGuard *guard, NSString *method) {
    if (!guard) return YES;
    guard.method = method;
    NSString *err = nil;
    id current = findExactExistingChat(guard.chatGuid, guard.expectedParticipants, &err);
    if (!current || current != guard.chat) {
        guard.error = [NSString stringWithFormat:@"Chat changed before the action: %@",
                       err ?: @"a different chat now has this GUID"];
        return NO;
    }
    if (guard.targetGuid && !storedMessageBelongsToChat(current, guard.targetGuid)) {
        guard.error = @"Target message is no longer stored in this chat";
        return NO;
    }
    return consumeGuardPermit(guard);
}

static id findExactExistingChat(id chatGuid, id expectedParticipants, NSString **outErr) {
    if (![chatGuid isKindOfClass:[NSString class]] || ![chatGuid containsString:@";"]) {
        *outErr = @"chatGuid must be a service-qualified chat GUID";
        return nil;
    }
    if (![expectedParticipants isKindOfClass:[NSArray class]]
        || [expectedParticipants count] == 0) {
        *outErr = @"expectedParticipants must be a non-empty array";
        return nil;
    }
    for (id participant in expectedParticipants) {
        if (![participant isKindOfClass:[NSString class]] || ![participant length]) {
            *outErr = @"expectedParticipants must contain non-empty strings";
            return nil;
        }
    }
    Class registryClass = NSClassFromString(@"IMChatRegistry");
    id registry = [registryClass respondsToSelector:@selector(sharedInstance)]
        ? [registryClass performSelector:@selector(sharedInstance)] : nil;
    SEL existing = @selector(existingChatWithGUID:);
    id chat = [registry respondsToSelector:existing]
        ? [registry performSelector:existing withObject:chatGuid] : nil;
    id guid = safelyReadObjectSelector(chat, @selector(guid));
    if (!chat || ![guid isKindOfClass:[NSString class]] || ![guid isEqualToString:chatGuid]) {
        *outErr = @"Chat not found";
        return nil;
    }
    id participants = safelyReadObjectSelector(chat, @selector(participants));
    if (![participants isKindOfClass:[NSArray class]]) {
        *outErr = @"Chat participants are unavailable";
        return nil;
    }
    NSMutableArray *roster = [NSMutableArray array];
    for (id handle in participants) {
        id handleId = safelyReadObjectSelector(handle, @selector(ID));
        if (![handleId isKindOfClass:[NSString class]]) {
            *outErr = @"Chat participant has no ID";
            return nil;
        }
        [roster addObject:handleId];
    }
    NSArray *sortedRoster = [roster sortedArrayUsingSelector:@selector(compare:)];
    NSArray *sortedExpected = [expectedParticipants sortedArrayUsingSelector:@selector(compare:)];
    if (![sortedRoster isEqualToArray:sortedExpected]) {
        *outErr = @"Chat participants do not match expectedParticipants";
        return nil;
    }
    return chat;
}
