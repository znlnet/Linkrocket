// Exercise the actual AppKit host and WebKit message handler without running
// app startup, the network controller or any user settings code.
#define main linkrocketApplicationMain
#import "../Linkrocket.m"
#undef main
#include <assert.h>

static BOOL requestedAnimation;
static unsigned resizeCalls;
static BOOL exerciseAnimation;
static double lastDuration;
static unsigned intermediateFrames, timingRequests;
@interface TestWindow : RocketWindow
@end
@implementation TestWindow
- (double)animationResizeTime:(NSRect)frame {
    ++timingRequests;
    return [super animationResizeTime:frame];
}
- (void)setFrame:(NSRect)frame display:(BOOL)display animate:(BOOL)animate {
    ++resizeCalls;
    requestedAnimation=animate;
    // Exercise the animation path in a test window even on runners that
    // request reduced motion. Never write a system accessibility preference.
    double start=NSProcessInfo.processInfo.systemUptime;
    [super setFrame:frame display:display animate:(animate || exerciseAnimation)];
    lastDuration=NSProcessInfo.processInfo.systemUptime-start;
}
@end

static void waitForTitle(NSString *expected) {
    NSDate *limit=[NSDate dateWithTimeIntervalSinceNow:15];
    while (![[view title] isEqualToString:expected]) {
        if ([limit timeIntervalSinceNow]<=0) {
            NSLog(@"Expected %@, got %@",expected,[view title]);
            exit(1);
        }
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    }
}

@interface SidebarTest : NSObject<NSApplicationDelegate>
@end
@implementation SidebarTest
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    [self performSelector:@selector(exerciseWindow) withObject:nil afterDelay:0];
}
- (void)exerciseWindow {
    @autoreleasepool {
        assert([app isRunning]);
        NSRect screen=[[NSScreen mainScreen] visibleFrame];
        assert(screen.size.width>=790);
        NSRect frame=NSMakeRect(0,0,MIN(960,screen.size.width),540);
        window=[[TestWindow alloc] initWithContentRect:frame styleMask:15
                    backing:NSBackingStoreBuffered defer:NO];
        [window setContentMinSize:NSMakeSize(400,530)];
        RocketHost *host=[RocketHost new];
        WKWebViewConfiguration *cfg=[WKWebViewConfiguration new];
        [cfg setWebsiteDataStore:[WKWebsiteDataStore nonPersistentDataStore]];
        [[cfg userContentController] addScriptMessageHandlerWithReply:host
            contentWorld:[WKContentWorld pageWorld] name:@"linkrocketSidebar"];
        view=[[WKWebView alloc] initWithFrame:frame configuration:cfg];
        [window setContentView:view];
        [window center];
        [window makeKeyAndOrderFront:nil];
        [app activateIgnoringOtherApps:YES];
        endpoint=[NSURL URLWithString:@"about:blank"];
        [view loadHTMLString:@"<script>"
              "function send(name){window.webkit.messageHandlers.linkrocketSidebar.postMessage(name)"
              ".then(value=>document.title=name+'-'+value,()=>document.title='rejected')}</script><title>ready</title>"
                     baseURL:nil];
        waitForTitle(@"ready");
        NSRect original=[window frame];
        resizeCalls=0;
        [view evaluateJavaScript:@"send('invalid')" completionHandler:nil];
        waitForTitle(@"rejected");
        assert(resizeCalls==0 && NSEqualRects(original,[window frame]));
        [view evaluateJavaScript:@"send('compact')" completionHandler:nil];
        waitForTitle(@"compact-resized");
        NSRect compact=[window frame];
        BOOL motion=![[NSWorkspace sharedWorkspace] accessibilityDisplayShouldReduceMotion];
        assert(requestedAnimation==motion && [window animationResizeTime:compact]==0.26);
        assert(compact.size.width==420 && compact.size.height==original.size.height);
        assert(NSEqualPoints(original.origin,compact.origin));
        [view evaluateJavaScript:@"send('expand')" completionHandler:nil];
        waitForTitle(@"expand-resized");
        assert(resizeCalls==2 && requestedAnimation==motion);
        assert(NSEqualRects(original,[window frame]));
        printf("WebKit -> AppKit: %.0f -> %.0f -> %.0f pt, animation=%d, invalid command rejected\n",
               original.size.width,compact.size.width,[window frame].size.width,motion);
        // Use the same messages with native animation enabled. Do not
        // depend on a particular frame rate or a precise wall-clock time.
        printf("Application running=%d, active=%d, window visible=%d, reduce motion=%d\n",
               [app isRunning],[app isActive],[window isVisible],!motion);
        exerciseAnimation=YES;
        timingRequests=0;
        id observer=[[NSNotificationCenter defaultCenter]
            addObserverForName:NSWindowDidResizeNotification object:window queue:nil
            usingBlock:^(NSNotification *note) {
                double width=[window frame].size.width;
                if (width>420 && width<original.size.width) ++intermediateFrames;
            }];
        [view evaluateJavaScript:@"send('compact')" completionHandler:nil];
        waitForTitle(@"compact-resized");
        assert(NSEqualRects(compact,[window frame]));
        double collapseTime=lastDuration;
        [view evaluateJavaScript:@"send('expand')" completionHandler:nil];
        waitForTitle(@"expand-resized");
        assert(resizeCalls==4 && NSEqualRects(original,[window frame]));
        [[NSNotificationCenter defaultCenter] removeObserver:observer];
        printf("Animated frame changes: shrink %.3fs, restore %.3fs, intermediate notifications %u\n",
               collapseTime,lastDuration,intermediateFrames);
        printf("AppKit animation duration requests: %u\n",timingRequests);
        [window orderOut:nil];
        exit(0);
    }
}
@end

int main(void) {
    @autoreleasepool {
        app=[NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        [app setDelegate:[SidebarTest new]];
        [app run];
    }
    return 1;
}
