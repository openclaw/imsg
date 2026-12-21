#pragma mark - Guarded Exact Handlers (v2)

static NSDictionary *handleMarkChatReadExact(IMsgGuard *guard) {
    id chat = guard.chat;
    if (![chat respondsToSelector:@selector(markAllMessagesAsRead)]) {
        return errorResponse(0, @"markAllMessagesAsRead not available");
    }
    if (!guardEnter(guard, @"markAllMessagesAsRead")) return errorResponse(0, guard.error);
    [chat performSelector:@selector(markAllMessagesAsRead)];
    return successResponse(0, @{@"chatGuid": [chat guid], @"marked_as_read": @YES});
}

static NSDictionary *handleMarkChatUnreadExact(IMsgGuard *guard) {
    id chat = guard.chat;
    if (![chat respondsToSelector:@selector(markLastMessageAsUnread)]) {
        return errorResponse(0, @"markLastMessageAsUnread not available");
    }
    if (!guardEnter(guard, @"markLastMessageAsUnread")) return errorResponse(0, guard.error);
    [chat performSelector:@selector(markLastMessageAsUnread)];
    return successResponse(0, @{@"chatGuid": [chat guid], @"marked_as_unread": @YES});
}

static NSDictionary *handleDeleteChatRecoverableExact(IMsgGuard *guard) {
    Class registryClass = NSClassFromString(@"IMChatRegistry");
    id registry = [registryClass respondsToSelector:@selector(sharedInstance)]
        ? [registryClass performSelector:@selector(sharedInstance)] : nil;
    SEL recoverable = NSSelectorFromString(
        @"moveMessagesInChatsToRecentlyDeleted:deleteDate:synchronously:completionHandler:");
    if (![registry respondsToSelector:recoverable]) {
        return errorResponse(0, @"Recently Deleted is unavailable; chat was not deleted");
    }
    if (!guardEnter(guard, NSStringFromSelector(recoverable))) return errorResponse(0, guard.error);
    ((void (*)(id, SEL, NSArray *, NSDate *, BOOL, id))objc_msgSend)(
        registry, recoverable, @[guard.chat], [NSDate date], YES, nil);
    return successResponse(0, @{
        @"chatGuid": [guard.chat guid], @"deleted": @YES, @"recoverable": @YES
    });
}

static NSDictionary *dispatchGuardedAction(NSString *requestId, NSString *action,
                                           NSDictionary *params) {
    IMsgGuard *guard = [IMsgGuard new];
    guard.requestId = requestId;
    NSDictionary *result = nil;
    @try {
        if (!checkGuardEntry(guard)) {
            result = errorResponse(0, guard.error);
        } else if (![params isKindOfClass:[NSDictionary class]]) {
            result = errorResponse(0, @"Invalid guarded action parameters");
        } else if (![params[@"helperInstanceId"] isKindOfClass:[NSString class]]
                   || !kHelperInstanceId.length
                   || ![params[@"helperInstanceId"] isEqualToString:kHelperInstanceId]) {
            result = errorResponse(0, @"helperInstanceId does not match this helper");
        }
        NSString *err = nil;
        if (!result) {
            guard.instanceId = params[@"helperInstanceId"];
            guard.chatGuid = params[@"chatGuid"];
            guard.expectedParticipants = params[@"expectedParticipants"];
            guard.chat = findExactExistingChat(guard.chatGuid, guard.expectedParticipants, &err);
            if (!guard.chat) result = errorResponse(0, err);
        }
        NSString *targetKey = nil;
        if ([action isEqualToString:@"tapback-exact"] || [action isEqualToString:@"send-reply-exact"]) {
            targetKey = @"selectedMessageGuid";
        } else if ([action isEqualToString:@"edit-message-exact"]
                   || [action isEqualToString:@"delete-message-exact"]) {
            targetKey = @"messageGuid";
        }
        if (!result && targetKey) {
            id target = params[targetKey];
            NSString *targetGuid = nil;
            NSInteger partIndex = 0;
            if (![target isKindOfClass:[NSString class]] || ![target length]
                || !resolveMessagePartTarget(target, &targetGuid, &partIndex)) {
                result = errorResponse(0, [NSString stringWithFormat:@"Missing %@", targetKey]);
            } else if (!storedMessageBelongsToChat(guard.chat, targetGuid)) {
                result = errorResponse(0, @"Target message is not stored in this chat");
            } else {
                guard.targetGuid = targetGuid;
            }
        }
        if (!result) {
            if ([action isEqualToString:@"mark-chat-read-exact"]) {
                result = handleMarkChatReadExact(guard);
            } else if ([action isEqualToString:@"mark-chat-unread-exact"]) {
                result = handleMarkChatUnreadExact(guard);
            } else if ([action isEqualToString:@"delete-chat-recoverable-exact"]) {
                result = handleDeleteChatRecoverableExact(guard);
            } else if ([action isEqualToString:@"delete-message-exact"]) {
                result = handleDeleteMessage(0, params, guard);
            } else if ([action isEqualToString:@"tapback-exact"]) {
                result = handleSendReaction(0, params, guard);
            } else if ([action isEqualToString:@"send-reply-exact"]) {
                result = params[@"sendAt"] || params[@"richLinkPreview"] || [params[@"ddScan"] boolValue]
                    ? errorResponse(0, @"send-reply-exact sends a plain threaded reply only")
                    : handleSendMessage(0, params, guard);
            } else if ([action isEqualToString:@"edit-message-exact"]) {
                result = handleEditMessage(0, params, guard);
            } else {
                result = errorResponse(0, [NSString stringWithFormat:@"Unknown action: %@", action]);
            }
        }
    } @catch (NSException *exception) {
        result = errorResponse(0, [NSString stringWithFormat:@"%@ failed: %@",
                                   action, exception.reason]);
    }

    BOOL ok = [result[@"success"] boolValue];
    if (ok && guard.entered) {
        NSMutableDictionary *data = [result mutableCopy];
        data[@"method"] = guard.method;
        data[@"helper_instance_id"] = kHelperInstanceId;
        return data;
    }
    NSMutableDictionary *failure = [(result ?: errorResponse(0, @"Guarded action failed")) mutableCopy];
    if (ok) failure[@"error"] = @"Guarded handler finished without entering its guard";
    failure[@"success"] = @NO;
    BOOL uncertain = guard.entered || guard.priorEntry != GuardEntryAbsent || ok;
    failure[@"delivery_disposition"] = uncertain ? @"may_have_completed" : guardRefusalDisposition(requestId);
    if (guard.entered) {
        failure[@"helper_instance_id"] = kHelperInstanceId;
        if (guard.method) failure[@"method"] = guard.method;
    }
    debugLog(@"guarded %@ id=%@ refused entered=%d: %@",
             action, requestId, guard.entered, failure[@"error"]);
    return failure;
}
