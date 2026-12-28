// Only rewrite the transport of a known public asset. The signed enclosure,
// application identifier, signing requirements and CPU check stay unchanged.
static NSString *originalFeed(void) {
    return [NSBundle.mainBundle objectForInfoDictionaryKey:@"SUFeedURL"];
}

static NSString *updateSource(NSString *original, NSUInteger index) {
    if (!index) return original;
#ifdef LR_UPDATE_FIXTURE
    if (index>2 || ![[NSURL URLWithString:original].host isEqual:@"127.0.0.1"]) return nil;
    NSURL *base=[[NSURL URLWithString:original] URLByDeletingLastPathComponent];
    return [[base URLByAppendingPathComponent:[NSString stringWithFormat:@"cdn%lu/%@",(unsigned long)index,original.lastPathComponent]] absoluteString];
#else
    NSArray *mirrors=@[@"https://ghfast.top/",@"https://ghproxy.net/"];
    if (index>mirrors.count || ![original hasPrefix:@"https://github.com/znlnet/Linkrocket/releases/"]) return nil;
    NSURL *url=[NSURL URLWithString:original];
    if (url.query || url.fragment || url.user || url.password) return nil;
    if (![original isEqual:originalFeed()] && ![original hasSuffix:@".zip"]) return nil;
    return [mirrors[index-1] stringByAppendingString:original];
#endif
}

// Sparkle nests transport errors. HTTP failures are reported as SUDownloadError
// without an underlying NSURL error. Never retry an invalid feed, signature,
// certificate, cancellation, disk operation, extraction or installation.
static BOOL retryableDownload(NSError *error) {
    for (int depth=0;error && depth<6;depth++) {
        if ([error.domain isEqual:NSURLErrorDomain]) {
            switch (error.code) {
                case NSURLErrorTimedOut:
                case NSURLErrorCannotFindHost:
                case NSURLErrorCannotConnectToHost:
                case NSURLErrorNetworkConnectionLost:
                case NSURLErrorDNSLookupFailed:
                case NSURLErrorBadServerResponse:
                case NSURLErrorResourceUnavailable:
                case NSURLErrorCannotLoadFromNetwork:
                    return YES;
                default: return NO;
            }
        }
        if (![error.domain isEqual:SUSparkleErrorDomain] || error.code!=SUDownloadError) return NO;
        NSError *cause=error.userInfo[NSUnderlyingErrorKey];
        if (!cause) return YES;
        error=cause;
    }
    return NO;
}
