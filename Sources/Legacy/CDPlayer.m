#import "CDPlayer.h"
#import "CDStreamPlayer.h"

NSNotificationName const CDPlayerDidChangeNotification = @"CDPlayerDidChangeNotification";

static NSString * const CDPlayerVolumeKey = @"legacyPlayerVolume";

@implementation CDPlayer {
    AVAudioPlayer *_audioPlayer;
    NSTimer *_timer;
    CDStreamPlayer *_stream;
    BOOL _streaming;
}

- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    _tracks = @[];
    _currentIndex = NSNotFound;
    _driveIndex = NSNotFound;
    _stream = [[CDStreamPlayer alloc] init];
    _statusText = @"未载入光盘";
    _volume = 0.75;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if ([defaults objectForKey:CDPlayerVolumeKey] != nil) {
        _volume = MIN(1.0, MAX(0.0, [defaults doubleForKey:CDPlayerVolumeKey]));
    }
    return self;
}

- (void)setDriveIndex:(NSInteger)driveIndex {
    _driveIndex = driveIndex;
    _stream.driveIndex = driveIndex;
}

- (void)setStreamReader:(CDSectorReader)streamReader {
    _streamReader = [streamReader copy];
    _stream.reader = _streamReader;
}

- (void)setVolume:(double)volume {
    _volume = MIN(1.0, MAX(0.0, volume));
    _audioPlayer.volume = (float)_volume;
    _stream.volume = (float)_volume;
    [[NSUserDefaults standardUserDefaults] setDouble:_volume forKey:CDPlayerVolumeKey];
}

#pragma mark - 载入与播放

- (BOOL)canPlay {
    for (CDTrack *track in self.tracks) {
        if (track.sourceURL) return YES;
    }
    return self.driveIndex != NSNotFound && self.tracks.count > 0;
}

- (CDTrack *)currentTrack {
    if (self.currentIndex == NSNotFound || self.currentIndex >= (NSInteger)self.tracks.count) return nil;
    return self.tracks[self.currentIndex];
}

- (void)loadDisc:(CDDisc *)disc {
    [self stopCurrent];
    self.generation += 1;
    NSMutableArray *tracks = [NSMutableArray array];
    for (CDTrack *track in disc.tracks) {
        if (track.isAudio) [tracks addObject:track];
    }
    self.tracks = tracks;
    self.discTitle = disc.name ?: @"";
    self.currentIndex = NSNotFound;
    self.currentTime = 0;
    self.duration = 0;
    self.errorMessage = nil;
    self.isPlaying = NO;
    self.isPaused = NO;
    if (self.tracks.count == 0) {
        self.statusText = @"没有可播放的音轨";
    } else if (self.canPlay) {
        BOOL mounted = NO;
        for (CDTrack *track in self.tracks) { if (track.sourceURL) { mounted = YES; break; } }
        self.statusText = [NSString stringWithFormat:@"%lu 首音轨 · %@",
                           (unsigned long)self.tracks.count,
                           mounted ? @"可直接播放" : @"直读播放"];
    } else {
        self.statusText = @"需要系统挂载音频 CD 或检测到光驱才能播放";
    }
    [self notify];
}

- (BOOL)playTrackAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.tracks.count) return NO;
    CDTrack *track = self.tracks[index];
    if (!track.sourceURL || ![NSFileManager.defaultManager fileExistsAtPath:track.sourceURL.path]) {
        return [self playStreamAtIndex:index];
    }

    [self stopCurrent];
    NSError *error = nil;
    AVAudioPlayer *audio = [[AVAudioPlayer alloc] initWithContentsOfURL:track.sourceURL error:&error];
    if (audio) {
        audio.delegate = self;
        audio.volume = (float)self.volume;
        [audio prepareToPlay];
    }
    if (!audio || ![audio play]) {
        // 上一首已经停掉，这里把状态收干净，避免界面停留在「正在播放」
        self.currentIndex = NSNotFound;
        self.currentTime = 0;
        self.duration = 0;
        self.isPlaying = NO;
        self.isPaused = NO;
        self.errorMessage = [NSString stringWithFormat:@"播放失败：%@",
                             error.localizedDescription ?: @"无法开始播放"];
        self.statusText = @"播放失败";
        [self notify];
        return NO;
    }

    _audioPlayer = audio;
    _streaming = NO;
    self.currentIndex = index;
    self.duration = audio.duration;
    self.currentTime = 0;
    self.isPlaying = YES;
    self.isPaused = NO;
    self.errorMessage = nil;
    self.statusText = [NSString stringWithFormat:@"正在播放 %@", track.title ?: @""];
    [self startTimer];
    [self notify];
    return YES;
}

- (BOOL)playStreamAtIndex:(NSInteger)index {
    if (self.driveIndex == NSNotFound && !self.streamReader) {
        self.statusText = @"该音轨需要光驱直读，但没有检测到光驱";
        [self notify];
        return NO;
    }
    [self stopCurrent];
    CDTrack *track = self.tracks[index];
    _stream.volume = (float)self.volume;
    __weak typeof(self) weakSelf = self;
    _stream.onFinish = ^{ [weakSelf next]; };
    _stream.onError = ^(NSString *message) {
        weakSelf.errorMessage = message;
        weakSelf.statusText = @"直读播放失败";
        [weakSelf notify];
    };
    NSError *error = nil;
    if (![_stream startTrack:track error:&error]) {
        self.errorMessage = [NSString stringWithFormat:@"直读播放失败：%@",
                             error.localizedDescription ?: @"无法开始播放"];
        self.statusText = @"播放失败";
        [self notify];
        return NO;
    }
    _streaming = YES;
    self.currentIndex = index;
    self.duration = (NSTimeInterval)track.frames / 75.0;
    self.currentTime = 0;
    self.isPlaying = YES;
    self.isPaused = NO;
    self.errorMessage = nil;
    self.statusText = [NSString stringWithFormat:@"正在播放 %@（直读）", track.title ?: @""];
    [self startTimer];
    [self notify];
    return YES;
}

- (void)togglePlayback {
    if (self.isPlaying) {
        [self pause];
    } else if (_audioPlayer) {
        [self resume];
    } else {
        // 还没播过：从第一首可播放的音轨开始
        NSInteger index = [self playableIndexAfter:NSNotFound direction:1 wrap:NO];
        if (index != NSNotFound) [self playTrackAtIndex:index];
    }
}

- (void)pause {
    if (_streaming) {
        [_stream pause];
    } else if (_audioPlayer) {
        [_audioPlayer pause];
    } else {
        return;
    }
    self.isPlaying = NO;
    self.isPaused = YES;
    self.statusText = @"已暂停";
    [self notify];
}

- (void)resume {
    if (_streaming) {
        [_stream resume];
        self.isPlaying = YES;
        self.isPaused = NO;
        self.statusText = [NSString stringWithFormat:@"正在播放 %@（直读）", self.currentTrack.title ?: @""];
        [self notify];
        return;
    }
    if (!_audioPlayer) {
        if (self.currentIndex != NSNotFound) [self playTrackAtIndex:self.currentIndex];
        return;
    }
    if (![_audioPlayer play]) {
        // 光盘被取出或文件不可读时，恢复播放会失败
        [self stopCurrent];
        self.currentIndex = NSNotFound;
        self.currentTime = 0;
        self.duration = 0;
        self.isPlaying = NO;
        self.isPaused = NO;
        self.errorMessage = @"播放失败：无法继续播放，请确认光盘仍在光驱中";
        self.statusText = @"播放失败";
        [self notify];
        return;
    }
    self.isPlaying = YES;
    self.isPaused = NO;
    self.statusText = [NSString stringWithFormat:@"正在播放 %@", self.currentTrack.title ?: @""];
    [self notify];
}

- (void)stop {
    [self stopCurrent];
    self.currentIndex = NSNotFound;
    self.isPlaying = NO;
    self.isPaused = NO;
    self.currentTime = 0;
    self.duration = 0;
    self.statusText = self.tracks.count ? @"已停止" : @"没有可播放的音轨";
    [self notify];
}

// 从 fromIndex（NSNotFound 表示「还没有」）出发，按 direction 找下一首有挂载文件的音轨；到末尾会绕回
- (NSInteger)playableIndexAfter:(NSInteger)fromIndex direction:(NSInteger)direction wrap:(BOOL)wrap {
    NSInteger count = (NSInteger)self.tracks.count;
    if (count == 0) return NSNotFound;
    NSInteger start = fromIndex == NSNotFound ? (direction > 0 ? -1 : count) : fromIndex;
    for (NSInteger offset = 1; offset <= count; offset++) {
        NSInteger index = start + direction * offset;
        if (index < 0 || index >= count) {
            if (!wrap) break;
            index = ((index % count) + count) % count;
        }
        if (self.tracks[index].sourceURL) return index;
    }
    return NSNotFound;
}

- (void)next {
    NSInteger index = [self playableIndexAfter:self.currentIndex direction:1 wrap:NO];
    if (index != NSNotFound) {
        [self playTrackAtIndex:index];
    } else {
        [self stop];
    }
}

- (void)previous {
    // 播放超过 3 秒时回到本曲开头
    if (self.currentTime > 3 && self.currentIndex != NSNotFound) {
        [self playTrackAtIndex:self.currentIndex];
        return;
    }
    NSInteger index = [self playableIndexAfter:self.currentIndex direction:-1 wrap:NO];
    if (index != NSNotFound) [self playTrackAtIndex:index];
}

- (void)seekToFraction:(double)fraction {
    if (_streaming) {
        CDTrack *track = self.currentTrack;
        if (!track) return;
        [_stream seekToFraction:fraction track:track];
        self.currentTime = MIN(1.0, MAX(0.0, fraction)) * self.duration;
        [self notify];
        return;
    }
    if (!_audioPlayer || self.duration <= 0) return;
    NSTimeInterval target = MIN(1.0, MAX(0.0, fraction)) * self.duration;
    _audioPlayer.currentTime = target;
    self.currentTime = target;
    [self notify];
}

#pragma mark - 内部

- (void)stopCurrent {
    [_timer invalidate];
    _timer = nil;
    [_audioPlayer stop];
    _audioPlayer = nil;
    [_stream stop];
    _streaming = NO;
}

- (void)startTimer {
    [_timer invalidate];
    __weak typeof(self) weakSelf = self;
    _timer = [NSTimer timerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *timer) {
        [weakSelf tick];
    }];
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
}

- (void)tick {
    if (_streaming) {
        _currentTime = _stream.position;
        [self notify];
        return;
    }
    if (!_audioPlayer) return;
    _currentTime = _audioPlayer.currentTime;
    _duration = _audioPlayer.duration;
    [self notify];
}

- (void)notify {
    [self.delegate playerDidChange:self];
    [[NSNotificationCenter defaultCenter] postNotificationName:CDPlayerDidChangeNotification object:self];
}

#pragma mark - AVAudioPlayerDelegate

- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer *)player successfully:(BOOL)flag {
    if (player != _audioPlayer) return;
    if (!flag) {
        [self stop];
        return;
    }
    [self next];
}

- (void)audioPlayerDecodeErrorDidOccur:(AVAudioPlayer *)player error:(NSError *)error {
    if (player != _audioPlayer) return;
    [self stopCurrent];
    self.currentIndex = NSNotFound;
    self.currentTime = 0;
    self.duration = 0;
    self.isPlaying = NO;
    self.isPaused = NO;
    self.errorMessage = [NSString stringWithFormat:@"播放失败：%@", error.localizedDescription ?: @"解码错误"];
    self.statusText = @"播放失败";
    [self notify];
}

@end
