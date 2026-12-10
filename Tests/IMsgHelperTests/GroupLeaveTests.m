#import <Foundation/Foundation.h>

static id target;
static Class fixtureClass(NSString *name) {
    if ([name isEqualToString:@"IMChatRegistry"]) return NSClassFromString(@"LeaveRegistry");
    if ([name isEqualToString:@"IMChat"]) return [target class];
    if ([name hasPrefix:@"IM"] || [name hasPrefix:@"IDS"]) return Nil;
    return NSClassFromString(name);
}
#define NSClassFromString fixtureClass
#import "../../Sources/IMsgHelper/IMsgInjected.m"
#undef NSClassFromString

@interface LeaveRegistry : NSObject
@end
@implementation LeaveRegistry
+ (id)sharedInstance { return [self new]; }
- (id)existingChatWithGUID:(NSString *)guid { return target; }
@end

static NSUInteger leaveCalls;
@interface TahoeChat : NSObject
@property BOOL canLeaveChat;
@property BOOL isGroupChat;
@end
@implementation TahoeChat
- (void)leave { leaveCalls++; }
@end

@interface LegacyChat : NSObject
@end
@implementation LegacyChat
- (void)leaveChat { leaveCalls++; }
@end

static BOOL tryLeave(id chat) {
    target = chat;
    return [handleLeaveChat(1, @{@"chatGuid": @"iMessage;+;test-group"})[@"success"] boolValue];
}

int main(void) {
    @autoreleasepool {
        TahoeChat *group = [TahoeChat new];
        group.isGroupChat = group.canLeaveChat = YES;
        if (!tryLeave(group) || leaveCalls != 1) return 1;
        group.canLeaveChat = NO;
        if (tryLeave(group) || leaveCalls != 1) return 2;
        group.canLeaveChat = YES;
        group.isGroupChat = NO;
        if (tryLeave(group) || leaveCalls != 1) return 3;
        if (!tryLeave([LegacyChat new]) || leaveCalls != 2) return 4;
        if (tryLeave([NSObject new]) || leaveCalls != 2) return 5;
    }
    return 0;
}
