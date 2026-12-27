// Linkrocket desktop host. Cocoa owns the window, status item and controller lifetime.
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

static int readLegacyKey(unsigned char key[32]) {
    const char service[] = "dev.linkrocket.portable.profiles";
    const char account[] = "Linkrocket";
    uint32_t n = 0;
    void *contents = NULL;
    int status = SecKeychainFindGenericPassword(NULL,sizeof(service)-1,service,
        sizeof(account)-1,account,&n,&contents,NULL);
    if (status) return status;
    BOOL valid=(n==32 && contents!=NULL);
    if (valid) memcpy(key,contents,32);
    SecKeychainItemFreeContent(NULL,contents);
    return valid ? 0 : -1;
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

static BOOL startController(void) {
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
    return fcntl(outputFD,F_SETFL,O_NONBLOCK) != -1;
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
    [win addItemWithTitle:@"隐藏主窗口" action:@selector(performClose:) keyEquivalent:@"w"];
    [app setMainMenu:bar];
}

static NSStatusItem *statusItem;
static NSMenuItem *summaryItem, *toggleItem, *browserItem, *restoreItem;
static BOOL pending;
static int menuFlags = -1;
enum { Running = 1, Selected = 2, Legacy = 4, Smart = 8 };

static void messageBox(NSString *title, NSString *detail) {
    [app activateIgnoringOtherApps:YES];
    NSAlert *alert=[NSAlert new];
    [alert setMessageText:title];
    [alert setInformativeText:detail];
    [alert runModal];
    [alert release];
}

static void updateStatus(void) {
    BOOL ready=menuFlags>=0;
    BOOL running=ready && (menuFlags & Running);
    BOOL selected=ready && (menuFlags & Selected);
    NSString *state=@"Linkrocket · 正在启动";
    if (ready) {
        state=running ? ((menuFlags & Smart) ? @"本机代理运行中 · 智能分流" : @"本机代理运行中 · 全局代理")
                      : @"Linkrocket · 本机代理已停止";
    }
    if (pending) state=@"Linkrocket · 正在处理…";
    [summaryItem setTitle:state];
    [toggleItem setTitle:running ? @"停止本机代理" : (selected ? @"启动本机代理" : @"打开窗口添加节点…")];
    [toggleItem setEnabled:ready && !pending];
    [browserItem setEnabled:running && !pending];
    [restoreItem setHidden:!ready || !(menuFlags & Legacy)];
    [restoreItem setEnabled:!pending];
    NSStatusBarButton *button=[statusItem button];
    [button setToolTip:state];
    NSImage *image=[NSImage imageWithSystemSymbolName:running ? @"paperplane.fill" : @"paperplane"
                           accessibilityDescription:running ? @"Linkrocket 本机代理运行中" : @"Linkrocket 本机代理已停止"];
    if (image) {
        [image setTemplate:YES];
        [button setImage:image];
    } else {
        [button setTitle:running ? @"●" : @"LR"];
    }
}

static NSMenuItem *entry(NSMenu *menu, NSString *title, SEL action, id target) {
    NSMenuItem *item=[menu addItemWithTitle:title action:action keyEquivalent:@""];
    [item setTarget:target];
    return item;
}

static void installStatusItem(id host) {
    statusItem=[[[NSStatusBar systemStatusBar] statusItemWithLength:26.0] retain];
    NSMenu *menu=[[NSMenu alloc] initWithTitle:@"Linkrocket"];
    [menu setAutoenablesItems:NO];
    summaryItem=entry(menu,@"Linkrocket",NULL,nil);
    [summaryItem setEnabled:NO];
    [menu addItem:[NSMenuItem separatorItem]];
    entry(menu,@"显示主窗口",@selector(showWindow:),host);
    toggleItem=entry(menu,@"启动本机代理",@selector(toggleProxy:),host);
    browserItem=entry(menu,@"打开代理浏览器",@selector(openBrowser:),host);
    restoreItem=entry(menu,@"从旧版恢复配置…",@selector(restoreLegacy:),host);
    [menu addItem:[NSMenuItem separatorItem]];
    entry(menu,@"退出 Linkrocket",@selector(terminate:),app);
    [statusItem setMenu:menu];
    [menu release];
    updateStatus();
}

static void sendCommand(const void *bytes, size_t length) {
    if (pending || quitting || !endpoint) return;
    ssize_t sent;
    do { sent=write(controlFD,bytes,length); } while (sent<0 && errno==EINTR);
    if (sent!=(ssize_t)length) {fail(@"无法与本机服务通信，请重新打开 Linkrocket。");return;}
    pending=YES;
    updateStatus();
}

// The first line starts the web UI. Later lines only convey menu flags
// and fixed messages. Reads can contain multiple lines or a partial line.
static void handleLine(void) {
    if (line[0]=='!') {fail([NSString stringWithUTF8String:line+1]);return;}
    if (!endpoint) {
        NSURL *url=[NSURL URLWithString:[NSString stringWithUTF8String:line]];
        if (![[url scheme] isEqualToString:@"http"] || ![[url host] isEqualToString:@"127.0.0.1"] || ![url port]) {
            fail(@"本地界面地址无效。");return;
        }
        endpoint=[url retain];
        [view loadRequest:[NSURLRequest requestWithURL:endpoint]];
        return;
    }
    if (!line[0] || !strchr("@=+-",line[0])) return;
    char *end=NULL;
    long value=strtol(line+1,&end,10);
    if (end==line+1 || value<0 || value>15 || (*end && *end!=' ')) return;
    menuFlags=(int)value;
    if (line[0]!='@') pending=NO;
    updateStatus();
    if ((line[0]=='-' || line[0]=='+') && *end==' ') {
        messageBox(line[0]=='-' ? @"操作未完成" : @"Linkrocket",[NSString stringWithUTF8String:end+1]);
    }
}

@interface RocketHost:NSObject<NSApplicationDelegate,WKNavigationDelegate,NSWindowDelegate>
@end
@implementation RocketHost
- (void)showWindow:(id)sender {
    [app activateIgnoringOtherApps:YES];
    if ([window isMiniaturized]) [window deminiaturize:nil];
    [window makeKeyAndOrderFront:nil];
}
- (BOOL)applicationShouldHandleReopen:(NSApplication*)sender hasVisibleWindows:(BOOL)visible {
    [self showWindow:nil];
    return NO;
}
- (BOOL)windowShouldClose:(NSWindow*)sender {
    if (quitting) return YES;
    [sender orderOut:nil];
    return NO;
}
- (void)toggleProxy:(id)sender {
    if (menuFlags<0 || pending) return;
    if (menuFlags & Running) sendCommand("D",1);
    else if (menuFlags & Selected) sendCommand("C",1);
    else [self showWindow:nil];
}
- (void)openBrowser:(id)sender {sendCommand("B",1);}
- (void)restoreLegacy:(id)sender {
    if (pending || menuFlags<0 || !(menuFlags & Legacy)) return;
    [self showWindow:nil];
    NSAlert *alert=[NSAlert new];
    [alert setMessageText:@"从旧版恢复配置？"];
    [alert setInformativeText:@"仅此次恢复需要读取旧密钥，macOS 可能要求登录钥匙串密码。恢复的节点会合并到本机配置，密钥保存在当前用户目录。原文件保持不变。也可以取消并重新导入订阅。"];
    [alert addButtonWithTitle:@"取消"];
    [alert addButtonWithTitle:@"恢复配置"];
    NSInteger choice=[alert runModal];
    [alert release];
    if (choice!=1001 || quitting) return; // NSAlertSecondButtonReturn
    unsigned char command[33]={'R'};
    int result=readLegacyKey(command+1);
    if (result==0) sendCommand(command,sizeof(command));
    memset_s(command,sizeof(command),0,sizeof(command));
    if (result && result!=-128 && result!=-25293) {
        messageBox(@"未能读取旧密钥",@"旧版配置仍然保留。你也可以直接重新添加订阅。");
    }
}
- (void)applicationDidFinishLaunching:(NSNotification*)notification {
    NSRect screen=[[NSScreen mainScreen] visibleFrame];
    double width=screen.size.width-60, height=screen.size.height-70;
    NSRect frame=NSMakeRect(0,0,width<700 ? 700 : width>1120 ? 1120 : width,
                                  height<550 ? 550 : height>850 ? 850 : height);
    // Titled, closable, miniaturizable and resizable, with a buffered backing store.
    window=[[NSWindow alloc] initWithContentRect:frame styleMask:15 backing:2 defer:NO];
    [window setReleasedWhenClosed:NO];
    [window setDelegate:self];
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
    installStatusItem(self);
    if (!startController()) {fail(@"无法启动本机服务，请确认应用包完整。");return;}
    monitor=[NSTimer scheduledTimerWithTimeInterval:0.25 target:self selector:@selector(poll:) userInfo:nil repeats:YES];
}
- (void)poll:(NSTimer*)t {
    if (quitting) return;
    char batch[4096];
    ssize_t n=read(outputFD,batch,sizeof(batch));
    if (n<0 && errno!=EAGAIN && errno!=EINTR) {fail(@"无法读取本机服务状态。");return;}
    for (ssize_t i=0;i<n;i++) {
        if (batch[i]=='\n') {
            line[lineLength]=0;
            lineLength=0;
            handleLine();
            if (quitting) return;
        } else {
            if (lineLength>=sizeof(line)-1) {fail(@"本机服务返回了无效状态。");return;}
            line[lineLength++]=batch[i];
        }
    }
    if (!endpoint && ++ticks>160) {fail(@"本机服务启动超时，请重新打开 Linkrocket。");return;}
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
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication*)sender {return NO;}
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
