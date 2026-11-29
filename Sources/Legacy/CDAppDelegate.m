#import "CDAppDelegate.h"
#import "CDMainController.h"

@implementation CDAppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    self.controller = [[CDMainController alloc] initWithOptions:@{}];
    [self installMenu];
    [(CDMainController *)self.controller showWindow];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    return YES;
}

- (void)installMenu {
    NSMenu *mainMenu = [[NSMenu alloc] init];

    NSMenuItem *appItem = [[NSMenuItem alloc] init];
    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:@"CD 抓轨"];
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

    NSMenuItem *about = [[NSMenuItem alloc] initWithTitle:@"关于 CD 抓轨"
                                                   action:@selector(orderFrontStandardAboutPanel:)
                                            keyEquivalent:@""];
    about.target = NSApp;
    [appMenu addItem:about];
    [appMenu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *quit = [[NSMenuItem alloc] initWithTitle:@"退出 CD 抓轨"
                                                  action:@selector(terminate:)
                                           keyEquivalent:@"q"];
    quit.target = NSApp;
    [appMenu addItem:quit];

    NSMenuItem *fileItem = [[NSMenuItem alloc] init];
    NSMenu *fileMenu = [[NSMenu alloc] initWithTitle:@"文件"];
    fileItem.submenu = fileMenu;
    [mainMenu addItem:fileItem];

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

    NSMenuItem *editItem = [[NSMenuItem alloc] init];
    NSMenu *editMenu = [[NSMenu alloc] initWithTitle:@"编辑"];
    editItem.submenu = editMenu;
    [mainMenu addItem:editItem];
    [editMenu addItemWithTitle:@"剪切" action:@selector(cut:) keyEquivalent:@"x"];
    [editMenu addItemWithTitle:@"拷贝" action:@selector(copy:) keyEquivalent:@"c"];
    [editMenu addItemWithTitle:@"粘贴" action:@selector(paste:) keyEquivalent:@"v"];
    [editMenu addItemWithTitle:@"全选" action:@selector(selectAll:) keyEquivalent:@"a"];

    NSApp.mainMenu = mainMenu;
}

- (void)openSettings:(id)sender {
    [(CDMainController *)self.controller openSettings:sender];
}

- (void)checkForUpdates:(id)sender {
    [(CDMainController *)self.controller checkForUpdates:sender];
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
