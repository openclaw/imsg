static NSTimeInterval idsQueryTimeout = 10;

static NSDictionary *handleCheckIMessageAvailability(NSInteger requestId, NSDictionary *params) {
    NSString *address = params[@"address"];
    NSString *aliasType = params[@"aliasType"] ?: @"phone";
    if (!address.length) return errorResponse(requestId, @"Missing address");
    Class q = NSClassFromString(@"IDSIDQueryController");
    if (!q) return errorResponse(requestId, @"IDSIDQueryController unavailable");
    id ctrl = nil;
    @try {
        if ([q respondsToSelector:@selector(sharedInstance)]) {
            ctrl = ((id (*)(id, SEL))objc_msgSend)(q, @selector(sharedInstance));
        } else if ([q respondsToSelector:@selector(sharedController)]) {
            ctrl = ((id (*)(id, SEL))objc_msgSend)(q, @selector(sharedController));
        }
    } @catch (NSException *ex) {
        return errorResponse(requestId, ex.reason ?: @"controller unavailable");
    }
    if (!ctrl) return errorResponse(requestId, @"controller nil");

    NSString *destination = address;
    if ([aliasType isEqualToString:@"phone"]) {
        if (![destination hasPrefix:@"tel:"]) destination = [@"tel:" stringByAppendingString:destination];
    } else if ([aliasType isEqualToString:@"email"]) {
        if (![destination hasPrefix:@"mailto:"]) destination = [@"mailto:" stringByAppendingString:destination];
    }

    __block NSInteger status = 0;
    @try {
        // The current-status selectors only read IDS's cache, which is empty for an address this
        // listener never queried, so every first contact came back unknown. Ask IDS instead.
        SEL refreshSel = @selector(forceRefreshIDStatusForDestinations:service:listenerID:queue:completionBlock:);
        SEL privateSel = @selector(_currentIDStatusForDestination:service:listenerID:);
        if ([ctrl respondsToSelector:refreshSel]) {
            dispatch_semaphore_t answered = dispatch_semaphore_create(0);
            void (^completion)(NSDictionary *) = ^(NSDictionary *response) {
                id value = [response isKindOfClass:[NSDictionary class]] ? response[destination] : nil;
                if ([value isKindOfClass:[NSNumber class]]) status = [value integerValue];
                dispatch_semaphore_signal(answered);
            };
            ((void (*)(id, SEL, id, id, id, id, id))objc_msgSend)(
                ctrl, refreshSel, @[destination], @"com.apple.madrid", @"imsg-bridge",
                dispatch_queue_create("imsg.ids-query", DISPATCH_QUEUE_SERIAL), completion);
            // Requests arrive on Messages' main run loop; keep it running until IDS answers.
            NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:idsQueryTimeout];
            while (dispatch_semaphore_wait(answered, DISPATCH_TIME_NOW)) {
                if ([deadline timeIntervalSinceNow] <= 0) {
                    return errorResponse(requestId, [NSString stringWithFormat:
                        @"IDS did not answer within %g seconds; check the Messages account and connection, then retry",
                        idsQueryTimeout]);
                }
                NSDate *nextCheck = [NSDate dateWithTimeIntervalSinceNow:0.05];
                if ([NSThread isMainThread]) {
                    [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:nextCheck];
                } else {
                    [NSThread sleepForTimeInterval:0.05];
                }
            }
        } else if ([ctrl respondsToSelector:privateSel]) {
            status = ((NSInteger (*)(id, SEL, id, id, id))objc_msgSend)(
                ctrl, privateSel, destination, @"com.apple.madrid", @"imsg-bridge");
        } else {
            SEL sel = @selector(currentIDStatusForDestination:service:);
            if ([ctrl respondsToSelector:sel]) {
                id result = [ctrl performSelector:sel withObject:destination withObject:nil];
                if ([result isKindOfClass:[NSNumber class]]) {
                    status = [(NSNumber *)result integerValue];
                }
            }
        }
    } @catch (NSException *ex) {
        return errorResponse(requestId, ex.reason ?: @"availability check failed");
    }

    return successResponse(requestId, @{
        @"address": address,
        @"alias_type": aliasType,
        @"destination": destination,
        @"id_status": @(status),
        @"available": @(status == 1)
    });
}

static NSDictionary *handleDownloadPurgedAttachment(NSInteger requestId, NSDictionary *params) {
    NSString *attachmentGuid = params[@"attachmentGuid"];
    if (!attachmentGuid.length) return errorResponse(requestId, @"Missing attachmentGuid");
    Class ftcClass = NSClassFromString(@"IMFileTransferCenter");
    id ftc = ftcClass ? [ftcClass performSelector:@selector(sharedInstance)] : nil;
    if (!ftc) return errorResponse(requestId, @"FileTransferCenter unavailable");

    SEL sel = @selector(acceptTransfer:);
    if (![ftc respondsToSelector:sel]) {
        return errorResponse(requestId, @"acceptTransfer: not available");
    }
    @try {
        [ftc performSelector:sel withObject:attachmentGuid];
    } @catch (NSException *ex) { return errorResponse(requestId, ex.reason ?: @"failed"); }
    return successResponse(requestId, @{@"attachmentGuid": attachmentGuid, @"queued": @YES});
}

