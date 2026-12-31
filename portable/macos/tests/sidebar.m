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

static int openedMenus;
@interface ClickTestHost : RocketHost
@end
@implementation ClickTestHost
- (void)openStatusMenu:(NSTimer*)timer {
    menuClickTimer=nil;
    ++openedMenus;
}
@end

static NSEvent *mouseUp(NSEventType type, NSInteger count) {
    return [NSEvent mouseEventWithType:type location:NSZeroPoint modifierFlags:0 timestamp:0
        windowNumber:window.windowNumber context:nil eventNumber:1 clickCount:count pressure:0];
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
        assert([app activationPolicy]==NSApplicationActivationPolicyAccessory);
        NSImage *off=rocketImage(0,0,NO), *paused=rocketImage(Paused,0,NO);
        NSImage *shortJet=rocketImage(Running,0,NO), *longJet=rocketImage(Running,2,NO);
        assert(off==rocketImage(0,1,NO) && paused==rocketImage(Paused,2,NO));
        assert(longJet==rocketImage(Running,0,YES) && longJet==rocketImage(Running,1,YES));
        assert(![[shortJet TIFFRepresentation] isEqual:[longJet TIFFRepresentation]]);
        assert(![[off TIFFRepresentation] isEqual:[shortJet TIFFRepresentation]]);
        assert(![[off TIFFRepresentation] isEqual:[paused TIFFRepresentation]]);
        assert(![[paused TIFFRepresentation] isEqual:[shortJet TIFFRepresentation]]);
        assert(paused==rocketImage(Paused|Hold,3,YES));
        assert([off isTemplate] && [longJet isTemplate] && [paused isTemplate]);
        NSRect screen=[[NSScreen mainScreen] visibleFrame];
        assert(screen.size.width>=790);
        NSRect frame=NSMakeRect(0,0,MIN(960,screen.size.width),540);
        window=[[TestWindow alloc] initWithContentRect:frame styleMask:15
                    backing:NSBackingStoreBuffered defer:NO];
        [window setContentMinSize:NSMakeSize(400,530)];
        ClickTestHost *host=[ClickTestHost new];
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
        assert(![host windowShouldClose:window] && ![window isVisible] && [app isRunning]);
        assert(![host applicationShouldTerminateAfterLastWindowClosed:app]);
        [host handleStatusClick:mouseUp(NSEventTypeLeftMouseUp,1)];
        assert(menuClickTimer && ![window isVisible]);
        [host handleStatusClick:mouseUp(NSEventTypeLeftMouseUp,2)];
        assert([window isVisible] && [app activationPolicy]==NSApplicationActivationPolicyAccessory);
        assert(!menuClickTimer && !openedMenus);
        [host handleStatusClick:mouseUp(NSEventTypeLeftMouseUp,1)];
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:[NSEvent doubleClickInterval]+0.1]];
        assert(openedMenus==1 && !menuClickTimer);
        [host handleStatusClick:mouseUp(NSEventTypeRightMouseUp,1)];
        assert(openedMenus==2 && !menuClickTimer);
        printf("Static paused rocket, single/right clicks, double-click restore and accessory mode passed\n");
        [window orderOut:nil];
        exit(0);
    }
}
@end

int main(void) {
    @autoreleasepool {
        app=[NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [app setDelegate:[SidebarTest new]];
        [app run];
    }
    return 1;
}
