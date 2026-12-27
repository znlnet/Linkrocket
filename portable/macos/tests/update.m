// Isolated local updates. No production signing key, controller or network settings.
#import <Cocoa/Cocoa.h>
#import <Sparkle/Sparkle.h>
#include <stdio.h>
static void record(NSString *text) {
    NSString *dir=[[[NSBundle mainBundle] bundlePath] stringByDeletingLastPathComponent];
    FILE *f=fopen([[dir stringByAppendingPathComponent:@"events"] fileSystemRepresentation],"a");
    if (!f) exit(2);
    fprintf(f,"%s\n",text.UTF8String);
    fclose(f);
}
static void updateAlert(NSString *title,NSString *message) {
    record([NSString stringWithFormat:@"alert %@ %@",title,message]);
    exit(3);
}
static void updateLabel(NSString *value) {}
static BOOL validUpdateItem(SUAppcastItem *item) {return [item.fileURL.host isEqual:@"127.0.0.1"];}
static BOOL confirmUpdate(NSString *version,uint64_t bytes) {
    record([@"approve " stringByAppendingString:version]);
    return YES;
}
static BOOL prepareRestart(void) {record(@"restart");return YES;}
#include "../Update.h"
@interface Fixture : NSObject<NSApplicationDelegate>
@end
@implementation Fixture
- (void)applicationDidFinishLaunching:(NSNotification *)n {
    NSString *version=[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    record([@"running " stringByAppendingString:version]);
    if ([version isEqual:@"1.0.2"]) exit(0);
    LRUpdater *driver=[LRUpdater new];
    [driver performSelector:@selector(check) withObject:nil afterDelay:0.5];
}
@end
int main(void) {
    @autoreleasepool {
        NSApplication *application=[NSApplication sharedApplication];
        [application setActivationPolicy:NSApplicationActivationPolicyRegular];
        [application setDelegate:[Fixture new]];
        [application run];
    }
    return 0;
}
