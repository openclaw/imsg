#import <Foundation/Foundation.h>

static Class multipartTestClass(NSString *name) {
    if ([name hasPrefix:@"IM"] || [name hasPrefix:@"IDS"]) return Nil;
    return NSClassFromString(name);
}
#define NSClassFromString multipartTestClass
#import "../../Sources/IMsgHelper/IMsgInjected.m"
#undef NSClassFromString

@interface MultipartTestTransfer : NSObject
@property NSString *guid;
@end
@implementation MultipartTestTransfer
@end

static NSUInteger failures;
static void check(BOOL condition, NSString *message) {
    if (!condition) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); failures++; }
}

int main(void) {
    @autoreleasepool {
        __block NSMutableArray *preparedPaths = [NSMutableArray array];
        MultipartTransferPreparer prepare = ^IMFileTransfer *(NSString *path, NSString **error) {
            [preparedPaths addObject:path];
            MultipartTestTransfer *transfer = [MultipartTestTransfer new];
            transfer.guid = path.lastPathComponent;
            return (IMFileTransfer *)transfer;
        };
        NSArray *parts = @[@{@"text": @"caption"}, @{@"filePath": @"/fixture/one.png"},
                           @{@"text": @"middle"}, @{@"filePath": @"/fixture/two.jpg"}];
        NSString *error = nil;
        NSArray *transfers = nil;
        NSAttributedString *body = prepareMultipartBody(parts, prepare, &transfers, &error);
        check([body.string isEqualToString:@"caption\uFFFCmiddle\uFFFC"], @"One body preserves mixed part order");
        check([preparedPaths isEqual:@[@"/fixture/one.png", @"/fixture/two.jpg"]], @"Prepare files in order");
        check(transfers.count == 2, @"One outgoing message owns both transfers");
        NSArray *offsets = @[@0, @7, @8, @14];
        for (NSUInteger index = 0; index < offsets.count; index++) {
            NSDictionary *attributes = [body attributesAtIndex:[offsets[index] unsignedIntegerValue] effectiveRange:NULL];
            check([attributes[@"__kIMMessagePartAttributeName"] isEqual:@(index)], @"Contiguous part indices");
            if (index % 2 == 1) {
                check([attributes[@"__kIMFileTransferGUIDAttributeName"] isEqual:(index == 1 ? @"one.png" : @"two.jpg")],
                      @"Attachment GUID matches the corresponding file");
            }
        }
        __block NSUInteger registrations = 0;
        check(!registerMultipartTransfers(transfers, ^BOOL(IMFileTransfer *transfer, NSString **registrationError) {
            registrations++;
            if (registrations == 2) { *registrationError = @"synthetic failure"; return NO; }
            return YES;
        }, &error), @"Registration failure refuses the grouped send");
        check(registrations == 2 && [error isEqual:@"synthetic failure"], @"Registration failure is preserved");

        [preparedPaths removeAllObjects];
        NSArray *failedTransfers = nil;
        NSAttributedString *failedBody = prepareMultipartBody(parts, ^IMFileTransfer *(NSString *path, NSString **prepareError) {
            if ([path hasSuffix:@"two.jpg"]) { *prepareError = @"second file failed"; return nil; }
            return prepare(path, prepareError);
        }, &failedTransfers, &error);
        check(failedBody == nil && failedTransfers == nil, @"No partial body or transfer set escapes preparation failure");
        check([error isEqual:@"second file failed"], @"Preparation failure is preserved");
        [preparedPaths removeAllObjects];
        check(prepareMultipartBody(@[@{@"filePath": @"/fixture/one.png", @"text": @"ambiguous"}],
                                   prepare, NULL, &error) == nil, @"Reject ambiguous parts");
        check(preparedPaths.count == 0, @"Validate all parts before preparing transfers");
        check(validateMultipartParts(@[@{@"filePath": @42}]) != nil, @"Reject non-string file paths");
        check(validateMultipartParts(@[@{@"text": @""}]) != nil, @"Reject empty text");
        check(validateMultipartParts(@[]) != nil, @"Reject empty groups");
    }
    fprintf(stderr, "MultipartAttachmentTests: %lu failures\n", (unsigned long)failures);
    return failures ? 1 : 0;
}
