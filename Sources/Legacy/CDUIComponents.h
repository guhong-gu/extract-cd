#import <Cocoa/Cocoa.h>

NSColor *CDAccentColor(void);

/// 简单的闭包动作目标（放在 NSMenuItem.representedObject 中自动保留生命周期）
@interface CDBlockAction : NSObject
@property (nonatomic, copy) void (^handler)(void);
- (void)perform;
+ (NSMenuItem *)itemWithTitle:(NSString *)title action:(void (^)(void))handler;
@end

/// 与 Apple Silicon 版 RedCheckboxStyle 一致的红色圆角复选框（支持 macOS 10.11）
@interface CDRedCheckbox : NSButton
@end

/// 圆角进度条（替代系统 NSProgressIndicator，保持 Apple 红）
@interface CDProgressBarView : NSView
@property (nonatomic) double value; // 0...1
@end

/// 轻量圆角工具按钮：默认浅灰填充、悬停加深，无传统 bevel 边框
@interface CDToolButton : NSButton
@end

/// 圆角卡片背景（用于日志面板等）
@interface CDCardView : NSView
@end

/// 曲目行背景：悬停浅灰、选中/当前播放红色淡底
@interface CDTrackRowView : NSTableRowView
@property (nonatomic) BOOL accentRow;
@property (nonatomic) double progress;
@end
