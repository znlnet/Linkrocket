"""Cross-link using Zig's Darwin libc, the Objective-C ABI and system frameworks.
These text stubs describe imports only. No Apple binary is bundled.
"""
from pathlib import Path
import subprocess

def stubs(where):
    libs={
        'objc':('/usr/lib/libobjc.A.dylib',['NSObject'],['objc_msgSend','objc_msgSend_stret','objc_autoreleasePoolPush','objc_autoreleasePoolPop','objc_alloc','objc_retain','objc_release','objc_autorelease','objc_alloc_init','objc_opt_new','objc_opt_self','objc_msgSendSuper2','_objc_empty_cache']),
        'Foundation':(None,['NSString','NSBundle','NSURL','NSURLRequest','NSTimer','NSNumber','NSDictionary','NSUserDefaults','NSMutableDictionary'],[]),
        'CoreFoundation':(None,[],['__CFConstantStringClassReference','CFRelease']),
        'AppKit':(None,['NSWorkspace','NSApplication','NSMenu','NSMenuItem','NSAlert','NSScreen','NSWindow','NSStatusBar','NSImage','NSBezierPath','NSColor','NSEvent'],[]),
        'WebKit':(None,['WKContentWorld','WKWebView','WKWebViewConfiguration','WKWebsiteDataStore'],[]),
        'Security':(None,[],['SecKeychainFindGenericPassword','SecKeychainItemFreeContent','AuthorizationCreate','AuthorizationFree']),
        'SystemConfiguration':(None,[],['SCDynamicStoreCopyValue','SCDynamicStoreCopyProxies',
          'SCPreferencesCreate','SCPreferencesCreateWithAuthorization','SCPreferencesLock','SCPreferencesUnlock',
          'SCPreferencesCommitChanges','SCPreferencesApplyChanges','SCNetworkServiceCopy',
          'SCNetworkServiceCopyProtocol','SCNetworkProtocolGetConfiguration','SCNetworkProtocolGetEnabled',
          'SCNetworkProtocolSetConfiguration'])}
    out=[]
    for name,(lib,classes,symbols) in libs.items():
        install=lib or '/System/Library/Frameworks/'+name+'.framework/Versions/'+('C' if name in ('AppKit','Foundation') else 'A')+'/'+name
        text='--- !tapi-tbd\ntbd-version: 4\ntargets: [ x86_64-macos, arm64-macos ]\n'
        text+=f"install-name: '{install}'\ncurrent-version: 1.0.0\ncompatibility-version: 1.0.0\nexports:\n  - targets: [ x86_64-macos, arm64-macos ]\n"
        if classes:text+='    objc-classes: [ '+', '.join(classes)+' ]\n'
        if symbols:text+='    symbols: [ '+', '.join('_'+s for s in symbols)+' ]\n'
        path=where/('lib'+name+'.tbd')
        path.write_text(text+'...\n')
        out.append('-l'+name)
    return ['-L'+str(where),*out]

def compile_host(src,where,arch,cc='zig'):
    cmd=[cc,'cc','-target',arch+'-macos.14.0','-O2','-Wl,-headerpad,0x1000','-fblocks','-fno-objc-arc','-DLINKROCKET_CROSS','-Wall','-Wextra','-Wno-unused-parameter','-Wno-undeclared-selector']
    subprocess.run(cmd+[src,*stubs(where),'-o',where/('Linkrocket.'+arch)],check=True)
