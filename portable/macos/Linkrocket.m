// Linkrocket desktop host. Cocoa owns the window, Keychain and the controller lifetime.
#ifdef LINKROCKET_CROSS
#include "bindings.h"
#else
#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
#import <Security/Security.h>
#endif
#include <sys/wait.h>
#include <spawn.h>
#include <unistd.h>
#include <stdlib.h>
#include <string.h>
#include <signal.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdint.h>
#include <crt_externs.h>

static NSApplication *app;
static NSWindow *window;
static WKWebView *view;
static NSURL *endpoint;
static pid_t controller = -1;
static int controlFD = -1, outputFD = -1;
static NSTimer *monitor;
static BOOL quitting;
static char line[4096];
static size_t lineLength;
static unsigned ticks;

static int keychain(unsigned char key[32]) {
    const char service[] = "dev.linkrocket.portable.profiles";
    const char account[] = "Linkrocket";
    uint32_t n = 0;
    void *contents = NULL;
    int status = SecKeychainFindGenericPassword(NULL,sizeof(service)-1,service,
        sizeof(account)-1,account,&n,&contents,NULL);
    if (!status) {
        if (n == 32 && contents) memcpy(key,contents,32);
        SecKeychainItemFreeContent(NULL,contents);
        return n == 32 && contents != NULL;
    }
    if (status != -25300) return 0; // errSecItemNotFound is the only create case
    arc4random_buf(key,32);
    return SecKeychainAddGenericPassword(NULL,sizeof(service)-1,service,
        sizeof(account)-1,account,32,key,NULL) == 0;
}

static void closeFD(int *fd) {
    if (*fd >= 0) close(*fd);
    *fd = -1;
}

static void stopController(void) {
    [monitor invalidate];
    monitor = nil;
    closeFD(&controlFD); // EOF asks the controller to stop its proxy and exit
    closeFD(&outputFD);
    if (controller <= 0) return;
    for (int i=0;i<80;i++) {
        pid_t r = waitpid(controller,NULL,WNOHANG);
        if (r == controller || (r == -1 && errno == ECHILD)) {
            kill(-controller,SIGTERM);
            controller=-1;
            return;
        }
        usleep(25000);
    }
    kill(-controller,SIGKILL);
    while (waitpid(controller,NULL,0)<0 && errno==EINTR) {}
    controller=-1;
}

static BOOL startController(unsigned char key[32]) {
    NSString *path = [[[NSBundle mainBundle] bundlePath] stringByAppendingPathComponent:@"Contents/Helpers/controller"];
    const char *binary=[path fileSystemRepresentation];
    int input[2],output[2];
    if (pipe(input) < 0) return NO;
    if (pipe(output) < 0) {close(input[0]);close(input[1]);return NO;}
    posix_spawn_file_actions_t actions;
    posix_spawnattr_t attr;
    char *argv[]={(char*)binary,NULL};
    int status = posix_spawn_file_actions_init(&actions);
    if (!status) {
        status = posix_spawnattr_init(&attr);
        if (!status) {
            status = posix_spawnattr_setpgroup(&attr,0) ||
                posix_spawnattr_setflags(&attr,POSIX_SPAWN_SETPGROUP) ||
                posix_spawn_file_actions_adddup2(&actions,input[0],STDIN_FILENO) ||
                posix_spawn_file_actions_adddup2(&actions,output[1],STDOUT_FILENO) ||
                posix_spawn_file_actions_addclose(&actions,input[0]) ||
                posix_spawn_file_actions_addclose(&actions,input[1]) ||
                posix_spawn_file_actions_addclose(&actions,output[0]) ||
                posix_spawn_file_actions_addclose(&actions,output[1]) ||
                posix_spawn(&controller,binary,&actions,&attr,argv,*_NSGetEnviron());
            posix_spawnattr_destroy(&attr);
        }
        posix_spawn_file_actions_destroy(&actions);
    }
    close(input[0]); close(output[1]);
    if (status) {close(input[1]); close(output[0]); controller=-1; return NO;}
    controlFD=input[1];
    outputFD=output[0];
    return fcntl(outputFD,F_SETFL,O_NONBLOCK) != -1 && write(controlFD,key,32)==32;
}

static void fail(NSString *message) {
    if (quitting) return;
    quitting=YES;
    stopController();
    NSAlert *alert=[NSAlert new];
    [alert setMessageText:@"Linkrocket"];
    [alert setInformativeText:message];
    [alert runModal];
    [app terminate:nil];
}

static NSMenu *submenu(NSMenu *bar,NSString *title) {
    NSMenu *menu=[[NSMenu alloc] initWithTitle:title];
    NSMenuItem *item=[bar addItemWithTitle:title action:NULL keyEquivalent:@""];
    [item setSubmenu:menu];
    return menu;
}
static void installMenu(void) {
    NSMenu *bar=[NSMenu new];
    NSMenu *main=submenu(bar,@"Linkrocket");
    [main addItemWithTitle:@"关于 Linkrocket" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
    [main addItem:[NSMenuItem separatorItem]];
    [main addItemWithTitle:@"隐藏 Linkrocket" action:@selector(hide:) keyEquivalent:@"h"];
    [main addItemWithTitle:@"退出 Linkrocket" action:@selector(terminate:) keyEquivalent:@"q"];
    NSMenu *edit=submenu(bar,@"编辑");
    [edit addItemWithTitle:@"撤销" action:@selector(undo:) keyEquivalent:@"z"];
    [edit addItemWithTitle:@"重做" action:@selector(redo:) keyEquivalent:@"Z"];
    [edit addItem:[NSMenuItem separatorItem]];
    [edit addItemWithTitle:@"剪切" action:@selector(cut:) keyEquivalent:@"x"];
    [edit addItemWithTitle:@"复制" action:@selector(copy:) keyEquivalent:@"c"];
    [edit addItemWithTitle:@"粘贴" action:@selector(paste:) keyEquivalent:@"v"];
    [edit addItemWithTitle:@"全选" action:@selector(selectAll:) keyEquivalent:@"a"];
    NSMenu *win=submenu(bar,@"窗口");
    [win addItemWithTitle:@"最小化" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
    [win addItemWithTitle:@"关闭窗口并停止代理" action:@selector(performClose:) keyEquivalent:@"w"];
    [app setMainMenu:bar];
}

@interface RocketHost:NSObject<NSApplicationDelegate,WKNavigationDelegate>
@end
@implementation RocketHost
- (void)applicationDidFinishLaunching:(NSNotification*)notification {
    NSRect screen=[[NSScreen mainScreen] visibleFrame];
    double width=screen.size.width-60, height=screen.size.height-70;
    NSRect frame=NSMakeRect(0,0,width<700 ? 700 : width>1120 ? 1120 : width,
                                  height<550 ? 550 : height>850 ? 850 : height);
    // Titled, closable, miniaturizable and resizable, with a buffered backing store.
    window=[[NSWindow alloc] initWithContentRect:frame styleMask:15 backing:2 defer:NO];
    [window setReleasedWhenClosed:NO];
    [window setTitle:@"Linkrocket"];
    [window setContentMinSize:NSMakeSize(400,530)];
    WKWebViewConfiguration *configuration=[WKWebViewConfiguration new];
    [configuration setWebsiteDataStore:[WKWebsiteDataStore nonPersistentDataStore]];
    view=[[WKWebView alloc] initWithFrame:frame configuration:configuration];
    [view setNavigationDelegate:self];
    [window setContentView:view];
    [window center];
    [window makeKeyAndOrderFront:nil];
    [app activateIgnoringOtherApps:YES];
    unsigned char key[32]={0};
    int found=keychain(key);
    BOOL started=found && startController(key);
    memset_s(key,32,0,32);
    if (!found) {fail(@"无法读取登录钥匙串，请解锁后重新打开 Linkrocket。");return;}
    if (!started) {fail(@"无法启动本机服务，请确认应用包完整。");return;}
    monitor=[NSTimer scheduledTimerWithTimeInterval:0.25 target:self selector:@selector(poll:) userInfo:nil repeats:YES];
}
- (void)poll:(NSTimer*)t {
    if (quitting) return;
    if (!endpoint) {
        ssize_t n=read(outputFD,line+lineLength,sizeof(line)-lineLength-1);
        if (n>0) {
            lineLength+=(size_t)n;
            char *end=strchr(line,'\n');
            if (end) {
                *end=0;
                if (line[0]=='!') {fail([NSString stringWithUTF8String:line+1]);return;}
                NSURL *url=[NSURL URLWithString:[NSString stringWithUTF8String:line]];
                if (![[url scheme] isEqualToString:@"http"] || ![[url host] isEqualToString:@"127.0.0.1"] || ![url port]) {
                    fail(@"本地界面地址无效。");return;
                }
                endpoint=[url retain];
                [view loadRequest:[NSURLRequest requestWithURL:endpoint]];
            }
        }
        if (++ticks>160 && !endpoint) {fail(@"本机服务启动超时，请重新打开 Linkrocket。");return;}
    }
    if (controller>0 && waitpid(controller,NULL,WNOHANG)==controller) {
        kill(-controller,SIGTERM); controller=-1;
        fail(@"本机服务已停止，请重新打开 Linkrocket。");
    }
}
- (void)webView:(WKWebView*)sender decidePolicyForNavigationAction:(WKNavigationAction*)action
    decisionHandler:(void (^)(WKNavigationActionPolicy))decision {
    NSURL *u=[[action request] URL];
    BOOL local=endpoint && [[u scheme] isEqualToString:[endpoint scheme]] &&
        [[u host] isEqualToString:[endpoint host]] && [[u port] isEqual:[endpoint port]];
    decision(local ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
}
- (void)webView:(WKWebView*)sender didFailProvisionalNavigation:(WKNavigation*)nav withError:(NSError*)error {
    fail(@"无法加载本机界面，请重新打开 Linkrocket。");
}
- (void)webViewWebContentProcessDidTerminate:(WKWebView*)sender {
    if (!quitting && endpoint) [sender loadRequest:[NSURLRequest requestWithURL:endpoint]];
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication*)sender {return YES;}
- (void)applicationWillTerminate:(NSNotification*)notification {quitting=YES; stopController();}
@end

int main(void) {
    @autoreleasepool {
        signal(SIGPIPE,SIG_IGN);
        app=[NSApplication sharedApplication];
        [app setActivationPolicy:0];
        installMenu();
        RocketHost *host=[RocketHost new];
        [app setDelegate:host];
        [app run];
        stopController();
    }
    return 0;
}
