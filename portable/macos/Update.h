// Native, user-initiated Sparkle updates. No background schedule, telemetry,
// embedded web release notes, or private signing material in the application.
#import <Sparkle/Sparkle.h>

@interface LRUpdater : NSObject<SPUUpdaterDelegate,SPUUserDriver> {
    SPUUpdater *service;
    BOOL approved;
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
    if (service.sessionInProgress || !service.canCheckForUpdates) return;
    approved=NO;
    [service checkForUpdates];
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
    updateLabel(@"正在检查更新…");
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
    approved=confirmUpdate(item.displayVersionString,item.contentLength);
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
    updateAlert(@"检查更新",@"当前已是最新可用版本。");
    done();
}
- (void)showUpdaterError:(NSError *)error acknowledgement:(void (^)(void))done {
    updateAlert(@"更新未完成",[NSString stringWithFormat:@"请检查网络、更新签名和应用目录权限。（Sparkle %ld）",(long)error.code]);
    done();
}
- (void)showDownloadInitiatedWithCancellation:(void (^)(void))cancel {
    total=received=percent=0;
    updateLabel(@"正在下载更新…");
}
- (void)showDownloadDidReceiveExpectedContentLength:(uint64_t)length {total=length;}
- (void)showDownloadDidReceiveDataOfLength:(uint64_t)length {
    received+=length;
    if (!total) return;
    uint64_t next=MIN(100.0,received*100.0/total);
    if (next==percent) return;
    percent=next;
    updateLabel([NSString stringWithFormat:@"正在下载更新 · %llu%%",(unsigned long long)percent]);
}
- (void)showDownloadDidStartExtractingUpdate {updateLabel(@"正在验证并解压…");}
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
- (void)dismissUpdateInstallation {updateLabel(nil);}
- (void)updater:(SPUUpdater *)sender didFinishUpdateCycleForUpdateCheck:(SPUUpdateCheck)check error:(NSError *)error {
    approved=NO;
    updateLabel(nil);
}
@end
