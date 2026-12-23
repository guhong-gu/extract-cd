#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import "CDModels.h"
#import "CDStreamPlayer.h"

@class CDPlayer;
extern NSNotificationName const CDPlayerDidChangeNotification;

@protocol CDPlayerDelegate <NSObject>
- (void)playerDidChange:(CDPlayer *)player;
@end

/// 独立的 CD 播放模块。
/// 优先播放 macOS 挂载的 cddafs 音轨（AIFF）；光盘没有挂载时，
/// 直接从光驱按扇区流式读取播放，与抓轨流程解耦。
@interface CDPlayer : NSObject <AVAudioPlayerDelegate>
@property (nonatomic, weak) id<CDPlayerDelegate> delegate;
@property (nonatomic, strong) NSArray<CDTrack *> *tracks;
@property (nonatomic, copy) NSString *discTitle;
/// 每次换盘/重新载入递增，供窗口判断曲目列表是否需要整体刷新
@property (nonatomic) NSUInteger generation;
// 没有选中曲目时为 NSNotFound
@property (nonatomic) NSInteger currentIndex;
@property (nonatomic) BOOL isPlaying;
@property (nonatomic) BOOL isPaused;
@property (nonatomic) NSTimeInterval currentTime;
@property (nonatomic) NSTimeInterval duration;
@property (nonatomic, copy) NSString *statusText;
@property (nonatomic, copy) NSString *errorMessage;
@property (nonatomic) double volume;
/// 直读播放使用的光驱索引；NSNotFound 表示不可用
@property (nonatomic) NSInteger driveIndex;
/// 测试注入：自定义扇区读取；为空时使用真实光驱
@property (nonatomic, copy) CDSectorReader streamReader;
@property (nonatomic, readonly) BOOL canPlay;
@property (nonatomic, readonly, strong) CDTrack *currentTrack;

- (void)loadDisc:(CDDisc *)disc;
- (BOOL)playTrackAtIndex:(NSInteger)index;
- (void)togglePlayback;
- (void)pause;
- (void)resume;
- (void)stop;
- (void)next;
- (void)previous;
- (void)seekToFraction:(double)fraction;
@end
