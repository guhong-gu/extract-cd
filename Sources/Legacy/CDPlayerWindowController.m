#import "CDPlayerWindowController.h"

#pragma mark - 图标

// 传输图标直接用贝塞尔曲线画：不依赖 SF Symbols（macOS 11+），10.11 也能用；
// 颜色在绘制时解析，浅色 / 深色外观和禁用状态都能自动适配。
typedef NS_ENUM(NSInteger, CDPlayerIcon) {
    CDPlayerIconPlay,
    CDPlayerIconPause,
    CDPlayerIconNext,
    CDPlayerIconPrevious,
    CDPlayerIconSpeaker,
    CDPlayerIconSpeakerWave
};

static NSColor *CDPlayerAccentColor(void) {
    return [NSColor colorWithRed:0.980 green:0.176 blue:0.282 alpha:1.0];
}

// 下面两个函数把 0–1 的比例坐标换算成实际坐标；unit 是边长为 side 的正方形
static NSPoint CDPlayerPoint(NSRect unit, CGFloat x, CGFloat y) {
    return NSMakePoint(unit.origin.x + x * unit.size.width, unit.origin.y + y * unit.size.width);
}

static NSRect CDPlayerRect(NSRect unit, CGFloat x, CGFloat y, CGFloat width, CGFloat height) {
    return NSMakeRect(unit.origin.x + x * unit.size.width, unit.origin.y + y * unit.size.width,
                      width * unit.size.width, height * unit.size.width);
}

// 图形都相对于 rect 的中心左右对称，所以不关心视图是否 flipped
static void CDPlayerDrawIcon(CDPlayerIcon icon, NSRect rect, NSColor *color) {
    CGFloat side = MIN(NSWidth(rect), NSHeight(rect));
    if (side <= 0) return;
    NSRect unit = NSMakeRect(NSMidX(rect) - side / 2, NSMidY(rect) - side / 2, side, side);
    CGFloat radius = side * 0.04;

    [color setFill];
    switch (icon) {
        case CDPlayerIconPlay:
        case CDPlayerIconNext:
        case CDPlayerIconPrevious: {
            NSBezierPath *triangle = [NSBezierPath bezierPath];
            if (icon == CDPlayerIconPrevious) {
                [triangle moveToPoint:CDPlayerPoint(unit, 0.84, 0.14)];
                [triangle lineToPoint:CDPlayerPoint(unit, 0.84, 0.86)];
                [triangle lineToPoint:CDPlayerPoint(unit, 0.36, 0.50)];
                [[NSBezierPath bezierPathWithRoundedRect:CDPlayerRect(unit, 0.20, 0.14, 0.12, 0.72)
                                                xRadius:radius yRadius:radius] fill];
            } else if (icon == CDPlayerIconNext) {
                [triangle moveToPoint:CDPlayerPoint(unit, 0.16, 0.14)];
                [triangle lineToPoint:CDPlayerPoint(unit, 0.16, 0.86)];
                [triangle lineToPoint:CDPlayerPoint(unit, 0.64, 0.50)];
                [[NSBezierPath bezierPathWithRoundedRect:CDPlayerRect(unit, 0.68, 0.14, 0.12, 0.72)
                                                xRadius:radius yRadius:radius] fill];
            } else {
                [triangle moveToPoint:CDPlayerPoint(unit, 0.24, 0.12)];
                [triangle lineToPoint:CDPlayerPoint(unit, 0.24, 0.88)];
                [triangle lineToPoint:CDPlayerPoint(unit, 0.86, 0.50)];
            }
            [triangle closePath];
            [triangle fill];
            break;
        }
        case CDPlayerIconPause:
            [[NSBezierPath bezierPathWithRoundedRect:CDPlayerRect(unit, 0.27, 0.16, 0.14, 0.68)
                                            xRadius:radius yRadius:radius] fill];
            [[NSBezierPath bezierPathWithRoundedRect:CDPlayerRect(unit, 0.59, 0.16, 0.14, 0.68)
                                            xRadius:radius yRadius:radius] fill];
            break;
        case CDPlayerIconSpeaker:
        case CDPlayerIconSpeakerWave: {
            NSBezierPath *speaker = [NSBezierPath bezierPath];
            [speaker moveToPoint:CDPlayerPoint(unit, 0.14, 0.40)];
            [speaker lineToPoint:CDPlayerPoint(unit, 0.28, 0.40)];
            [speaker lineToPoint:CDPlayerPoint(unit, 0.50, 0.24)];
            [speaker lineToPoint:CDPlayerPoint(unit, 0.50, 0.76)];
            [speaker lineToPoint:CDPlayerPoint(unit, 0.28, 0.60)];
            [speaker lineToPoint:CDPlayerPoint(unit, 0.14, 0.60)];
            [speaker closePath];
            [speaker fill];

            if (icon == CDPlayerIconSpeakerWave) {
                NSPoint center = CDPlayerPoint(unit, 0.50, 0.50);
                NSBezierPath *waves = [NSBezierPath bezierPath];
                for (NSNumber *radiusValue in @[@0.15, @0.27]) {
                    CGFloat waveRadius = side * radiusValue.doubleValue;
                    [waves moveToPoint:NSMakePoint(center.x + waveRadius * cos(-50 * M_PI / 180),
                                                   center.y + waveRadius * sin(-50 * M_PI / 180))];
                    [waves appendBezierPathWithArcWithCenter:center radius:waveRadius startAngle:-50 endAngle:50];
                }
                waves.lineWidth = MAX(1.0, side * 0.085);
                waves.lineCapStyle = NSLineCapStyleRound;
                [color setStroke];
                [waves stroke];
            }
            break;
        }
    }
}

// 加到父视图并交给 Auto Layout 管理
static id CDPlayerEmbed(id view, NSView *parent) {
    ((NSView *)view).translatesAutoresizingMaskIntoConstraints = NO;
    [parent addSubview:view];
    return view;
}

static NSTextField *CDPlayerLabel(NSString *text, CGFloat size, NSFontWeight weight, NSColor *color) {
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSZeroRect];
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

// 最多两行、按词换行，末行放不下时以省略号结尾
static NSTextField *CDPlayerMultilineLabel(NSString *text, CGFloat size, NSFontWeight weight, NSColor *color) {
    NSTextField *field = CDPlayerLabel(text, size, weight, color);
    field.lineBreakMode = NSLineBreakByWordWrapping;
    field.cell.wraps = YES;
    field.usesSingleLineMode = NO;
    field.maximumNumberOfLines = 2;
    field.cell.truncatesLastVisibleLine = YES;
    return field;
}

static NSString *CDPlayerTimeText(NSTimeInterval value) {
    if (!(value > 0)) return @"0:00";
    NSInteger total = (NSInteger)llround(value);
    return [NSString stringWithFormat:@"%ld:%02ld", (long)(total / 60), (long)(total % 60)];
}

// 表格单元格里的只读文字
static NSTextField *CDPlayerCellLabel(NSRect frame, NSFont *font, NSColor *color) {
    NSTextField *label = [[NSTextField alloc] initWithFrame:frame];
    label.editable = NO;
    label.bordered = NO;
    label.drawsBackground = NO;
    label.selectable = NO;
    label.font = font;
    label.textColor = color;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    return label;
}

#pragma mark - 控件

@interface CDPlayerIconButton : NSButton
@property (nonatomic) CDPlayerIcon icon;
@property (nonatomic) CGFloat iconSize;
- (instancetype)initWithIcon:(CDPlayerIcon)icon size:(CGFloat)size;
@end

@implementation CDPlayerIconButton

- (instancetype)initWithIcon:(CDPlayerIcon)icon size:(CGFloat)size {
    self = [super initWithFrame:NSMakeRect(0, 0, 28, 28)];
    if (!self) return nil;
    self.bordered = NO;
    self.icon = icon;
    self.iconSize = size;
    return self;
}

- (void)setIcon:(CDPlayerIcon)icon {
    _icon = icon;
    self.needsDisplay = YES;
}

// 播放窗口常常不是 key window（比如抓轨时在主窗口操作），按钮要一点就响应
- (BOOL)acceptsFirstMouse:(NSEvent *)event {
    return YES;
}

- (void)drawRect:(NSRect)dirtyRect {
    NSColor *color = self.enabled ? [NSColor labelColor] : [NSColor disabledControlTextColor];
    if (self.enabled && self.highlighted) color = [NSColor secondaryLabelColor];
    NSRect iconRect = NSMakeRect(NSMidX(self.bounds) - self.iconSize / 2,
                                 NSMidY(self.bounds) - self.iconSize / 2, self.iconSize, self.iconSize);
    CDPlayerDrawIcon(self.icon, iconRect, color);
}

@end

// 播放 / 暂停：强调色圆形底 + 白色图标
@interface CDPlayerRoundButton : CDPlayerIconButton
@end

@implementation CDPlayerRoundButton

- (instancetype)initWithIcon:(CDPlayerIcon)icon size:(CGFloat)size {
    self = [super initWithIcon:icon size:size];
    if (!self) return nil;
    self.frame = NSMakeRect(0, 0, 40, 40);
    return self;
}

- (void)drawRect:(NSRect)dirtyRect {
    NSRect circle = NSInsetRect(self.bounds, 0.5, 0.5);
    NSColor *fill = CDPlayerAccentColor();
    if (!self.enabled) fill = [fill colorWithAlphaComponent:0.35];
    else if (self.highlighted) fill = [fill colorWithAlphaComponent:0.75];
    [fill setFill];
    [[NSBezierPath bezierPathWithOvalInRect:circle] fill];
    CDPlayerDrawIcon(self.icon, circle, [NSColor whiteColor]);
}

@end

// 只显示、不响应点击的图标（音量条两侧）
@interface CDPlayerIconView : NSView
@property (nonatomic) CDPlayerIcon icon;
@end

@implementation CDPlayerIconView

- (instancetype)initWithIcon:(CDPlayerIcon)icon {
    self = [super initWithFrame:NSMakeRect(0, 0, 12, 12)];
    if (!self) return nil;
    _icon = icon;
    return self;
}

- (BOOL)isOpaque {
    return NO;
}

- (void)drawRect:(NSRect)dirtyRect {
    CDPlayerDrawIcon(self.icon, self.bounds, [NSColor tertiaryLabelColor]);
}

@end

// 进度 / 音量滑块：同按钮一样，在非 key window 里也能直接拖动
@interface CDPlayerSlider : NSSlider
@end

@implementation CDPlayerSlider

- (BOOL)acceptsFirstMouse:(NSEvent *)event {
    return YES;
}

@end

// 封面：有图时等比裁切填满，没有时画一张占位封面（与 Apple Silicon 版一致）
@interface CDPlayerArtworkView : NSView
@property (nonatomic, strong) NSImage *image;
@end

@implementation CDPlayerArtworkView

- (instancetype)init {
    self = [super initWithFrame:NSMakeRect(0, 0, 92, 92)];
    if (!self) return nil;
    return self;
}

- (void)setImage:(NSImage *)image {
    _image = image;
    self.needsDisplay = YES;
}

- (BOOL)isOpaque {
    return NO;
}

- (void)drawRect:(NSRect)dirtyRect {
    NSRect bounds = NSInsetRect(self.bounds, 0.5, 0.5);
    NSBezierPath *outline = [NSBezierPath bezierPathWithRoundedRect:bounds xRadius:10 yRadius:10];
    [NSGraphicsContext saveGraphicsState];
    [outline addClip];

    NSSize imageSize = self.image.size;
    if (self.image && imageSize.width > 0 && imageSize.height > 0) {
        CGFloat scale = MAX(NSWidth(bounds) / imageSize.width, NSHeight(bounds) / imageSize.height);
        NSRect rect = NSMakeRect(NSMidX(bounds) - imageSize.width * scale / 2,
                                 NSMidY(bounds) - imageSize.height * scale / 2,
                                 imageSize.width * scale, imageSize.height * scale);
        [self.image drawInRect:rect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver
                      fraction:1.0 respectFlipped:YES hints:nil];
    } else {
        NSGradient *gradient = [[NSGradient alloc]
            initWithStartingColor:[NSColor colorWithRed:0.16 green:0.18 blue:0.21 alpha:1.0]
                      endingColor:[NSColor colorWithRed:0.760 green:0.075 blue:0.180 alpha:1.0]];
        [gradient drawInRect:bounds angle:-60];
        CGFloat side = NSWidth(bounds);
        [self strokeRingWithDiameter:side * 0.62 alpha:0.16];
        [self strokeRingWithDiameter:side * 0.44 alpha:0.10];
        [[[NSColor whiteColor] colorWithAlphaComponent:0.10] setFill];
        [[NSBezierPath bezierPathWithOvalInRect:[self ringRectWithDiameter:side * 0.16]] fill];
    }

    [NSGraphicsContext restoreGraphicsState];
}

- (NSRect)ringRectWithDiameter:(CGFloat)diameter {
    return NSMakeRect(NSMidX(self.bounds) - diameter / 2, NSMidY(self.bounds) - diameter / 2, diameter, diameter);
}

- (void)strokeRingWithDiameter:(CGFloat)diameter alpha:(CGFloat)alpha {
    NSBezierPath *ring = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect([self ringRectWithDiameter:diameter], 0.5, 0.5)];
    ring.lineWidth = 1.0;
    [[[NSColor whiteColor] colorWithAlphaComponent:alpha] setStroke];
    [ring stroke];
}

@end

@interface CDPlayerDividerView : NSView
@end

@implementation CDPlayerDividerView

- (BOOL)isOpaque {
    return NO;
}

- (void)drawRect:(NSRect)dirtyRect {
    // 浅色 / 深色外观下各用一条很淡的分隔线（与 Apple Silicon 版一致），同样预混成不透明色
    NSColor *line = [NSColor blackColor];
    CGFloat fraction = 0.06;
    if (@available(macOS 10.14, *)) {
        if ([self.effectiveAppearance.name isEqualToString:NSAppearanceNameDarkAqua]) {
            line = [NSColor whiteColor];
            fraction = 0.07;
        }
    }
    [[[NSColor windowBackgroundColor] blendedColorWithFraction:fraction ofColor:line] setFill];
    NSRectFill(self.bounds);
}

@end

// 没有音轨时的光盘示意图
@interface CDPlayerDiscIconView : NSView
@end

@implementation CDPlayerDiscIconView

- (instancetype)init {
    self = [super initWithFrame:NSMakeRect(0, 0, 26, 26)];
    if (!self) return nil;
    return self;
}

- (BOOL)isOpaque {
    return NO;
}

- (void)drawRect:(NSRect)dirtyRect {
    CGFloat side = MIN(NSWidth(self.bounds), NSHeight(self.bounds));
    NSRect disc = NSMakeRect(NSMidX(self.bounds) - side / 2, NSMidY(self.bounds) - side / 2, side, side);
    NSColor *color = [NSColor tertiaryLabelColor];
    [color setStroke];
    NSBezierPath *outline = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(disc, 0.75, 0.75)];
    outline.lineWidth = 1.5;
    [outline stroke];
    NSBezierPath *ring = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(disc, side * 0.28, side * 0.28)];
    ring.lineWidth = 1.0;
    [ring stroke];
    [[color colorWithAlphaComponent:0.6] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSInsetRect(disc, side * 0.42, side * 0.42)] fill];
}

@end

// 点一下任意一行就播放（与 Apple Silicon 版一致）。不用表格默认的 action，
// 因为它触发于单击还是双击，不同系统版本并不一致。
@interface CDPlayerTableView : NSTableView
@property (nonatomic, copy) void (^rowClickHandler)(NSInteger row);
@end

@implementation CDPlayerTableView

- (void)mouseDown:(NSEvent *)event {
    NSInteger row = [self rowAtPoint:[self convertPoint:event.locationInWindow fromView:nil]];
    // 点击行首播放图标时让 NSButton 处理，不要再次触发行点击（否则会从 0 秒重播一次）
    NSView *hit = [self hitTest:[self convertPoint:event.locationInWindow fromView:nil]];
    BOOL onButton = NO;
    for (NSView *view = hit; view && view != self; view = view.superview) {
        if ([view isKindOfClass:[NSButton class]]) { onButton = YES; break; }
    }
    // 连点时只认第一下，否则第二下会把刚开播的曲目从头再来
    BOOL firstClick = event.clickCount == 1;
    [super mouseDown:event];
    if (!onButton && firstClick && row >= 0 && row < (NSInteger)self.numberOfRows && self.rowClickHandler) {
        self.rowClickHandler(row);
    }
}

@end

// 当前曲目行铺一层淡强调色
@interface CDPlayerRowView : NSTableRowView
@property (nonatomic) BOOL current;
@end

@implementation CDPlayerRowView

- (void)setCurrent:(BOOL)current {
    _current = current;
    self.needsDisplay = YES;
}

- (void)drawBackgroundInRect:(NSRect)dirtyRect {
    if (!self.current) return;
    // 和窗口背景预先混成不透明色：半透明色在局部重绘时会一层层叠深
    [[[NSColor windowBackgroundColor] blendedColorWithFraction:0.07 ofColor:CDPlayerAccentColor()] setFill];
    NSRectFill(self.bounds);
}

@end

#pragma mark - 窗口

@interface CDPlayerWindowController () <NSTableViewDataSource, NSTableViewDelegate, CDPlayerDelegate>
@property (nonatomic, strong) CDPlayerArtworkView *artworkView;
@property (nonatomic, strong) NSTextField *titleLabel;
@property (nonatomic, strong) NSTextField *statusLabel;
@property (nonatomic, strong) NSTextField *errorLabel;
@property (nonatomic) NSLayoutConstraint *errorCollapsed;
@property (nonatomic, strong) NSView *emptyView;
@property (nonatomic, strong) NSTableView *table;
@property (nonatomic, strong) NSScrollView *tableScroll;
@property (nonatomic) NSLayoutConstraint *tableHeight;
@property (nonatomic, strong) NSTextField *currentTimeField;
@property (nonatomic, strong) NSTextField *durationField;
@property (nonatomic, strong) NSSlider *seekSlider;
@property (nonatomic, strong) NSSlider *volumeSlider;
@property (nonatomic, strong) CDPlayerIconView *speakerView;
@property (nonatomic, strong) CDPlayerIconView *waveView;
@property (nonatomic, strong) CDPlayerIconButton *previousButton;
@property (nonatomic, strong) CDPlayerRoundButton *playButton;
@property (nonatomic, strong) CDPlayerIconButton *nextButton;
@property (nonatomic, copy) NSString *rowState;
@end

@implementation CDPlayerWindowController

- (instancetype)initWithPlayer:(CDPlayer *)player {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 560, 680)
                                                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                            NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
    self = [super initWithWindow:window];
    if (!self) return nil;
    window.releasedWhenClosed = NO;
    _player = player;
    _rowState = @"";
    _player.delegate = self;
    [self buildUI];
    [self refresh];
    return self;
}

- (void)buildUI {
    NSWindow *window = self.window;
    window.title = @"CD 播放";
    window.minSize = NSMakeSize(520, 600);
    window.backgroundColor = [NSColor windowBackgroundColor];
    [window center];

    NSView *content = window.contentView;

    // 上：封面 + 唱片名 / 状态 / 错误
    NSView *info = CDPlayerEmbed([NSView new], content);
    self.artworkView = CDPlayerEmbed([[CDPlayerArtworkView alloc] init], info);
    NSView *text = CDPlayerEmbed([NSView new], info);
    self.titleLabel = CDPlayerEmbed(CDPlayerMultilineLabel(@"音频 CD", 19, NSFontWeightSemibold, [NSColor labelColor]), text);
    self.statusLabel = CDPlayerEmbed(CDPlayerMultilineLabel(@"", 10.5, NSFontWeightRegular, [NSColor secondaryLabelColor]), text);
    self.errorLabel = CDPlayerEmbed(CDPlayerMultilineLabel(@"", 10, NSFontWeightRegular, CDPlayerAccentColor()), text);
    // 没有错误时把错误文字折成 0 高；有内容时让出优先级，由内容撑开
    self.errorCollapsed = [self.errorLabel.heightAnchor constraintEqualToConstant:0];
    self.errorCollapsed.priority = NSLayoutPriorityDefaultHigh + 1;
    self.errorCollapsed.active = YES;

    // 中：曲目列表；没有音轨时显示占位提示
    CDPlayerTableView *table = [[CDPlayerTableView alloc] initWithFrame:NSZeroRect];
    self.table = table;
    __weak typeof(self) weakSelf = self;
    table.rowClickHandler = ^(NSInteger row) {
        [weakSelf.player playTrackAtIndex:row];
    };
    self.table.rowHeight = 36;
    self.table.intercellSpacing = NSMakeSize(0, 0);
    self.table.gridStyleMask = NSTableViewGridNone;
    self.table.usesAlternatingRowBackgroundColors = NO;
    self.table.backgroundColor = [NSColor clearColor];
    self.table.selectionHighlightStyle = NSTableViewSelectionHighlightStyleNone;
    // macOS 11 起新建的表格默认带内边距（行左侧多 16、上下各多 5），统一改回朴素样式
    if (@available(macOS 11.0, *)) self.table.style = NSTableViewStylePlain;
    self.table.columnAutoresizingStyle = NSTableViewSequentialColumnAutoresizingStyle;
    self.table.dataSource = self;
    self.table.delegate = self;
    self.table.headerView = nil;

    NSArray *columns = @[@"num", @"icon", @"title", @"duration"];
    NSArray *widths = @[@47, @23, @432, @58];
    for (NSUInteger i = 0; i < columns.count; i++) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:columns[i]];
        column.width = [widths[i] doubleValue];
        // 多出来的宽度全部给标题列
        column.resizingMask = [columns[i] isEqualToString:@"title"] ? NSTableColumnAutoresizingMask : NSTableColumnNoResizing;
        [self.table addTableColumn:column];
    }

    self.tableScroll = CDPlayerEmbed([NSScrollView new], content);
    self.tableScroll.documentView = self.table;
    self.tableScroll.hasVerticalScroller = YES;
    self.tableScroll.autohidesScrollers = YES;
    self.tableScroll.borderType = NSNoBorder;
    self.tableScroll.drawsBackground = NO;
    // 表格正式交给 Auto Layout：贴住滚动区域顶部、宽度跟随，高度至少容纳全部曲目。
    // 不能让它走「自动伸缩」——那样滚动区域从 0 长到实际尺寸时，表格会被多拉高一段，出现可滚动的空白。
    self.table.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableHeight = [self.table.heightAnchor constraintGreaterThanOrEqualToConstant:0];
    self.tableHeight.active = YES;

    self.emptyView = CDPlayerEmbed([NSView new], content);
    CDPlayerDiscIconView *discIcon = CDPlayerEmbed([[CDPlayerDiscIconView alloc] init], self.emptyView);
    NSTextField *emptyTitle = CDPlayerEmbed(CDPlayerLabel(@"没有可播放的音轨", 12, NSFontWeightRegular, [NSColor secondaryLabelColor]), self.emptyView);
    NSTextField *emptyHint = CDPlayerEmbed(CDPlayerLabel(@"插入音乐 CD，等待 Finder 挂载后即可播放。", 10, NSFontWeightRegular, [NSColor tertiaryLabelColor]), self.emptyView);

    // 下：进度、传输按钮、音量
    NSView *controls = CDPlayerEmbed([NSView new], content);
    NSFont *timeFont = [NSFont monospacedDigitSystemFontOfSize:9 weight:NSFontWeightRegular];
    self.currentTimeField = CDPlayerEmbed(CDPlayerLabel(@"0:00", 9, NSFontWeightRegular, [NSColor tertiaryLabelColor]), controls);
    self.currentTimeField.font = timeFont;
    self.currentTimeField.alignment = NSTextAlignmentRight;
    self.seekSlider = CDPlayerEmbed([CDPlayerSlider new], controls);
    self.seekSlider.minValue = 0;
    self.seekSlider.maxValue = 1;
    self.seekSlider.continuous = YES;
    self.seekSlider.target = self;
    self.seekSlider.action = @selector(seekChanged:);
    self.durationField = CDPlayerEmbed(CDPlayerLabel(@"0:00", 9, NSFontWeightRegular, [NSColor tertiaryLabelColor]), controls);
    self.durationField.font = timeFont;

    self.previousButton = CDPlayerEmbed([[CDPlayerIconButton alloc] initWithIcon:CDPlayerIconPrevious size:12], controls);
    self.previousButton.target = self;
    self.previousButton.action = @selector(previous:);
    self.previousButton.toolTip = @"上一首";
    self.playButton = CDPlayerEmbed([[CDPlayerRoundButton alloc] initWithIcon:CDPlayerIconPlay size:16], controls);
    self.playButton.target = self;
    self.playButton.action = @selector(togglePlayback:);
    self.playButton.toolTip = @"播放 / 暂停";
    self.nextButton = CDPlayerEmbed([[CDPlayerIconButton alloc] initWithIcon:CDPlayerIconNext size:12], controls);
    // 播放窗口内的 Apple Music 风格快捷键
    self.playButton.keyEquivalent = @" ";
    self.playButton.keyEquivalentModifierMask = 0;
    self.previousButton.keyEquivalent = [NSString stringWithFormat:@"%C", (unichar)NSLeftArrowFunctionKey];
    self.previousButton.keyEquivalentModifierMask = NSCommandKeyMask;
    self.nextButton.keyEquivalent = [NSString stringWithFormat:@"%C", (unichar)NSRightArrowFunctionKey];
    self.nextButton.keyEquivalentModifierMask = NSCommandKeyMask;
    self.nextButton.target = self;
    self.nextButton.action = @selector(next:);
    self.nextButton.toolTip = @"下一首";

    self.speakerView = CDPlayerEmbed([[CDPlayerIconView alloc] initWithIcon:CDPlayerIconSpeaker], controls);
    self.volumeSlider = CDPlayerEmbed([CDPlayerSlider new], controls);
    self.volumeSlider.minValue = 0;
    self.volumeSlider.maxValue = 1;
    self.volumeSlider.continuous = YES;
    self.volumeSlider.doubleValue = self.player.volume;
    if (@available(macOS 10.12.2, *)) {
        self.seekSlider.trackFillColor = CDPlayerAccentColor();
        self.volumeSlider.trackFillColor = CDPlayerAccentColor();
    }
    self.volumeSlider.target = self;
    self.volumeSlider.action = @selector(volumeChanged:);
    self.volumeSlider.toolTip = @"音量";
    self.waveView = CDPlayerEmbed([[CDPlayerIconView alloc] initWithIcon:CDPlayerIconSpeakerWave], controls);

    CDPlayerDividerView *topDivider = CDPlayerEmbed([CDPlayerDividerView new], content);
    CDPlayerDividerView *bottomDivider = CDPlayerEmbed([CDPlayerDividerView new], content);

    [NSLayoutConstraint activateConstraints:@[
        // 纵向：信息区 / 分隔线 / 列表 / 分隔线 / 控制区
        [info.topAnchor constraintEqualToAnchor:content.topAnchor],
        [info.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [info.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],

        [topDivider.topAnchor constraintEqualToAnchor:info.bottomAnchor],
        [topDivider.heightAnchor constraintEqualToConstant:1],
        [topDivider.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [topDivider.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],

        [self.tableScroll.topAnchor constraintEqualToAnchor:topDivider.bottomAnchor],
        [self.tableScroll.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [self.tableScroll.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [self.tableScroll.bottomAnchor constraintEqualToAnchor:bottomDivider.topAnchor],
        [self.table.leadingAnchor constraintEqualToAnchor:self.tableScroll.contentView.leadingAnchor],
        [self.table.trailingAnchor constraintEqualToAnchor:self.tableScroll.contentView.trailingAnchor],
        [self.table.topAnchor constraintEqualToAnchor:self.tableScroll.contentView.topAnchor],

        [bottomDivider.bottomAnchor constraintEqualToAnchor:controls.topAnchor],
        [bottomDivider.heightAnchor constraintEqualToConstant:1],
        [bottomDivider.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [bottomDivider.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],

        [controls.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
        [controls.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [controls.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [controls.heightAnchor constraintEqualToConstant:118],

        // 信息区：封面固定 92，文字块相对封面垂直居中
        [self.artworkView.leadingAnchor constraintEqualToAnchor:info.leadingAnchor constant:18],
        [self.artworkView.topAnchor constraintEqualToAnchor:info.topAnchor constant:18],
        [self.artworkView.widthAnchor constraintEqualToConstant:92],
        [self.artworkView.heightAnchor constraintEqualToConstant:92],
        [info.bottomAnchor constraintEqualToAnchor:self.artworkView.bottomAnchor constant:18],
        [info.bottomAnchor constraintGreaterThanOrEqualToAnchor:text.bottomAnchor constant:14],
        [text.leadingAnchor constraintEqualToAnchor:self.artworkView.trailingAnchor constant:14],
        [text.trailingAnchor constraintEqualToAnchor:info.trailingAnchor constant:-18],
        [text.centerYAnchor constraintEqualToAnchor:self.artworkView.centerYAnchor],
        [self.titleLabel.topAnchor constraintEqualToAnchor:text.topAnchor],
        [self.titleLabel.leadingAnchor constraintEqualToAnchor:text.leadingAnchor],
        [self.titleLabel.trailingAnchor constraintEqualToAnchor:text.trailingAnchor],
        [self.statusLabel.topAnchor constraintEqualToAnchor:self.titleLabel.bottomAnchor constant:4],
        [self.statusLabel.leadingAnchor constraintEqualToAnchor:text.leadingAnchor],
        [self.statusLabel.trailingAnchor constraintEqualToAnchor:text.trailingAnchor],
        [self.errorLabel.topAnchor constraintEqualToAnchor:self.statusLabel.bottomAnchor constant:4],
        [self.errorLabel.leadingAnchor constraintEqualToAnchor:text.leadingAnchor],
        [self.errorLabel.trailingAnchor constraintEqualToAnchor:text.trailingAnchor],
        [self.errorLabel.bottomAnchor constraintEqualToAnchor:text.bottomAnchor],

        // 占位提示：与列表占同一块区域，整组内容居中
        [self.emptyView.topAnchor constraintEqualToAnchor:self.tableScroll.topAnchor],
        [self.emptyView.bottomAnchor constraintEqualToAnchor:self.tableScroll.bottomAnchor],
        [self.emptyView.leadingAnchor constraintEqualToAnchor:self.tableScroll.leadingAnchor],
        [self.emptyView.trailingAnchor constraintEqualToAnchor:self.tableScroll.trailingAnchor],
        [discIcon.centerXAnchor constraintEqualToAnchor:self.emptyView.centerXAnchor],
        [discIcon.centerYAnchor constraintEqualToAnchor:self.emptyView.centerYAnchor constant:-20],
        [discIcon.widthAnchor constraintEqualToConstant:26],
        [discIcon.heightAnchor constraintEqualToConstant:26],
        [emptyTitle.topAnchor constraintEqualToAnchor:discIcon.bottomAnchor constant:8],
        [emptyTitle.centerXAnchor constraintEqualToAnchor:self.emptyView.centerXAnchor],
        [emptyHint.topAnchor constraintEqualToAnchor:emptyTitle.bottomAnchor constant:4],
        [emptyHint.centerXAnchor constraintEqualToAnchor:self.emptyView.centerXAnchor],

        // 进度条：时间 - 滑块 - 总时长
        [self.seekSlider.leadingAnchor constraintEqualToAnchor:self.currentTimeField.trailingAnchor constant:6],
        [self.seekSlider.trailingAnchor constraintEqualToAnchor:self.durationField.leadingAnchor constant:-6],
        [self.seekSlider.centerYAnchor constraintEqualToAnchor:controls.topAnchor constant:24],
        [self.currentTimeField.leadingAnchor constraintEqualToAnchor:controls.leadingAnchor constant:18],
        [self.currentTimeField.widthAnchor constraintEqualToConstant:40],
        [self.currentTimeField.centerYAnchor constraintEqualToAnchor:self.seekSlider.centerYAnchor],
        [self.durationField.trailingAnchor constraintEqualToAnchor:controls.trailingAnchor constant:-18],
        [self.durationField.widthAnchor constraintEqualToConstant:40],
        [self.durationField.centerYAnchor constraintEqualToAnchor:self.seekSlider.centerYAnchor],

        // 上一首 / 播放 / 下一首
        [self.playButton.centerXAnchor constraintEqualToAnchor:controls.centerXAnchor],
        [self.playButton.centerYAnchor constraintEqualToAnchor:controls.topAnchor constant:62],
        [self.playButton.widthAnchor constraintEqualToConstant:40],
        [self.playButton.heightAnchor constraintEqualToConstant:40],
        [self.previousButton.trailingAnchor constraintEqualToAnchor:self.playButton.leadingAnchor constant:-16],
        [self.previousButton.centerYAnchor constraintEqualToAnchor:self.playButton.centerYAnchor],
        [self.previousButton.widthAnchor constraintEqualToConstant:28],
        [self.previousButton.heightAnchor constraintEqualToConstant:28],
        [self.nextButton.leadingAnchor constraintEqualToAnchor:self.playButton.trailingAnchor constant:16],
        [self.nextButton.centerYAnchor constraintEqualToAnchor:self.playButton.centerYAnchor],
        [self.nextButton.widthAnchor constraintEqualToConstant:28],
        [self.nextButton.heightAnchor constraintEqualToConstant:28],

        // 音量：喇叭 - 滑块 - 喇叭（带声波）
        [self.volumeSlider.centerXAnchor constraintEqualToAnchor:controls.centerXAnchor],
        [self.volumeSlider.widthAnchor constraintEqualToConstant:120],
        [self.volumeSlider.centerYAnchor constraintEqualToAnchor:controls.bottomAnchor constant:-20],
        [self.speakerView.trailingAnchor constraintEqualToAnchor:self.volumeSlider.leadingAnchor constant:-6],
        [self.speakerView.centerYAnchor constraintEqualToAnchor:self.volumeSlider.centerYAnchor],
        [self.speakerView.widthAnchor constraintEqualToConstant:12],
        [self.speakerView.heightAnchor constraintEqualToConstant:12],
        [self.waveView.leadingAnchor constraintEqualToAnchor:self.volumeSlider.trailingAnchor constant:6],
        [self.waveView.centerYAnchor constraintEqualToAnchor:self.volumeSlider.centerYAnchor],
        [self.waveView.widthAnchor constraintEqualToConstant:12],
        [self.waveView.heightAnchor constraintEqualToConstant:12],
    ]];
}

#pragma mark - 窗口

- (void)showWindow:(id)sender {
    if (self.window.isMiniaturized) [self.window deminiaturize:nil];
    [self.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    [self scrollToCurrentTrack];
}

- (void)scrollToCurrentTrack {
    if (self.player.currentIndex != NSNotFound &&
        self.player.currentIndex < (NSInteger)self.player.tracks.count) {
        [self.table scrollRowToVisible:self.player.currentIndex];
    }
}

- (void)setCoverImage:(NSImage *)coverImage {
    _coverImage = coverImage;
    self.artworkView.image = coverImage;
}

// 曲目标题变了（MusicBrainz 匹配、手动改名）之后调用
- (void)reloadTracks {
    if (self.player.isPlaying && self.player.currentTrack.title.length) {
        self.player.statusText = [NSString stringWithFormat:@"正在播放 %@", self.player.currentTrack.title];
    }
    self.rowState = nil;
    [self refresh];
}

#pragma mark - 状态刷新

- (void)playerDidChange:(CDPlayer *)player {
    [self refresh];
}

- (void)refresh {
    CDPlayer *player = self.player;

    // 列表只在「当前曲目 / 播放状态」变化时重绘；进度刷新时不动表格
    NSString *rowState = [NSString stringWithFormat:@"%lu/%ld/%d/%lu", (unsigned long)player.generation,
                           (long)player.currentIndex, player.isPlaying, (unsigned long)player.tracks.count];
    if (![rowState isEqualToString:self.rowState]) {
        self.rowState = rowState;
        [self.table reloadData];
        self.tableHeight.constant = (CGFloat)player.tracks.count * self.table.rowHeight;
        // 窗口还没显示时滚动区域没有尺寸，这时候滚动会留下错位，留到 showWindow 里做
        if (self.window.isVisible) [self scrollToCurrentTrack];
    }
    self.emptyView.hidden = player.tracks.count != 0;

    NSString *title = player.discTitle.length ? player.discTitle : @"音频 CD";
    if (![self.titleLabel.stringValue isEqualToString:title]) self.titleLabel.stringValue = title;
    if (![self.statusLabel.stringValue isEqualToString:player.statusText]) self.statusLabel.stringValue = player.statusText;
    NSString *error = player.errorMessage ?: @"";
    self.errorCollapsed.priority = error.length ? NSLayoutPriorityDefaultLow : NSLayoutPriorityDefaultHigh + 1;
    if (![self.errorLabel.stringValue isEqualToString:error]) self.errorLabel.stringValue = error;

    self.currentTimeField.stringValue = CDPlayerTimeText(player.currentTime);
    self.durationField.stringValue = CDPlayerTimeText(player.duration);
    self.seekSlider.doubleValue = player.duration > 0 ? MIN(1.0, MAX(0.0, player.currentTime / player.duration)) : 0;
    self.seekSlider.enabled = player.duration > 0;

    self.playButton.icon = player.isPlaying ? CDPlayerIconPause : CDPlayerIconPlay;
    self.playButton.enabled = player.canPlay;
    self.previousButton.enabled = player.canPlay;
    self.nextButton.enabled = player.canPlay;
}

#pragma mark - 控制

- (void)togglePlayback:(id)sender {
    [self.player togglePlayback];
}

- (void)previous:(id)sender {
    [self.player previous];
}

- (void)next:(id)sender {
    [self.player next];
}

- (void)seekChanged:(id)sender {
    [self.player seekToFraction:self.seekSlider.doubleValue];
}

- (void)volumeChanged:(id)sender {
    self.player.volume = self.volumeSlider.doubleValue;
}

// 点行首的播放图标直接播放
- (void)playFromRowButton:(id)sender {
    [self.player playTrackAtIndex:[(NSView *)sender tag]];
}

#pragma mark - 表格

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return (NSInteger)self.player.tracks.count;
}

- (BOOL)tableView:(NSTableView *)tableView shouldSelectRow:(NSInteger)row {
    return NO;
}

// 行视图用 CDPlayerRowView，才能给当前曲目铺底色
- (NSTableRowView *)tableView:(NSTableView *)tableView rowViewForRow:(NSInteger)row {
    return [[CDPlayerRowView alloc] init];
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)self.player.tracks.count) return nil;
    CDTrack *track = self.player.tracks[row];
    BOOL isCurrent = row == self.player.currentIndex;
    BOOL playable = track.sourceURL != nil;
    NSString *identifier = tableColumn.identifier;

    NSTableRowView *rowView = [tableView rowViewAtRow:row makeIfNecessary:YES];
    if ([rowView isKindOfClass:[CDPlayerRowView class]]) ((CDPlayerRowView *)rowView).current = isCurrent;

    NSTableCellView *cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, tableColumn.width, tableView.rowHeight)];
    BOOL isNumber = [identifier isEqualToString:@"num"];

    if (isNumber || [identifier isEqualToString:@"duration"]) {
        NSTextField *label = CDPlayerCellLabel(NSMakeRect(0, 9, isNumber ? 38 : 44, 18),
                                               [NSFont monospacedDigitSystemFontOfSize:10 weight:NSFontWeightRegular],
                                               isNumber && isCurrent ? CDPlayerAccentColor() : [NSColor tertiaryLabelColor]);
        label.alignment = NSTextAlignmentRight;
        label.stringValue = isNumber ? [NSString stringWithFormat:@"%02ld", (long)track.number] : track.durationText;
        [cell addSubview:label];
    } else if ([identifier isEqualToString:@"icon"]) {
        CDPlayerIconButton *button = [[CDPlayerIconButton alloc] initWithIcon:CDPlayerIconPlay size:10];
        button.frame = NSMakeRect(9, 11, 14, 14);
        if (isCurrent) button.icon = self.player.isPlaying ? CDPlayerIconSpeakerWave : CDPlayerIconSpeaker;
        button.enabled = playable;
        button.tag = row;
        button.target = self;
        button.action = @selector(playFromRowButton:);
        [cell addSubview:button];
    } else if ([identifier isEqualToString:@"title"]) {
        NSTextField *label = CDPlayerCellLabel(NSMakeRect(0, 7, tableColumn.width, 22),
                                               [NSFont systemFontOfSize:12 weight:isCurrent ? NSFontWeightSemibold : NSFontWeightRegular],
                                               playable ? [NSColor labelColor] : [NSColor secondaryLabelColor]);
        label.stringValue = track.title ?: @"";
        label.autoresizingMask = NSViewWidthSizable;
        [cell addSubview:label];
    }
    return cell;
}

#pragma mark - 快照

- (void)captureSnapshotTo:(NSString *)path {
    NSView *view = self.window.contentView;
    [view layoutSubtreeIfNeeded];
    NSBitmapImageRep *rep = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
    // 内容视图本身不画背景，先铺一层窗口背景色
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:rep]];
    [self.window.backgroundColor setFill];
    NSRectFill(NSMakeRect(0, 0, rep.pixelsWide, rep.pixelsHigh));
    [NSGraphicsContext restoreGraphicsState];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
    NSData *data = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    [data writeToFile:path atomically:YES];
    NSLog(@"snapshot: %@", path);
}

@end
