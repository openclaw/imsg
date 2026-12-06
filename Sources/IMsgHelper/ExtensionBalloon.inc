// Balloons for third-party iMessage app extensions (`send-balloon`).
//
// The payload has the keys Messages stores when an extension sends with
// `MSConversation sendMessage:`. With `replaceMessageGuid` the message is an
// MSSession update: associated type 2 pointing at the original balloon, with
// the same sessionIdentifier, so Messages collapses it into that bubble.
//
// `ExtensionBalloonRequest.validate()` in Swift checks the input first. The
// helper repeats only the checks that stop misuse: Apple's balloons are
// refused, and a replaced balloon must be ours, in this chat, and from the
// same extension.

static NSString *const kExtensionBalloonPrefix =
    @"com.apple.messages.MSMessageExtensionBalloonPlugin:";

/// `<prefix><team>:<bundle id>`, refusing Apple's team and `com.apple.` bundles.
static BOOL isThirdPartyExtensionBalloonID(NSString *balloonID) {
    if (![balloonID hasPrefix:kExtensionBalloonPrefix]) return NO;
    NSArray<NSString *> *parts = [[balloonID substringFromIndex:kExtensionBalloonPrefix.length]
        componentsSeparatedByString:@":"];
    if (parts.count != 2 || !parts[0].length || !parts[1].length) return NO;
    return ![parts[0] isEqualToString:@"0000000000"]
        && ![parts[1].lowercaseString hasPrefix:@"com.apple."];
}

static NSString *extensionBalloonBundleID(id item) {
    NSArray *candidates = @[
        item,
        safelyReadObjectSelector(item, @selector(messageItem)) ?: [NSNull null],
        safelyReadObjectSelector(item, @selector(_imMessageItem)) ?: [NSNull null],
        safelyReadObjectSelector(item, @selector(message)) ?: [NSNull null],
    ];
    for (id candidate in candidates) {
        id value = safelyReadObjectSelector(candidate, NSSelectorFromString(@"balloonBundleID"));
        if ([value isKindOfClass:[NSString class]]) return value;
    }
    return nil;
}

/// Why `replaceGuid` can't be updated from this chat, or nil when it can.
static NSString *extensionBalloonReplaceTargetError(IMChat *chat,
                                                     NSString *replaceGuid,
                                                     NSString *balloonID) {
    if (!stickerMessageBelongsToChat(chat, replaceGuid)) {
        return [NSString stringWithFormat:@"replaceMessageGuid is not in this chat: %@", replaceGuid];
    }
    id item = findMessageItem(chat, replaceGuid);
    if (!item) return [NSString stringWithFormat:@"Message not found: %@", replaceGuid];
    if (messageMutationOwnershipError(item)) return @"replaceMessageGuid must be a message you sent";
    if (![extensionBalloonBundleID(item) isEqualToString:balloonID]) {
        return @"replaceMessageGuid is not a balloon from this extension";
    }
    return nil;
}

static NSData *archiveExtensionBalloonEnvelope(NSURL *url,
                                               NSUUID *sessionIdentifier,
                                               NSString *appName,
                                               NSString *summary,
                                               NSString *caption,
                                               NSString *subcaption,
                                               NSError **outError) {
    NSData *liveLayoutInfo = archivePollLiveLayoutInfo(outError);
    if (!liveLayoutInfo.length) return nil;
    // Messages stores all six template keys, empty when unused.
    NSDictionary *userInfo = @{
        @"caption": caption ?: summary,
        @"subcaption": subcaption ?: @"",
        @"secondary-subcaption": @"",
        @"tertiary-subcaption": @"",
        @"image-title": @"",
        @"image-subtitle": @"",
    };
    NSDictionary *envelope = @{
        @"URL": url,
        @"sessionIdentifier": sessionIdentifier,
        @"an": appName,
        @"ldtext": summary,
        @"layoutClass": @"MSMessageTemplateLayout",
        @"liveLayoutInfo": liveLayoutInfo,
        @"userInfo": userInfo,
    };
    return [NSKeyedArchiver archivedDataWithRootObject:envelope
                                 requiringSecureCoding:NO
                                                 error:outError];
}

static NSDictionary *handleSendBalloon(NSInteger requestId, NSDictionary *params) {
    NSString *chatGuid = trimmedPollString(params[@"chatGuid"]);
    NSString *balloonID = trimmedPollString(params[@"balloonBundleID"]);
    NSString *appName = trimmedPollString(params[@"appName"]);
    NSString *summary = trimmedPollString(params[@"summary"]);
    NSString *sessionString = trimmedPollString(params[@"sessionIdentifier"]);
    NSString *replaceGuid = trimmedPollString(params[@"replaceMessageGuid"]);
    NSURL *url = [NSURL URLWithString:trimmedPollString(params[@"url"]) ?: @""
           encodingInvalidCharacters:NO];

    if (!chatGuid) return notStartedResponse(requestId, @"Missing chatGuid");
    if (!isThirdPartyExtensionBalloonID(balloonID)) {
        return notStartedResponse(requestId, @"balloonBundleID must be a third-party extension id");
    }
    if (!url.scheme) return notStartedResponse(requestId, @"Missing or invalid url");
    if (!appName) return notStartedResponse(requestId, @"Missing appName");
    if (!summary) return notStartedResponse(requestId, @"Missing summary");
    NSUUID *session = sessionString
        ? [[NSUUID alloc] initWithUUIDString:sessionString] : [NSUUID UUID];
    if (!session) return notStartedResponse(requestId, @"sessionIdentifier must be a UUID");
    BOOL initializerAvailable = replaceGuid ? pollVoteMessageInitializerAvailable()
                                            : pollPayloadMessageInitializerAvailable();
    if (!initializerAvailable) {
        return notStartedResponse(requestId, @"Balloon IMMessage initializer unavailable on this macOS");
    }

    IMChat *chat = resolveChatByGuid(chatGuid);
    if (!chat) {
        return notStartedResponse(requestId,
            [NSString stringWithFormat:@"Chat not found: %@", chatGuid]);
    }
    if (replaceGuid) {
        NSString *targetError = extensionBalloonReplaceTargetError(chat, replaceGuid, balloonID);
        if (targetError) return notStartedResponse(requestId, targetError);
    }

    NSError *archiveError = nil;
    NSData *payloadData = archiveExtensionBalloonEnvelope(
        url, session, appName, summary, trimmedPollString(params[@"caption"]),
        trimmedPollString(params[@"subcaption"]), &archiveError);
    if (!payloadData) {
        return notStartedResponse(requestId,
            archiveError.localizedDescription ?: @"Could not archive balloon payload");
    }

    NSDictionary *summaryInfo = @{ @"amc": @0, @"ust": @YES };
    NSAttributedString *body = buildBalloonBreadcrumbAttributed(summary);

    @try {
        id imMessage = nil;
        if (replaceGuid) {
            clearThreadContextForChat(chat, nil);
            imMessage = buildAssociatedBalloonIMMessage(balloonID, body, payloadData,
                                                        summaryInfo, replaceGuid, 2);
            if (!imMessage) {
                return notStartedResponse(requestId, @"Could not construct balloon update IMMessage");
            }
            [chat performSelector:@selector(sendMessage:) withObject:imMessage];
        } else {
            imMessage = buildBalloonIMMessage(balloonID, body, payloadData, summaryInfo, @[],
                                              nil, nil, nil, nil, nil);
            if (!imMessage) {
                return notStartedResponse(requestId, @"Could not construct balloon IMMessage");
            }
            dispatchIMMessageInChat(chat, imMessage, nil, nil);
        }
        NSString *guid = outgoingMessageGuid(imMessage);
        return successResponse(requestId, @{
            @"chatGuid": chatGuid,
            @"messageGuid": guid ?: @"",
            @"sessionIdentifier": session.UUIDString,
        });
    } @catch (NSException *exception) {
        return errorResponse(requestId,
            [NSString stringWithFormat:@"send-balloon failed: %@", exception.reason]);
    }
}
