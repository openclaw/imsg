#pragma mark - Mutate Handlers (v2)

// A self-chat has both a sent message and a received echo with different GUIDs.
// IMCore accepts mutation calls for the echo but silently leaves the sent copy unchanged.
static NSString *messageMutationOwnershipError(id item) {
    NSArray *candidates = @[
        safelyReadObjectSelector(item, @selector(messageItem)) ?: [NSNull null],
        safelyReadObjectSelector(item, @selector(_imMessageItem)) ?: [NSNull null],
        safelyReadObjectSelector(item, @selector(message)) ?: [NSNull null],
        item
    ];
    for (id candidate in candidates) {
        SEL selector = NSSelectorFromString(@"isFromMe");
        if (![candidate respondsToSelector:selector]) continue;
        @try {
            BOOL fromMe = ((BOOL (*)(id, SEL))objc_msgSend)(candidate, selector);
            if (fromMe) return nil;
            return @"Cannot edit or unsend a received message. In a self-chat, select the sent copy (is_from_me=true), not its received echo.";
        } @catch (__unused NSException *exception) {
            // Try another backing object when a proxy cannot supply this property.
        }
    }
    return @"Cannot verify that this message was sent by you; edit or unsend was not dispatched.";
}

/// `edit-message`: rewrite an existing message via the edit selector
/// appropriate for the running macOS. Preserves BB's "Compatability" typo.
static NSDictionary *handleEditMessage(NSInteger requestId, NSDictionary *params,
                                       IMsgGuard *guard) {
    NSString *chatGuid = params[@"chatGuid"];
    NSString *messageGuid = params[@"messageGuid"];
    NSString *newText = params[@"editedMessage"];
    NSString *bcText = params[@"backwardsCompatibilityMessage"]
                     ?: params[@"backwardCompatibilityMessage"];
    NSNumber *partIndexNum = params[@"partIndex"];
    NSInteger partIndex = partIndexNum ? [partIndexNum integerValue] : 0;

    if (!chatGuid.length) return errorResponse(requestId, @"Missing chatGuid");
    if (!messageGuid.length) return errorResponse(requestId, @"Missing messageGuid");
    if (!newText.length) return errorResponse(requestId, @"Missing editedMessage");
    if (!bcText) bcText = newText;

    IMChat *chat = guard ? guard.chat : resolveChatByGuid(chatGuid);
    if (!chat) {
        return errorResponse(requestId,
            [NSString stringWithFormat:@"Chat not found: %@", chatGuid]);
    }
    if (!gHasEditMessageItemTranslation && !gHasEditMessageItem && !gHasEditMessage) {
        return errorResponse(requestId, @"No edit-message selector available on this macOS");
    }

    NSAttributedString *newBody = buildPlainAttributed(newText, partIndex);
    // backwardCompatabilityText: must be an NSAttributedString; passing a plain
    // NSString makes editMessageItem: silently bail (no edit, no error).
    NSAttributedString *bcBody = [[NSAttributedString alloc] initWithString:bcText];

    id item = findMessageItem(chat, messageGuid);
    if (!item) {
        return errorResponse(requestId,
            [NSString stringWithFormat:@"Message not found: %@", messageGuid]);
    }

    NSString *ownershipError = messageMutationOwnershipError(item);
    if (ownershipError) return errorResponse(requestId, ownershipError);

    SEL translationSel = @selector(editMessageItem:atPartIndex:withNewPartText:newPartTranslation:backwardCompatabilityText:);
    SEL itemSel = @selector(editMessageItem:atPartIndex:withNewPartText:backwardCompatabilityText:);
    SEL messageSel = @selector(editMessage:atPartIndex:withNewPartText:backwardCompatabilityText:);
    SEL editSelector = NULL;
    if (gHasEditMessageItemTranslation && [chat respondsToSelector:translationSel]) {
        editSelector = translationSel;
    } else if (gHasEditMessageItem && [chat respondsToSelector:itemSel]) {
        editSelector = itemSel;
    } else if (gHasEditMessage && [chat respondsToSelector:messageSel]) {
        editSelector = messageSel;
    }
    NSMethodSignature *sig = editSelector ? [chat methodSignatureForSelector:editSelector] : nil;
    BOOL signatureOk = sig && sig.numberOfArguments >= 6;
    for (NSUInteger i = 2; signatureOk && i < sig.numberOfArguments; i++) {
        const char *type = [sig getArgumentTypeAtIndex:i];
        signatureOk = i == 3 ? strcmp(type, @encode(NSInteger)) == 0 : type[0] == '@';
    }
    if (!signatureOk) {
        return errorResponse(requestId, @"This chat does not implement a usable edit selector");
    }
    BOOL editsMessage = sel_isEqual(editSelector, messageSel);
    id editTarget = editsMessage
        ? safelyReadObjectSelector(item, @selector(message))
        : ([item respondsToSelector:@selector(messageItem)]
            ? safelyReadObjectSelector(item, @selector(messageItem)) : item);
    if (!editTarget) {
        return errorResponse(requestId,
            [NSString stringWithFormat:@"Message object not found: %@", messageGuid]);
    }
    if (!guardEnter(guard, NSStringFromSelector(editSelector))) {
        return errorResponse(requestId, guard.error);
    }

    @try {
        NSInteger localPartIndex = partIndex;
        NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
        [inv setSelector:editSelector];
        [inv setTarget:chat];
        __unsafe_unretained id targetArg = editTarget;
        [inv setArgument:&targetArg atIndex:2];
        [inv setArgument:&localPartIndex atIndex:3];
        __unsafe_unretained NSAttributedString *newBodyArg = newBody;
        [inv setArgument:&newBodyArg atIndex:4];
        NSInteger bcIndex = 5;
        if (sel_isEqual(editSelector, translationSel)) {
            id translationArg = nil;
            [inv setArgument:&translationArg atIndex:5];
            bcIndex = 6;
        }
        __unsafe_unretained NSAttributedString *bcArg = bcBody;
        [inv setArgument:&bcArg atIndex:bcIndex];
        [inv invoke];
    } @catch (NSException *ex) {
        return errorResponse(requestId, ex.reason ?: @"edit-message failed");
    }

    return successResponse(requestId, @{
        @"chatGuid": chatGuid,
        @"messageGuid": messageGuid,
        @"queued": @YES
    });
}

/// `unsend-message`: retract a part of a sent message via retractMessagePart:.
static NSDictionary *handleUnsendMessage(NSInteger requestId, NSDictionary *params) {
    NSString *chatGuid = params[@"chatGuid"];
    NSString *messageGuid = params[@"messageGuid"];
    NSNumber *partIndexNum = params[@"partIndex"];
    NSInteger partIndex = partIndexNum ? [partIndexNum integerValue] : 0;

    if (!chatGuid.length) return errorResponse(requestId, @"Missing chatGuid");
    if (!messageGuid.length) return errorResponse(requestId, @"Missing messageGuid");

    IMChat *chat = resolveChatByGuid(chatGuid);
    if (!chat) {
        return errorResponse(requestId,
            [NSString stringWithFormat:@"Chat not found: %@", chatGuid]);
    }
    if (!gHasRetractMessagePart) {
        return errorResponse(requestId, @"retractMessagePart: not available on this macOS");
    }

    id target = findMessagePart(chat, messageGuid, partIndex);
    if (!target) {
        return errorResponse(requestId,
            [NSString stringWithFormat:@"Message part not found: %ld", (long)partIndex]);
    }

    NSString *ownershipError = messageMutationOwnershipError(target);
    if (ownershipError) return errorResponse(requestId, ownershipError);

    @try {
        [chat performSelector:@selector(retractMessagePart:) withObject:target];
    } @catch (NSException *ex) {
        return errorResponse(requestId, ex.reason ?: @"unsend-message failed");
    }

    return successResponse(requestId, @{
        @"chatGuid": chatGuid,
        @"messageGuid": messageGuid,
        @"queued": @YES
    });
}

/// `delete-message`: remove a single message from the chat. `deleteChatItems:`
/// silently ignores anything but the chat's own loaded transcript items, so an
/// older message is loaded into the transcript and every part is deleted.
static NSDictionary *handleDeleteMessage(NSInteger requestId, NSDictionary *params,
                                         IMsgGuard *guard) {
    NSString *chatGuid = params[@"chatGuid"];
    NSString *messageGuid = params[@"messageGuid"];

    if (!chatGuid.length) return errorResponse(requestId, @"Missing chatGuid");
    if (!messageGuid.length) return errorResponse(requestId, @"Missing messageGuid");

    IMChat *chat = guard ? guard.chat : resolveChatByGuid(chatGuid);
    if (!chat) {
        return errorResponse(requestId,
            [NSString stringWithFormat:@"Chat not found: %@", chatGuid]);
    }

    SEL sel = @selector(deleteChatItems:);
    if (![chat respondsToSelector:sel]) {
        return errorResponse(requestId, @"deleteChatItems: not available");
    }

    id message = nil;
    loadParentFirstChatItem(messageGuid, &message);
    if (!message && !findMessageItem(chat, messageGuid)) {
        return notStartedResponse(requestId,
            [NSString stringWithFormat:@"Message not found: %@", messageGuid]);
    }
    id messageItem = safelyReadObjectSelector(message, @selector(_imMessageItem));
    Class associatedClass = NSClassFromString(@"IMAssociatedMessageItem");
    if (associatedClass && [messageItem isKindOfClass:associatedClass]) {
        return notStartedResponse(requestId, [NSString stringWithFormat:
            @"Tapbacks and other reactions can't be deleted on their own: %@", messageGuid]);
    }

    NSArray *parts = findLoadedChatItems(chat, messageGuid);
    if (parts.count == 0 && loadChatItemsAroundMessage(chat, messageGuid)) {
        for (NSInteger attempts = 0; attempts < 20 && parts.count == 0; attempts++) {
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode
                                     beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
            parts = findLoadedChatItems(chat, messageGuid);
        }
    }
    if (parts.count == 0) {
        return notStartedResponse(requestId, [NSString stringWithFormat:
            @"Couldn't load this message in Messages; open the conversation in Messages "
            "and delete it there: %@", messageGuid]);
    }
    Class retractionClass = NSClassFromString(@"IMMessageRetractionChatItem");
    for (id part in parts) {
        if (retractionClass && [part isKindOfClass:retractionClass]) {
            return notStartedResponse(requestId, [NSString stringWithFormat:
                @"Messages with an unsent part can't be deleted: %@", messageGuid]);
        }
    }

    if (guard && ![chat respondsToSelector:sel]) {
        return notStartedResponse(requestId, @"deleteChatItems: not available");
    }
    if (!guardEnter(guard, @"deleteChatItems:")) return errorResponse(requestId, guard.error);
    @try {
        [chat performSelector:sel withObject:parts];
    } @catch (NSException *ex) {
        return errorResponse(requestId, ex.reason ?: @"delete-message failed");
    }

    return successResponse(requestId, @{
        @"chatGuid": chatGuid, @"messageGuid": messageGuid, @"queued": @YES
    });
}

