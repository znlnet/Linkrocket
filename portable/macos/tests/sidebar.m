// Exercise the actual AppKit host and WebKit message handler without running
// app startup, the network controller or any user settings code.
#define main linkrocketApplicationMain
#import "../Linkrocket.m"
#undef main
#include <assert.h>

static BOOL requestedAnimation;
static unsigned resizeCalls;
@interface TestWindow : RocketWindow
@end
@implementation TestWindow
- (void)setFrame:(NSRect)frame display:(BOOL)display animate:(BOOL)animate {
    ++resizeCalls;
    requestedAnimation=animate;
    [super setFrame:frame display:display animate:animate];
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

int main(void) {
    @autoreleasepool {
        app=[NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        [app finishLaunching];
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
        [window orderOut:nil];
    }
    return 0;
}
