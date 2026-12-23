#import "CDMainController.h"
#import "CDPlayerWindowController.h"
#import "CDUIComponents.h"
#import "CDScanner.h"
#import "CDMusicBrainz.h"
#import <QuartzCore/QuartzCore.h>
#import <UserNotifications/UserNotifications.h>
#include <sys/xattr.h>

@interface CDFlippedView : NSView
@end
@implementation CDFlippedView
- (BOOL)isFlipped { return YES; }
@end

@interface CDMainController ()
@property (nonatomic, strong) CDFlippedView *rootView;
@property (nonatomic, strong) NSTextField *discTitleLabel;
@property (nonatomic, strong) NSTextField *metaLabel;
@property (nonatomic, strong) NSPopUpButton *drivePopup;
@property (nonatomic, strong) NSTextField *albumField;
@property (nonatomic, strong) NSTextField *artistField;
@property (nonatomic, strong) NSPopUpButton *formatPopup;
@property (nonatomic, strong) NSPopUpButton *enginePopup;
@property (nonatomic, strong) NSPopUpButton *speedPopup;
@property (nonatomic, strong) NSButton *cueCheck;
@property (nonatomic, strong) NSButton *logCheck;
@property (nonatomic, strong) NSButton *startButton;
@property (nonatomic, strong) NSButton *cancelButton;
@property (nonatomic, strong) NSButton *ejectButton;
@property (nonatomic, strong) NSButton *playerButton;
@property (nonatomic, strong) NSButton *updateButton;
@property (nonatomic, strong) NSTextField *outputLabel;
@property (nonatomic, strong) NSTextField *statusLabel;
@property (nonatomic, strong) NSTextField *engineNote;
@property (nonatomic, strong) CDProgressBarView *progress;
@property (nonatomic, strong) NSTableView *table;
@property (nonatomic, strong) NSScrollView *tableScroll;
@property (nonatomic, strong) NSScrollView *logScroll;
@property (nonatomic, strong) NSView *logCard;
@property (nonatomic, readonly) NSString *bundlePath;
@property (nonatomic, strong) NSTextView *logView;
@property (nonatomic, strong) NSButton *logToggle;
@property (nonatomic, strong) NSTimer *pollTimer;
@property (nonatomic, strong) CDRipper *ripper;
@property (nonatomic, strong) CDPlayer *player;
@property (nonatomic, strong) CDPlayerWindowController *playerWindowController;
@property (nonatomic, copy) NSString *discSignature;
@property (nonatomic) BOOL logVisible;
@property (nonatomic, strong) NSView *settingsView;
@property (nonatomic, strong) NSButton *autoCheckBox;
@property (nonatomic, strong) NSTextField *updateStatusLabel;
@property (nonatomic, strong) NSButton *checkButton;
@property (nonatomic, strong) NSButton *installButton;
@property (nonatomic, strong) NSButton *pageButton;
@property (nonatomic, strong) NSProgressIndicator *updateProgress;
@property (nonatomic, strong) NSTextView *notesView;
@property (nonatomic) BOOL initialized;
@end

@implementation CDMainController

- (instancetype)initWithOptions:(NSDictionary *)options {
    self = [super init];
    if (!self) return nil;

    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSString *music = [NSSearchPathForDirectoriesInDomains(NSMusicDirectory, NSUserDomainMask, YES) firstObject];
    _outputPath = [defaults stringForKey:@"outputDirectory"];
    if (!_outputPath.length) _outputPath = [music stringByAppendingPathComponent:@"Extract CD"];
    _format = (CDRipFormat)[defaults integerForKey:@"legacyFormat"];
    _engine = (CDRipEngine)[defaults integerForKey:@"legacyEngine"];
    _speedMultiple = 8;
    if ([defaults objectForKey:@"legacySpeed"] != nil) _speedMultiple = [defaults integerForKey:@"legacySpeed"];
    _makeCue = [defaults objectForKey:@"legacyMakeCue"] != nil ? [defaults boolForKey:@"legacyMakeCue"] : YES;
    _makeLog = [defaults objectForKey:@"legacyMakeLog"] != nil ? [defaults boolForKey:@"legacyMakeLog"] : YES;
    _fileNamePattern = [defaults stringForKey:@"legacyFileNamePattern"] ?: @"%n - %t";
    _readOffset = [defaults integerForKey:@"legacyReadOffset"];
    _sampleRate = (CDSampleRate)[defaults integerForKey:@"legacySampleRate"];
    _bitDepth = [defaults objectForKey:@"legacyBitDepth"] ? (CDBitDepth)[defaults integerForKey:@"legacyBitDepth"] : CDBitDepth16;
    _channels = (CDChannels)[defaults integerForKey:@"legacyChannels"];
    _aacBitrate = [defaults objectForKey:@"legacyAACBitrate"] ? [defaults integerForKey:@"legacyAACBitrate"] : 256;
    _flacQuality = [defaults objectForKey:@"legacyFLACQuality"] ? [defaults integerForKey:@"legacyFLACQuality"] : 64;
    _normalizeAudio = [defaults boolForKey:@"legacyNormalize"];
    _keepRawWAV = [defaults boolForKey:@"legacyKeepRawWAV"];
    _qualityMode = [defaults objectForKey:@"legacyQualityMode"] ? (CDQualityMode)[defaults integerForKey:@"legacyQualityMode"] : CDQualityModeSecure;
    _outputLayout = [defaults objectForKey:@"legacyOutputLayout"] ? (CDOutputLayout)[defaults integerForKey:@"legacyOutputLayout"] : CDOutputLayoutArtistAlbum;
    _existingPolicy = [defaults objectForKey:@"legacyExistingPolicy"] ? (CDExistingPolicy)[defaults integerForKey:@"legacyExistingPolicy"] : CDExistingPolicyUniquify;
    _writeTags = [defaults objectForKey:@"legacyWriteTags"] != nil ? [defaults boolForKey:@"legacyWriteTags"] : YES;
    _embedCover = [defaults objectForKey:@"legacyEmbedCover"] != nil ? [defaults boolForKey:@"legacyEmbedCover"] : YES;
    _metadata = [[CDMetadata alloc] init];

    _drives = [NSMutableArray array];
    _selectedTracks = [NSMutableSet set];
    _player = [[CDPlayer alloc] init];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(playerChanged:)
                                                 name:CDPlayerDidChangeNotification
                                               object:_player];
    _updates = [[CDUpdateManager alloc] init];
    _updates.delegate = self;

    [self buildWindow];
    [self buildUI];

    if ([options[@"demo"] boolValue]) {
        [self loadDemoDisc];
        [self reloadDrivePopup];
    } else {
        [self refreshDrivesAndDisc:YES];
        [self startPolling];
    }

    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [weakSelf.updates autoCheckIfNeeded];
    });
    return self;
}

#pragma mark - 窗口与界面

- (void)buildWindow {
    NSRect rect = NSMakeRect(0, 0, 1020, 700);
    self.window = [[NSWindow alloc] initWithContentRect:rect
                                             styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                       NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                                               backing:NSBackingStoreBuffered
                                                 defer:NO];
    self.window.title = @"Extract CD（Intel）";
    self.window.minSize = NSMakeSize(960, 640);
    self.window.contentView = [[CDFlippedView alloc] initWithFrame:rect];
    self.window.backgroundColor = [NSColor windowBackgroundColor];
    [self.window center];
}

- (void)buildUI {
    CDFlippedView *root = (CDFlippedView *)self.window.contentView;
    self.rootView = root;

    // 顶栏
    CDFlippedView *topBar = [[CDFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 1020, 58)];
    topBar.autoresizingMask = NSViewWidthSizable;
    topBar.wantsLayer = YES;
    topBar.layer.backgroundColor = [NSColor underPageBackgroundColor].CGColor;
    [root addSubview:topBar];

    NSTextField *brand = [self label:@"Extract CD" frame:NSMakeRect(18, 10, 200, 20)
                                size:15 weight:NSFontWeightSemibold color:[NSColor labelColor]];
    [topBar addSubview:brand];
    NSTextField *sub = [self label:[NSString stringWithFormat:@"v%@ · AppKit 兼容版", self.versionString]
                             frame:NSMakeRect(18, 30, 240, 14)
                              size:9.5 weight:NSFontWeightRegular color:[NSColor secondaryLabelColor]];
    [topBar addSubview:sub];

    self.drivePopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(300, 16, 320, 26) pullsDown:NO];
    self.drivePopup.target = self;
    self.drivePopup.action = @selector(driveChanged:);
    [topBar addSubview:self.drivePopup];

    self.ejectButton = [self toolButton:@"⏏" frame:NSMakeRect(640, 16, 32, 26) action:@selector(ejectDisc:)];
    [topBar addSubview:self.ejectButton];
    NSButton *refresh = [self toolButton:@"↻" frame:NSMakeRect(676, 16, 32, 26) action:@selector(refreshAction:)];
    [topBar addSubview:refresh];
    self.logToggle = [self toolButton:@"≡" frame:NSMakeRect(712, 16, 32, 26) action:@selector(toggleLog:)];
    [topBar addSubview:self.logToggle];
    self.playerButton = [self toolButton:@"♪  CD 播放" frame:NSMakeRect(748, 16, 180, 26) action:@selector(showPlayerWindow:)];
    self.playerButton.font = [NSFont systemFontOfSize:11];
    self.playerButton.toolTip = @"打开 CD 播放";
    [topBar addSubview:self.playerButton];
    NSButton *settings = [self toolButton:@"⚙︎" frame:NSMakeRect(966, 16, 32, 26) action:@selector(openSettings:)];
    settings.autoresizingMask = NSViewMinXMargin;
    [topBar addSubview:settings];

    // 侧栏
    CDFlippedView *sidebar = [[CDFlippedView alloc] initWithFrame:NSMakeRect(0, 58, 270, 642)];
    sidebar.autoresizingMask = NSViewHeightSizable;
    NSVisualEffectView *sidebarVibrancy = [[NSVisualEffectView alloc] initWithFrame:sidebar.bounds];
    sidebarVibrancy.material = NSVisualEffectMaterialSidebar;
    sidebarVibrancy.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    sidebarVibrancy.state = NSVisualEffectStateFollowsWindowActiveState;
    sidebarVibrancy.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [sidebar addSubview:sidebarVibrancy positioned:NSWindowBelow relativeTo:nil];
    [root addSubview:sidebar];

    CGFloat y = 16;
    [sidebar addSubview:[self section:@"光盘" frame:NSMakeRect(16, y, 238, 14)]];
    y += 18;
    [sidebar addSubview:[self label:@"专辑" frame:NSMakeRect(16, y, 238, 14) size:10 color:[NSColor secondaryLabelColor]]];
    y += 16;
    self.albumField = [[NSTextField alloc] initWithFrame:NSMakeRect(16, y, 238, 24)];
    self.albumField.font = [NSFont systemFontOfSize:12];
    self.albumField.placeholderString = @"专辑名称";
    [sidebar addSubview:self.albumField];
    y += 30;
    [sidebar addSubview:[self label:@"艺术家" frame:NSMakeRect(16, y, 238, 14) size:10 color:[NSColor secondaryLabelColor]]];
    y += 16;
    self.artistField = [[NSTextField alloc] initWithFrame:NSMakeRect(16, y, 238, 24)];
    self.artistField.font = [NSFont systemFontOfSize:12];
    self.artistField.placeholderString = @"艺术家";
    [sidebar addSubview:self.artistField];

    y += 40;
    [sidebar addSubview:[self section:@"输出" frame:NSMakeRect(16, y, 238, 14)]];
    y += 18;
    [sidebar addSubview:[self label:@"格式" frame:NSMakeRect(16, y + 3, 40, 16) size:11 color:[NSColor secondaryLabelColor]]];
    self.formatPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(60, y, 194, 26) pullsDown:NO];
    for (CDRipFormat format = CDRipFormatFLAC; format <= CDRipFormatAAC; format++) {
        [self.formatPopup addItemWithTitle:[CDRipper formatTitle:format]];
    }
    [self.formatPopup selectItemAtIndex:self.format];
    self.formatPopup.target = self;
    self.formatPopup.action = @selector(settingsChanged:);
    [sidebar addSubview:self.formatPopup];
    y += 32;

    NSButton *folder = [[NSButton alloc] initWithFrame:NSMakeRect(16, y, 238, 26)];
    folder.bezelStyle = NSBezelStyleRounded;
    folder.title = @"选择输出文件夹…";
    folder.font = [NSFont systemFontOfSize:11];
    folder.target = self;
    folder.action = @selector(chooseFolder:);
    [sidebar addSubview:folder];
    y += 28;
    self.outputLabel = [self label:[self abbreviatedPath:self.outputPath] frame:NSMakeRect(16, y, 238, 28)
                              size:9 weight:NSFontWeightRegular color:[NSColor secondaryLabelColor]];
    self.outputLabel.maximumNumberOfLines = 2;
    [sidebar addSubview:self.outputLabel];
    y += 34;

    self.cueCheck = [self checkbox:@"生成 CUE 索引" frame:NSMakeRect(16, y, 200, 20) checked:self.makeCue];
    [self.cueCheck setTarget:self];
    [self.cueCheck setAction:@selector(settingsChanged:)];
    [sidebar addSubview:self.cueCheck];
    y += 22;
    self.logCheck = [self checkbox:@"生成抓轨日志" frame:NSMakeRect(16, y, 200, 20) checked:self.makeLog];
    [self.logCheck setTarget:self];
    [self.logCheck setAction:@selector(settingsChanged:)];
    [sidebar addSubview:self.logCheck];

    y += 34;
    [sidebar addSubview:[self section:@"抓取引擎" frame:NSMakeRect(16, y, 238, 14)]];
    y += 18;
    self.enginePopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(16, y, 238, 26) pullsDown:NO];
    for (CDRipEngine engine = CDRipEngineAuto; engine <= CDRipEngineDirect; engine++) {
        [self.enginePopup addItemWithTitle:[CDRipper engineTitle:engine]];
    }
    [self.enginePopup selectItemAtIndex:self.engine];
    self.enginePopup.target = self;
    self.enginePopup.action = @selector(settingsChanged:);
    [sidebar addSubview:self.enginePopup];
    y += 30;
    self.engineNote = [self label:@"自动：优先系统卷，无挂载时直读光驱。" frame:NSMakeRect(16, y, 238, 28)
                             size:9 weight:NSFontWeightRegular color:[NSColor tertiaryLabelColor]];
    [sidebar addSubview:self.engineNote];

    y += 40;
    [sidebar addSubview:[self section:@"倍速" frame:NSMakeRect(16, y, 238, 14)]];
    y += 18;
    self.speedPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(16, y, 238, 26) pullsDown:NO];
    NSArray *speeds = @[@1, @2, @4, @8, @16, @24, @32, @48, @0];
    for (NSNumber *value in speeds) {
        [self.speedPopup addItemWithTitle:[value integerValue] == 0 ? @"最大" : [NSString stringWithFormat:@"%@×", value]];
    }
    [self.speedPopup selectItemAtIndex:[speeds indexOfObject:@(self.speedMultiple)]];
    self.speedPopup.target = self;
    self.speedPopup.action = @selector(settingsChanged:);
    [sidebar addSubview:self.speedPopup];
    y += 32;
    [sidebar addSubview:[self label:@"1× 最安静；直读模式会真正调整光驱转速。"
                             frame:NSMakeRect(16, y, 238, 28) size:9 color:[NSColor tertiaryLabelColor]]];

    // 内容区
    CGFloat cx = 270;
    CDFlippedView *content = [[CDFlippedView alloc] initWithFrame:NSMakeRect(cx, 58, 1020 - cx, 642)];
    content.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    content.wantsLayer = YES;
    content.layer.backgroundColor = [NSColor windowBackgroundColor].CGColor;
    [root addSubview:content];

    self.discTitleLabel = [self label:@"未检测到音频光盘" frame:NSMakeRect(20, 16, 560, 32)
                                size:24 weight:NSFontWeightSemibold color:[NSColor labelColor]];
    [content addSubview:self.discTitleLabel];

    self.metaLabel = [self label:@"" frame:NSMakeRect(20, 52, 560, 18)
                            size:11 weight:NSFontWeightRegular color:[NSColor secondaryLabelColor]];
    [content addSubview:self.metaLabel];

    self.updateButton = [[NSButton alloc] initWithFrame:NSMakeRect(520, 20, 210, 26)];
    self.updateButton.bezelStyle = NSBezelStyleRounded;
    self.updateButton.font = [NSFont systemFontOfSize:11];
    self.updateButton.title = @"发现新版本";
    self.updateButton.target = self;
    self.updateButton.action = @selector(openSettings:);
    self.updateButton.hidden = YES;
    [content addSubview:self.updateButton];

    self.table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 706, 334)];
    self.table.rowHeight = 32;
    self.table.usesAlternatingRowBackgroundColors = NO;
    self.table.gridStyleMask = NSTableViewGridNone;
    self.table.selectionHighlightStyle = NSTableViewSelectionHighlightStyleRegular;
    if (@available(macOS 11.0, *)) self.table.style = NSTableViewStylePlain;
    self.table.dataSource = self;
    self.table.delegate = self;
    self.table.target = self;
    self.table.doubleAction = @selector(playSelectedTrack:);
    self.table.allowsMultipleSelection = NO;

    NSTableColumn *selectColumn = [[NSTableColumn alloc] initWithIdentifier:@"select"];
    selectColumn.width = 28;
    selectColumn.title = @"";
    [self.table addTableColumn:selectColumn];
    NSTableColumn *numColumn = [[NSTableColumn alloc] initWithIdentifier:@"num"];
    numColumn.width = 36;
    numColumn.title = @"#";
    [self.table addTableColumn:numColumn];
    NSTableColumn *titleColumn = [[NSTableColumn alloc] initWithIdentifier:@"title"];
    titleColumn.width = 420;
    titleColumn.title = @"曲目";
    [self.table addTableColumn:titleColumn];
    NSTableColumn *durationColumn = [[NSTableColumn alloc] initWithIdentifier:@"duration"];
    durationColumn.width = 60;
    durationColumn.title = @"时长";
    [self.table addTableColumn:durationColumn];
    NSTableColumn *stateColumn = [[NSTableColumn alloc] initWithIdentifier:@"state"];
    stateColumn.width = 100;
    stateColumn.title = @"状态";
    [self.table addTableColumn:stateColumn];

    CDCardView *tableCard = [[CDCardView alloc] initWithFrame:NSMakeRect(16, 76, 718, 346)];
    tableCard.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.tableScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(6, 5, 706, 336)];
    self.tableScroll.documentView = self.table;
    self.tableScroll.hasVerticalScroller = YES;
    self.tableScroll.autohidesScrollers = YES;
    self.tableScroll.borderType = NSNoBorder;
    self.tableScroll.drawsBackground = NO;
    self.table.backgroundColor = [NSColor clearColor];
    self.tableScroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [tableCard addSubview:self.tableScroll];
    [content addSubview:tableCard];

    self.progress = [[CDProgressBarView alloc] initWithFrame:NSMakeRect(20, 432, 480, 10)];

    self.statusLabel = [self label:@"等待光盘…" frame:NSMakeRect(20, 444, 560, 18)
                              size:10 weight:NSFontWeightRegular color:[NSColor secondaryLabelColor]];
    [content addSubview:self.statusLabel];

    self.startButton = [[NSButton alloc] initWithFrame:NSMakeRect(580, 424, 150, 32)];
    self.startButton.bordered = NO;
    self.startButton.wantsLayer = YES;
    self.startButton.layer.backgroundColor = [NSColor colorWithRed:0.980 green:0.176 blue:0.282 alpha:1.0].CGColor;
    self.startButton.layer.cornerRadius = 16;
    self.startButton.attributedTitle = [[NSAttributedString alloc] initWithString:@"↓  开始抓取"
        attributes:@{NSForegroundColorAttributeName: [NSColor whiteColor],
                     NSFontAttributeName: [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold]}];
    self.startButton.target = self;
    self.startButton.action = @selector(startRip:);
    [content addSubview:self.startButton];

    self.cancelButton = [[NSButton alloc] initWithFrame:NSMakeRect(580, 424, 150, 32)];
    self.cancelButton.bezelStyle = NSBezelStyleRounded;
    self.cancelButton.title = @"取消抓取";
    self.cancelButton.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
    self.cancelButton.target = self;
    self.cancelButton.action = @selector(cancelRip:);
    self.cancelButton.hidden = YES;
    [content addSubview:self.cancelButton];

    self.logCard = [[CDCardView alloc] initWithFrame:NSMakeRect(16, 468, 718, 164)];
    self.logCard.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [content addSubview:self.logCard];
    self.logScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(8, 8, 702, 148)];
    self.logScroll.hasVerticalScroller = YES;
    self.logScroll.autohidesScrollers = YES;
    self.logScroll.borderType = NSNoBorder;
    self.logScroll.drawsBackground = NO;
    self.logScroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.logView = [[NSTextView alloc] initWithFrame:self.logScroll.bounds];
    self.logView.editable = NO;
    self.logView.drawsBackground = NO;
    self.logView.font = [NSFont userFixedPitchFontOfSize:10.5];
    self.logView.autoresizingMask = NSViewWidthSizable;
    self.logView.textContainer.widthTracksTextView = YES;
    self.logView.textContainerInset = NSMakeSize(4, 4);
    self.logScroll.documentView = self.logView;
    self.logScroll.hidden = NO;
    [self.logCard addSubview:self.logScroll];

    self.logVisible = YES;

    // 元数据（XLD 风格的 MusicBrainz 查询）
    CGFloat my = 470;
    [sidebar addSubview:[self section:@"元数据" frame:NSMakeRect(16, my, 238, 14)]];
    my += 18;
    self.metadataButton = [[NSButton alloc] initWithFrame:NSMakeRect(16, my, 238, 26)];
    self.metadataButton.bezelStyle = NSBezelStyleRounded;
    self.metadataButton.title = @"从 MusicBrainz 查询";
    self.metadataButton.font = [NSFont systemFontOfSize:11];
    self.metadataButton.target = self;
    self.metadataButton.action = @selector(lookupMetadata:);
    [sidebar addSubview:self.metadataButton];
    my += 32;
    self.metadataStatusLabel = [self label:@"自动匹配专辑、艺术家、曲目名，并下载封面。"
                                    frame:NSMakeRect(16, my, 238, 30) size:9 color:[NSColor secondaryLabelColor]];
    self.metadataStatusLabel.maximumNumberOfLines = 2;
    [sidebar addSubview:self.metadataStatusLabel];
    my += 34;
    self.coverImageView = [[NSImageView alloc] initWithFrame:NSMakeRect(16, my, 56, 56)];
    self.coverImageView.imageScaling = NSImageScaleProportionallyUpOrDown;
    self.coverImageView.hidden = YES;
    [sidebar addSubview:self.coverImageView];

    NSButton *editMetadata = [[NSButton alloc] initWithFrame:NSMakeRect(84, my, 170, 26)];
    editMetadata.bezelStyle = NSBezelStyleRounded;
    editMetadata.title = @"编辑元数据…";
    editMetadata.font = [NSFont systemFontOfSize:11];
    editMetadata.target = self;
    editMetadata.action = @selector(editMetadata:);
    [sidebar addSubview:editMetadata];
}

#pragma mark - 控件辅助

- (NSString *)bundlePath { return NSBundle.mainBundle.bundlePath; }

- (NSString *)versionString {
    return [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"1.3.0";
}

- (NSTextField *)label:(NSString *)text frame:(NSRect)frame size:(CGFloat)size
                weight:(NSFontWeight)weight color:(NSColor *)color {
    NSTextField *field = [[NSTextField alloc] initWithFrame:frame];
    field.editable = NO;
    field.bordered = NO;
    field.drawsBackground = NO;
    field.selectable = NO;
    field.stringValue = text ?: @"";
    field.font = [NSFont systemFontOfSize:size weight:weight];
    field.textColor = color;
    field.lineBreakMode = NSLineBreakByTruncatingTail;
    return field;
}

- (NSTextField *)label:(NSString *)text frame:(NSRect)frame size:(CGFloat)size color:(NSColor *)color {
    return [self label:text frame:frame size:size weight:NSFontWeightRegular color:color];
}

- (NSTextField *)section:(NSString *)text frame:(NSRect)frame {
    NSTextField *field = [self label:text frame:frame size:10 weight:NSFontWeightSemibold
                               color:[NSColor secondaryLabelColor]];
    return field;
}

- (NSButton *)checkbox:(NSString *)title frame:(NSRect)frame checked:(BOOL)checked {
    NSButton *button = [[CDRedCheckbox alloc] initWithFrame:frame];
    button.title = title;
    button.font = [NSFont systemFontOfSize:11.5];
    button.state = checked ? NSControlStateValueOn : NSControlStateValueOff;
    return button;
}

- (NSButton *)toolButton:(NSString *)title frame:(NSRect)frame action:(SEL)action {
    NSButton *button = [[CDToolButton alloc] initWithFrame:frame];
    button.title = title;
    button.font = [NSFont systemFontOfSize:11.5];
    button.target = self;
    button.action = action;
    return button;
}

- (NSString *)abbreviatedPath:(NSString *)path {
    NSString *home = NSHomeDirectory();
    if ([path hasPrefix:home]) {
        return [@"~" stringByAppendingString:[path substringFromIndex:home.length]];
    }
    return path;
}

#pragma mark - 扫描

- (void)startPolling {
    self.pollTimer = [NSTimer scheduledTimerWithTimeInterval:2.5 target:self
                                                    selector:@selector(pollTick:) userInfo:nil repeats:YES];
}

- (void)pollTick:(NSTimer *)timer {
    if (self.isRipping) return;
    [self refreshDrivesAndDisc:NO];
}

- (void)refreshAction:(id)sender {
    if (self.disc && self.disc.source == CDDiscSourceDemo) {
        self.disc = nil;
        self.discSignature = nil;
        [self reloadPlayerForDisc:nil];
    }
    [self refreshDrivesAndDisc:YES];
}

- (void)refreshDrivesAndDisc:(BOOL)force {
    if (self.isRipping) return;

    NSArray<CDDrive *> *drives = [CDScanner drives];
    self.drives = [drives mutableCopy];
    [self reloadDrivePopup];

    CDDrive *drive = nil;
    NSInteger selected = self.drivePopup.indexOfSelectedItem;
    if (selected >= 0 && selected < (NSInteger)self.drives.count) drive = self.drives[selected];

    NSArray<CDAudioMount *> *mounts = [CDScanner audioMounts];
    CDDisc *disc = nil;
    if (mounts.count) {
        disc = [CDScanner discFromMount:mounts[0]];
        if (disc) {
            for (CDDrive *candidate in self.drives) {
                if ([candidate.bsd isEqualToString:disc.deviceBSD]) {
                    [self.drivePopup selectItemAtIndex:[self.drives indexOfObject:candidate]];
                    break;
                }
            }
        }
    }
    if (!disc && drive.hasMedia) {
        disc = [CDScanner directDiscForDrive:drive];
    }

    if (disc) {
        NSString *signature = disc.signature;
        if (![signature isEqualToString:self.discSignature ?: @""] || force) {
            self.discSignature = signature;
            self.disc = disc;
            [self reloadPlayerForDisc:disc];
            self.albumField.stringValue = [disc.name isEqualToString:@"音频 CD"] ? @"" : disc.name;
            self.artistField.stringValue = @"";
            self.metadata = [[CDMetadata alloc] init];
            self.metadata.album = self.albumField.stringValue;
            self.coverImage = nil;
            self.coverImageView.image = nil;
            self.coverImageView.hidden = YES;
            [self.selectedTracks removeAllObjects];
            for (CDTrack *track in disc.tracks) {
                if (track.isAudio) [self.selectedTracks addObject:@(track.number)];
            }
            [self logLine:[NSString stringWithFormat:@"检测到音频光盘：%lu 首曲目，总时长 %@",
                           (unsigned long)disc.tracks.count, disc.totalDurationText] level:CDRipLogInfo];
            [self updateDiscHeader];
            [self.table reloadData];
        }
    } else if (self.disc) {
        self.disc = nil;
        self.discSignature = nil;
        [self.selectedTracks removeAllObjects];
        [self reloadPlayerForDisc:nil];
        [self updateDiscHeader];
        [self.table reloadData];
        self.statusLabel.stringValue = @"等待光盘…";
    }
}

- (void)reloadDrivePopup {
    NSInteger selected = self.drivePopup.indexOfSelectedItem;
    [self.drivePopup removeAllItems];
    for (CDDrive *drive in self.drives) {
        [self.drivePopup addItemWithTitle:[NSString stringWithFormat:@"%@  ·  %@", drive.displayName,
                                           drive.hasMedia ? @"有光盘" : @"无光盘"]];
    }
    if (self.drivePopup.numberOfItems == 0) {
        [self.drivePopup addItemWithTitle:@"未检测到光驱"];
    } else if (selected >= 0 && selected < (NSInteger)self.drives.count) {
        [self.drivePopup selectItemAtIndex:selected];
    }
}

- (void)updateDiscHeader {
    if (!self.disc) {
        self.discTitleLabel.stringValue = @"未检测到音频光盘";
        self.metaLabel.stringValue = @"插入音乐 CD 后自动识别";
        return;
    }
    self.discTitleLabel.stringValue = self.albumField.stringValue.length ? self.albumField.stringValue : self.disc.name;
    NSString *source = self.disc.source == CDDiscSourceMounted ? @"系统卷读取" :
                       self.disc.source == CDDiscSourceDirect ? @"直接读取" : @"演示音频";
    self.metaLabel.stringValue = [NSString stringWithFormat:@"%lu 首 · %@ · %@",
                                  (unsigned long)self.disc.tracks.count, self.disc.totalDurationText, source];
}

- (void)driveChanged:(id)sender {
    [self refreshDrivesAndDisc:YES];
}

#pragma mark - 表格

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return (NSInteger)self.disc.tracks.count;
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)self.disc.tracks.count) return nil;
    CDTrack *track = self.disc.tracks[row];
    NSString *identifier = tableColumn.identifier;

    NSTableCellView *cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, tableColumn.width, self.table.rowHeight)];

    if ([identifier isEqualToString:@"select"]) {
        CDRedCheckbox *check = [[CDRedCheckbox alloc] initWithFrame:NSMakeRect(4, 7, 20, 20)];
        check.title = @"";
        check.tag = row;
        check.state = [self.selectedTracks containsObject:@(track.number)] ? NSControlStateValueOn : NSControlStateValueOff;
        check.target = self;
        check.action = @selector(toggleTrack:);
        [cell addSubview:check];
        return cell;
    }

    NSTextField *label = [self label:@"" frame:NSMakeRect(2, 7, tableColumn.width - 6, 18)
                               size:11 weight:NSFontWeightRegular color:[NSColor labelColor]];
    if ([identifier isEqualToString:@"num"]) {
        label.stringValue = [NSString stringWithFormat:@"%02ld", (long)track.number];
        label.textColor = [NSColor secondaryLabelColor];
        label.font = [NSFont monospacedDigitSystemFontOfSize:10 weight:NSFontWeightRegular];
    } else if ([identifier isEqualToString:@"title"]) {
        NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(2, 5, tableColumn.width - 6, 22)];
        field.bordered = NO;
        field.drawsBackground = NO;
        field.editable = !self.isRipping;
        field.font = [NSFont systemFontOfSize:12];
        field.stringValue = track.title ?: @"";
        field.tag = row;
        field.delegate = self;
        [cell addSubview:field];
        return cell;
    } else if ([identifier isEqualToString:@"duration"]) {
        label.stringValue = track.durationText;
        label.alignment = NSTextAlignmentRight;
        label.textColor = [NSColor secondaryLabelColor];
        label.font = [NSFont monospacedDigitSystemFontOfSize:10 weight:NSFontWeightRegular];
    } else if ([identifier isEqualToString:@"state"]) {
        switch (track.state) {
            case CDTrackStateIdle: label.stringValue = @"等待"; label.textColor = [NSColor tertiaryLabelColor]; break;
            case CDTrackStateWorking:
                label.stringValue = [NSString stringWithFormat:@"抓取中 %.0f%%", track.progress * 100];
                label.textColor = [NSColor systemRedColor];
                break;
            case CDTrackStateDone: label.stringValue = @"已完成"; label.textColor = [NSColor systemGreenColor]; break;
            case CDTrackStateWarning: label.stringValue = track.note ?: @"有错误"; label.textColor = [NSColor systemOrangeColor]; break;
            case CDTrackStateFailed: label.stringValue = @"失败"; label.textColor = [NSColor systemRedColor]; break;
        }
        label.font = [NSFont systemFontOfSize:9.5];
    }
    [cell addSubview:label];
    return cell;
}

- (NSTableRowView *)tableView:(NSTableView *)tableView rowViewForRow:(NSInteger)row {
    CDTrackRowView *rowView = [[CDTrackRowView alloc] init];
    if (row >= 0 && row < (NSInteger)self.disc.tracks.count) {
        CDTrack *track = self.disc.tracks[row];
        rowView.accentRow = track.state == CDTrackStateWorking;
        rowView.progress = track.progress;
    }
    return rowView;
}

- (NSMenu *)tableView:(NSTableView *)tableView menuForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)self.disc.tracks.count) return nil;
    CDTrack *track = self.disc.tracks[row];
    NSMenu *menu = [[NSMenu alloc] init];

    __weak typeof(self) weakSelf = self;
    if (track.sourceURL) {
        [menu addItem:[CDBlockAction itemWithTitle:@"播放这首" action:^{
            [weakSelf.player playTrackAtIndex:row];
        }]];
        [menu addItem:[NSMenuItem separatorItem]];
    }
    NSMenuItem *ripOne = [CDBlockAction itemWithTitle:@"只抓这一首" action:^{
        weakSelf.selectedTracks = [NSMutableSet setWithObject:@(track.number)];
        [weakSelf.table reloadData];
        [weakSelf startRip:nil];
    }];
    ripOne.enabled = !self.isRipping;
    [menu addItem:ripOne];
    [menu addItem:[CDBlockAction itemWithTitle:@"只选中这一首" action:^{
        weakSelf.selectedTracks = [NSMutableSet setWithObject:@(track.number)];
        [weakSelf.table reloadData];
    }]];
    BOOL isSelected = [self.selectedTracks containsObject:@(track.number)];
    NSMenuItem *toggleItem = [CDBlockAction itemWithTitle:isSelected ? @"取消勾选" : @"勾选这首" action:^{
        if (isSelected) [weakSelf.selectedTracks removeObject:@(track.number)];
        else [weakSelf.selectedTracks addObject:@(track.number)];
        [weakSelf.table reloadData];
    }];
    toggleItem.enabled = !self.isRipping;
    [menu addItem:toggleItem];
    return menu;
}

- (void)toggleTrack:(NSButton *)sender {
    NSInteger row = sender.tag;
    if (row < 0 || row >= (NSInteger)self.disc.tracks.count) return;
    CDTrack *track = self.disc.tracks[row];
    if (sender.state == NSControlStateValueOn) {
        [self.selectedTracks addObject:@(track.number)];
    } else {
        [self.selectedTracks removeObject:@(track.number)];
    }
}

- (NSData *)coverJPEGData {
    if (!self.coverImage) return nil;
    NSData *tiff = [self.coverImage TIFFRepresentation];
    NSBitmapImageRep *rep = [NSBitmapImageRep imageRepWithData:tiff];
    return [rep representationUsingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor: @0.92}];
}

- (void)controlTextDidEndEditing:(NSNotification *)notification {
    NSTextField *field = notification.object;
    if (field == self.fileNameField) {
        self.fileNamePattern = field.stringValue.length ? field.stringValue : @"%n - %t";
        field.stringValue = self.fileNamePattern;
        [[NSUserDefaults standardUserDefaults] setObject:self.fileNamePattern forKey:@"legacyFileNamePattern"];
        return;
    }
    if (field == self.offsetField) {
        self.readOffset = field.integerValue;
        [[NSUserDefaults standardUserDefaults] setInteger:self.readOffset forKey:@"legacyReadOffset"];
        return;
    }
    if (field == self.aacField) {
        self.aacBitrate = MAX(64, field.integerValue);
        [[NSUserDefaults standardUserDefaults] setInteger:self.aacBitrate forKey:@"legacyAACBitrate"];
        return;
    }
    if (field.tag < 0 || field.tag >= (NSInteger)self.disc.tracks.count) return;
    CDTrack *track = self.disc.tracks[field.tag];
    track.title = field.stringValue;
    [self.playerWindowController reloadTracks];
    [self updatePlayerButton];
}

#pragma mark - 设置变更

- (void)settingsChanged:(id)sender {
    self.format = (CDRipFormat)self.formatPopup.indexOfSelectedItem;
    self.engine = (CDRipEngine)self.enginePopup.indexOfSelectedItem;
    NSInteger speedIndex = self.speedPopup.indexOfSelectedItem;
    NSArray *speedValues = @[@1, @2, @4, @8, @16, @24, @32, @48, @0];
    if (speedIndex >= 0 && speedIndex < (NSInteger)speedValues.count) {
        self.speedMultiple = [speedValues[speedIndex] integerValue];
    }
    self.makeCue = self.cueCheck.state == NSControlStateValueOn;
    self.makeLog = self.logCheck.state == NSControlStateValueOn;
    if (self.fileNameField) self.fileNamePattern = self.fileNameField.stringValue;
    if (self.offsetField) self.readOffset = self.offsetField.integerValue;
    if (self.sampleRatePopup) self.sampleRate = (CDSampleRate)self.sampleRatePopup.indexOfSelectedItem;
    if (self.bitDepthPopup) self.bitDepth = (self.bitDepthPopup.indexOfSelectedItem == 0) ? CDBitDepth16 : CDBitDepth24;
    if (self.channelsPopup) self.channels = (CDChannels)self.channelsPopup.indexOfSelectedItem;
    if (self.aacField) self.aacBitrate = MAX(64, self.aacField.integerValue);
    if (self.flacQualityPopup) self.flacQuality = self.flacQualityPopup.selectedTag;
    if (self.qualityPopup) self.qualityMode = self.qualityPopup.indexOfSelectedItem == 0 ? CDQualityModeSecure : CDQualityModeBurst;
    if (self.layoutPopup) self.outputLayout = (CDOutputLayout)self.layoutPopup.indexOfSelectedItem;
    if (self.policyPopup) self.existingPolicy = (CDExistingPolicy)self.policyPopup.indexOfSelectedItem;
    if (self.normalizeCheck) self.normalizeAudio = self.normalizeCheck.state == NSControlStateValueOn;
    if (self.keepRawCheck) self.keepRawWAV = self.keepRawCheck.state == NSControlStateValueOn;
    if (self.writeTagsCheck) self.writeTags = self.writeTagsCheck.state == NSControlStateValueOn;
    if (self.embedCoverCheck) self.embedCover = self.embedCoverCheck.state == NSControlStateValueOn;
    self.metadata.album = self.albumField.stringValue;
    self.metadata.artist = self.artistField.stringValue;

    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setInteger:self.format forKey:@"legacyFormat"];
    [defaults setInteger:self.engine forKey:@"legacyEngine"];
    [defaults setInteger:self.speedMultiple forKey:@"legacySpeed"];
    [defaults setBool:self.makeCue forKey:@"legacyMakeCue"];
    [defaults setBool:self.makeLog forKey:@"legacyMakeLog"];
    [defaults setObject:self.fileNamePattern forKey:@"legacyFileNamePattern"];
    [defaults setInteger:self.readOffset forKey:@"legacyReadOffset"];
    [defaults setInteger:self.sampleRate forKey:@"legacySampleRate"];
    [defaults setInteger:self.bitDepth forKey:@"legacyBitDepth"];
    [defaults setInteger:self.channels forKey:@"legacyChannels"];
    [defaults setInteger:self.aacBitrate forKey:@"legacyAACBitrate"];
    [defaults setInteger:self.flacQuality forKey:@"legacyFLACQuality"];
    [defaults setInteger:self.qualityMode forKey:@"legacyQualityMode"];
    [defaults setInteger:self.outputLayout forKey:@"legacyOutputLayout"];
    [defaults setInteger:self.existingPolicy forKey:@"legacyExistingPolicy"];
    [defaults setBool:self.normalizeAudio forKey:@"legacyNormalize"];
    [defaults setBool:self.keepRawWAV forKey:@"legacyKeepRawWAV"];
    [defaults setBool:self.writeTags forKey:@"legacyWriteTags"];
    [defaults setBool:self.embedCover forKey:@"legacyEmbedCover"];
}

- (void)chooseFolder:(id)sender {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseDirectories = YES;
    panel.canChooseFiles = NO;
    panel.canCreateDirectories = YES;
    panel.prompt = @"选择";
    [panel beginSheetModalForWindow:self.window completionHandler:^(NSInteger result) {
        if (result == NSModalResponseOK && panel.URL) {
            self.outputPath = panel.URL.path;
            self.outputLabel.stringValue = [self abbreviatedPath:self.outputPath];
            [[NSUserDefaults standardUserDefaults] setObject:self.outputPath forKey:@"outputDirectory"];
        }
    }];
}

#pragma mark - 弹出光盘

- (void)ejectDisc:(id)sender {
    if (self.isRipping) return;
    NSString *bsd = self.disc.deviceBSD;
    if (!bsd.length) {
        NSBeep();
        return;
    }
    // 先停掉播放，放开对 cddafs 音轨文件的占用，光盘才能顺利弹出
    [self reloadPlayerForDisc:nil];
    NSTask *task = [[NSTask alloc] init];
    task.launchPath = @"/usr/sbin/diskutil";
    task.arguments = @[@"eject", bsd];
    @try { [task launch]; } @catch (NSException *e) {}
    [task waitUntilExit];
    if (task.terminationStatus != 0) {
        NSTask *drutil = [[NSTask alloc] init];
        drutil.launchPath = @"/usr/bin/drutil";
        drutil.arguments = @[@"eject", @"-drive", @"1"];
        @try { [drutil launch]; } @catch (NSException *e) {}
        [drutil waitUntilExit];
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ [self refreshDrivesAndDisc:YES]; });
}


#pragma mark - 安装与权限提醒

- (void)showInstallHelp:(id)sender {
    (void)sender;
    char value[256];
    ssize_t size = getxattr(self.bundlePath.UTF8String, "com.apple.quarantine", value, sizeof(value), 0, 0);
    BOOL quarantined = size >= 0;

    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleInformational;
    alert.messageText = @"安装与权限说明";
    alert.informativeText = [NSString stringWithFormat:
        @"%@\n\n1. 若提示「无法验证开发者」：去「系统设置 → 隐私与安全性 → 安全性」点「仍要打开」，或在终端运行下面这行命令（下方按钮可复制）：\nxattr -dr com.apple.quarantine \"/Applications/Extract CD.app\"\n\n2. 直读光驱或 Secure 抓轨若提示权限不足：点下方按钮打开「完全磁盘访问权限」，勾选「Extract CD」后重启软件。\n\n3. 通过 Homebrew 安装的用户：Cask 会自动完成去隔离。",
        quarantined ? @"当前状态：检测到下载隔离标记。若刚下载完打不开属正常，软件未购买 Apple 付费公证。"
                    : @"当前状态：未发现下载隔离标记，可直接双击打开。"];
    [alert addButtonWithTitle:@"知道了"];
    [alert addButtonWithTitle:@"复制去隔离命令"];
    [alert addButtonWithTitle:@"打开权限设置"];
    NSModalResponse response = [alert runModal];
    if (response == NSAlertSecondButtonReturn) {
        NSPasteboard *pb = NSPasteboard.generalPasteboard;
        [pb clearContents];
        [pb setString:@"xattr -dr com.apple.quarantine \"/Applications/Extract CD.app\"" forType:NSStringPboardType];
        self.statusLabel.stringValue = @"去隔离命令已复制到剪贴板，在终端粘贴运行即可";
        [self logLine:@"已复制去隔离命令到剪贴板" level:CDRipLogSuccess];
    } else if (response == NSAlertThirdButtonReturn) {
        NSURL *url = [NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"];
        if (url) [[NSWorkspace sharedWorkspace] openURL:url];
    }
}

- (void)checkFirstLaunchInstallNotice {
    NSString *key = @"legacyInstallNoticeShownV1";
    if ([[NSUserDefaults standardUserDefaults] boolForKey:key]) return;
    [[NSUserDefaults standardUserDefaults] setBool:YES forKey:key];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ [weakSelf showInstallHelp:nil]; });
}

#pragma mark - CD 播放

// 为当前光盘找到对应光驱索引；未匹配时用下拉框当前选择
- (NSInteger)driveIndexForDisc:(CDDisc *)disc {
    NSArray<CDDrive *> *drives = self.drives;
    if (disc.deviceBSD.length) {
        for (CDDrive *drive in drives) {
            if ([drive.bsd isEqualToString:disc.deviceBSD]) return drive.index;
        }
    }
    NSInteger selected = self.drivePopup.indexOfSelectedItem;
    if (selected >= 0 && selected < (NSInteger)drives.count) return drives[selected].index;
    return drives.count ? drives[0].index : NSNotFound;
}

- (void)reloadPlayerForDisc:(CDDisc *)disc {
    self.player.driveIndex = disc ? [self driveIndexForDisc:disc] : NSNotFound;
    [self.player loadDisc:disc];
}

// 播放窗口只建一次；关掉窗口不会停止播放，再点顶部音符按钮可以重新打开
- (void)showPlayerWindow:(id)sender {
    if (!self.playerWindowController) {
        self.playerWindowController = [[CDPlayerWindowController alloc] initWithPlayer:self.player];
        self.playerWindowController.coverImage = self.coverImage;
    }
    [self.playerWindowController showWindow:sender];
}

- (void)playerChanged:(NSNotification *)notification {
    [self updatePlayerButton];
}

- (void)updatePlayerButton {
    CDTrack *track = self.player.currentTrack;
    if (track && (self.player.isPlaying || self.player.isPaused || self.player.currentIndex != NSNotFound)) {
        NSString *symbol = self.player.isPlaying ? @"▶" : (self.player.isPaused ? @"⏸" : @"♪");
        self.playerButton.title = [NSString stringWithFormat:@"%@  %@", symbol, track.title ?: @"CD 播放"];
        self.playerButton.toolTip = @"打开 CD 播放窗口";
    } else {
        self.playerButton.title = @"♪  CD 播放";
        self.playerButton.toolTip = @"打开 CD 播放";
    }
}

- (void)togglePlayback:(id)sender { [self.player togglePlayback]; }
- (void)nextTrack:(id)sender { [self.player next]; }
- (void)previousTrack:(id)sender { [self.player previous]; }

- (void)playSelectedTrack:(id)sender {
    NSInteger row = self.table.clickedRow;
    if (row < 0) row = self.table.selectedRow;
    if (row >= 0 && row < (NSInteger)self.player.tracks.count) {
        [self.player playTrackAtIndex:row];
    }
}

// 封面同时显示在侧栏和 CD 播放窗口
- (void)setCoverImage:(NSImage *)coverImage {
    _coverImage = coverImage;
    self.playerWindowController.coverImage = coverImage;
}

#pragma mark - 元数据

- (void)lookupMetadata:(id)sender {
    if (!self.disc || self.disc.tracks.count == 0) {
        NSBeep();
        return;
    }
    self.metadataButton.enabled = NO;
    self.metadataStatusLabel.stringValue = @"正在查询 MusicBrainz…";
    [self logLine:@"正在通过 MusicBrainz 查询元数据…" level:CDRipLogInfo];

    __weak typeof(self) weakSelf = self;
    [CDMusicBrainz lookupDisc:self.disc completion:^(CDMusicBrainzMatch *match, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) self = weakSelf;
            if (!self) return;
            self.metadataButton.enabled = YES;
            if (!match) {
                self.metadataStatusLabel.stringValue = error.localizedDescription ?: @"查询失败";
                [self logLine:[NSString stringWithFormat:@"元数据查询失败：%@",
                               error.localizedDescription ?: @"未知错误"] level:CDRipLogWarning];
                return;
            }
            self.albumField.stringValue = match.album;
            self.artistField.stringValue = match.artist ?: @"";
            self.metadata.album = match.album;
            self.metadata.artist = match.artist ?: @"";
            self.metadata.albumArtist = match.artist ?: @"";
            if (match.year.length) self.metadata.year = match.year;
            if (match.genre.length) self.metadata.genre = match.genre;
            if (match.label.length) self.metadata.label = match.label;
            if (match.upc.length) self.metadata.upc = match.upc;
            for (CDTrack *track in self.disc.tracks) {
                NSString *title = match.trackTitles[@(track.number)];
                if (title.length) track.title = title;
            }
            if (match.album.length) self.player.discTitle = match.album;
            [self.table reloadData];
            [self.playerWindowController reloadTracks];
            [self updatePlayerButton];
            [self updateDiscHeader];
            self.metadataStatusLabel.stringValue = [NSString stringWithFormat:@"已匹配：%@", match.album];
            [self logLine:[NSString stringWithFormat:@"MusicBrainz 匹配成功：%@ — %@",
                           match.album, match.artist ?: @""] level:CDRipLogSuccess];

            [CDMusicBrainz fetchCoverForRelease:match.releaseID completion:^(NSData *data) {
                if (!data.length) return;
                dispatch_async(dispatch_get_main_queue(), ^{
                    NSImage *image = [[NSImage alloc] initWithData:data];
                    if (image) {
                        self.coverImage = image;
                        self.coverImageView.image = image;
                        self.coverImageView.hidden = NO;
                        NSString *path = [self.outputPath stringByAppendingPathComponent:@"cover.jpg"];
                        [[NSFileManager defaultManager] createDirectoryAtPath:self.outputPath
                                                  withIntermediateDirectories:YES attributes:nil error:NULL];
                        [data writeToFile:path atomically:YES];
                        [self logLine:@"封面已保存：cover.jpg" level:CDRipLogInfo];
                    }
                });
            }];
        });
    }];
}

#pragma mark - 抓取参数

- (NSPopUpButton *)popupAt:(NSRect)frame items:(NSArray<NSString *> *)items tags:(NSArray<NSNumber *> *)tags action:(SEL)action {
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:frame pullsDown:NO];
    for (NSInteger i = 0; i < items.count; i++) {
        [popup addItemWithTitle:items[i]];
        popup.lastItem.tag = i < tags.count ? tags[i].integerValue : i;
    }
    popup.target = self;
    popup.action = action;
    return popup;
}

- (void)openAdvancedSettings:(id)sender {
    if (self.advancedWindow) { [self.window beginSheet:self.advancedWindow completionHandler:nil]; return; }
    NSWindow *sheet = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 520, 600)
                                                 styleMask:NSWindowStyleMaskTitled
                                                   backing:NSBackingStoreBuffered
                                                     defer:NO];
    sheet.title = @"抓取参数";
    NSView *content = sheet.contentView;

    CGFloat left = 20, right = 270, width = 230, y = 566;
    NSTextField *title = [self label:@"抓取参数" frame:NSMakeRect(left, y, 300, 20) size:14 weight:NSFontWeightSemibold color:[NSColor labelColor]];
    [content addSubview:title];
    y -= 44;
    [content addSubview:[self label:@"采样率" frame:NSMakeRect(left, y + 4, 70, 16) size:10 color:[NSColor secondaryLabelColor]]];
    self.sampleRatePopup = [self popupAt:NSMakeRect(left + 76, y, 154, 24)
                                   items:@[@"跟随源（44.1 kHz）", @"44.1 kHz", @"48 kHz", @"96 kHz"]
                                    tags:@[@0, @44100, @48000, @96000]
                                  action:@selector(settingsChanged:)];
    [self.sampleRatePopup selectItemWithTag:self.sampleRate];
    [content addSubview:self.sampleRatePopup];
    y -= 32;
    [content addSubview:[self label:@"位深" frame:NSMakeRect(left, y + 4, 70, 16) size:10 color:[NSColor secondaryLabelColor]]];
    self.bitDepthPopup = [self popupAt:NSMakeRect(left + 76, y, 100, 24)
                                  items:@[@"16 bit", @"24 bit"] tags:@[@16, @24] action:@selector(settingsChanged:)];
    [self.bitDepthPopup selectItemWithTag:self.bitDepth];
    [content addSubview:self.bitDepthPopup];
    y -= 32;
    [content addSubview:[self label:@"声道" frame:NSMakeRect(left, y + 4, 70, 16) size:10 color:[NSColor secondaryLabelColor]]];
    self.channelsPopup = [self popupAt:NSMakeRect(left + 76, y, 154, 24)
                                  items:@[@"跟随源（立体声）", @"单声道", @"立体声"]
                                   tags:@[@0, @1, @2] action:@selector(settingsChanged:)];
    [self.channelsPopup selectItemWithTag:self.channels];
    [content addSubview:self.channelsPopup];
    y -= 32;
    [content addSubview:[self label:@"AAC 码率" frame:NSMakeRect(left, y + 4, 70, 16) size:10 color:[NSColor secondaryLabelColor]]];
    self.aacField = [[NSTextField alloc] initWithFrame:NSMakeRect(left + 76, y, 70, 24)];
    self.aacField.stringValue = [NSString stringWithFormat:@"%ld", (long)self.aacBitrate];
    self.aacField.delegate = self;
    [content addSubview:self.aacField];
    [content addSubview:[self label:@"kbps" frame:NSMakeRect(left + 152, y + 4, 40, 16) size:10 color:[NSColor tertiaryLabelColor]]];

    [content addSubview:[self label:@"FLAC 压缩" frame:NSMakeRect(right, 426 + 4, 70, 16) size:10 color:[NSColor secondaryLabelColor]]];
    self.flacQualityPopup = [self popupAt:NSMakeRect(right + 76, 426, 100, 24)
                                   items:@[@"快速", @"标准", @"最高"]
                                    tags:@[@0, @64, @127]
                                  action:@selector(settingsChanged:)];
    [self.flacQualityPopup selectItemWithTag:self.flacQuality];
    [content addSubview:self.flacQualityPopup];

    y -= 40;
    [content addSubview:[self label:@"质量模式" frame:NSMakeRect(left, y + 4, 70, 16) size:10 color:[NSColor secondaryLabelColor]]];
    self.qualityPopup = [self popupAt:NSMakeRect(left + 76, y, 180, 24)
                                 items:@[@"Secure（EAC 式多重校验）", @"Burst（快速单次读取）"]
                                  tags:@[@0, @1] action:@selector(settingsChanged:)];
    [self.qualityPopup selectItemWithTag:self.qualityMode];
    [content addSubview:self.qualityPopup];

    y -= 40;
    [content addSubview:[self label:@"目录结构" frame:NSMakeRect(left, y + 4, 70, 16) size:10 color:[NSColor secondaryLabelColor]]];
    self.layoutPopup = [self popupAt:NSMakeRect(left + 76, y, 180, 24)
                                items:@[@"直接放在输出目录", @"按艺术家", @"按专辑", @"艺术家 / 专辑"]
                                 tags:@[@0, @1, @2, @3] action:@selector(settingsChanged:)];
    [self.layoutPopup selectItemWithTag:self.outputLayout];
    [content addSubview:self.layoutPopup];

    y -= 40;
    [content addSubview:[self label:@"同名文件" frame:NSMakeRect(left, y + 4, 70, 16) size:10 color:[NSColor secondaryLabelColor]]];
    self.policyPopup = [self popupAt:NSMakeRect(left + 76, y, 180, 24)
                                items:@[@"跳过", @"覆盖", @"自动添加 (2)"]
                                 tags:@[@0, @1, @2] action:@selector(settingsChanged:)];
    [self.policyPopup selectItemWithTag:self.existingPolicy];
    [content addSubview:self.policyPopup];

    y -= 46;
    self.normalizeCheck = [self checkbox:@"峰值归一化" frame:NSMakeRect(left, y, 230, 22) checked:self.normalizeAudio];
    self.normalizeCheck.target = self;
    self.normalizeCheck.action = @selector(settingsChanged:);
    [content addSubview:self.normalizeCheck];
    y -= 28;
    self.keepRawCheck = [self checkbox:@"保留原始 WAV" frame:NSMakeRect(left, y, 230, 22) checked:self.keepRawWAV];
    self.keepRawCheck.target = self;
    self.keepRawCheck.action = @selector(settingsChanged:);
    [content addSubview:self.keepRawCheck];
    y -= 28;
    self.writeTagsCheck = [self checkbox:@"写入标签（FLAC/AIFF/WAV）" frame:NSMakeRect(left, y, 230, 22) checked:self.writeTags];
    self.writeTagsCheck.target = self;
    self.writeTagsCheck.action = @selector(settingsChanged:);
    [content addSubview:self.writeTagsCheck];
    y -= 28;
    self.embedCoverCheck = [self checkbox:@"嵌入专辑封面" frame:NSMakeRect(left, y, 230, 22) checked:self.embedCover];
    self.embedCoverCheck.target = self;
    self.embedCoverCheck.action = @selector(settingsChanged:);
    [content addSubview:self.embedCoverCheck];

    [content addSubview:[self label:@"标签写入支持 FLAC / AIFF / WAV；其他格式写 CUE 与日志。" frame:NSMakeRect(left, 42, 460, 16)
                              size:9 color:[NSColor tertiaryLabelColor]]];

    NSButton *close = [[NSButton alloc] initWithFrame:NSMakeRect(420, 14, 80, 26)];
    close.bezelStyle = NSBezelStyleRounded;
    close.title = @"完成";
    close.target = self;
    close.action = @selector(closeAdvancedSettings:);
    [content addSubview:close];

    self.advancedWindow = sheet;
    [self.window beginSheet:sheet completionHandler:nil];
}

- (void)closeAdvancedSettings:(id)sender {
    [self settingsChanged:nil];
    [self.window endSheet:self.advancedWindow];
    [self.advancedWindow orderOut:nil];
}

#pragma mark - 元数据编辑

- (void)editMetadata:(id)sender {
    self.metadata.album = self.albumField.stringValue;
    self.metadata.artist = self.artistField.stringValue;
    if (self.metadataWindow) { [self.window beginSheet:self.metadataWindow completionHandler:nil]; return; }
    NSWindow *sheet = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 560, 520)
                                                 styleMask:NSWindowStyleMaskTitled
                                                   backing:NSBackingStoreBuffered
                                                     defer:NO];
    sheet.title = @"编辑元数据";
    NSView *content = sheet.contentView;
    [content addSubview:[self label:@"编辑元数据" frame:NSMakeRect(20, 480, 300, 20)
                              size:14 weight:NSFontWeightSemibold color:[NSColor labelColor]]];

    NSArray<NSArray<NSString *> *> *rows = @[
        @[@"album", @"专辑", @"albumArtist", @"专辑艺术家"],
        @[@"artist", @"艺术家", @"year", @"年份"],
        @[@"genre", @"流派", @"discNumber", @"碟片编号"],
        @[@"composer", @"作曲家", @"conductor", @"指挥"],
        @[@"performer", @"演奏者", @"label", @"唱片公司"],
        @[@"copyright", @"版权", @"isrc", @"ISRC"],
        @[@"upc", @"UPC / EAN", @"", @""]
    ];
    self.metadataEditorFields = [NSMutableDictionary dictionary];
    CGFloat y = 440;
    for (NSArray *row in rows) {
        for (int col = 0; col < 2; col++) {
            NSString *key = row[col * 2];
            NSString *title = row[col * 2 + 1];
            if (!key.length) continue;
            CGFloat x = 20 + col * 210;
            [content addSubview:[self label:title frame:NSMakeRect(x, y + 24, 180, 14)
                                      size:9 color:[NSColor secondaryLabelColor]]];
            NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(x, y, 180, 24)];
            field.font = [NSFont systemFontOfSize:11];
            id value = [self.metadata valueForKey:key];
            field.stringValue = [value isKindOfClass:[NSString class]] ? value : @"";
            [content addSubview:field];
            self.metadataEditorFields[key] = field;
        }
        y -= 44;
    }

    self.metadataCoverView = [[NSImageView alloc] initWithFrame:NSMakeRect(430, 352, 90, 90)];
    self.metadataCoverView.imageScaling = NSImageScaleProportionallyUpOrDown;
    self.metadataCoverView.image = self.coverImage;
    [content addSubview:self.metadataCoverView];

    NSButton *choose = [[NSButton alloc] initWithFrame:NSMakeRect(430, 324, 100, 24)];
    choose.bezelStyle = NSBezelStyleRounded;
    choose.title = @"选择封面…";
    choose.target = self;
    choose.action = @selector(chooseCover:);
    [content addSubview:choose];
    NSButton *remove = [[NSButton alloc] initWithFrame:NSMakeRect(430, 296, 100, 24)];
    remove.bezelStyle = NSBezelStyleRounded;
    remove.title = @"移除封面";
    remove.target = self;
    remove.action = @selector(removeCover:);
    [content addSubview:remove];

    [content addSubview:[self label:@"歌词" frame:NSMakeRect(20, 166, 60, 14)
                              size:9 color:[NSColor secondaryLabelColor]]];
    NSScrollView *lyricsScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, 52, 510, 108)];
    lyricsScroll.hasVerticalScroller = YES;
    lyricsScroll.borderType = NSBezelBorder;
    NSTextView *lyrics = [[NSTextView alloc] initWithFrame:lyricsScroll.bounds];
    lyrics.font = [NSFont systemFontOfSize:11];
    lyrics.string = self.metadata.lyrics ?: @"";
    lyricsScroll.documentView = lyrics;
    lyrics.autoresizingMask = NSViewWidthSizable;
    [content addSubview:lyricsScroll];
    self.metadataEditorFields[@"lyrics"] = (NSTextField *)lyrics;

    [content addSubview:[self label:@"提示：FLAC 会写入标签与封面；CUE 与日志包含全部字段。"
                              frame:NSMakeRect(20, 30, 400, 16) size:9 color:[NSColor tertiaryLabelColor]]];

    NSButton *cancel = [[NSButton alloc] initWithFrame:NSMakeRect(380, 4, 70, 24)];
    cancel.bezelStyle = NSBezelStyleRounded;
    cancel.title = @"取消";
    cancel.target = self;
    cancel.action = @selector(closeMetadataEditor:);
    [content addSubview:cancel];
    NSButton *save = [[NSButton alloc] initWithFrame:NSMakeRect(460, 4, 80, 24)];
    save.bezelStyle = NSBezelStyleRounded;
    save.title = @"保存";
    save.target = self;
    save.action = @selector(saveMetadataEditor:);
    [content addSubview:save];

    self.metadataWindow = sheet;
    [self.window beginSheet:sheet completionHandler:nil];
}

- (void)closeMetadataEditor:(id)sender {
    [self.window endSheet:self.metadataWindow];
    [self.metadataWindow orderOut:nil];
}

- (void)saveMetadataEditor:(id)sender {
    for (NSString *key in self.metadataEditorFields) {
        id field = self.metadataEditorFields[key];
        NSString *value = [field isKindOfClass:[NSTextView class]] ? [(NSTextView *)field string] : [(NSTextField *)field stringValue];
        if ([key isEqualToString:@"lyrics"]) {
            self.metadata.lyrics = value ?: @"";
        } else {
            [self.metadata setValue:value ?: @"" forKey:key];
        }
    }
    self.albumField.stringValue = self.metadata.album ?: @"";
    self.artistField.stringValue = self.metadata.artist ?: @"";
    [self updateDiscHeader];
    [self closeMetadataEditor:nil];
}

- (void)chooseCover:(id)sender {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.allowedFileTypes = @[@"jpg", @"jpeg", @"png"];
    panel.allowsMultipleSelection = NO;
    if ([panel runModal] == NSModalResponseOK && panel.URL) {
        NSImage *image = [[NSImage alloc] initWithContentsOfURL:panel.URL];
        if (image) {
            self.coverImage = image;
            self.metadataCoverView.image = image;
            self.coverImageView.image = image;
            self.coverImageView.hidden = NO;
        }
    }
}

- (void)removeCover:(id)sender {
    self.coverImage = nil;
    self.metadataCoverView.image = nil;
    self.coverImageView.image = nil;
    self.coverImageView.hidden = YES;
}

#pragma mark - 抓取

- (void)startRip:(id)sender {
    if (self.isRipping) return;
    if (!self.disc) { NSBeep(); return; }
    [self settingsChanged:nil];

    NSMutableArray<CDTrack *> *tracks = [NSMutableArray array];
    for (CDTrack *track in self.disc.tracks) {
        if (track.isAudio && [self.selectedTracks containsObject:@(track.number)]) [tracks addObject:track];
    }
    if (tracks.count == 0) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"请至少选择一首曲目";
        [alert beginSheetModalForWindow:self.window completionHandler:nil];
        return;
    }

    for (CDTrack *track in tracks) {
        track.state = CDTrackStateIdle;
        track.progress = 0;
        track.note = nil;
    }
    [self.table reloadData];
    self.isRipping = YES;
    self.startButton.hidden = YES;
    self.cancelButton.hidden = NO;
    self.progress.value = 0;
    self.statusLabel.stringValue = @"准备抓取…";

    CDRipRequest *request = [[CDRipRequest alloc] init];
    request.disc = self.disc;
    request.tracks = tracks;
    request.album = self.albumField.stringValue.length ? self.albumField.stringValue : self.disc.name;
    request.artist = self.artistField.stringValue;
    request.outputDirectory = [NSURL fileURLWithPath:self.outputPath isDirectory:YES];
    request.format = self.format;
    request.speedMultiple = self.speedMultiple;
    request.engine = self.engine;
    NSInteger driveIndex = self.drivePopup.indexOfSelectedItem;
    request.driveIndex = driveIndex >= 0 ? driveIndex : 0;
    request.driveName = self.drives.count ? [self.drives[request.driveIndex < (NSInteger)self.drives.count ? request.driveIndex : 0] displayName] : @"未知";
    request.mountPath = self.disc.mountPath;
    request.deviceBSD = self.disc.deviceBSD;
    request.makeCue = self.makeCue;
    request.makeLog = self.makeLog;
    request.fileNamePattern = self.fileNamePattern;
    request.readOffset = self.readOffset;
    self.metadata.album = self.albumField.stringValue;
    self.metadata.artist = self.artistField.stringValue;
    request.metadata = self.metadata;
    request.sampleRate = self.sampleRate;
    request.bitDepth = self.bitDepth;
    request.channels = self.channels;
    request.aacBitrate = self.aacBitrate;
    request.flacQuality = self.flacQuality;
    request.normalize = self.normalizeAudio;
    request.keepRawWAV = self.keepRawWAV;
    request.qualityMode = self.qualityMode;
    request.outputLayout = self.outputLayout;
    request.existingPolicy = self.existingPolicy;
    request.writeTags = self.writeTags;
    request.embedCover = self.embedCover;
    request.coverData = [self coverJPEGData];
    request.isDemo = self.disc.source == CDDiscSourceDemo;

    [self logLine:[NSString stringWithFormat:@"开始抓取 %lu 首曲目 · %@ · 倍速 %@",
                   (unsigned long)tracks.count, [CDRipper formatTitle:self.format],
                   self.speedMultiple == 0 ? @"最大" : [NSString stringWithFormat:@"%ld×", (long)self.speedMultiple]]
             level:CDRipLogInfo];

    self.ripper = [[CDRipper alloc] init];
    [self.ripper startWithRequest:request delegate:self];
}

- (void)cancelRip:(id)sender {
    [self logLine:@"正在取消…" level:CDRipLogWarning];
    self.statusLabel.stringValue = @"正在取消…";
    [self.ripper cancel];
}

#pragma mark - CDRipDelegate

- (void)ripperLog:(NSString *)text level:(CDRipLogLevel)level {
    [self logLine:text level:level];
}

- (void)ripperTrack:(NSInteger)number progress:(double)progress {
    NSInteger row = [self rowForTrack:number];
    if (row < 0) return;
    CDTrack *track = self.disc.tracks[row];
    track.progress = progress;
    track.state = CDTrackStateWorking;
    [self.table reloadDataForRowIndexes:[NSIndexSet indexSetWithIndex:row]
                         columnIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, self.table.tableColumns.count)]];
}

- (void)ripperTrack:(NSInteger)number state:(CDTrackState)state note:(NSString *)note {
    NSInteger row = [self rowForTrack:number];
    if (row < 0) return;
    CDTrack *track = self.disc.tracks[row];
    track.state = state;
    track.note = note;
    if (state == CDTrackStateDone && note.length == 40) track.sha1 = note;
    [self.table reloadDataForRowIndexes:[NSIndexSet indexSetWithIndex:row]
                         columnIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, self.table.tableColumns.count)]];
}

- (void)ripperOverall:(double)progress {
    self.progress.value = progress;
}

- (void)ripperStatus:(NSString *)status {
    self.statusLabel.stringValue = status;
}

- (void)ripperFinished:(BOOL)success message:(NSString *)message artifacts:(NSArray<CDRipArtifact *> *)artifacts {
    self.isRipping = NO;
    self.startButton.hidden = NO;
    self.cancelButton.hidden = YES;
    self.statusLabel.stringValue = success ? @"抓取完成" : message;
    self.progress.value = success ? 1 : 0;
    self.lastOutput = self.outputPath;
    [self.table reloadData];

    if (success) {
        [self logLine:[NSString stringWithFormat:@"完成：%lu 首曲目，输出到 %@",
                       (unsigned long)artifacts.count, self.outputPath] level:CDRipLogSuccess];
    } else {
        [self logLine:message level:CDRipLogError];
    }

    if (@available(macOS 10.14, *)) {
        UNUserNotificationCenter *center = UNUserNotificationCenter.currentNotificationCenter;
        [center requestAuthorizationWithOptions:(UNAuthorizationOptionAlert | UNAuthorizationOptionSound)
                              completionHandler:^(BOOL granted, NSError * _Nullable error) {
            if (!granted) return;
            UNMutableNotificationContent *content = [[UNMutableNotificationContent alloc] init];
            content.title = success ? @"抓轨完成" : @"抓轨失败";
            NSString *album = self.albumField.stringValue.length ? self.albumField.stringValue : @"音频 CD";
            content.body = success ? [NSString stringWithFormat:@"%@ · %lu 首已保存", album, (unsigned long)artifacts.count]
                                   : (message ?: @"请查看日志了解详情");
            content.sound = [UNNotificationSound defaultSound];
            UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:[[NSUUID UUID] UUIDString]
                                                                                   content:content
                                                                                   trigger:nil];
            [center addNotificationRequest:request withCompletionHandler:nil];
        }];
    }
}

- (NSInteger)rowForTrack:(NSInteger)number {
    for (NSUInteger i = 0; i < self.disc.tracks.count; i++) {
        if (self.disc.tracks[i].number == number) return (NSInteger)i;
    }
    return -1;
}

#pragma mark - 日志

- (void)logLine:(NSString *)text level:(CDRipLogLevel)level {
    if (!text.length) return;
    NSColor *color = level == CDRipLogError ? [NSColor systemRedColor] :
                     level == CDRipLogWarning ? [NSColor systemOrangeColor] :
                     level == CDRipLogSuccess ? [NSColor systemGreenColor] : [NSColor labelColor];
    NSDictionary *attributes = @{NSForegroundColorAttributeName: color,
                                 NSFontAttributeName: [NSFont userFixedPitchFontOfSize:10]};
    NSAttributedString *line = [[NSAttributedString alloc] initWithString:[text stringByAppendingString:@"\n"]
                                                               attributes:attributes];
    [[self.logView textStorage] appendAttributedString:line];
    [self.logView scrollToEndOfDocument:nil];
}

- (void)toggleLog:(id)sender {
    self.logVisible = !self.logVisible;
    self.logCard.hidden = !self.logVisible;
    self.logScroll.hidden = !self.logVisible;
    if (self.logVisible) [self.logView scrollToEndOfDocument:nil];
}

#pragma mark - 演示

- (void)loadDemoDisc {
    CDDisc *disc = [CDDemoData disc];
    self.disc = disc;
    self.discSignature = disc.signature;
    [self reloadPlayerForDisc:disc];
    self.albumField.stringValue = disc.name;
    self.artistField.stringValue = @"CD Ripper Demo";
    [self.selectedTracks removeAllObjects];
    for (CDTrack *track in disc.tracks) [self.selectedTracks addObject:@(track.number)];
    [self.table reloadData];
    [self updateDiscHeader];
    self.statusLabel.stringValue = @"演示模式：输出为模拟音频";
    [self logLine:@"已加载演示光盘（12 首曲目）" level:CDRipLogInfo];
}

#pragma mark - 更新

- (void)updateStatusChanged:(NSString *)status {
    self.updateStatusLabel.stringValue = status ?: @"";
}

- (void)updateAvailableVersion:(NSString *)version notes:(NSString *)notes assetName:(NSString *)assetName
                   downloadURL:(NSURL *)downloadURL pageURL:(NSURL *)pageURL {
    self.updateButton.title = [NSString stringWithFormat:@"发现新版本 %@", version];
    self.updateButton.hidden = NO;
    self.installButton.enabled = YES;
    self.pageButton.enabled = YES;
    if (notes.length) {
        self.notesView.string = notes;
    }
}

- (void)updateDownloadProgress:(double)progress {
    self.updateProgress.hidden = NO;
    self.updateProgress.doubleValue = progress;
}

- (void)updateInstalling:(BOOL)installing {
    self.installButton.enabled = !installing;
    if (!installing) self.updateProgress.hidden = YES;
}

- (void)checkForUpdates:(id)sender {
    [self.updates checkManual:YES];
}

- (void)openSettings:(id)sender {
    if (self.settingsView) {
        [self.window makeKeyAndOrderFront:nil];
        return;
    }

    NSView *sheet = [[CDFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 500, 540)];
    self.settingsView = sheet;

    NSTextField *title = [self label:@"设置" frame:NSMakeRect(18, 14, 200, 22)
                                size:15 weight:NSFontWeightSemibold color:[NSColor labelColor]];
    [sheet addSubview:title];

    NSTextField *version = [self label:[NSString stringWithFormat:@"版本 %@ · 支持 macOS 10.11 及以上", self.versionString]
                                 frame:NSMakeRect(18, 40, 400, 16) size:10 color:[NSColor secondaryLabelColor]];
    [sheet addSubview:version];

    self.autoCheckBox = [self checkbox:@"自动检查更新（每天最多一次）" frame:NSMakeRect(18, 70, 300, 20)
                               checked:self.updates.autoCheck];
    [self.autoCheckBox setTarget:self];
    [self.autoCheckBox setAction:@selector(autoCheckChanged:)];
    [sheet addSubview:self.autoCheckBox];

    self.updateStatusLabel = [self label:self.updates.status.length ? self.updates.status : @"当前已是最新版本"
                                   frame:NSMakeRect(18, 98, 460, 18) size:10 color:[NSColor secondaryLabelColor]];
    [sheet addSubview:self.updateStatusLabel];

    self.checkButton = [[NSButton alloc] initWithFrame:NSMakeRect(18, 124, 100, 28)];
    self.checkButton.bezelStyle = NSBezelStyleRounded;
    self.checkButton.title = @"检查更新";
    self.checkButton.target = self;
    self.checkButton.action = @selector(checkForUpdates:);
    [sheet addSubview:self.checkButton];

    self.installButton = [[NSButton alloc] initWithFrame:NSMakeRect(126, 124, 160, 28)];
    self.installButton.bezelStyle = NSBezelStyleRounded;
    self.installButton.title = @"下载并安装";
    self.installButton.target = self;
    self.installButton.action = @selector(installUpdate:);
    self.installButton.enabled = NO;
    [sheet addSubview:self.installButton];

    self.pageButton = [[NSButton alloc] initWithFrame:NSMakeRect(294, 124, 90, 28)];
    self.pageButton.bezelStyle = NSBezelStyleRounded;
    self.pageButton.title = @"发布页";
    self.pageButton.target = self;
    self.pageButton.action = @selector(openReleasePage:);
    self.pageButton.enabled = NO;
    [sheet addSubview:self.pageButton];

    self.updateProgress = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(18, 160, 460, 8)];
    self.updateProgress.style = NSProgressIndicatorStyleBar;
    self.updateProgress.indeterminate = NO;
    self.updateProgress.minValue = 0;
    self.updateProgress.maxValue = 1;
    self.updateProgress.hidden = YES;
    [sheet addSubview:self.updateProgress];

    NSScrollView *notesScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(18, 176, 460, 110)];
    notesScroll.borderType = NSBezelBorder;
    notesScroll.hasVerticalScroller = YES;
    self.notesView = [[NSTextView alloc] initWithFrame:notesScroll.bounds];
    self.notesView.editable = NO;
    self.notesView.font = [NSFont userFixedPitchFontOfSize:9.5];
    notesScroll.documentView = self.notesView;
    [sheet addSubview:notesScroll];

    NSArray *tools = @[@"打开输出文件夹", @"打开演示光盘", @"硬件诊断", @"关于"];
    SEL actions[] = {@selector(revealOutput:), @selector(demoAction:), @selector(diagnostics:), @selector(about:)};
    CGFloat x = 18;
    for (NSUInteger i = 0; i < tools.count; i++) {
        NSButton *button = [[NSButton alloc] initWithFrame:NSMakeRect(x, 300, 110, 28)];
        button.bezelStyle = NSBezelStyleRounded;
        button.title = tools[i];
        button.font = [NSFont systemFontOfSize:11];
        button.target = self;
        button.action = actions[i];
        [sheet addSubview:button];
        x += 116;
    }

    NSTextField *tip = [self label:@"更新源：github.com/guhong-gu/extract-cd · 只使用 HTTPS，不上传数据"
                             frame:NSMakeRect(18, 344, 460, 16) size:9 color:[NSColor tertiaryLabelColor]];
    [sheet addSubview:tip];

    NSTextField *ripTitle = [self label:@"抓取" frame:NSMakeRect(18, 366, 120, 16)
                                   size:11 weight:NSFontWeightSemibold color:[NSColor secondaryLabelColor]];
    [sheet addSubview:ripTitle];

    NSButton *advanced = [[NSButton alloc] initWithFrame:NSMakeRect(250, 360, 110, 24)];
    advanced.bezelStyle = NSBezelStyleRounded;
    advanced.title = @"抓取参数…";
    advanced.font = [NSFont systemFontOfSize:10];
    advanced.target = self;
    advanced.action = @selector(openAdvancedSettings:);
    [sheet addSubview:advanced];

    NSTextField *patternLabel = [self label:@"文件名" frame:NSMakeRect(18, 394, 60, 16)
                                       size:10 weight:NSFontWeightRegular color:[NSColor secondaryLabelColor]];
    [sheet addSubview:patternLabel];
    self.fileNameField = [[NSTextField alloc] initWithFrame:NSMakeRect(82, 390, 300, 24)];
    self.fileNameField.font = [NSFont systemFontOfSize:11];
    self.fileNameField.stringValue = self.fileNamePattern ?: @"%n - %t";
    self.fileNameField.delegate = self;
    [sheet addSubview:self.fileNameField];
    NSTextField *patternHint = [self label:@"%n 曲号 · %N 序号 · %t 标题 · %a 艺术家 · %A 专辑"
                                     frame:NSMakeRect(82, 372, 380, 14) size:9 color:[NSColor tertiaryLabelColor]];
    [sheet addSubview:patternHint];

    NSTextField *offsetLabel = [self label:@"读取偏移" frame:NSMakeRect(18, 424, 60, 16)
                                      size:10 weight:NSFontWeightRegular color:[NSColor secondaryLabelColor]];
    [sheet addSubview:offsetLabel];
    self.offsetField = [[NSTextField alloc] initWithFrame:NSMakeRect(82, 420, 70, 24)];
    self.offsetField.font = [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightRegular];
    self.offsetField.stringValue = [NSString stringWithFormat:@"%ld", (long)self.readOffset];
    self.offsetField.delegate = self;
    [sheet addSubview:self.offsetField];
    NSTextField *offsetHint = [self label:@"采样；0 = 不校正（常见 +6 / +667 / +102）"
                                    frame:NSMakeRect(160, 424, 300, 16) size:9 color:[NSColor tertiaryLabelColor]];
    [sheet addSubview:offsetHint];

    NSButton *close = [[NSButton alloc] initWithFrame:NSMakeRect(420, 492, 60, 28)];
    close.bezelStyle = NSBezelStyleRounded;
    close.title = @"关闭";
    close.target = self;
    close.action = @selector(closeSettings:);
    [sheet addSubview:close];

    [self.window beginSheet:(NSWindow *)[self sheetWindowWithView:sheet] completionHandler:nil];
}

- (NSWindow *)sheetWindowWithView:(NSView *)view {
    NSWindow *sheet = [[NSWindow alloc] initWithContentRect:view.bounds
                                                  styleMask:NSWindowStyleMaskTitled
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
    sheet.contentView = view;
    sheet.title = @"设置";
    return sheet;
}

- (void)closeSettings:(id)sender {
    [self.window endSheet:self.window.attachedSheet];
    self.settingsView = nil;
}

- (void)autoCheckChanged:(id)sender {
    self.updates.autoCheck = self.autoCheckBox.state == NSControlStateValueOn;
}

- (void)installUpdate:(id)sender {
    [self.updates installUpdate];
}

- (void)openReleasePage:(id)sender {
    [self.updates openReleasePage];
}

- (void)revealOutput:(id)sender {
    [[NSWorkspace sharedWorkspace] openURL:[NSURL fileURLWithPath:self.lastOutput ?: self.outputPath]];
}

- (void)demoAction:(id)sender {
    [self closeSettings:nil];
    [self loadDemoDisc];
}

- (void)about:(id)sender {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"Extract CD（Intel 兼容版）";
    alert.informativeText = [NSString stringWithFormat:@"版本 %@\n基于 AppKit，支持 macOS 10.11–最新。\nMIT License", self.versionString];
    [alert beginSheetModalForWindow:self.window completionHandler:nil];
}

- (void)diagnostics:(id)sender {
    [self closeSettings:nil];
    if (!self.logVisible) [self toggleLog:nil];
    [self logLine:@"硬件诊断" level:CDRipLogInfo];
    [self logLine:[NSString stringWithFormat:@"光驱数量：%lu", (unsigned long)self.drives.count] level:CDRipLogInfo];
    for (CDDrive *drive in self.drives) {
        [self logLine:[NSString stringWithFormat:@"[%ld] %@  bsd=%@  media=%@",
                       (long)drive.index, drive.displayName, drive.bsd.length ? drive.bsd : @"-",
                       drive.hasMedia ? @"有光盘" : @"无光盘"] level:CDRipLogInfo];
    }
    if (!self.disc) {
        [self logLine:@"没有可诊断的音频光盘" level:CDRipLogWarning];
        return;
    }
    [self logLine:[NSString stringWithFormat:@"光盘：%@，%lu 首，%@",
                   self.disc.name, (unsigned long)self.disc.tracks.count, self.disc.totalDurationText]
            level:CDRipLogInfo];
}

#pragma mark - 快照

- (void)captureSnapshotTo:(NSString *)path {
    NSView *view = self.window.contentView;
    NSBitmapImageRep *rep = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
    NSData *data = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    [data writeToFile:path atomically:YES];
    NSLog(@"snapshot: %@", path);
}

- (void)showWindow {
    [self.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}

@end
