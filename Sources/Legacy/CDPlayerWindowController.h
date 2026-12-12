#import <Cocoa/Cocoa.h>
#import "CDPlayer.h"

/// 「CD 播放」独立窗口：曲目列表、传输控制、音量。
/// 窗口只是 CDPlayer 的一个视图，关闭窗口不会停止播放。
@interface CDPlayerWindowController : NSWindowController
@property (nonatomic, strong) CDPlayer *player;
@property (nonatomic, strong) NSImage *coverImage;

- (instancetype)initWithPlayer:(CDPlayer *)player;
- (void)reloadTracks;
- (void)captureSnapshotTo:(NSString *)path;
@end
