#import "CDAppDelegate.h"
#import "CDMainController.h"

@implementation CDAppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    self.controller = [[CDMainController alloc] initWithOptions:@{}];
    [self installMenu];
    [(CDMainController *)self.controller showWindow];
    [(CDMainController *)self.controller checkFirstLaunchInstallNotice];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    return YES;
}

// 主窗口关掉后 CD 播放窗口可能还开着；这时点 Dock 图标要把主窗口找回来
- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
    [(CDMainController *)self.controller showWindow];
    return NO;
}

- (void)installMenu {
    NSMenu *mainMenu = [[NSMenu alloc] init];

    NSMenuItem *appItem = [[NSMenuItem alloc] init];
    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:@"Extract CD"];
    appItem.submenu = appMenu;
    [mainMenu addItem:appItem];

    NSMenuItem *settings = [[NSMenuItem alloc] initWithTitle:@"设置…"
                                                      action:@selector(openSettings:)
                                               keyEquivalent:@","];
    settings.target = self;
    [appMenu addItem:settings];

    NSMenuItem *check = [[NSMenuItem alloc] initWithTitle:@"检查更新…"
                                                   action:@selector(checkForUpdates:)
                                            keyEquivalent:@""];
    check.target = self;
    [appMenu addItem:check];
    [appMenu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *about = [[NSMenuItem alloc] initWithTitle:@"关于 Extract CD"
                                                   action:@selector(orderFrontStandardAboutPanel:)
                                            keyEquivalent:@""];
    about.target = NSApp;
    [appMenu addItem:about];
    [appMenu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *quit = [[NSMenuItem alloc] initWithTitle:@"退出 Extract CD"
                                                  action:@selector(terminate:)
                                           keyEquivalent:@"q"];
    quit.target = NSApp;
    [appMenu addItem:quit];

    NSMenuItem *fileItem = [[NSMenuItem alloc] init];
    NSMenu *fileMenu = [[NSMenu alloc] initWithTitle:@"文件"];
    fileItem.submenu = fileMenu;
    [mainMenu addItem:fileItem];

    NSMenuItem *spotlight = [[NSMenuItem alloc] initWithTitle:@"修复 Spotlight 索引"
                                                       action:@selector(repairSpotlight:)
                                                keyEquivalent:@""];
    spotlight.target = self;
    [fileMenu addItem:spotlight];

    NSMenuItem *demo = [[NSMenuItem alloc] initWithTitle:@"打开演示光盘"
                                                  action:@selector(loadDemo:)
                                           keyEquivalent:@"d"];
    demo.target = self;
    [fileMenu addItem:demo];

    NSMenuItem *reveal = [[NSMenuItem alloc] initWithTitle:@"打开输出文件夹"
                                                    action:@selector(revealOutput:)
                                             keyEquivalent:@"r"];
    reveal.target = self;
    [fileMenu addItem:reveal];

    NSMenuItem *diagnostics = [[NSMenuItem alloc] initWithTitle:@"硬件诊断"
                                                         action:@selector(runDiagnostics:)
                                                  keyEquivalent:@"t"];
    diagnostics.target = self;
    [fileMenu addItem:diagnostics];

    NSMenuItem *playItem = [[NSMenuItem alloc] init];
    NSMenu *playMenu = [[NSMenu alloc] initWithTitle:@"播放"];
    playItem.submenu = playMenu;
    [mainMenu addItem:playItem];

    NSMenuItem *openPlayer = [[NSMenuItem alloc] initWithTitle:@"打开 CD 播放"
                                                       action:@selector(showPlayer:)
                                                keyEquivalent:@"p"];
    openPlayer.keyEquivalentModifierMask = NSCommandKeyMask | NSShiftKeyMask;
    openPlayer.target = self;
    [playMenu addItem:openPlayer];
    [playMenu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *playPause = [[NSMenuItem alloc] initWithTitle:@"播放 / 暂停"
                                                       action:@selector(togglePlayback:)
                                                keyEquivalent:@"p"];
    playPause.target = self;
    [playMenu addItem:playPause];

    NSMenuItem *previous = [[NSMenuItem alloc] initWithTitle:@"上一首"
                                                      action:@selector(previousTrack:)
                                               keyEquivalent:@"\u2190"];
    previous.keyEquivalentModifierMask = NSCommandKeyMask;
    previous.target = self;
    [playMenu addItem:previous];

    NSMenuItem *next = [[NSMenuItem alloc] initWithTitle:@"下一首"
                                                 action:@selector(nextTrack:)
                                          keyEquivalent:@"\u2192"];
    next.keyEquivalentModifierMask = NSCommandKeyMask;
    next.target = self;
    [playMenu addItem:next];

    NSMenuItem *editItem = [[NSMenuItem alloc] init];
    NSMenu *editMenu = [[NSMenu alloc] initWithTitle:@"编辑"];
    editItem.submenu = editMenu;
    [mainMenu addItem:editItem];
    [editMenu addItemWithTitle:@"剪切" action:@selector(cut:) keyEquivalent:@"x"];
    [editMenu addItemWithTitle:@"拷贝" action:@selector(copy:) keyEquivalent:@"c"];
    [editMenu addItemWithTitle:@"粘贴" action:@selector(paste:) keyEquivalent:@"v"];
    [editMenu addItemWithTitle:@"全选" action:@selector(selectAll:) keyEquivalent:@"a"];

    NSMenuItem *helpItem = [[NSMenuItem alloc] init];
    NSMenu *helpMenu = [[NSMenu alloc] initWithTitle:@"帮助"];
    helpItem.submenu = helpMenu;
    [mainMenu addItem:helpItem];

    NSMenuItem *installHelp = [[NSMenuItem alloc] initWithTitle:@"安装与权限说明…"
                                                        action:@selector(showInstallHelp:)
                                                 keyEquivalent:@""];
    installHelp.target = self;
    [helpMenu addItem:installHelp];

    NSMenuItem *brewHelp = [[NSMenuItem alloc] initWithTitle:@"Homebrew 安装说明…"
                                                     action:@selector(openBrewHelp:)
                                              keyEquivalent:@""];
    brewHelp.target = self;
    [helpMenu addItem:brewHelp];
    NSApp.helpMenu = helpMenu;

    NSApp.mainMenu = mainMenu;
}

- (void)showInstallHelp:(id)sender { [(CDMainController *)self.controller showInstallHelp:sender]; }
- (void)openBrewHelp:(id)sender {
    (void)sender;
    NSURL *url = [NSURL URLWithString:@"https://github.com/guhong-gu/homebrew-tap"];
    if (url) [[NSWorkspace sharedWorkspace] openURL:url];
}

- (void)showPlayer:(id)sender { [(CDMainController *)self.controller showPlayerWindow:sender]; }
- (void)togglePlayback:(id)sender { [(CDMainController *)self.controller togglePlayback:sender]; }
- (void)previousTrack:(id)sender { [(CDMainController *)self.controller previousTrack:sender]; }
- (void)nextTrack:(id)sender { [(CDMainController *)self.controller nextTrack:sender]; }

- (void)openSettings:(id)sender {
    [(CDMainController *)self.controller openSettings:sender];
}

- (void)checkForUpdates:(id)sender {
    [(CDMainController *)self.controller checkForUpdates:sender];
}

- (void)repairSpotlight:(id)sender {
    NSString *path = [[NSBundle mainBundle] bundlePath];
    NSString *lsregister = @"/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister";
    for (NSArray *job in @[@[lsregister, @"-f", path], @[@"/usr/bin/mdimport", @"-i", path]]) {
        NSTask *task = [[NSTask alloc] init];
        task.launchPath = job[0];
        task.arguments = @[job[1], job[2]];
        @try { [task launch]; [task waitUntilExit]; } @catch (NSException *exception) {}
    }
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"已重建 Spotlight 索引";
    alert.informativeText = [NSString stringWithFormat:@"当前 App 路径：\n%@\n\n如果仍搜不到，请确认它在「应用程序」文件夹中，稍等几秒再试。", path];
    [alert runModal];
}

- (void)loadDemo:(id)sender {
    [(CDMainController *)self.controller loadDemoDisc];
}

- (void)revealOutput:(id)sender {
    [self.controller performSelector:@selector(revealOutput:) withObject:sender];
}

- (void)runDiagnostics:(id)sender {
    [self.controller performSelector:@selector(diagnostics:) withObject:sender];
}

@end
