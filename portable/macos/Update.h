// Native, user-initiated Sparkle updates. No background schedule, telemetry,
// embedded web release notes, or private signing material in the application.
#import <Sparkle/Sparkle.h>
#include "UpdateSources.h"

@interface LRUpdater : NSObject<SPUUpdaterDelegate,SPUUserDriver> {
    SPUUpdater *service;
    BOOL approved, downloading, verifying, retryPending;
    NSUInteger feedSource, archiveSource;
    NSDictionary *consent;
    uint64_t total, received, percent;
}
- (void)check;
@end

@implementation LRUpdater
- (void)check {
    if (!service) {
        NSBundle *bundle=[NSBundle mainBundle];
        service=[[SPUUpdater alloc] initWithHostBundle:bundle applicationBundle:bundle
                                          userDriver:self delegate:self];
        NSError *error=nil;
        if (![service startUpdater:&error]) {
            [service release];
            service=nil;
            updateAlert(@"检查更新失败",@"更新服务无法启动，请检查应用是否完整且位于可写的应用程序目录。");
            return;
        }
    }
    if (retryPending || service.sessionInProgress || !service.canCheckForUpdates) return;
    approved=downloading=verifying=NO;
    feedSource=archiveSource=0;
    [consent release];
    consent=nil;
    [service checkForUpdates];
}
- (NSString *)feedURLStringForUpdater:(SPUUpdater *)sender {
    return updateSource(originalFeed(),feedSource);
}
- (void)updater:(SPUUpdater *)sender willDownloadUpdate:(SUAppcastItem *)item withRequest:(NSMutableURLRequest *)request {
    downloading=YES;
    request.timeoutInterval=25;
    if (!archiveSource || !approved || !validUpdateItem(item)) return;
    NSString *url=updateSource(item.fileURL.absoluteString,archiveSource);
    if (url) request.URL=[NSURL URLWithString:url];
}
- (BOOL)updater:(SPUUpdater *)sender mayPerformUpdateCheck:(SPUUpdateCheck)check error:(NSError **)error {
    return check==SPUUpdateCheckUpdates;
}
- (BOOL)updaterShouldPromptForPermissionToCheckForUpdates:(SPUUpdater *)sender {return NO;}
- (BOOL)updater:(SPUUpdater *)sender shouldDownloadReleaseNotesForUpdate:(SUAppcastItem *)item {return NO;}
- (void)showUpdatePermissionRequest:(SPUUpdatePermissionRequest *)request reply:(void (^)(SUUpdatePermissionResponse *))reply {
    reply([[[SUUpdatePermissionResponse alloc] initWithAutomaticUpdateChecks:NO sendSystemProfile:NO] autorelease]);
}
- (void)showUserInitiatedUpdateCheckWithCancellation:(void (^)(void))cancel {
    updateLabel(feedSource ? @"正在通过备用线路检查更新…" : @"正在检查更新…");
}
- (void)showUpdateFoundWithAppcastItem:(SUAppcastItem *)item state:(SPUUserUpdateState *)state reply:(void (^)(SPUUserUpdateChoice))reply {
    approved=NO;
    // Sparkle may show a restricted fallback item for an invalid feed.
    // Linkrocket never offers an install from a fallback item.
    if (item.signingValidationStatus!=SPUAppcastSigningValidationStatusSucceeded) {
        reply(SPUUserUpdateChoiceDismiss);
        updateAlert(@"更新已停止",@"更新列表签名验证失败，未下载安装包。");
        return;
    }
    if (!state.userInitiated || item.informationOnlyUpdate || !validUpdateItem(item)) {
        reply(SPUUserUpdateChoiceDismiss);
        updateAlert(@"未安装更新",@"当前更新与应用或芯片不匹配，请检查发布版本。");
        return;
    }
    // A retried cycle revalidates the signed feed. Reuse consent only for
    // the identical signed item. A new release must ask for confirmation.
    if (consent && [consent isEqualToDictionary:item.propertiesDictionary]) {
        approved=YES;
    } else {
        [consent release];
        consent=nil;
        archiveSource=0;
        approved=confirmUpdate(item.displayVersionString,item.contentLength);
        if (approved) consent=[item.propertiesDictionary copy];
    }
    // If Sparkle resumes a prepared install, it skips the ready callback.
    if (state.stage==SPUUserUpdateStageInstalling) {
        BOOL proceed=approved && prepareRestart();
        if (approved && !proceed) updateAlert(@"安装已取消",@"请先断开并恢复系统代理，再重新检查更新。");
        approved=NO;
        reply(proceed ? SPUUserUpdateChoiceInstall : SPUUserUpdateChoiceSkip);
        return;
    }
    reply(approved ? SPUUserUpdateChoiceInstall : SPUUserUpdateChoiceDismiss);
}
- (void)showUpdateReleaseNotesWithDownloadData:(SPUDownloadData *)data {}
- (void)showUpdateReleaseNotesFailedToDownloadWithError:(NSError *)error {}
- (void)showUpdateNotFoundWithError:(NSError *)error acknowledgement:(void (^)(void))done {
    if (consent) updateAlert(@"更新未完成",@"备用线路暂未同步这个版本，请稍后重试。");
    else updateAlert(@"检查更新",@"当前已是最新可用版本。");
    done();
}
- (void)showUpdaterError:(NSError *)error acknowledgement:(void (^)(void))done {
    if (!verifying && retryableDownload(error)) {
        NSUInteger next=(downloading ? archiveSource : feedSource)+1;
        if (updateSource(originalFeed(),next) && (!downloading || (approved && consent))) {
            if (downloading) archiveSource=next;
            else feedSource=next;
            retryPending=YES;
            updateLabel(@"正在切换更新线路…");
            done();
            return;
        }
        updateAlert(@"更新未完成",@"原地址和备用线路均未能下载，请检查网络并稍后重试。");
        done();
        return;
    }
    updateAlert(@"更新未完成",[NSString stringWithFormat:@"请检查网络、更新签名和应用目录权限。（Sparkle %ld）",(long)error.code]);
    done();
}
- (void)showDownloadInitiatedWithCancellation:(void (^)(void))cancel {
    total=received=percent=0;
    updateLabel(archiveSource ? @"正在通过备用线路下载…" : @"正在下载更新…");
}
- (void)showDownloadDidReceiveExpectedContentLength:(uint64_t)length {total=length;}
- (void)showDownloadDidReceiveDataOfLength:(uint64_t)length {
    received+=length;
    if (!total) return;
    uint64_t next=MIN(100.0,received*100.0/total);
    if (next==percent) return;
    percent=next;
    updateLabel([NSString stringWithFormat:archiveSource ? @"备用线路下载 · %llu%%" : @"正在下载更新 · %llu%%",(unsigned long long)percent]);
}
- (void)showDownloadDidStartExtractingUpdate {verifying=YES; updateLabel(@"正在验证并解压…");}
- (void)showExtractionReceivedProgress:(double)progress {}
- (void)showReadyToInstallAndRelaunch:(void (^)(SPUUserUpdateChoice))reply {
    // At this stage Dismiss could leave an install pending on quit. Skip
    // cancels the prepared installation when proxy restoration failed.
    if (!approved || !prepareRestart()) {
        approved=NO;
        reply(SPUUserUpdateChoiceSkip);
        updateAlert(@"安装已取消",@"请先断开并恢复系统代理，再重新检查更新。");
        return;
    }
    approved=NO;
    updateLabel(@"正在更新并重启…");
    reply(SPUUserUpdateChoiceInstall);
}
- (void)showInstallingUpdateWithApplicationTerminated:(BOOL)terminated retryTerminatingApplication:(void (^)(void))retry {
    updateLabel(@"正在更新并重启…");
}
- (void)showUpdateInstalledAndRelaunched:(BOOL)relaunched acknowledgement:(void (^)(void))done {done();}
- (void)dismissUpdateInstallation {if (!retryPending) updateLabel(nil);}
- (void)updater:(SPUUpdater *)sender didFinishUpdateCycleForUpdateCheck:(SPUUpdateCheck)check error:(NSError *)error {
    approved=downloading=verifying=NO;
    if (retryPending) {
        // Wait for Sparkle to tear down its previous driver before retrying.
        dispatch_async(dispatch_get_main_queue(), ^{
            self->retryPending=NO;
            if (self->service.sessionInProgress || !self->service.canCheckForUpdates) {
                [self->consent release];
                self->consent=nil;
                updateLabel(nil);
                updateAlert(@"更新未完成",@"更新服务暂时忙，请稍后重新检查。");
                return;
            }
            [self->service checkForUpdates];
        });
        return;
    }
    [consent release];
    consent=nil;
    feedSource=archiveSource=0;
    updateLabel(nil);
}
@end
