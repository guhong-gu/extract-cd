#import "CDStreamPlayer.h"
#include "cd_drive.h"

@implementation CDStreamPlayer {
    AVAudioEngine *_engine;
    AVAudioPlayerNode *_node;
    AVAudioFormat *_format;
    dispatch_queue_t _queue;
    dispatch_queue_t _readerQueue;
    BOOL _running;
    BOOL _paused;
    uint32_t _lba;
    uint32_t _endLBA;
    NSInteger _totalFrames;
    NSInteger _completedFrames;
    NSInteger _scheduledFrames;
    BOOL _ownsDrive;
    NSUInteger _generation;
    BOOL _finishNotified;
}

- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    _driveIndex = NSNotFound;
    _volume = 0.75;
    _format = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatInt16
                                               sampleRate:44100
                                                 channels:2
                                              interleaved:YES];
    _engine = [[AVAudioEngine alloc] init];
    _node = [[AVAudioPlayerNode alloc] init];
    [_engine attachNode:_node];
    [_engine connect:_node to:_engine.mainMixerNode format:_format];
    _engine.mainMixerNode.outputVolume = _volume;
    [_engine prepare];
    _queue = dispatch_queue_create("com.guhong.cdripper.stream", DISPATCH_QUEUE_SERIAL);
    _readerQueue = dispatch_queue_create("com.guhong.cdripper.stream.reader", DISPATCH_QUEUE_SERIAL);
    return self;
}

- (void)setVolume:(float)volume {
    _volume = volume;
    _engine.mainMixerNode.outputVolume = volume;
}

- (NSTimeInterval)position {
    __block NSInteger frames = 0;
    dispatch_sync(_queue, ^{ frames = self->_completedFrames; });
    return (NSTimeInterval)frames / 44100.0;
}

- (BOOL)isPaused {
    __block BOOL paused = NO;
    dispatch_sync(_queue, ^{ paused = self->_paused; });
    return paused;
}

- (BOOL)startTrack:(CDTrack *)track error:(NSError **)outError {
    [self stop];

    if (!self.reader) {
        if (self.driveIndex == NSNotFound) {
            if (outError) *outError = [NSError errorWithDomain:@"CDStream" code:1
                                       userInfo:@{NSLocalizedDescriptionKey: @"没有检测到光驱"}];
            return NO;
        }
        if (cd_open((int)self.driveIndex) != CD_OK) {
            if (outError) *outError = [NSError errorWithDomain:@"CDStream" code:2
                                       userInfo:@{NSLocalizedDescriptionKey:
                                           [NSString stringWithFormat:@"打开光驱失败：%s", cd_last_error()]}];
            return NO;
        }
        _ownsDrive = YES;
        cd_set_speed(176); // 1× 足够实时播放，也最安静
        __weak typeof(self) weakSelf = self;
        self.reader = ^int(uint32_t lba, int sectors, uint8_t *buffer, int capacity) {
            (void)weakSelf;
            int bad = 0, c2 = 0;
            return cd_read_audio(lba, sectors, buffer, capacity, &bad, &c2, NULL);
        };
    }

    dispatch_sync(_queue, ^{
        self->_lba = (uint32_t)track.startLBA;
        self->_endLBA = (uint32_t)(track.startLBA + track.frames);
        self->_totalFrames = (NSInteger)track.frames * 588;
        self->_completedFrames = 0;
        self->_scheduledFrames = 0;
        self->_paused = NO;
        self->_running = YES;
        self->_generation += 1;
        self->_finishNotified = NO;
    });
    __block NSUInteger myGeneration = 0;
    dispatch_sync(_queue, ^{ myGeneration = self->_generation; });

    NSError *engineError = nil;
    if (![_engine startAndReturnError:&engineError]) {
        dispatch_sync(_queue, ^{ self->_running = NO; });
        if (outError) *outError = engineError;
        return NO;
    }
    [_node play];

    __weak typeof(self) weakSelf = self;
    dispatch_async(_readerQueue, ^{ [weakSelf readerLoop:myGeneration]; });
    return YES;
}

- (void)readerLoop:(NSUInteger)myGeneration {
    while (YES) {
        __block BOOL running = NO, paused = NO, alive = NO;
        __block uint32_t lba = 0;
        __block int sectors = 0;
        dispatch_sync(_queue, ^{
            alive = self->_running && self->_generation == myGeneration;
            running = alive;
            paused = self->_paused;
            NSInteger queued = self->_scheduledFrames - self->_completedFrames;
            if (running && !paused && queued < 53000) {
                sectors = (int)MIN(15, (NSInteger)(self->_endLBA - self->_lba));
                lba = self->_lba;
            }
        });
        if (!running) break;
        if (paused || sectors <= 0) {
            if (!paused && sectors <= 0) {
                // 读完：标记结束，等缓冲播完
                dispatch_sync(_queue, ^{ self->_running = NO; });
                [self finishWhenDrained];
                break;
            }
            usleep(20000);
            continue;
        }

        int capacity = sectors * CD_SECTOR_RAW;
        uint8_t *buffer = malloc((size_t)capacity);
        int status = self.reader ? self.reader(lba, sectors, buffer, capacity) : CD_ERR_READ;
        if (status == CD_OK) {
            [self schedulePCM:buffer frames:sectors * 588];
            dispatch_sync(_queue, ^{ self->_lba += (uint32_t)sectors; });
        } else {
            // 读错重试 3 次（每次读少一点），仍失败则报错停止
            BOOL ok = NO;
            for (int retry = 0; retry < 3 && !ok; retry++) {
                usleep(80000);
                int small = MAX(1, sectors / 4);
                status = self.reader(lba, small, buffer, capacity);
                if (status == CD_OK) {
                    [self schedulePCM:buffer frames:small * 588];
                    dispatch_sync(_queue, ^{ self->_lba += (uint32_t)small; });
                    ok = YES;
                }
            }
            if (!ok) {
                dispatch_sync(_queue, ^{ self->_running = NO; });
                NSString *message = [NSString stringWithFormat:@"读取扇区 %u 失败", lba];
                void (^onError)(NSString *) = self.onError;
                if (onError) dispatch_async(dispatch_get_main_queue(), ^{ onError(message); });
            }
        }
        free(buffer);
        __block BOOL stillRunning = NO;
        dispatch_sync(_queue, ^{ stillRunning = self->_running && self->_generation == myGeneration; });
        if (!stillRunning) break;
    }
}

- (void)schedulePCM:(uint8_t *)pcm frames:(NSInteger)frames {
    if (frames <= 0) return;
    AVAudioPCMBuffer *buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:_format
                                                             frameCapacity:(AVAudioFrameCount)frames];
    buffer.frameLength = (AVAudioFrameCount)frames;
    AudioBufferList *list = buffer.mutableAudioBufferList;
    memcpy(list->mBuffers[0].mData, pcm, (size_t)frames * 4);
    dispatch_sync(_queue, ^{ self->_scheduledFrames += frames; });
    __weak typeof(self) weakSelf = self;
    [_node scheduleBuffer:buffer completionHandler:^{
        __strong typeof(self) self = weakSelf;
        if (!self) return;
        __block BOOL done = NO;
        dispatch_sync(self->_queue, ^{
            self->_completedFrames += frames;
            done = !self->_running && self->_totalFrames > 0 && self->_completedFrames >= self->_totalFrames;
        });
        if (done) [self notifyFinishedOnce];
    }];
}

- (void)notifyFinishedOnce {
    __block BOOL shouldNotify = NO;
    dispatch_sync(_queue, ^{
        if (!self->_finishNotified) {
            self->_finishNotified = YES;
            shouldNotify = YES;
        }
    });
    if (shouldNotify) {
        void (^onFinish)(void) = self.onFinish;
        if (onFinish) dispatch_async(dispatch_get_main_queue(), ^{ onFinish(); });
    }
}

- (void)finishWhenDrained {
    __block BOOL done = NO;
    dispatch_sync(_queue, ^{
        done = self->_totalFrames > 0 && self->_completedFrames >= self->_totalFrames;
    });
    if (done) {
        [self notifyFinishedOnce];
    } else {
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ [weakSelf finishWhenDrained]; });
    }
}

- (void)pause {
    dispatch_sync(_queue, ^{ self->_paused = YES; });
    [_node pause];
}

- (void)resume {
    dispatch_sync(_queue, ^{ self->_paused = NO; });
    if (_engine.isRunning) [_node play];
}

- (void)seekToFraction:(double)fraction track:(CDTrack *)track {
    double clamped = MIN(1.0, MAX(0.0, fraction));
    __block BOOL paused = NO;
    dispatch_sync(_queue, ^{
        NSInteger offset = (NSInteger)((double)track.frames * clamped);
        self->_lba = (uint32_t)(track.startLBA + offset);
        self->_completedFrames = offset * 588;
        self->_scheduledFrames = self->_completedFrames;
        paused = self->_paused;
    });
    [_node stop];
    if (!paused) [_node play];
}

- (void)stop {
    dispatch_sync(_queue, ^{ self->_running = NO; });
    [_node stop];
    if (_engine.isRunning) [_engine stop];
    if (_ownsDrive) {
        cd_close();
        _ownsDrive = NO;
        self.reader = nil;
    }
    dispatch_sync(_queue, ^{
        self->_lba = 0;
        self->_endLBA = 0;
        self->_totalFrames = 0;
        self->_completedFrames = 0;
        self->_scheduledFrames = 0;
        self->_paused = NO;
    });
}

@end
