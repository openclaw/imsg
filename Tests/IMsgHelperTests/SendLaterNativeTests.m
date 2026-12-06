// Constructs synthetic IMCore objects only; never resolves a chat or sends.
#import "../../Sources/IMsgHelper/IMsgInjected.m"

int main(void) {
    @autoreleasepool {
        if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion < 15) return 0;
        if (!dlopen("/System/Library/PrivateFrameworks/IMCore.framework/IMCore", RTLD_NOW)) return 2;
        NSDate *delivery = [NSDate dateWithTimeIntervalSinceNow:600];
        NSAttributedString *body = buildFormattedAttributed(@"Synthetic scheduled payload",
            @[@{@"start": @0, @"length": @9, @"styles": @[@"bold"]}], 0);
        NSAttributedString *subject = buildPlainAttributed(@"Synthetic subject", 0);
        id message = buildScheduledIMMessage(body, subject, delivery);
        id item = [message performSelector:@selector(_imMessageItem)];
        NSData *data = [item performSelector:@selector(bodyData)];
        #pragma clang diagnostic push
        #pragma clang diagnostic ignored "-Wdeprecated-declarations"
        NSAttributedString *decoded = data.length ? [NSUnarchiver unarchiveObjectWithData:data] : nil;
        #pragma clang diagnostic pop
        BOOL passed = message && [decoded isEqualToAttributedString:body]
            && [[[message performSelector:@selector(messageSubject)] string] isEqualToString:subject.string]
            && [[message performSelector:@selector(time)] isEqualToDate:delivery]
            && ((unsigned long long (*)(id, SEL))objc_msgSend)(message, @selector(scheduleType)) == 2
            && ((unsigned long long (*)(id, SEL))objc_msgSend)(message, @selector(scheduleState)) == 1;
        printf("Native Send Later payload: %s\n", passed ? "passed" : "failed");
        return passed ? 0 : 1;
    }
}
