#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import "CDModels.h"

/// 读取一批 CD-DA 扇区到 buffer，返回 CD_OK 或错误码。测试时可注入模拟数据。
typedef int (^CDSectorReader)(uint32_t lba, int sectors, uint8_t *buffer, int capacity);

/// 直读流式播放引擎：不依赖系统挂载，直接从光驱按扇区读取 PCM，
/// 实时喂给 AVAudioEngine。播放以 1× 消费，读取线程在队列快满时等待。
@interface CDStreamPlayer : NSObject
/// 光驱索引（cd_open 的 index）
@property (nonatomic) NSInteger driveIndex;
@property (nonatomic) float volume;
/// 测试注入点；为空时使用真实光驱
@property (nonatomic, copy) CDSectorReader reader;
@property (nonatomic, readonly) NSTimeInterval position;
@property (nonatomic, readonly) BOOL isPaused;
@property (nonatomic, copy) void (^onFinish)(void);
@property (nonatomic, copy) void (^onError)(NSString *message);

- (BOOL)startTrack:(CDTrack *)track error:(NSError **)error;
- (void)pause;
- (void)resume;
- (void)seekToFraction:(double)fraction track:(CDTrack *)track;
- (void)stop;
@end
