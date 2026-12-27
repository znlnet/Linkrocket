// Narrow 64-bit Darwin declarations for building without the Xcode SDK.
// Native builds use the actual public framework headers.
#include <objc/NSObject.h>
#include <stdint.h>
typedef struct { double width, height; } NSSize;
typedef struct { struct {double x,y;} origin; NSSize size; } NSRect;
#define NSMakeSize(w,h) ((NSSize){w,h})
#define NSMakeRect(x,y,w,h) ((NSRect){{x,y},{w,h}})
@class NSNotification, NSError, NSMenu, NSMenuItem, WKNavigation;
@protocol NSApplicationDelegate @end
@protocol NSWindowDelegate @end
@protocol WKNavigationDelegate @end
@interface NSString:NSObject
+ (instancetype)stringWithUTF8String:(const char*)ptr;
- (const char*)fileSystemRepresentation;
- (NSString*)stringByAppendingPathComponent:(NSString*)piece;
- (BOOL)isEqualToString:(NSString*)other;
@end
@interface NSBundle:NSObject
+ (instancetype)mainBundle;
- (NSString*)bundlePath;
@end
@interface NSURL:NSObject
+ (instancetype)URLWithString:(NSString*)s;
- (NSString*)host;
- (NSString*)scheme;
- (id)port;
@end
@interface NSURLRequest:NSObject
+ (instancetype)requestWithURL:(NSURL*)url;
- (NSURL*)URL;
@end
@interface NSMenu:NSObject
- (instancetype)initWithTitle:(NSString*)name;
- (NSMenuItem*)addItemWithTitle:(NSString*)t action:(SEL)sel keyEquivalent:(NSString*)s;
- (void)addItem:(NSMenuItem*)item;
- (void)setAutoenablesItems:(BOOL)flag;
@end
@interface NSMenuItem:NSObject
- (void)setSubmenu:(NSMenu*)menu;
- (void)setTitle:(NSString*)title;
- (void)setTarget:(id)target;
- (void)setEnabled:(BOOL)enabled;
- (void)setHidden:(BOOL)hidden;
+ (instancetype)separatorItem;
@end
@interface NSImage:NSObject
+ (instancetype)imageWithSystemSymbolName:(NSString*)name accessibilityDescription:(NSString*)description;
- (void)setTemplate:(BOOL)value;
@end
@interface NSStatusBarButton:NSObject
- (void)setImage:(NSImage*)image;
- (void)setTitle:(NSString*)title;
- (void)setToolTip:(NSString*)value;
@end
@interface NSStatusItem:NSObject
- (NSStatusBarButton*)button;
- (void)setMenu:(NSMenu*)menu;
@end
@interface NSStatusBar:NSObject
+ (instancetype)systemStatusBar;
- (NSStatusItem*)statusItemWithLength:(double)length;
@end
@interface NSApplication:NSObject
+ (instancetype)sharedApplication;
- (BOOL)setActivationPolicy:(NSInteger)policy;
- (void)setMainMenu:(NSMenu*)menu;
- (void)setDelegate:(id)d;
- (void)activateIgnoringOtherApps:(BOOL)flag;
- (void)terminate:(id)sender;
- (void)run;
@end
@interface NSAlert:NSObject
- (void)setMessageText:(NSString*)s;
- (void)setInformativeText:(NSString*)s;
- (id)addButtonWithTitle:(NSString*)title;
- (NSInteger)runModal;
@end
@interface NSScreen:NSObject
+ (instancetype)mainScreen;
- (NSRect)visibleFrame;
@end
@interface NSWindow:NSObject
- (instancetype)initWithContentRect:(NSRect)r styleMask:(NSUInteger)m backing:(NSUInteger)b defer:(BOOL)flag;
- (void)setTitle:(NSString*)title;
- (void)setContentMinSize:(NSSize)size;
- (void)setContentView:(id)v;
- (void)setReleasedWhenClosed:(BOOL)flag;
- (void)center;
- (void)setDelegate:(id)delegate;
- (void)orderOut:(id)sender;
- (BOOL)isMiniaturized;
- (void)deminiaturize:(id)sender;
- (void)makeKeyAndOrderFront:(id)sender;
@end
@interface NSTimer:NSObject
+ (instancetype)scheduledTimerWithTimeInterval:(double)interval target:(id)target selector:(SEL)sel userInfo:(id)info repeats:(BOOL)flag;
- (void)invalidate;
@end
@interface WKWebsiteDataStore:NSObject
+ (instancetype)nonPersistentDataStore;
@end
@interface WKWebViewConfiguration:NSObject
- (void)setWebsiteDataStore:(WKWebsiteDataStore*)store;
@end
@interface WKWebView:NSObject
- (instancetype)initWithFrame:(NSRect)r configuration:(WKWebViewConfiguration*)config;
- (WKNavigation*)loadRequest:(NSURLRequest*)request;
- (void)setNavigationDelegate:(id)d;
@end
@interface WKNavigationAction:NSObject
- (NSURLRequest*)request;
@end
typedef NSInteger WKNavigationActionPolicy;
enum { WKNavigationActionPolicyCancel=0, WKNavigationActionPolicyAllow=1 };
extern int32_t SecKeychainFindGenericPassword(void*,uint32_t,const char*,uint32_t,const char*,uint32_t*,void**,void*);
extern int32_t SecKeychainItemFreeContent(void*,void*);
