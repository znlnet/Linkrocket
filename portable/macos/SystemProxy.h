// Use the system authorization UI. Never collect passwords or run a shell.
// Called only by the main thread, after the controller has acquired the single-instance lock.
static AuthorizationRef proxyAuth;
static BOOL applied, changing;
static NSString *const restoreKey=@"LRWebProxyBefore";
static NSString *const optOutKey=@"LRLocalOnly";

static NSString *primaryService(void) {
    for (int i=0;i<2;i++) {
        NSString *key=i ? @"State:/Network/Global/IPv6" : @"State:/Network/Global/IPv4";
        NSDictionary *state=(NSDictionary*)SCDynamicStoreCopyValue(NULL,(CFStringRef)key);
        NSString *sid=[[[state objectForKey:@"PrimaryService"] retain] autorelease];
        [state release];
        if (sid) return sid;
    }
    return nil;
}

static BOOL proxyBusy(NSDictionary *d) {
    NSString *keys[]={@"HTTPEnable",@"HTTPSEnable",@"SOCKSEnable",
                      @"ProxyAutoConfigEnable",@"ProxyAutoDiscoveryEnable"};
    for (unsigned i=0;i<sizeof(keys)/sizeof(*keys);i++)
        if ([[d objectForKey:keys[i]] boolValue]) return YES;
    return NO;
}

// A successful preferences write is not proof that the current service
// actually uses our HTTP and HTTPS endpoints. Re-read effective settings.
static BOOL effectiveProxy(void) {
    if (!applied) return NO;
    NSDictionary *d=(NSDictionary*)SCDynamicStoreCopyProxies(NULL);
    BOOL active=[[d objectForKey:@"HTTPEnable"] boolValue] &&
        [[d objectForKey:@"HTTPSEnable"] boolValue] &&
        [[d objectForKey:@"HTTPProxy"] isEqual:@"127.0.0.1"] &&
        [[d objectForKey:@"HTTPSProxy"] isEqual:@"127.0.0.1"] &&
        [[d objectForKey:@"HTTPPort"] isEqual:@17890] &&
        [[d objectForKey:@"HTTPSPort"] isEqual:@17890] &&
        ![[d objectForKey:@"ProxyAutoConfigEnable"] boolValue] &&
        ![[d objectForKey:@"ProxyAutoDiscoveryEnable"] boolValue];
    [d release];
    return active;
}

static BOOL automaticProxy(void) {
    return ![[NSUserDefaults standardUserDefaults] boolForKey:optOutKey];
}

static NSDictionary *lastProxy(void) {
    return [[NSUserDefaults standardUserDefaults] dictionaryForKey:restoreKey];
}

static void clearRestore(void) {
    NSUserDefaults *defaults=[NSUserDefaults standardUserDefaults];
    [defaults removeObjectForKey:restoreKey];
    [defaults synchronize];
    applied=NO;
}

// Return a user-facing warning or nil. Only mutate six keys of the primary
// service. Keep an on-disk recovery record before committing a preference.
static NSString *editProxy(BOOL enable) {
    NSUserDefaults *defaults=[NSUserDefaults standardUserDefaults];
    NSDictionary *saved=lastProxy();
    if (!enable && !saved) {applied=NO;return nil;}
    if (enable && saved) return @"上次代理尚未恢复，请先从菜单栏选择「恢复系统代理」。";
    NSString *sid=enable ? primaryService() : [saved objectForKey:@"service"];
    if (!sid || ![sid isKindOfClass:[NSString class]]) return @"没有可用的网络服务，请检查网络连接后重试。";
    NSString *keys[]={@"HTTPEnable",@"HTTPProxy",@"HTTPPort",@"HTTPSEnable",@"HTTPSProxy",@"HTTPSPort"};
    id ours[]={@1,@"127.0.0.1",@17890,@1,@"127.0.0.1",@17890};
    if (enable) {
        NSDictionary *effective=(NSDictionary*)SCDynamicStoreCopyProxies(NULL);
        BOOL conflict=proxyBusy(effective);
        [effective release];
        if (conflict) return @"检测到正在使用的代理或 PAC。已保留原设置，本次仅运行本地代理。";
    }
    NSString *error=enable ? @"未能设置系统代理，请检查系统网络授权。仍可使用专用代理浏览器。"
                           : @"未能恢复系统代理。请重试或在系统设置的网络代理中检查 127.0.0.1 的 17890 端口。";
    if (!proxyAuth && AuthorizationCreate(NULL,NULL,0,&proxyAuth)!=0) return error;
    SCPreferencesRef prefs=SCPreferencesCreateWithAuthorization(NULL,(CFStringRef)@"Linkrocket",NULL,proxyAuth);
    if (!prefs) return error;
    SCNetworkServiceRef service=NULL;
    SCNetworkProtocolRef protocol=NULL;
    BOOL locked=SCPreferencesLock(prefs,0);
    if (locked) {
        service=SCNetworkServiceCopy(prefs,(CFStringRef)sid);
        if (service) protocol=SCNetworkServiceCopyProtocol(service,(CFStringRef)@"Proxies");
    }
    if (protocol && (!enable || SCNetworkProtocolGetEnabled(protocol))) {
        NSDictionary *old=[[(NSDictionary*)SCNetworkProtocolGetConfiguration(protocol) retain] autorelease];
        NSMutableDictionary *updated=old ? [[old mutableCopy] autorelease] : [NSMutableDictionary dictionary];
        NSMutableDictionary *before=[NSMutableDictionary dictionary];
        [before setObject:sid forKey:@"service"];
        BOOL safe=YES,changed=NO,external=NO;
        if (enable) {
            if (proxyBusy(old) || ![sid isEqualToString:primaryService()]) {
                safe=NO;
                error=@"网络已切换或已有代理。本次仅启动本地代理，请检查网络设置。";
            }
            for (int i=0;i<6;i++) {
                id v=[old objectForKey:keys[i]];
                if (v) [before setObject:v forKey:keys[i]];
                [updated setObject:ours[i] forKey:keys[i]];
            }
            if (safe) {
                [defaults setObject:before forKey:restoreKey];
                safe=[defaults synchronize];
                if (!safe) clearRestore();
            }
            changed=YES;
        } else {
            // Restore each endpoint only if all three fields are still ours.
            // A newer proxy configured by another app always takes precedence.
            for (int offset=0;offset<6;offset+=3) {
                BOOL match=YES;
                for (int i=offset;i<offset+3;i++)
                    if (![[old objectForKey:keys[i]] isEqual:ours[i]]) match=NO;
                if (!match) {external=YES;continue;}
                for (int i=offset;i<offset+3;i++) {
                    id v=[saved objectForKey:keys[i]];
                    if (i==offset && v) v=@0;
                    if (v) [updated setObject:v forKey:keys[i]];
                    else [updated removeObjectForKey:keys[i]];
                }
                changed=YES;
            }
        }
        if (!changed) {
            // Both endpoints have been changed externally, or the app
            // stopped after restoring the preferences but before cleanup.
            if (SCPreferencesApplyChanges(prefs)) {clearRestore();error=nil;}
        } else if (safe) {
            if (!SCNetworkProtocolSetConfiguration(protocol,(CFDictionaryRef)updated) ||
                !SCPreferencesCommitChanges(prefs)) {
                if (enable) clearRestore();
            } else if (SCPreferencesApplyChanges(prefs)) {
                if (enable) applied=YES;
                else clearRestore();
                error=external ? @"已保留其他应用改过的代理设置。" : nil;
            } else if (enable && SCNetworkProtocolSetConfiguration(protocol,(CFDictionaryRef)old) &&
                       SCPreferencesCommitChanges(prefs) && SCPreferencesApplyChanges(prefs)) {
                clearRestore();
            } else {
                error=@"系统网络设置未完全应用，请在菜单栏恢复系统代理，或检查系统设置中的网页代理。";
            }
        }
    }
    if (protocol) CFRelease(protocol);
    if (service) CFRelease(service);
    if (locked) SCPreferencesUnlock(prefs);
    CFRelease(prefs);
    return error;
}

// Avoid asking for authorization on launch if an old recovery record
// survives after the network settings have already been restored.
static void checkRecovery(void) {
    NSString *sid=[lastProxy() objectForKey:@"service"];
    if (![sid isKindOfClass:[NSString class]]) return;
    SCPreferencesRef prefs=SCPreferencesCreate(NULL,(CFStringRef)@"Linkrocket",NULL);
    if (!prefs) return;
    SCNetworkServiceRef service=SCNetworkServiceCopy(prefs,(CFStringRef)sid);
    SCNetworkProtocolRef protocol=service ? SCNetworkServiceCopyProtocol(service,(CFStringRef)@"Proxies") : NULL;
    if (protocol) {
        NSDictionary *d=(NSDictionary*)SCNetworkProtocolGetConfiguration(protocol);
        BOOL http=[[d objectForKey:@"HTTPEnable"] boolValue] && [[d objectForKey:@"HTTPProxy"] isEqual:@"127.0.0.1"] && [[d objectForKey:@"HTTPPort"] isEqual:@17890];
        BOOL https=[[d objectForKey:@"HTTPSEnable"] boolValue] && [[d objectForKey:@"HTTPSProxy"] isEqual:@"127.0.0.1"] && [[d objectForKey:@"HTTPSPort"] isEqual:@17890];
        if (d && !http && !https && !effectiveProxy()) clearRestore();
        CFRelease(protocol);
    }
    if (service) CFRelease(service);
    CFRelease(prefs);
}

static void setSystemProxy(BOOL enable) {
    if (changing) return;
    changing=YES;
    NSString *warning=editProxy(enable);
    if (warning) messageBox(@"系统网页代理",warning);
    changing=NO;
}

static void releaseSystemProxy(void) {
    if (applied) setSystemProxy(NO);
    if (proxyAuth) {AuthorizationFree(proxyAuth,0);proxyAuth=NULL;}
}
