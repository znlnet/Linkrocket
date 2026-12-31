// Linkrocket desktop host. Cocoa owns the window, status item and controller lifetime.
#ifdef LINKROCKET_CROSS
#include "bindings.h"
#else
#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
#import <Security/Security.h>
#import <SystemConfiguration/SystemConfiguration.h>
#endif
#include "WindowSizing.h"
#include "ProxySession.h"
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

static void releaseSystemProxy(void);
static void stopController(void) {
    releaseSystemProxy();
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
static NSMenuItem *updateItem, *appUpdateItem;
static BOOL updating;
static void installMenu(id host) {
    NSMenu *bar=[NSMenu new];
    NSMenu *main=submenu(bar,@"Linkrocket");
    [main addItemWithTitle:@"关于 Linkrocket" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
    appUpdateItem=[main addItemWithTitle:@"检查更新…" action:@selector(checkUpdate:) keyEquivalent:@""];
    [appUpdateItem setTarget:host];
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
static NSMenu *statusMenu;
static NSTimer *menuClickTimer;
static NSMenuItem *summaryItem, *toggleItem, *browserItem, *restoreItem;
static NSMenuItem *nodesItem, *modeItem, *smartItem, *globalItem;
static NSMenu *buildingMenu, *currentGroup;
static NSMenuItem *groupItem;
static id menuHost;
static BOOL pending;
static int menuFlags = -1;

static void messageBox(NSString *title, NSString *detail) {
    [app activateIgnoringOtherApps:YES];
    NSAlert *alert=[NSAlert new];
    [alert setMessageText:title];
    [alert setInformativeText:detail];
    [alert runModal];
    [alert release];
}

#include "SystemProxy.h"
#include "RocketIcon.h"
static unsigned flameFrame;
static void updateMenuImage(void) {
    static NSImage *previous;
    BOOL reduced=menuFlags>=0 && (menuFlags & Running) && [[NSWorkspace sharedWorkspace] accessibilityDisplayShouldReduceMotion];
    NSImage *image=rocketImage(menuFlags,flameFrame,reduced);
    if (image!=previous) {
        [[statusItem button] setImage:image];
        previous=image;
    }
}
static NSMenuItem *autoItem,*recoverItem,*testItem,*quickItem,*holdItem;
static BOOL testing;
// This is only a stop preference. Never restore a live connection or
// a standby service automatically when the app starts.
static NSString *const restoreOnStopKey=@"LRRestoreOnStop";
static BOOL keepOnPause(void) {
    return ![[NSUserDefaults standardUserDefaults] boolForKey:restoreOnStopKey];
}
static BOOL agree(NSString *title, NSString *detail, NSString *action) {
    [app activateIgnoringOtherApps:YES];
    NSAlert *alert=[NSAlert new];
    [alert setMessageText:title];
    [alert setInformativeText:detail];
    [alert addButtonWithTitle:@"取消"];
    [alert addButtonWithTitle:action];
    NSInteger result=[alert runModal];
    [alert release];
    return result==1001 && !quitting;
}
static void updateStatus(void) {
    BOOL ready=menuFlags>=0;
    BOOL tcp=ready && !(menuFlags & NoTCP);
    BOOL running=ready && (menuFlags & Running);
    BOOL selected=ready && (menuFlags & Selected);
    BOOL paused=ready && (menuFlags & Paused);
    BOOL hold=ready && (menuFlags & Hold);
    BOOL effective=effectiveProxy();
    NSString *state=@"Linkrocket · 正在启动";
    if (ready) {
        state=running ? ((menuFlags & Smart) ? @"本机代理运行中 · 智能分流" : @"本机代理运行中 · 全局代理")
                      : @"Linkrocket · 本机代理已停止";
    }

    if (running && effective && !pending) state=(menuFlags & Smart) ? @"系统网页代理 · 智能分流" : @"系统网页代理 · 全局代理";
    if (running && applied && !effective) state=@"系统代理未生效 · 仅本机";
    if (running && !tcp) state=@"仅 UDP 代理 · SOCKS5";
    if (paused) state=@"节点已暂停 · 流量直连";
    if (pending) state=testing ? @"正在检测节点 HTTPS…" : @"Linkrocket · 正在处理…";
    static char reported;
    char status=proxyFeedback(menuFlags,effective,automaticProxy(),keepOnPause());
    if (ready && !quitting && status!=reported && write(controlFD,&status,1)==1) reported=status;
    [summaryItem setTitle:state];
    [autoItem setState:automaticProxy() ? 1 : 0];
    [autoItem setEnabled:tcp && !pending && !changing && !paused];
    [holdItem setState:keepOnPause() ? 1 : 0];
    [holdItem setEnabled:tcp && !pending && !changing && !paused && automaticProxy()];
    [testItem setEnabled:selected && !pending && !changing];
    [quickItem setEnabled:tcp && selected && !running && !paused && !pending && !changing && !lastProxy()];
    [recoverItem setTitle:((running || paused) && applied) ? @"完全断开并还原" : @"恢复系统代理"];
    [recoverItem setHidden:!ready || !lastProxy()];
    [recoverItem setEnabled:ready && !pending && !changing];
    [toggleItem setTitle:paused ? @"恢复节点代理" : running ? (hold ? @"暂停节点并直连" : @"断开连接") : (selected ? @"连接当前节点" : @"打开窗口添加节点…")];
    [toggleItem setEnabled:ready && !pending && !changing];
    [browserItem setEnabled:tcp && running && !pending];
    [nodesItem setEnabled:selected && !pending];
    [modeItem setEnabled:ready && !pending];
    [smartItem setState:(ready && (menuFlags & Smart)) ? 1 : 0];
    [globalItem setState:(ready && !(menuFlags & Smart)) ? 1 : 0];
    [modeItem setTitle:ready ? ((menuFlags & Smart) ? @"代理模式 · 智能分流" : @"代理模式 · 全局代理") : @"代理模式"];
    [restoreItem setHidden:!ready || !(menuFlags & Legacy)];
    [restoreItem setEnabled:!pending];
    [updateItem setEnabled:ready && !updating];
    NSStatusBarButton *button=[statusItem button];
    [button setToolTip:state];
    updateMenuImage();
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
    testItem=entry(menu,@"检测当前节点…",@selector(testNode:),host);
    quickItem=entry(menu,@"仅用代理浏览器…",@selector(quickBrowser:),host);
    menuHost=host;
    nodesItem=entry(menu,@"切换节点",NULL,nil);
    modeItem=entry(menu,@"代理模式",NULL,nil);
    NSMenu *modes=[[NSMenu alloc] initWithTitle:@"代理模式"];
    [modes setAutoenablesItems:NO];
    smartItem=entry(modes,@"智能分流",@selector(chooseMode:),host);
    globalItem=entry(modes,@"全局代理",@selector(chooseMode:),host);
    [modeItem setSubmenu:modes];
    [modes release];
    [menu addItem:[NSMenuItem separatorItem]];
    autoItem=entry(menu,@"自动设置系统代理",@selector(automatic:),host);
    holdItem=entry(menu,@"暂停时保留系统代理",@selector(holdProxy:),host);
    recoverItem=entry(menu,@"恢复系统代理",@selector(recoverProxy:),host);
    browserItem=entry(menu,@"打开代理浏览器",@selector(openBrowser:),host);
    restoreItem=entry(menu,@"从旧版恢复配置…",@selector(restoreLegacy:),host);
    [menu addItem:[NSMenuItem separatorItem]];
    updateItem=entry(menu,@"检查更新…",@selector(checkUpdate:),host);
    entry(menu,@"退出 Linkrocket",@selector(terminate:),app);
    // Attaching the menu directly consumes the first click before a double click can arrive.
    statusMenu=menu;
    NSStatusBarButton *button=[statusItem button];
    [button setTarget:host];
    [button setAction:@selector(statusClicked:)];
    [button sendActionOn:NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp];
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

#ifdef LINKROCKET_SPARKLE
#import <Sparkle/Sparkle.h>
static void updateLabel(NSString *label) {
    updating=(label!=nil);
    [window setTitle:label ?: @"Linkrocket"];
    [updateItem setTitle:label ?: @"检查更新…"];
    [appUpdateItem setTitle:label ?: @"检查更新…"];
    updateStatus();
}
static void updateAlert(NSString *title,NSString *text) {messageBox(title,text);}
static BOOL validUpdateItem(SUAppcastItem *item) {
#if defined(__arm64__)
    NSString *arch=@"arm64";
#else
    NSString *arch=@"x86_64";
#endif
    NSString *v=item.displayVersionString;
    if (v.length==0 || v.length>10 || [[v componentsSeparatedByString:@"."] count]!=3 ||
        [v rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789."] invertedSet]].location!=NSNotFound) return NO;
    NSString *url=[NSString stringWithFormat:@"https://github.com/znlnet/Linkrocket/releases/download/linkrocket-v%@/Linkrocket-%@-macOS-%@.zip",v,v,arch];
    return [item.fileURL.absoluteString isEqualToString:url] && item.contentLength>0 && item.contentLength<=(180ULL<<20);
}
static BOOL confirmUpdate(NSString *v,uint64_t size) {
    NSString *text=[NSString stringWithFormat:@"Linkrocket %@（%.1f MB）\n确认后会下载并验证签名，断开代理，自动安装并重新打开。节点和策略会保留。测试版未经 Apple 公证，系统可能要求确认。",v,size/1000000.0];
    return agree(@"发现新版本",text,@"更新并重启");
}
static BOOL prepareRestart(void) {
    if (pending || changing || quitting) return NO;
    if (lastProxy()) setSystemProxy(NO);
    return !lastProxy() && !quitting;
}
#include "Update.h"
#endif

static void checkUpdates(void) {
    if (updating || quitting || menuFlags<0) return;
#ifdef LINKROCKET_SPARKLE
    static LRUpdater *driver;
    if (!driver) driver=[LRUpdater new];
    [driver check];
#else
    messageBox(@"检查更新",@"此本地构建未启用签名更新，请使用 Linkrocket 的发布版。");
#endif
}

// Stage the whole list before replacement, including when pipe reads split
// an individual UTF-8 label or span several groups of nodes.
static void nodeLine(void) {
    if (line[0]=='#') {
        [buildingMenu release];
        buildingMenu=[[NSMenu alloc] initWithTitle:@"切换节点"];
        [buildingMenu setAutoenablesItems:NO];
        currentGroup=buildingMenu;
        groupItem=nil;
    } else if (line[0]==':' && buildingMenu) {
        NSString *title=[NSString stringWithUTF8String:line+1];
        groupItem=entry(buildingMenu,title,NULL,nil);
        NSMenu *group=[[NSMenu alloc] initWithTitle:title];
        [group setAutoenablesItems:NO];
        [groupItem setSubmenu:group];
        currentGroup=group;
        [group release];
    } else if (line[0]=='>' && buildingMenu && strlen(line)>34) {
        char token[33]={0};
        memcpy(token,line+2,32);
        NSString *title=[NSString stringWithUTF8String:line+34];
        NSMenuItem *node=entry(currentGroup,title,@selector(chooseNode:),menuHost);
        [node setRepresentedObject:[NSString stringWithUTF8String:token]];
        if (line[1]=='1') {
            [node setState:1];
            [groupItem setState:1];
        }
    } else if (line[0]=='.' && buildingMenu) {
        [nodesItem setSubmenu:buildingMenu];
        [buildingMenu release];
        buildingMenu=nil;
        currentGroup=nil;
        groupItem=nil;
    }
}

// The first line starts the web UI. Later lines contain menu state only.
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
    if (strcmp(line,"^U")==0) {checkUpdates();return;}
    if (line[0] && strchr("#:>.",line[0])) {nodeLine();return;}
    if (!line[0] || !strchr("@=+-",line[0])) return;
    char *end=NULL;
    long value=strtol(line+1,&end,10);
    if (end==line+1 || value<0 || value>127 || (*end && *end!=' ')) return;
    int before=menuFlags;
    menuFlags=(int)value;
    if (before<0 && lastProxy()) {
        checkRecovery();
        if (lastProxy()) setSystemProxy(NO);
    }
    switch (proxyChange(before,menuFlags,automaticProxy(),applied)) {
        case ProxyEnable: setSystemProxy(YES); break;
        case ProxyRestore: setSystemProxy(NO); break;
        case ProxyUnchanged: break;
    }
    if (line[0]!='@') {pending=NO;testing=NO;}
    updateStatus();
    if ((line[0]=='-' || line[0]=='+') && *end==' ') {
        messageBox(line[0]=='-' ? @"操作未完成" : @"Linkrocket",[NSString stringWithUTF8String:end+1]);
    }
}

@interface RocketWindow:NSWindow
@end
@implementation RocketWindow
- (double)animationResizeTime:(NSRect)newFrame {return 0.26;}
@end

@interface RocketHost:NSObject<NSApplicationDelegate,WKNavigationDelegate,WKScriptMessageHandlerWithReply,NSWindowDelegate>
@end
@implementation RocketHost
// Only two layout intents from our main view. No JS-provided coordinates,
// scripts, file paths or shell commands reach the host.
- (void)userContentController:(WKUserContentController*)sender
      didReceiveScriptMessage:(WKScriptMessage*)message
                 replyHandler:(void (^)(id,NSString*))reply {
    if (!endpoint || quitting || [message webView]!=view || ![[message frameInfo] isMainFrame]) {
        reply(nil,@"Invalid view");
        return;
    }
    id body=[message body];
    BOOL compact=[@"compact" isEqual:body];
    if (!compact && ![@"expand" isEqual:body]) {reply(nil,@"Invalid layout");return;}
    static double savedWidth;
    NSRect frame=[window frame];
    NSScreen *screen=[window screen] ?: [NSScreen mainScreen];
    if (([window styleMask] & NSWindowStyleMaskFullScreen) ||
        !sidebarFrame(&frame,[screen visibleFrame],compact,&savedWidth)) {
        reply(@"inline",nil);
        return;
    }
    BOOL animate=![[NSWorkspace sharedWorkspace] accessibilityDisplayShouldReduceMotion];
    [window setFrame:frame display:YES animate:animate];
    reply(@"resized",nil);
}
- (void)showWindow:(id)sender {
    [app activateIgnoringOtherApps:YES];
    if ([window isMiniaturized]) [window deminiaturize:nil];
    [window makeKeyAndOrderFront:nil];
}
- (void)openStatusMenu:(NSTimer*)timer {
    menuClickTimer=nil;
    if (quitting) return;
    NSStatusBarButton *button=[statusItem button];
    [button highlight:YES];
    [statusMenu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0,-3) inView:button];
    [button highlight:NO];
}
- (void)handleStatusClick:(NSEvent*)event {
    [menuClickTimer invalidate];
    menuClickTimer=nil;
    if ([event type]!=NSEventTypeLeftMouseUp || ([event modifierFlags] & NSEventModifierFlagControl)) {
        [self openStatusMenu:nil];
    } else if ([event clickCount]>=2) {
        [self showWindow:nil];
    } else {
        menuClickTimer=[NSTimer scheduledTimerWithTimeInterval:[NSEvent doubleClickInterval]
            target:self selector:@selector(openStatusMenu:) userInfo:nil repeats:NO];
    }
}
- (void)statusClicked:(id)sender {
    [self handleStatusClick:[app currentEvent]];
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
- (void)testNode:(id)sender {
    if (menuFlags<0 || !(menuFlags & Selected) || pending || changing) return;
    if (!agree(@"检测当前节点", @"先检查节点端口，再单独通过该节点向 www.apple.com 发起 HTTPS 请求。若 WebSocket 提前数据握手失败，将用同一节点尝试普通握手一次，通过后记住此偏好。测试不使用直连或分流，不更改系统代理，不发送订阅、配置或访问记录。测试网站会看到节点出口 IP。", @"开始检测")) return;
    testing=YES;
    sendCommand("T",1);
}
- (void)quickBrowser:(id)sender {
    if (menuFlags<0 || !(menuFlags & Selected) || (menuFlags & (Running|Paused)) || pending || changing || lastProxy()) return;
    if (automaticProxy() && !agree(@"仅用代理浏览器", @"改用独立的 Chrome、Edge、Brave 或 Chromium 窗口，不修改系统网络。Safari 等应用保持原状。此偏好会保留，可在菜单栏重新勾选「自动设置系统代理」。", @"使用浏览器模式")) return;
    [[NSUserDefaults standardUserDefaults] setBool:YES forKey:optOutKey];
    sendCommand("W",1);
}
- (void)holdProxy:(id)sender {
    if (pending || changing || menuFlags<0 || (menuFlags & Paused) || !automaticProxy()) return;
    BOOL keep=!keepOnPause();
    [[NSUserDefaults standardUserDefaults] setBool:!keep forKey:restoreOnStopKey];
    updateStatus();
}
- (void)automatic:(id)sender {
    if (changing || pending || menuFlags<0 || (menuFlags & Paused)) return;
    BOOL enable=!automaticProxy();
    [[NSUserDefaults standardUserDefaults] setBool:!enable forKey:optOutKey];
    if (menuFlags & Running) {
        setSystemProxy(enable);
        if (!enable && applied) [[NSUserDefaults standardUserDefaults] setBool:NO forKey:optOutKey];
    }
    updateStatus();
}
- (void)recoverProxy:(id)sender {
    if (changing || pending || menuFlags<0 || !lastProxy()) return;
    // Restore first. If the system authorization is cancelled the owned
    // endpoint must still be listening. X stops both kinds of listener.
    BOOL disconnect=applied && (menuFlags & (Running|Paused));
    setSystemProxy(NO);
    if (disconnect && !lastProxy()) sendCommand("X",1);
    else updateStatus();
}
- (void)checkUpdate:(id)sender {
    checkUpdates();
}
- (void)openBrowser:(id)sender {sendCommand("B",1);}
- (void)chooseMode:(NSMenuItem*)sender {
    if (menuFlags<0 || pending || (sender==smartItem)==((menuFlags & Smart)!=0)) return;
    sendCommand(sender==smartItem ? "S" : "G",1);
}
- (void)chooseNode:(NSMenuItem*)sender {
    const char *token=[[sender representedObject] UTF8String];
    if (!token || strlen(token)!=32) return;
    unsigned char command[33]={'N'};
    memcpy(command+1,token,32);
    sendCommand(command,sizeof(command));
}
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
    window=[[RocketWindow alloc] initWithContentRect:frame styleMask:15 backing:2 defer:NO];
    [window setReleasedWhenClosed:NO];
    [window setDelegate:self];
    [window setTitle:@"Linkrocket"];
    [window setContentMinSize:NSMakeSize(400,530)];
    WKWebViewConfiguration *configuration=[WKWebViewConfiguration new];
    [[configuration userContentController] addScriptMessageHandlerWithReply:self contentWorld:[WKContentWorld pageWorld] name:@"linkrocketSidebar"];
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
    if (quitting || changing) return;
    static unsigned probe;
    ++probe;
    if (menuFlags>=0 && (menuFlags & Running)) {
        ++flameFrame;
        updateMenuImage();
    }
    // Applying preferences and observing the resulting active service
    // may happen on different turns of the run loop. Only re-read here.
    if (probe%4==0 && applied && menuFlags>=0 && (menuFlags & Running) &&
        !(menuFlags & Hold) && keepOnPause() && automaticProxy()) updateStatus();
    if (probe%20==0 && applied && menuFlags>=0 && !(menuFlags & NoTCP) && (menuFlags & (Running|Paused)) && automaticProxy()) {
        NSString *current=primaryService();
        if (current && ![current isEqualToString:[lastProxy() objectForKey:@"service"]]) {
            setSystemProxy(NO);
            if (!lastProxy()) setSystemProxy(YES);
        }
        updateStatus();
    }
    for (int round=0;round<16;round++) {
        char batch[16384];
        ssize_t n=read(outputFD,batch,sizeof(batch));
        if (n<0 && errno!=EAGAIN && errno!=EINTR) {fail(@"无法读取本机服务状态。");return;}
        if (n<=0) break;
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
- (void)applicationWillTerminate:(NSNotification*)notification {
    quitting=YES;
    [menuClickTimer invalidate];
    menuClickTimer=nil;
    stopController();
}
@end

int main(void) {
    @autoreleasepool {
        signal(SIGPIPE,SIG_IGN);
        app=[NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        RocketHost *host=[RocketHost new];
        installMenu(host);
        [app setDelegate:host];
        [app run];
        stopController();
    }
    return 0;
}
