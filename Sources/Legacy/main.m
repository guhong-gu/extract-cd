#import <Cocoa/Cocoa.h>
#import "CDAppDelegate.h"
#import "CDMainController.h"
#import "CDPlayerWindowController.h"
#import "CDScanner.h"
#import "CDRipper.h"
#import "CDUpdateManager.h"
#import "CDMusicBrainz.h"
#include "cd_drive.h"

static NSMutableDictionary *CDParseArguments(NSArray<NSString *> *arguments) {
    NSMutableDictionary *options = [NSMutableDictionary dictionary];
    for (NSUInteger i = 1; i < arguments.count; i++) {
        NSString *arg = arguments[i];
        if ([arg isEqualToString:@"--demo"]) {
            options[@"demo"] = @YES;
        } else if ([arg isEqualToString:@"--probe"]) {
            options[@"probe"] = @YES;
        } else if ([arg isEqualToString:@"--snapshot"] && i + 1 < arguments.count) {
            options[@"snapshot"] = arguments[++i];
        } else if ([arg isEqualToString:@"--snapshot-player"] && i + 1 < arguments.count) {
            options[@"snapshotPlayer"] = arguments[++i];
        } else if ([arg isEqualToString:@"--selftest"] && i + 1 < arguments.count) {
            options[@"selftest"] = arguments[++i];
        } else if ([arg isEqualToString:@"--selftest-player"] && i + 1 < arguments.count) {
            options[@"selftestPlayer"] = arguments[++i];
        } else if ([arg isEqualToString:@"--format"] && i + 1 < arguments.count) {
            options[@"format"] = arguments[++i];
        } else if ([arg isEqualToString:@"--install-update"]) {
            options[@"installUpdate"] = @YES;
        } else if ([arg isEqualToString:@"--selftest-update"]) {
            options[@"selftestUpdate"] = @YES;
        } else if ([arg isEqualToString:@"--check-update"]) {
            options[@"checkUpdate"] = @YES;
        } else if ([arg isEqualToString:@"--check-update-json"] && i + 1 < arguments.count) {
            options[@"checkUpdateJSON"] = arguments[++i];
            options[@"checkUpdate"] = @YES;
        } else if ([arg isEqualToString:@"--current-version"] && i + 1 < arguments.count) {
            options[@"currentVersion"] = arguments[++i];
        } else if ([arg isEqualToString:@"--version-test"]) {
            options[@"versionTest"] = @YES;
        } else if ([arg isEqualToString:@"--mb-test"]) {
            options[@"mbTest"] = @YES;
        } else if ([arg isEqualToString:@"--appearance"] && i + 1 < arguments.count) {
            options[@"appearance"] = arguments[++i];
        }
    }
    return options;
}

static CDRipFormat CDParseFormat(NSString *name) {
    NSString *text = name.lowercaseString;
    if ([text isEqualToString:@"alac"]) return CDRipFormatALAC;
    if ([text isEqualToString:@"aiff"]) return CDRipFormatAIFF;
    if ([text isEqualToString:@"wav"]) return CDRipFormatWAV;
    if ([text isEqualToString:@"aac"]) return CDRipFormatAAC;
    return CDRipFormatFLAC;
}

static void CDRunLoopUntil(BOOL (^condition)(void), NSTimeInterval timeout) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while (!condition() && [deadline timeIntervalSinceNow] > 0) {
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode
                                 beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
    }
}

@interface CDSelfTestDelegate : NSObject <CDRipDelegate>
@property (nonatomic) BOOL finished;
@property (nonatomic) BOOL success;
@property (nonatomic, strong) NSString *message;
@property (nonatomic, strong) NSArray *artifacts;
@end

@implementation CDSelfTestDelegate

- (void)ripperLog:(NSString *)text level:(CDRipLogLevel)level {
    NSLog(@"[%ld] %@", (long)level, text);
}

- (void)ripperTrack:(NSInteger)number progress:(double)progress {}
- (void)ripperTrack:(NSInteger)number state:(CDTrackState)state note:(NSString *)note {}
- (void)ripperOverall:(double)progress {}
- (void)ripperStatus:(NSString *)status {}

- (void)ripperFinished:(BOOL)success message:(NSString *)message artifacts:(NSArray<CDRipArtifact *> *)artifacts {
    self.finished = YES;
    self.success = success;
    self.message = message;
    self.artifacts = artifacts;
}

@end

static int CDRunProbe(void) {
    NSArray<CDDrive *> *drives = [CDScanner drives];
    printf("drives: %lu\n", (unsigned long)drives.count);
    for (CDDrive *drive in drives) {
        printf("  [%ld] %s bsd=%s media=%d\n", (long)drive.index,
               drive.displayName.UTF8String, drive.bsd.UTF8String, drive.hasMedia ? 1 : 0);
    }
    NSArray<CDAudioMount *> *mounts = [CDScanner audioMounts];
    printf("mounts: %lu\n", (unsigned long)mounts.count);
    for (CDAudioMount *mount in mounts) {
        printf("  %s device=%s\n", mount.mountPath.UTF8String, mount.device.UTF8String);
    }
    CDDisc *disc = nil;
    if (mounts.count) disc = [CDScanner discFromMount:mounts[0]];
    if (!disc) {
        for (CDDrive *drive in drives) {
            if (drive.hasMedia) { disc = [CDScanner directDiscForDrive:drive]; break; }
        }
    }
    if (disc) {
        printf("disc: %s tracks=%lu duration=%s source=%ld\n",
               disc.name.UTF8String, (unsigned long)disc.tracks.count,
               disc.totalDurationText.UTF8String, (long)disc.source);
    } else {
        printf("disc: none\n");
    }
    return 0;
}

static int CDRunSelfTest(NSString *directory, NSString *formatName) {
    CDDisc *disc = [CDDemoData disc];
    CDRipRequest *request = [[CDRipRequest alloc] init];
    request.disc = disc;
    request.tracks = disc.tracks;
    request.album = @"Self Test Album";
    request.artist = @"CD Ripper";
    request.outputDirectory = [NSURL fileURLWithPath:directory isDirectory:YES];
    request.format = CDParseFormat(formatName ?: @"flac");
    request.speedMultiple = 4;
    request.engine = CDRipEngineAuto;
    request.driveName = @"自检";
    request.makeCue = YES;
    request.makeLog = YES;
    request.isDemo = YES;

    CDSelfTestDelegate *delegate = [[CDSelfTestDelegate alloc] init];
    CDRipper *ripper = [[CDRipper alloc] init];
    [ripper startWithRequest:request delegate:delegate];

    CDRunLoopUntil(^BOOL { return delegate.finished; }, 240);
    if (!delegate.finished) {
        printf("SELFTEST FAILED: timeout\n");
        return 1;
    }
    if (!delegate.success) {
        printf("SELFTEST FAILED: %s\n", delegate.message.UTF8String);
        return 1;
    }
    printf("SELFTEST OK tracks=%lu engine=demo format=%s\n",
           (unsigned long)delegate.artifacts.count,
           [CDRipper formatTitle:request.format].UTF8String);
    for (CDRipArtifact *artifact in delegate.artifacts) {
        printf("  %s  %lld bytes  sha1=%s\n",
               artifact.url.lastPathComponent.UTF8String,
               artifact.bytes,
               artifact.sha1.UTF8String);
    }
    NSArray *contents = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:directory error:NULL];
    printf("OUTPUT: %s\n", [[contents componentsJoinedByString:@", "] UTF8String]);
    return 0;
}

static int CDRunMBTest(void) {
    NSArray *offsets = @[@182, @14957, @33825, @47195, @63957, @77557,
                         @93757, @111007, @128232, @145792, @161587];
    NSMutableArray *tracks = [NSMutableArray array];
    for (NSUInteger i = 0; i < offsets.count; i++) {
        CDTrack *track = [[CDTrack alloc] init];
        track.number = (NSInteger)i + 1;
        track.title = @"Track";
        track.startLBA = [offsets[i] integerValue] - 150;
        track.frames = 1000;
        track.isAudio = YES;
        [tracks addObject:track];
    }
    CDDisc *disc = [[CDDisc alloc] init];
    disc.tracks = tracks;
    disc.source = CDDiscSourceDirect;
    disc.leadoutLBA = 180000;

    NSString *identifier = [CDMusicBrainz discIDForDisc:disc];
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
                               @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-"];
    BOOL valid = identifier.length == 28;
    for (NSInteger i = 0; valid && i < (NSInteger)identifier.length; i++) {
        unichar c = [identifier characterAtIndex:i];
        if (![allowed characterIsMember:c]) valid = NO;
    }
    printf("discid: %s (length %lu)\n", identifier.UTF8String, (unsigned long)identifier.length);
    printf(valid ? "MB TEST OK\n" : "MB TEST FAILED\n");
    return valid ? 0 : 1;
}

static int CDRunVersionTest(void) {
    NSArray *cases = @[@[@"1.2.0", @"1.1.0", @YES], @[@"1.1.0", @"1.2.0", @NO],
                       @[@"1.10.0", @"1.9.9", @YES], @[@"1.2", @"1.2.0", @NO],
                       @[@"v1.2.0", @"1.1.9", @YES]];
    NSInteger failed = 0;
    for (NSArray *item in cases) {
        BOOL result = [CDUpdateManager isNewer:[CDUpdateManager normalizeVersion:item[0]]
                                          than:[CDUpdateManager normalizeVersion:item[1]]];
        if (result != [item[2] boolValue]) {
            printf("VERSION TEST FAILED: %s vs %s\n", [item[0] UTF8String], [item[1] UTF8String]);
            failed++;
        }
    }
    printf(failed == 0 ? "VERSION TEST OK\n" : "VERSION TEST FAILED\n");
    return failed == 0 ? 0 : 1;
}


@interface CDTestUpdateDelegate : NSObject <CDUpdateDelegate>
@property (nonatomic) BOOL startedInstalling;
@property (nonatomic) BOOL finished;
@property (nonatomic, copy) NSString *lastStatus;
@end
@implementation CDTestUpdateDelegate
- (void)updateInstalling:(BOOL)installing {
    if (installing) self.startedInstalling = YES;
    else if (self.startedInstalling) self.finished = YES;
}
- (void)updateStatusChanged:(NSString *)status {
    self.lastStatus = status;
}
@end

static int CDRunInstallUpdate(NSString *currentVersion) {
    [NSApplication sharedApplication];
    CDUpdateManager *manager = [[CDUpdateManager alloc] init];
    if (currentVersion.length) manager.versionOverride = currentVersion;
    CDTestUpdateDelegate *watch = [[CDTestUpdateDelegate alloc] init];
    manager.delegate = watch;

    [manager checkManual:YES];
    CDRunLoopUntil(^BOOL { return !manager.isChecking; }, 60);
    if (!manager.availableVersion) {
        printf("install failed: 没有可用的新版本 (%s)\n", manager.status.UTF8String);
        return 1;
    }
    printf("found update: %s asset=%s\n", manager.availableVersion.UTF8String, manager.availableAssetName.UTF8String);
    fflush(stdout);

    NSString *expectedVersion = [manager.availableVersion copy];
    NSString *targetBundle = [[NSBundle mainBundle] bundlePath];
    [manager installUpdate];
    watch.startedInstalling = NO; // installUpdate 同步置 installing=YES 并通过 delegate 回调，若未回调则手动标记
    NSRunLoop *loop = [NSRunLoop mainRunLoop];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:300];
    while ([[NSDate date] compare:deadline] == NSOrderedAscending) {
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[targetBundle stringByAppendingPathComponent:@"Contents/Info.plist"]];
        NSString *onDisk = info[@"CFBundleShortVersionString"];
        if ([onDisk isEqualToString:expectedVersion]) {
            // 等替换脚本收尾清理完成
            [loop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:2.0]];
            printf("INSTALL UPDATE OK %s\n", onDisk.UTF8String);
            fflush(stdout);
            return 0;
        }
        // 失败信号：status 变成错误文案
        NSString *st = manager.status ?: @"";
        if ([st hasPrefix:@"解压"] || [st hasPrefix:@"挂载"] || [st hasPrefix:@"下载失败"] ||
            [st hasPrefix:@"安装包"] || [st hasPrefix:@"保存安装包"] || [st hasPrefix:@"没有写入权限"]) {
            printf("install failed: %s\n", st.UTF8String);
            fflush(stdout);
            return 1;
        }
        [loop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];
    }
    printf("install timed out: %s\n", manager.status.UTF8String);
    fflush(stdout);
    return 1;
}

static int CDRunCheckUpdate(NSDictionary *options) {
    CDUpdateManager *manager = [[CDUpdateManager alloc] init];
    if (options[@"currentVersion"]) manager.versionOverride = options[@"currentVersion"];
    if (options[@"checkUpdateJSON"]) {
        [manager checkFromJSONPath:options[@"checkUpdateJSON"]];
    } else {
        [manager checkManual:YES];
    }
    CDRunLoopUntil(^BOOL { return !manager.isChecking; }, 40);
    printf("status: %s\n", manager.status.UTF8String);
    if (manager.availableVersion) {
        printf("available: %s asset=%s url=%s\n",
               manager.availableVersion.UTF8String,
               manager.availableAssetName.UTF8String,
               manager.availableDownloadURL.absoluteString.UTF8String);
    } else {
        printf("available: none\n");
    }
    return [manager.status hasPrefix:@"检查更新失败"] ? 1 : 0;
}

#pragma mark - CD 播放模块自检 / 快照

// 生成一段测试音（16 bit 立体声 44.1 kHz）并转成 AIFF——cddafs 暴露给系统的就是 AIFF；成功返回 nil
static NSString *CDWriteTestTone(NSString *path, double seconds, double frequency) {
    NSString *wavPath = [path stringByAppendingString:@".wav"];
    NSInteger frames = (NSInteger)(seconds * 44100.0);
    uint32_t riffSize = (uint32_t)(frames * 4 + 36), fmtSize = 16, sampleRate = 44100, byteRate = 176400;
    uint32_t dataSize = (uint32_t)(frames * 4);
    uint16_t audioFormat = 1, channels = 2, blockAlign = 4, bits = 16;
    NSMutableData *wav = [NSMutableData dataWithCapacity:(NSUInteger)dataSize + 44];
    [wav appendBytes:"RIFF" length:4];
    [wav appendBytes:&riffSize length:4];
    [wav appendBytes:"WAVEfmt " length:8];
    [wav appendBytes:&fmtSize length:4];
    [wav appendBytes:&audioFormat length:2];
    [wav appendBytes:&channels length:2];
    [wav appendBytes:&sampleRate length:4];
    [wav appendBytes:&byteRate length:4];
    [wav appendBytes:&blockAlign length:2];
    [wav appendBytes:&bits length:2];
    [wav appendBytes:"data" length:4];
    [wav appendBytes:&dataSize length:4];
    for (NSInteger i = 0; i < frames; i++) {
        double t = (double)i / 44100.0;
        double env = MIN(1.0, t / 0.05) * MIN(1.0, (seconds - t) / 0.05);
        int16_t sample = (int16_t)(0.2 * env * sin(2 * M_PI * frequency * t) * 32767);
        int16_t pair[2] = { sample, sample };
        [wav appendBytes:pair length:sizeof(pair)];
    }
    if (![wav writeToFile:wavPath options:NSDataWritingAtomic error:NULL]) return @"无法写入测试音";

    NSTask *task = [[NSTask alloc] init];
    task.launchPath = @"/usr/bin/afconvert";
    task.arguments = @[@"-f", @"AIFF", @"-d", @"BEI16", wavPath, path];
    NSPipe *pipe = [NSPipe pipe];
    task.standardOutput = pipe;
    task.standardError = pipe;
    @try { [task launch]; }
    @catch (NSException *exception) { return @"无法启动 afconvert"; }
    [pipe.fileHandleForReading readDataToEndOfFile];
    [task waitUntilExit];
    [[NSFileManager defaultManager] removeItemAtPath:wavPath error:NULL];
    return task.terminationStatus == 0 ? nil : @"afconvert 转换 AIFF 失败";
}

// 用测试音拼一张「已挂载」的假 CD：每轨一个 2 秒的 AIFF，sourceURL 指向它
static CDDisc *CDMakeTestDisc(NSString *directory, NSInteger count, NSString **failure) {
    NSArray<NSString *> *titles = @[@"Opening Lines", @"Neon Harbour", @"Slow Motion", @"Paper Planes",
                                    @"Midnight Drive", @"Velvet Room", @"Ocean Floor", @"Afterglow",
                                    @"Static Bloom", @"Homecoming", @"Last Train", @"Outro"];
    [[NSFileManager defaultManager] createDirectoryAtPath:directory
                              withIntermediateDirectories:YES attributes:nil error:NULL];
    NSMutableArray<CDTrack *> *tracks = [NSMutableArray array];
    double total = 0;
    for (NSInteger i = 0; i < count; i++) {
        NSString *path = [directory stringByAppendingPathComponent:
                          [NSString stringWithFormat:@"Track %02ld.aiff", (long)i + 1]];
        NSString *error = CDWriteTestTone(path, 2.0, 220.0 + (double)i * 30.0);
        if (error) {
            if (failure) *failure = error;
            return nil;
        }
        CDTrack *track = [[CDTrack alloc] init];
        track.number = i + 1;
        track.title = titles[i % (NSInteger)titles.count];
        track.frames = 150;
        track.isAudio = YES;
        track.sourceURL = [NSURL fileURLWithPath:path];
        total += track.duration;
        [tracks addObject:track];
    }
    CDDisc *disc = [[CDDisc alloc] init];
    disc.name = @"The Demo Sessions";
    disc.mountPath = directory;
    disc.tracks = tracks;
    disc.source = CDDiscSourceMounted;
    disc.totalDuration = total;
    return disc;
}

// 非正方形的测试封面：能看出窗口里是不是按比例裁切填满
static NSImage *CDTestCover(void) {
    return [NSImage imageWithSize:NSMakeSize(400, 200) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        NSGradient *gradient = [[NSGradient alloc]
            initWithStartingColor:[NSColor colorWithRed:0.16 green:0.18 blue:0.21 alpha:1.0]
                      endingColor:[NSColor colorWithRed:0.760 green:0.075 blue:0.180 alpha:1.0]];
        [gradient drawInRect:rect angle:-60];
        [[[NSColor whiteColor] colorWithAlphaComponent:0.7] setStroke];
        NSBezierPath *border = [NSBezierPath bezierPathWithRect:NSInsetRect(rect, 3, 3)];
        border.lineWidth = 6;
        [border stroke];
        [[[NSColor whiteColor] colorWithAlphaComponent:0.25] setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(NSMidX(rect) - 70, NSMidY(rect) - 70, 140, 140)] fill];
        return YES;
    }];
}

static void CDPlayerCheck(NSInteger *failed, BOOL ok, NSString *name) {
    if (ok) return;
    printf("PLAYER TEST FAILED: %s\n", name.UTF8String);
    (*failed)++;
}

static int CDRunPlayerTest(NSString *directory) {
    NSString *failure = nil;
    CDDisc *disc = CDMakeTestDisc(directory, 2, &failure);
    if (!disc) {
        printf("PLAYER TEST SETUP FAILED: %s\n", failure.UTF8String);
        return 2;
    }

    CDPlayer *player = [[CDPlayer alloc] init];
    player.volume = 0;   // 自检不出声
    [player loadDisc:disc];
    if (!player.canPlay || player.currentIndex != NSNotFound) {
        printf("PLAYER TEST FAILED: canPlay=%d index=%ld\n", player.canPlay, (long)player.currentIndex);
        return 1;
    }

    NSInteger failed = 0;

    // 播放第一首，进度应前进
    CDPlayerCheck(&failed, [player playTrackAtIndex:0], @"play(0) 返回 NO");
    CDRunLoopUntil(^BOOL { return player.currentTime > 0.5; }, 4);
    CDPlayerCheck(&failed, player.isPlaying && !player.isPaused && player.currentIndex == 0 &&
                  player.currentTime > 0.5 && player.errorMessage == nil,
                  [NSString stringWithFormat:@"播放中状态异常 playing=%d paused=%d index=%ld time=%.2f error=%s",
                   player.isPlaying, player.isPaused, (long)player.currentIndex, player.currentTime,
                   player.errorMessage.UTF8String ?: "-"]);
    CDPlayerCheck(&failed, fabs(player.duration - 2.0) < 0.15,
                  [NSString stringWithFormat:@"时长与测试音不符 duration=%.2f", player.duration]);

    // 暂停后进度应停住
    [player pause];
    NSTimeInterval pausedAt = player.currentTime;
    CDRunLoopUntil(^BOOL { return NO; }, 0.6);
    CDPlayerCheck(&failed, player.isPaused && !player.isPlaying && fabs(player.currentTime - pausedAt) < 0.12,
                  [NSString stringWithFormat:@"暂停后状态异常 paused=%d time=%.2f→%.2f",
                   player.isPaused, pausedAt, player.currentTime]);

    // 继续播放
    [player resume];
    CDRunLoopUntil(^BOOL { return player.currentTime > pausedAt + 0.5; }, 4);
    CDPlayerCheck(&failed, player.isPlaying && player.currentTime > pausedAt + 0.5, @"继续播放后进度没有前进");

    // 拖动进度
    [player seekToFraction:0.5];
    CDPlayerCheck(&failed, fabs(player.currentTime - player.duration * 0.5) < 0.2, @"拖动进度后位置不对");
    CDPlayerCheck(&failed, player.currentIndex == 0 && player.isPlaying, @"拖动进度不应切换曲目或停止播放");

    // 下一首 / 上一首
    [player next];
    CDPlayerCheck(&failed, player.isPlaying && player.currentIndex == 1 && player.currentTime < 0.5,
                  @"下一首没有切到第 2 首");
    [player previous];   // 当前不足 3 秒，应回到第 1 首
    CDPlayerCheck(&failed, player.isPlaying && player.currentIndex == 0, @"上一首没有回到第 1 首");

    // 播到末尾自动切到下一首
    [player seekToFraction:0.9];
    CDRunLoopUntil(^BOOL { return player.currentIndex == 1; }, 5);
    CDPlayerCheck(&failed, player.currentIndex == 1 && player.isPlaying, @"播到末尾没有自动播放下一首");

    // 停止
    [player stop];
    CDPlayerCheck(&failed, !player.isPlaying && !player.isPaused && player.currentIndex == NSNotFound &&
                  player.currentTime == 0 && player.canPlay, @"停止后状态不对");

    // 还没播过时按播放：从第一首可播放的音轨开始
    [player togglePlayback];
    CDPlayerCheck(&failed, player.isPlaying && player.currentIndex == 0, @"停止后按播放没有从头开始");

    // 换盘、取盘
    [player loadDisc:[CDDemoData disc]];   // 演示光盘没有挂载文件
    CDPlayerCheck(&failed, !player.isPlaying && player.tracks.count == 12 && !player.canPlay,
                  @"换盘后不应沿用旧的播放状态");
    CDPlayerCheck(&failed, ![player playTrackAtIndex:0] &&
                  [player.statusText isEqualToString:@"该音轨需要光驱直读，但没有检测到光驱"],
                  @"没有挂载文件且没有光驱时不应该开始播放");

    // 直读流式播放：曲目没有挂载文件，通过注入的扇区读取器播放
    CDPlayer *streamPlayer = [[CDPlayer alloc] init];
    streamPlayer.volume = 0;
    streamPlayer.streamReader = ^int(uint32_t lba, int sectors, uint8_t *buffer, int capacity) {
        int count = MIN(sectors, capacity / CD_SECTOR_RAW);
        for (int s = 0; s < count; s++) {
            int16_t *samples = (int16_t *)(buffer + s * CD_SECTOR_RAW);
            for (int i = 0; i < 588; i++) {
                double t = (double)(lba + s) * 588.0 + i;
                samples[i * 2] = (int16_t)(1000 * sin(t / 60.0));
                samples[i * 2 + 1] = samples[i * 2];
            }
        }
        return CD_OK;
    };
    CDDisc *streamDisc = [CDDemoData disc];
    streamDisc.tracks[0].frames = 300; // 4 秒
    [streamPlayer loadDisc:streamDisc];
    streamPlayer.driveIndex = 0;
    [streamPlayer loadDisc:streamDisc];
    CDPlayerCheck(&failed, streamPlayer.canPlay, @"直读模式 canPlay 应为 YES");
    CDPlayerCheck(&failed, [streamPlayer playTrackAtIndex:0], @"直读播放启动失败");
    CDRunLoopUntil(^BOOL { return streamPlayer.currentTime > 0.3; }, 3);
    CDPlayerCheck(&failed, streamPlayer.isPlaying && streamPlayer.currentTime > 0.2 &&
                  streamPlayer.errorMessage == nil,
                  [NSString stringWithFormat:@"直读播放进度异常 time=%.2f error=%s",
                   streamPlayer.currentTime, streamPlayer.errorMessage.UTF8String ?: "-"]);
    [streamPlayer pause];
    CDPlayerCheck(&failed, streamPlayer.isPaused, @"直读暂停失败");
    [streamPlayer seekToFraction:0.5];
    CDPlayerCheck(&failed, fabs(streamPlayer.currentTime - streamPlayer.duration * 0.5) < 0.2, @"直读拖动进度不对");
    [streamPlayer stop];
    CDPlayerCheck(&failed, !streamPlayer.isPlaying, @"直读停止失败");
    [player loadDisc:nil];
    CDPlayerCheck(&failed, player.tracks.count == 0 && [player.statusText isEqualToString:@"没有可播放的音轨"],
                  @"取盘后应显示没有可播放的音轨");

    printf(failed == 0 ? "PLAYER TEST OK\n" : "PLAYER TEST FAILED (%ld)\n", (long)failed);
    return failed == 0 ? 0 : 1;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSMutableDictionary *options = CDParseArguments(NSProcessInfo.processInfo.arguments);

        if (options[@"versionTest"]) {
            return CDRunVersionTest();
        }
        if (options[@"mbTest"]) {
            return CDRunMBTest();
        }
        if (options[@"probe"]) {
            return CDRunProbe();
        }
        if (options[@"selftest"]) {
            return CDRunSelfTest(options[@"selftest"], options[@"format"]);
        }
        if (options[@"selftestPlayer"]) {
            return CDRunPlayerTest(options[@"selftestPlayer"]);
        }
        if (options[@"installUpdate"]) {
            return CDRunInstallUpdate(options[@"currentVersion"]);
        }
        if (options[@"checkUpdate"]) {
            return CDRunCheckUpdate(options);
        }

        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        if (options[@"appearance"]) {
            if (@available(macOS 10.14, *)) {
                NSString *name = [options[@"appearance"] isEqualToString:@"dark"] ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua;
                app.appearance = [NSAppearance appearanceNamed:name];
            }
        }

        if (options[@"snapshot"]) {
            CDMainController *controller = [[CDMainController alloc] initWithOptions:@{@"demo": @YES}];
            [controller showWindow];
            NSString *path = options[@"snapshot"];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [controller captureSnapshotTo:path];
                [app terminate:nil];
            });
            [app run];
            return 0;
        }

        if (options[@"snapshotPlayer"]) {
            // 用测试音光盘打开 CD 播放窗口并抓图
            NSString *failure = nil;
            NSString *directory = [NSTemporaryDirectory() stringByAppendingPathComponent:@"extractcd-player-snapshot"];
            CDDisc *disc = CDMakeTestDisc(directory, 12, &failure);
            if (!disc) {
                printf("snapshot: 无法生成测试音光盘：%s\n", failure.UTF8String);
                return 1;
            }
            CDPlayer *player = [[CDPlayer alloc] init];
            player.volume = 0;
            [player loadDisc:disc];
            [player playTrackAtIndex:2];
            CDPlayerWindowController *playerWindow = [[CDPlayerWindowController alloc] initWithPlayer:player];
            playerWindow.coverImage = CDTestCover();
            // 只把窗口显示出来，不抢焦点
            [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
            [playerWindow.window orderFront:nil];
            NSString *path = options[@"snapshotPlayer"];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [playerWindow captureSnapshotTo:path];
                [app terminate:nil];
            });
            [app run];
            return 0;
        }

        CDAppDelegate *delegate = [[CDAppDelegate alloc] init];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
