static NSString *const kExtensionBalloonPrefix =
    @"com.apple.messages.MSMessageExtensionBalloonPlugin:";
static const NSUInteger kExtensionBalloonMaximumIconBytes = 16 * 1024;
static const NSInteger kExtensionBalloonMaximumIconDimension = 1024;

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

static NSData *extensionBalloonAppIcon(id value) {
    if (![value isKindOfClass:[NSString class]]) return nil;
    NSData *data = [[NSData alloc] initWithBase64EncodedString:value options:0];
    if (!data.length || data.length > kExtensionBalloonMaximumIconBytes) return nil;
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!source) return nil;
    NSString *uti = (__bridge NSString *)CGImageSourceGetType(source);
    BOOL supportedType = [@[@"public.jpeg", @"public.png"] containsObject:uti ?: @""]
        && CGImageSourceGetCount(source) == 1;
    NSDictionary *properties = supportedType
        ? CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, NULL)) : nil;
    CFRelease(source);
    NSInteger width = [properties[(NSString *)kCGImagePropertyPixelWidth] integerValue];
    NSInteger height = [properties[(NSString *)kCGImagePropertyPixelHeight] integerValue];
    BOOL fits = width > 0 && width <= kExtensionBalloonMaximumIconDimension
        && height > 0 && height <= kExtensionBalloonMaximumIconDimension;
    return fits ? data : nil;
}

static NSData *archiveExtensionBalloonEnvelope(NSURL *url,
                                               NSUUID *sessionIdentifier,
                                               NSString *appName,
                                               NSString *summary,
                                               NSString *caption,
                                               NSString *subcaption,
                                               NSData *appIcon,
                                               NSError **outError) {
    NSData *liveLayoutInfo = archivePollLiveLayoutInfo(outError);
    if (!liveLayoutInfo.length) return nil;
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
    if (appIcon) {
        NSMutableDictionary *envelopeWithIcon = [envelope mutableCopy];
        envelopeWithIcon[@"ai"] = appIcon;
        envelope = [envelopeWithIcon copy];
    }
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
    NSData *appIcon = extensionBalloonAppIcon(params[@"appIcon"]);
    if (params[@"appIcon"] && !appIcon) {
        return notStartedResponse(requestId, @"appIcon must be a small JPEG or PNG image");
    }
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
        trimmedPollString(params[@"subcaption"]), appIcon, &archiveError);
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
