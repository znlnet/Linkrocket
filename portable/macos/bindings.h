// Narrow 64-bit Darwin declarations for building without the Xcode SDK.
// Native builds use the actual public framework headers.
#include <objc/NSObject.h>
#include <stdint.h>
typedef struct { double width, height; } NSSize;
typedef struct {double x,y;} NSPoint;
typedef struct { struct {double x,y;} origin; NSSize size; } NSRect;
#define NSMakeSize(w,h) ((NSSize){w,h})
#define NSMakeRect(x,y,w,h) ((NSRect){{x,y},{w,h}})
@class NSNotification, NSError, NSMenu, NSMenuItem, WKNavigation;
@protocol NSApplicationDelegate @end
@protocol NSWindowDelegate @end
@protocol WKNavigationDelegate @end
@protocol WKScriptMessageHandlerWithReply @end
@interface NSString:NSObject
+ (instancetype)stringWithUTF8String:(const char*)ptr;
- (const char*)fileSystemRepresentation;
- (const char*)UTF8String;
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
enum { NSEventTypeLeftMouseUp=2, NSEventMaskLeftMouseUp=1<<2, NSEventMaskRightMouseUp=1<<4, NSEventModifierFlagControl=1<<18 };
@interface NSEvent:NSObject
+ (double)doubleClickInterval;
- (NSUInteger)type;
- (NSUInteger)modifierFlags;
- (NSInteger)clickCount;
@end
@interface NSMenu:NSObject
- (BOOL)popUpMenuPositioningItem:(NSMenuItem*)item atLocation:(NSPoint)point inView:(id)view;
- (instancetype)initWithTitle:(NSString*)name;
- (NSMenuItem*)addItemWithTitle:(NSString*)t action:(SEL)sel keyEquivalent:(NSString*)s;
- (void)addItem:(NSMenuItem*)item;
- (void)setAutoenablesItems:(BOOL)flag;
@end
@interface NSMenuItem:NSObject
- (void)setSubmenu:(NSMenu*)menu;
- (void)setState:(NSInteger)state;
- (void)setRepresentedObject:(id)value;
- (id)representedObject;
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
- (void)setTarget:(id)target;
- (void)setAction:(SEL)action;
- (NSInteger)sendActionOn:(NSUInteger)mask;
- (void)highlight:(BOOL)highlight;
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
- (NSEvent*)currentEvent;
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
@interface NSWorkspace:NSObject
+ (instancetype)sharedWorkspace;
- (BOOL)accessibilityDisplayShouldReduceMotion;
@end
enum { NSWindowStyleMaskFullScreen = 1 << 14, NSApplicationActivationPolicyAccessory = 1 };
@interface NSWindow:NSObject
- (NSUInteger)styleMask;
- (NSScreen*)screen;
- (NSRect)frame;
- (void)setFrame:(NSRect)rect display:(BOOL)display animate:(BOOL)animate;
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
@interface WKFrameInfo:NSObject
- (BOOL)isMainFrame;
@end
@interface WKScriptMessage:NSObject
- (id)body;
- (id)webView;
- (WKFrameInfo*)frameInfo;
@end
@interface WKContentWorld:NSObject
+ (instancetype)pageWorld;
@end
@interface WKUserContentController:NSObject
- (void)addScriptMessageHandlerWithReply:(id)handler contentWorld:(WKContentWorld*)world name:(NSString*)name;
@end
@interface WKWebViewConfiguration:NSObject
- (WKUserContentController*)userContentController;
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

#define NSMakePoint(x,y) ((NSPoint){x,y})
@interface NSImage (Drawing)
- (instancetype)initWithSize:(NSSize)size;
- (void)lockFocus;
- (void)unlockFocus;
@end
@interface NSColor:NSObject
+ (NSColor*)blackColor;
- (void)set;
@end
@interface NSBezierPath:NSObject
+ (NSBezierPath*)bezierPath;
- (void)moveToPoint:(NSPoint)point;
- (void)lineToPoint:(NSPoint)point;
- (void)curveToPoint:(NSPoint)p controlPoint1:(NSPoint)p1 controlPoint2:(NSPoint)p2;
- (void)closePath;
- (void)appendBezierPathWithOvalInRect:(NSRect)rect;
- (void)setWindingRule:(NSInteger)rule;
- (void)setLineWidth:(double)width;
- (void)setLineJoinStyle:(NSInteger)style;
- (void)setLineCapStyle:(NSInteger)style;
- (void)stroke;
- (void)fill;
@end
@interface NSNumber:NSObject
+ (instancetype)numberWithInt:(int)value;
- (BOOL)boolValue;
@end
@interface NSDictionary:NSObject
- (id)objectForKey:(id)key;
- (id)mutableCopy;
@end
@interface NSMutableDictionary:NSDictionary
+ (instancetype)dictionary;
- (void)setObject:(id)value forKey:(id)key;
- (void)removeObjectForKey:(id)key;
@end
@interface NSUserDefaults:NSObject
+ (instancetype)standardUserDefaults;
- (BOOL)boolForKey:(NSString*)key;
- (void)setBool:(BOOL)b forKey:(NSString*)key;
- (void)setObject:(id)value forKey:(NSString*)key;
- (void)removeObjectForKey:(NSString*)key;
- (NSDictionary*)dictionaryForKey:(NSString*)key;
- (BOOL)synchronize;
@end

typedef void *AuthorizationRef, *SCPreferencesRef, *SCNetworkServiceRef, *SCNetworkProtocolRef;
typedef const void *CFStringRef, *CFDictionaryRef;
extern int32_t AuthorizationCreate(const void*,const void*,uint32_t,AuthorizationRef*);
extern int32_t AuthorizationFree(AuthorizationRef,uint32_t);
extern void CFRelease(const void*);
extern const void *SCDynamicStoreCopyValue(void*,CFStringRef);
extern CFDictionaryRef SCDynamicStoreCopyProxies(void*);
extern SCPreferencesRef SCPreferencesCreate(void*,CFStringRef,CFStringRef);
extern SCPreferencesRef SCPreferencesCreateWithAuthorization(void*,CFStringRef,CFStringRef,AuthorizationRef);
extern unsigned char SCPreferencesLock(SCPreferencesRef,unsigned char);
extern unsigned char SCPreferencesUnlock(SCPreferencesRef);
extern unsigned char SCPreferencesCommitChanges(SCPreferencesRef);
extern unsigned char SCPreferencesApplyChanges(SCPreferencesRef);
extern SCNetworkServiceRef SCNetworkServiceCopy(SCPreferencesRef,CFStringRef);
extern SCNetworkProtocolRef SCNetworkServiceCopyProtocol(SCNetworkServiceRef,CFStringRef);
extern unsigned char SCNetworkProtocolGetEnabled(SCNetworkProtocolRef);
extern CFDictionaryRef SCNetworkProtocolGetConfiguration(SCNetworkProtocolRef);
extern unsigned char SCNetworkProtocolSetConfiguration(SCNetworkProtocolRef,CFDictionaryRef);
