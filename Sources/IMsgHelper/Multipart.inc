static NSAttributedString *buildAttachmentAttributed(NSString *transferGuid,
                                                     NSString *filename,
                                                     NSInteger partIndex);

typedef IMFileTransfer *(^MultipartTransferPreparer)(NSString *, NSString **);
typedef BOOL (^MultipartTransferRegistrar)(IMFileTransfer *, NSString **);

static NSString *validateMultipartParts(id rawParts) {
    if (![rawParts isKindOfClass:NSArray.class] || [rawParts count] == 0 || [rawParts count] > 20) {
        return @"parts must contain between 1 and 20 parts";
    }
    NSSet *allowed = [NSSet setWithArray:@[@"text", @"filePath", @"textFormatting", @"mentions"]];
    for (id raw in rawParts) {
        if (![raw isKindOfClass:NSDictionary.class]) return @"Each part must be an object";
        NSDictionary *part = raw;
        for (id key in part) {
            if (![allowed containsObject:key]) return @"Unknown multipart part field";
        }
        BOOL hasText = part[@"text"] != nil;
        BOOL hasFile = part[@"filePath"] != nil;
        if (hasText == hasFile) return @"Each part must contain exactly one of text or filePath";
        id value = part[hasFile ? @"filePath" : @"text"];
        if (![value isKindOfClass:NSString.class] || ![value length]) return @"Empty or invalid multipart part";
        if (hasFile && part.count != 1) return @"File parts cannot include formatting or mentions";
        for (NSString *key in @[@"textFormatting", @"mentions"]) {
            if (part[key] && ![part[key] isKindOfClass:NSArray.class]) return @"Invalid multipart text metadata";
        }
    }
    return nil;
}

static NSAttributedString *prepareMultipartBody(NSArray *parts, MultipartTransferPreparer prepare,
                                                NSArray **outTransfers, NSString **outError) {
    NSString *validationError = validateMultipartParts(parts);
    if (validationError) {
        if (outError) *outError = validationError;
        return nil;
    }
    NSMutableAttributedString *body = [[NSMutableAttributedString alloc] init];
    NSMutableArray *transfers = [NSMutableArray array];
    NSInteger index = 0;
    for (NSDictionary *part in parts) {
        NSAttributedString *segment = nil;
        NSString *path = part[@"filePath"];
        if (path) {
            NSString *error = nil;
            IMFileTransfer *transfer = prepare(path, &error);
            if (!transfer || ![transfer guid].length) {
                if (outError) *outError = error ?: @"Could not prepare multipart attachment";
                return nil;
            }
            [transfers addObject:transfer];
            segment = buildAttachmentAttributed([transfer guid], path.lastPathComponent, index);
        } else {
            NSString *text = part[@"text"];
            NSArray *formatting = part[@"textFormatting"];
            segment = formatting.count ? buildFormattedAttributed(text, formatting, index)
                                       : buildPlainAttributed(text, index);
            if (part[@"mentions"]) {
                segment = mentionedAttributed(segment, part[@"mentions"], outError);
                if (!segment) return nil;
            }
        }
        [body appendAttributedString:segment];
        index++;
    }
    if (outTransfers) *outTransfers = transfers;
    return body;
}

static BOOL registerMultipartTransfers(NSArray *transfers, MultipartTransferRegistrar registrar,
                                       NSString **outError) {
    for (IMFileTransfer *transfer in transfers) {
        if (!registrar(transfer, outError)) return NO;
    }
    return YES;
}

static NSDictionary *handleSendMultipart(NSInteger requestId, NSDictionary *params) {
    NSString *chatGuid = params[@"chatGuid"];
    NSArray *parts = params[@"parts"];
    NSString *effectId = params[@"effectId"];
    NSString *subject = params[@"subject"];
    NSString *selectedMessageGuid = params[@"selectedMessageGuid"];
    if (![chatGuid isKindOfClass:NSString.class] || !chatGuid.length) {
        return errorResponseWithDisposition(requestId, @"Missing chatGuid", @"not_started");
    }
    NSString *validationError = validateMultipartParts(parts);
    if (validationError) return errorResponseWithDisposition(requestId, validationError, @"not_started");
    IMChat *chat = resolveChatByGuid(chatGuid);
    if (!chat) return errorResponseWithDisposition(requestId, @"Chat not found", @"not_started");

    BOOL dispatchAttempted = NO;
    @try {
        id parentMessage = nil;
        id parentItem = nil;
        NSString *threadIdentifier = nil;
        if (selectedMessageGuid.length) {
            threadIdentifier = deriveThreadIdentifier(chat, selectedMessageGuid, &parentMessage, &parentItem);
            if (!threadIdentifier.length) {
                return errorResponseWithDisposition(requestId,
                    @"Could not resolve reply thread; message was not sent", @"not_started");
            }
        } else {
            clearThreadContextForChat(chat, nil);
        }

        NSString *preparationError = nil;
        NSArray *transfers = nil;
        NSAttributedString *body = prepareMultipartBody(parts, ^IMFileTransfer *(NSString *path, NSString **error) {
            NSDictionary *attrs = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
            if (![attrs[NSFileType] isEqual:NSFileTypeRegular] || pathHasSymlinkComponent(path)) {
                if (error) *error = @"Multipart attachment must be a regular file without symlinks";
                return nil;
            }
            NSURL *url = [NSURL fileURLWithPath:path];
            return prepareOutgoingTransfer(url, url.lastPathComponent, chatGuid,
                IMsgOutgoingTransferKindAttachment, nil, NULL, error);
        }, &transfers, &preparationError);
        if (!body) {
            return errorResponseWithDisposition(requestId,
                preparationError ?: @"Could not construct multipart body", @"not_started");
        }
        NSMutableArray *transferGuids = [NSMutableArray array];
        for (IMFileTransfer *transfer in transfers) [transferGuids addObject:[transfer guid]];
        NSAttributedString *subjectAttr = subject.length ? buildPlainAttributed(subject, 0) : nil;
        id imMessage = buildIMMessage(body, subjectAttr, effectId, threadIdentifier, parentItem,
            selectedMessageGuid, selectedMessageGuid.length ? 100 : 0, NSMakeRange(0, body.length),
            nil, transferGuids, NO, NO, nil);
        if (!imMessage) {
            return errorResponseWithDisposition(requestId, @"Could not construct multipart IMMessage", @"not_started");
        }
        if (parentMessage && [imMessage respondsToSelector:@selector(setThreadOriginator:)]) {
            [imMessage performSelector:@selector(setThreadOriginator:) withObject:parentMessage];
        }
        if (threadIdentifier && [imMessage respondsToSelector:@selector(setThreadIdentifier:)]) {
            [imMessage performSelector:@selector(setThreadIdentifier:) withObject:threadIdentifier];
        }
        if (!registerMultipartTransfers(transfers, ^BOOL(IMFileTransfer *transfer, NSString **error) {
            return registerPreparedTransfer(transfer, error);
        }, &preparationError)) {
            return errorResponseWithDisposition(requestId,
                preparationError ?: @"Could not register multipart transfer", @"not_started");
        }
        dispatchAttempted = YES;
        dispatchIMMessageInChat(chat, imMessage, threadIdentifier, parentItem);
        return successResponse(requestId, @{
            @"chatGuid": chatGuid, @"messageGuid": outgoingMessageGuid(imMessage) ?: @"",
            @"parts_count": @(parts.count), @"transferGuids": transferGuids
        });
    } @catch (NSException *exception) {
        return errorResponseWithDisposition(requestId,
            [NSString stringWithFormat:@"send-multipart failed: %@", exception.reason],
            dispatchAttempted ? @"unknown" : @"not_started");
    }
}

/// Build an attachment-bearing attributed string. The placeholder is an OBJ
/// replacement character (￼) tagged with the IMCore attachment attributes
/// (`__kIMFileTransferGUIDAttributeName`, `__kIMFilenameAttributeName`,
/// `__kIMMessagePartAttributeName`, `__kIMBaseWritingDirectionAttributeName`).
/// Without these attributes Messages.app sends an empty-body message and never
/// links the attachment row in chat.db.
static NSAttributedString *buildAttachmentAttributed(NSString *transferGuid,
                                                     NSString *filename,
                                                     NSInteger partIndex) {
    NSDictionary *attrs = @{
        @"__kIMBaseWritingDirectionAttributeName": @"-1",
        @"__kIMFileTransferGUIDAttributeName": transferGuid ?: @"",
        @"__kIMFilenameAttributeName": filename ?: @"",
        @"__kIMMessagePartAttributeName": @(partIndex),
    };
    return [[NSAttributedString alloc] initWithString:@"￼" attributes:attrs];
}

static NSAttributedString *annotateAudioTranscription(NSAttributedString *body,
                                                      NSString *transferGuid,
                                                      NSString *transcription) {
    if (!body.length || !transferGuid.length || !transcription.length) return body;
    NSMutableAttributedString *annotated = [body mutableCopy];
    [body enumerateAttribute:@"__kIMFileTransferGUIDAttributeName"
                     inRange:NSMakeRange(0, body.length)
                     options:0
                  usingBlock:^(id value, NSRange range, BOOL *stop) {
        (void)stop;
        if ([value isEqual:transferGuid]) {
            [annotated addAttribute:@"IMAudioTranscription" value:transcription range:range];
        }
    }];
    return annotated;
}

static void setIntegerProperty(id object, SEL selector, NSInteger value) {
    if (!object || ![object respondsToSelector:selector]) return;
    NSMethodSignature *sig = [object methodSignatureForSelector:selector];
    NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
    [inv setSelector:selector];
    [inv setTarget:object];
    [inv setArgument:&value atIndex:2];
    [inv invoke];
}


static NSAttributedString *buildCaptionedAttachmentAttributed(NSString *message,
                                                             NSArray *textFormatting,
                                                             NSString *transferGuid,
                                                             NSString *filename,
                                                             NSInteger partIndex) {
    NSMutableAttributedString *body = [[NSMutableAttributedString alloc] init];
    NSInteger attachmentPartIndex = partIndex;
    if (message.length) {
        NSAttributedString *textBody = nil;
        if ([textFormatting isKindOfClass:[NSArray class]] && textFormatting.count > 0) {
            textBody = buildFormattedAttributed(message, textFormatting, partIndex);
        } else {
            textBody = buildPlainAttributed(message, partIndex);
        }
        [body appendAttributedString:textBody];
        attachmentPartIndex = partIndex + 1;
    }
    [body appendAttributedString:buildAttachmentAttributed(transferGuid, filename,
                                                           attachmentPartIndex)];
    return body;
}
