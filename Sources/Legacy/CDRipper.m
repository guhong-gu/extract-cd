#import "CDRipper.h"
#import <AudioToolbox/AudioToolbox.h>
#import <CommonCrypto/CommonDigest.h>
#include <unistd.h>
#include "cd_drive.h"

#define CD_SECTOR_BYTES 2352
#define CD_SECTOR_RAW 2352

@interface CDRipper ()
@property (nonatomic, strong) CDRipRequest *request;
@property (nonatomic, weak) id<CDRipDelegate> delegate;
@property (nonatomic, copy) NSString *workDirectory;
@property (nonatomic, strong) NSMutableArray<CDRipArtifact *> *artifacts;
@property (atomic) BOOL cancelled;
@property (nonatomic, copy) NSString *speedLabel;
@end

@implementation CDRipRequest
@end

@implementation CDRipArtifact
@end

@implementation CDRipper

#pragma mark - 入口

- (void)startWithRequest:(CDRipRequest *)request delegate:(id<CDRipDelegate>)delegate {
    self.request = request;
    self.delegate = delegate;
    self.artifacts = [NSMutableArray array];
    self.cancelled = NO;
    self.workDirectory = [NSTemporaryDirectory() stringByAppendingPathComponent:
                          [NSString stringWithFormat:@"cdripper-%@", NSUUID.UUID.UUIDString]];
    [[NSFileManager defaultManager] createDirectoryAtPath:self.workDirectory
                              withIntermediateDirectories:YES attributes:nil error:NULL];

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        [self run];
    });
}

- (void)cancel {
    self.cancelled = YES;
}

- (void)run {
    @autoreleasepool {
        BOOL success = NO;
        NSString *message = @"";

        [[NSFileManager defaultManager] createDirectoryAtURL:self.request.outputDirectory
                                 withIntermediateDirectories:YES attributes:nil error:NULL];

        if (self.request.isDemo) {
            success = [self runDemo];
            message = success ? @"演示抓取完成" : @"演示抓取失败";
        } else {
            BOOL useVolume = NO;
            if (self.request.engine == CDRipEngineVolume) {
                useVolume = YES;
            } else if (self.request.engine == CDRipEngineAuto) {
                useVolume = self.request.mountPath.length > 0;
            }

            if (useVolume) {
                success = [self runVolume];
                message = success ? @"卷读取抓取完成" : @"卷读取失败";
            } else {
                success = [self runDirect];
                message = success ? @"直接读取完成" : @"直接读取失败";
                if (!success && self.request.mountPath.length > 0 && !self.cancelled) {
                    [self log:@"直读失败，改用系统卷读取" level:CDRipLogWarning];
                    success = [self runVolume];
                    message = success ? @"卷读取抓取完成" : @"卷读取失败";
                }
            }
        }

        if (self.cancelled) {
            success = NO;
            message = @"抓取已取消";
        }

        [[NSFileManager defaultManager] removeItemAtPath:self.workDirectory error:NULL];

        NSArray *artifacts = [self.artifacts copy];
        BOOL finished = success;
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.delegate ripperFinished:finished message:message artifacts:artifacts];
        });
    }
}

#pragma mark - 输出格式

+ (NSString *)formatTitle:(CDRipFormat)format {
    switch (format) {
        case CDRipFormatFLAC: return @"FLAC 无损";
        case CDRipFormatALAC: return @"ALAC 无损";
        case CDRipFormatAIFF: return @"AIFF";
        case CDRipFormatWAV:  return @"WAV";
        case CDRipFormatAAC:  return @"AAC 256k";
    }
    return @"FLAC 无损";
}

+ (NSString *)formatExtension:(CDRipFormat)format {
    switch (format) {
        case CDRipFormatFLAC: return @"flac";
        case CDRipFormatALAC: return @"m4a";
        case CDRipFormatAIFF: return @"aiff";
        case CDRipFormatWAV:  return @"wav";
        case CDRipFormatAAC:  return @"m4a";
    }
    return @"flac";
}

+ (NSString *)engineTitle:(CDRipEngine)engine {
    switch (engine) {
        case CDRipEngineVolume: return @"系统卷读取";
        case CDRipEngineDirect: return @"直接访问光驱";
        case CDRipEngineAuto:   return @"自动选择";
    }
    return @"自动选择";
}

- (NSArray<NSString *> *)afconvertArguments {
    switch (self.request.format) {
        case CDRipFormatFLAC: return @[@"-f", @"flac", @"-d", @"flac"];
        case CDRipFormatALAC: return @[@"-f", @"m4af", @"-d", @"alac"];
        case CDRipFormatAIFF: return @[@"-f", @"AIFF", @"-d", @"BEI16"];
        case CDRipFormatWAV:  return @[@"-f", @"WAVE", @"-d", @"LEI16"];
        case CDRipFormatAAC:  return @[@"-f", @"m4af", @"-d", @"aac", @"-b", @"256000"];
    }
    return @[@"-f", @"flac", @"-d", @"flac"];
}

#pragma mark - 通知

- (void)log:(NSString *)text level:(CDRipLogLevel)level {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.delegate ripperLog:text level:level];
    });
}

- (void)status:(NSString *)text {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.delegate ripperStatus:text];
    });
}

- (void)overall:(double)progress {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.delegate ripperOverall:progress];
    });
}

- (double)overallForIndex:(NSInteger)index fraction:(double)fraction total:(NSInteger)total {
    if (total <= 0) return 0;
    return MIN(1.0, ((double)index + fraction) / (double)total);
}

#pragma mark - 直读

- (BOOL)runDirect {
    CDRipRequest *request = self.request;
    if (cd_open((int)request.driveIndex) != CD_OK) {
        [self log:[NSString stringWithFormat:@"打开光驱失败：%s", cd_last_error()] level:CDRipLogError];
        return NO;
    }

    if (request.speedMultiple > 0) {
        int kbps = (int)(request.speedMultiple * 176);
        if (cd_set_speed(kbps) == CD_OK) {
            int actual = cd_get_speed();
            self.speedLabel = [NSString stringWithFormat:@"%ld×（光驱转速）", (long)request.speedMultiple];
            [self log:[NSString stringWithFormat:@"光驱转速已设为 %ld×（约 %d KB/s）%@",
                       (long)request.speedMultiple, kbps,
                       actual > 0 ? [NSString stringWithFormat:@"，光驱报告 %d KB/s", actual] : @""]
                 level:CDRipLogSuccess];
        } else {
            self.speedLabel = [NSString stringWithFormat:@"%ld×（传输限速）", (long)request.speedMultiple];
            [self log:@"光驱不接受倍速命令，改用传输限速" level:CDRipLogWarning];
        }
    } else {
        cd_set_speed(0);
        self.speedLabel = @"最大";
        [self log:@"使用光驱最大读取速度" level:CDRipLogInfo];
    }

    cd_toc toc;
    memset(&toc, 0, sizeof(toc));
    if (cd_read_toc(&toc) != CD_OK) {
        [self log:[NSString stringWithFormat:@"读取 TOC 失败：%s", cd_last_error()] level:CDRipLogError];
        cd_close();
        return NO;
    }

    NSMutableDictionary *byNumber = [NSMutableDictionary dictionary];
    int count = cd_toc_count(&toc);
    for (int i = 0; i < count; i++) {
        NSInteger number = cd_toc_number(&toc, i);
        byNumber[@(number)] = @{ @"start": @(cd_toc_start(&toc, i)),
                                 @"frames": @(MAX(0, cd_toc_end(&toc, i) - cd_toc_start(&toc, i) + 1)) };
    }

    NSArray<CDTrack *> *tracks = request.tracks;
    NSInteger total = (NSInteger)tracks.count;
    BOOL allOK = YES;
    double throttle = request.speedMultiple > 0 ? (double)(request.speedMultiple * 176400) : 0;
    BOOL speedAccepted = (request.speedMultiple > 0 && cd_get_speed() > 0);
    NSDate *readStarted = [NSDate date];

    for (NSInteger index = 0; index < total; index++) {
        if (self.cancelled) { allOK = NO; break; }

        CDTrack *track = tracks[index];
        NSDictionary *info = byNumber[@(track.number)];
        if (!info) {
            [self trackState:track.number state:CDTrackStateFailed note:@"TOC 中没有该音轨"];
            allOK = NO;
            continue;
        }

        NSInteger start = [info[@"start"] integerValue];
        NSInteger frames = [info[@"frames"] integerValue];
        if (frames <= 0) {
            [self trackState:track.number state:CDTrackStateFailed note:@"音轨长度为 0"];
            allOK = NO;
            continue;
        }

        [self trackState:track.number state:CDTrackStateWorking note:nil];
        [self status:[NSString stringWithFormat:@"正在读取 %@（%ld/%ld）", track.title, (long)(index + 1), (long)total]];
        readStarted = [NSDate date];

        NSString *wavPath = [self.workDirectory stringByAppendingPathComponent:
                             [NSString stringWithFormat:@"track%02ld.wav", (long)track.number]];
        [[NSFileManager defaultManager] createFileAtPath:wavPath contents:nil attributes:nil];
        NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:wavPath];
        if (!handle) {
            allOK = NO;
            [self trackState:track.number state:CDTrackStateFailed note:@"无法写入临时文件"];
            continue;
        }

        NSMutableData *pcmData = [NSMutableData data];
        NSInteger position = 0;
        int chunkSize = 32;
        NSInteger errors = 0;
        NSInteger failedSectors = 0;
        BOOL trackFailed = NO;

        NSData *header = [self wavHeaderForPCMBytes:frames * CD_SECTOR_BYTES];
        [handle writeData:header];

        while (position < frames) {
            if (self.cancelled) { trackFailed = YES; break; }
            int chunk = (int)MIN((NSInteger)chunkSize, frames - position);
            uint8_t buffer[32 * CD_SECTOR_RAW];
            int badSectors = 0;
            int c2 = 0;
            int readSectors = chunk;
            int result = CD_ERR_READ;

            for (int attempt = 0; attempt < 4; attempt++) {
                result = cd_read_audio((uint32_t)(start + position), readSectors,
                                       buffer, (int)sizeof(buffer), &badSectors, &c2, NULL);
                if (result == CD_OK && badSectors == 0) break;
                errors++;
                usleep(20000);
                if (readSectors > 1) readSectors = MAX(1, readSectors / 2);
            }

            if (result != CD_OK) {
                if (chunk > 1) {
                    chunkSize = MAX(1, chunk / 2);
                    [self log:[NSString stringWithFormat:@"%@ LBA %ld 读取失败，缩小读取块重试",
                               track.title, (long)(start + position)] level:CDRipLogWarning];
                    continue;
                }
                failedSectors++;
                errors++;
                uint8_t silence[CD_SECTOR_RAW];
                memset(silence, 0, sizeof(silence));
                [pcmData appendBytes:silence length:sizeof(silence)];
                position++;
                [self trackProgress:track.number fraction:(double)position / (double)frames
                              index:index total:total];
                if (failedSectors > 40) {
                    [self log:@"连续读取失败，已中止该曲目" level:CDRipLogError];
                    trackFailed = YES;
                    break;
                }
                continue;
            }

            NSMutableData *pcm = [NSMutableData dataWithCapacity:(NSUInteger)readSectors * CD_SECTOR_BYTES];
            for (int s = 0; s < readSectors; s++) {
                uint16_t *source = (uint16_t *)(buffer + s * CD_SECTOR_RAW);
                uint16_t swapped[1176];
                for (int i = 0; i < 1176; i++) swapped[i] = (uint16_t)((source[i] >> 8) | (source[i] << 8));
                [pcm appendBytes:swapped length:sizeof(swapped)];
            }
            [pcmData appendData:pcm];

            position += readSectors;
            chunkSize = MIN(32, chunkSize * 2);
            [self trackProgress:track.number fraction:(double)position / (double)frames
                          index:index total:total];

            if (!speedAccepted && throttle > 0) {
                double target = (double)position * CD_SECTOR_BYTES / throttle;
                double elapsed = -[readStarted timeIntervalSinceNow];
                if (target > elapsed) usleep((useconds_t)((target - elapsed) * 1000000.0));
            }
        }

        NSData *adjusted = [self adjustPCM:pcmData
                                    offset:request.readOffset
                                  startLBA:start
                                    frames:frames];
        [handle writeData:adjusted];
        [handle closeFile];

        if (trackFailed) {
            [[NSFileManager defaultManager] removeItemAtPath:wavPath error:NULL];
            if (self.cancelled) break;
            allOK = NO;
            [self trackState:track.number state:CDTrackStateFailed note:@"读取失败"];
            continue;
        }

        unsigned char digest[CC_SHA1_DIGEST_LENGTH];
        CC_SHA1(adjusted.bytes, (CC_LONG)adjusted.length, digest);
        NSString *sha1 = [self hexString:digest length:CC_SHA1_DIGEST_LENGTH];

        NSURL *finalURL = [self outputURLForTrack:track];
        NSError *encodeError = nil;
        if (![self encodeWav:wavPath to:finalURL error:&encodeError]) {
            [[NSFileManager defaultManager] removeItemAtPath:wavPath error:NULL];
            [self trackState:track.number state:CDTrackStateFailed note:encodeError.localizedDescription];
            [self log:[NSString stringWithFormat:@"%@ 转码失败：%@", track.title, encodeError.localizedDescription]
                 level:CDRipLogError];
            allOK = NO;
            continue;
        }

        CDRipArtifact *artifact = [[CDRipArtifact alloc] init];
        artifact.track = track;
        artifact.url = finalURL;
        artifact.sha1 = sha1;
        artifact.bytes = [self fileSize:finalURL];
        artifact.errors = errors + failedSectors;
        [self.artifacts addObject:artifact];

        CDTrackState state = artifact.errors > 0 ? CDTrackStateWarning : CDTrackStateDone;
        [self trackState:track.number state:state
                    note:artifact.errors > 0 ? [NSString stringWithFormat:@"读取错误 %ld", (long)artifact.errors] : sha1];
        [self log:[NSString stringWithFormat:@"%@  %@  重读 %ld 次，错误 %ld",
                   track.durationText, finalURL.lastPathComponent, (long)errors, (long)(errors + failedSectors)]
             level:artifact.errors > 0 ? CDRipLogWarning : CDRipLogSuccess];
        [self overall:[self overallForIndex:index + 1 fraction:0 total:total]];
    }

    cd_close();
    if (!self.cancelled) [self writeSidecars];
    return allOK && !self.cancelled;
}

#pragma mark - 卷读取

- (BOOL)runVolume {
    CDRipRequest *request = self.request;
    NSString *mountPath = request.mountPath;
    if (!mountPath.length || ![[NSFileManager defaultManager] fileExistsAtPath:mountPath]) {
        [self log:@"没有挂载音频卷" level:CDRipLogError];
        return NO;
    }

    if (request.speedMultiple > 0) {
        self.speedLabel = [NSString stringWithFormat:@"%ld×（传输限速）", (long)request.speedMultiple];
        [self log:[NSString stringWithFormat:@"卷读取模式下倍速以传输限速实现：%ld× ≈ %ld KB/s",
                   (long)request.speedMultiple, (long)(request.speedMultiple * 176)] level:CDRipLogInfo];
    } else {
        self.speedLabel = @"最大";
    }

    double throttle = request.speedMultiple > 0 ? (double)(request.speedMultiple * 176400) : 0;
    NSArray<CDTrack *> *tracks = request.tracks;
    NSInteger total = (NSInteger)tracks.count;
    BOOL allOK = YES;

    for (NSInteger index = 0; index < total; index++) {
        if (self.cancelled) { allOK = NO; break; }
        CDTrack *track = tracks[index];
        if (!track.sourceURL || ![[NSFileManager defaultManager] fileExistsAtPath:track.sourceURL.path]) {
            [self trackState:track.number state:CDTrackStateFailed note:@"找不到音轨文件"];
            allOK = NO;
            continue;
        }

        [self trackState:track.number state:CDTrackStateWorking note:nil];
        [self status:[NSString stringWithFormat:@"正在复制 %@（%ld/%ld）", track.title, (long)(index + 1), (long)total]];

        NSString *tempPath = [self.workDirectory stringByAppendingPathComponent:
                              [NSString stringWithFormat:@"track%02ld.aiff", (long)track.number]];
        BOOL copied = [self copyFile:track.sourceURL.path to:tempPath throttle:throttle
                            progress:^(double p) {
            [self trackProgress:track.number fraction:p * 0.8 index:index total:total];
        }];
        if (!copied) {
            if (self.cancelled) break;
            allOK = NO;
            [self trackState:track.number state:CDTrackStateFailed note:@"复制失败"];
            continue;
        }

        NSString *sha1 = [self sha1OfFile:tempPath];
        NSURL *finalURL = [self outputURLForTrack:track];
        NSError *error = nil;
        if (![self encodeFrom:tempPath to:finalURL error:&error]) {
            [[NSFileManager defaultManager] removeItemAtPath:tempPath error:NULL];
            allOK = NO;
            [self trackState:track.number state:CDTrackStateFailed note:error.localizedDescription];
            [self log:[NSString stringWithFormat:@"%@ 转码失败：%@", track.title, error.localizedDescription]
                 level:CDRipLogError];
            continue;
        }

        CDRipArtifact *artifact = [[CDRipArtifact alloc] init];
        artifact.track = track;
        artifact.url = finalURL;
        artifact.sha1 = sha1;
        artifact.bytes = [self fileSize:finalURL];
        artifact.errors = 0;
        [self.artifacts addObject:artifact];

        [self trackState:track.number state:CDTrackStateDone note:sha1];
        [self log:[NSString stringWithFormat:@"%@  %@", track.durationText, finalURL.lastPathComponent]
             level:CDRipLogSuccess];
        [self overall:[self overallForIndex:index + 1 fraction:0 total:total]];
    }

    if (!self.cancelled) [self writeSidecars];
    return allOK && !self.cancelled;
}

#pragma mark - 演示

- (BOOL)runDemo {
    NSArray<CDTrack *> *tracks = self.request.tracks;
    NSInteger total = (NSInteger)tracks.count;
    self.speedLabel = @"演示";
    [self log:@"演示模式：每首生成 12 秒模拟音频样片" level:CDRipLogInfo];

    for (NSInteger index = 0; index < total; index++) {
        if (self.cancelled) return NO;
        CDTrack *track = tracks[index];
        [self trackState:track.number state:CDTrackStateWorking note:nil];
        [self status:[NSString stringWithFormat:@"正在生成演示音频 %ld/%ld", (long)(index + 1), (long)total]];

        NSString *wavPath = [self.workDirectory stringByAppendingPathComponent:
                             [NSString stringWithFormat:@"track%02ld.wav", (long)track.number]];
        double seconds = MIN(12.0, MAX(4.0, track.duration > 0 ? track.duration : 8.0));
        double base = 174.0 + (double)(track.number % 7) * 18.0;
        NSInteger frames = (NSInteger)(seconds * 44100.0);

        [[NSFileManager defaultManager] createFileAtPath:wavPath contents:nil attributes:nil];
        NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:wavPath];
        [handle writeData:[self wavHeaderForPCMBytes:frames * 4]];
        CC_SHA1_CTX sha;
        CC_SHA1_Init(&sha);

        NSInteger written = 0;
        while (written < frames) {
            if (self.cancelled) break;
            NSInteger count = MIN(11025, frames - written);
            NSMutableData *data = [NSMutableData dataWithCapacity:(NSUInteger)count * 4];
            for (NSInteger i = 0; i < count; i++) {
                double t = (double)(written + i) / 44100.0;
                double env = MIN(1.0, t / 0.4) * MIN(1.0, (seconds - t) / 0.5);
                double value = env * (0.15 * sin(2 * M_PI * base * t)
                                      + 0.08 * sin(2 * M_PI * base * 1.5 * t)
                                      + 0.05 * sin(2 * M_PI * base * 2 * t));
                int16_t sample = (int16_t)(MAX(-1.0, MIN(1.0, value)) * 14000);
                int16_t pair[2] = { sample, sample };
                [data appendBytes:pair length:sizeof(pair)];
            }
            [handle writeData:data];
            CC_SHA1_Update(&sha, data.bytes, (CC_LONG)data.length);
            written += count;
            [self trackProgress:track.number fraction:(double)written / (double)frames * 0.8 index:index total:total];
            usleep(25000);
        }
        [handle closeFile];
        if (self.cancelled) return NO;

        unsigned char digest[CC_SHA1_DIGEST_LENGTH];
        CC_SHA1_Final(digest, &sha);
        NSString *sha1 = [self hexString:digest length:CC_SHA1_DIGEST_LENGTH];

        NSURL *finalURL = [self outputURLForTrack:track];
        NSError *error = nil;
        if (![self encodeWav:wavPath to:finalURL error:&error]) {
            [self trackState:track.number state:CDTrackStateFailed note:error.localizedDescription];
            return NO;
        }

        CDRipArtifact *artifact = [[CDRipArtifact alloc] init];
        artifact.track = track;
        artifact.url = finalURL;
        artifact.sha1 = sha1;
        artifact.bytes = [self fileSize:finalURL];
        [self.artifacts addObject:artifact];
        [self trackState:track.number state:CDTrackStateDone note:sha1];
        [self log:finalURL.lastPathComponent level:CDRipLogSuccess];
        [self overall:[self overallForIndex:index + 1 fraction:0 total:total]];
    }

    if (!self.cancelled) [self writeSidecars];
    return !self.cancelled;
}

#pragma mark - 工具

- (void)trackProgress:(NSInteger)number fraction:(double)fraction index:(NSInteger)index total:(NSInteger)total {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.delegate ripperTrack:number progress:fraction];
        [self.delegate ripperOverall:[self overallForIndex:index fraction:fraction total:total]];
    });
}

- (void)trackState:(NSInteger)number state:(CDTrackState)state note:(NSString *)note {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.delegate ripperTrack:number state:state note:note];
    });
}

- (NSData *)adjustPCM:(NSData *)pcm offset:(NSInteger)samples startLBA:(NSInteger)start frames:(NSInteger)frames {
    if (samples == 0 || pcm.length == 0) return pcm;
    NSInteger shift = labs(samples) * 4;
    NSMutableData *result = [NSMutableData data];

    if (samples > 0) {
        NSUInteger cut = MIN((NSUInteger)shift, pcm.length);
        [result appendData:[pcm subdataWithRange:NSMakeRange(cut, pcm.length - cut)]];
        NSUInteger needed = pcm.length - result.length;
        if (needed > 0) {
            int sectors = (int)MIN(32, MAX(1, (needed + CD_SECTOR_BYTES - 1) / CD_SECTOR_BYTES));
            uint8_t buffer[32 * CD_SECTOR_BYTES];
            int bad = 0, c2 = 0;
            if (cd_read_audio((uint32_t)(start + frames), sectors, buffer, (int)sizeof(buffer), &bad, &c2, NULL) == CD_OK) {
                NSUInteger available = (NSUInteger)sectors * CD_SECTOR_BYTES;
                [result appendBytes:buffer length:MIN(needed, available)];
            }
        }
        if (result.length < pcm.length) [result increaseLengthBy:pcm.length - result.length];
        return [result subdataWithRange:NSMakeRange(0, pcm.length)];
    }

    NSUInteger pad = MIN((NSUInteger)shift, pcm.length);
    [result increaseLengthBy:pad];
    [result appendData:[pcm subdataWithRange:NSMakeRange(0, pcm.length - pad)]];
    return result;
}

- (NSData *)wavHeaderForPCMBytes:(NSInteger)bytes {
    uint8_t header[44];
    memcpy(header, "RIFF", 4);
    uint32_t riffSize = (uint32_t)(bytes + 36);
    memcpy(header + 4, &riffSize, 4);
    memcpy(header + 8, "WAVEfmt ", 8);
    uint32_t fmtSize = 16;
    memcpy(header + 16, &fmtSize, 4);
    uint16_t audioFormat = 1, channels = 2;
    uint32_t sampleRate = 44100, byteRate = 176400;
    uint16_t blockAlign = 4, bits = 16;
    memcpy(header + 20, &audioFormat, 2);
    memcpy(header + 22, &channels, 2);
    memcpy(header + 24, &sampleRate, 4);
    memcpy(header + 28, &byteRate, 4);
    memcpy(header + 32, &blockAlign, 2);
    memcpy(header + 34, &bits, 2);
    memcpy(header + 36, "data", 4);
    uint32_t dataSize = (uint32_t)bytes;
    memcpy(header + 40, &dataSize, 4);
    return [NSData dataWithBytes:header length:44];
}

- (NSString *)fileNameForTrack:(CDTrack *)track {
    NSString *pattern = self.request.fileNamePattern.length ? self.request.fileNamePattern : @"%n - %t";
    NSMutableString *name = [pattern mutableCopy];
    [name replaceOccurrencesOfString:@"%%" withString:@"\x01" options:0 range:NSMakeRange(0, name.length)];
    [name replaceOccurrencesOfString:@"%n" withString:[NSString stringWithFormat:@"%02ld", (long)track.number] options:0 range:NSMakeRange(0, name.length)];
    [name replaceOccurrencesOfString:@"%N" withString:[NSString stringWithFormat:@"%ld", (long)track.number] options:0 range:NSMakeRange(0, name.length)];
    [name replaceOccurrencesOfString:@"%t" withString:track.title ?: @"" options:0 range:NSMakeRange(0, name.length)];
    [name replaceOccurrencesOfString:@"%a" withString:self.request.artist ?: @"" options:0 range:NSMakeRange(0, name.length)];
    [name replaceOccurrencesOfString:@"%A" withString:self.request.album ?: @"" options:0 range:NSMakeRange(0, name.length)];
    [name replaceOccurrencesOfString:@"\x01" withString:@"%" options:0 range:NSMakeRange(0, name.length)];
    if ([name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]].length == 0) {
        name = [track.title mutableCopy] ?: [@"未命名" mutableCopy];
    }
    return CDSafeFileName(name);
}

- (NSURL *)outputURLForTrack:(CDTrack *)track {
    NSString *base = [self fileNameForTrack:track];
    NSString *ext = [CDRipper formatExtension:self.request.format];
    NSURL *desired = [self.request.outputDirectory URLByAppendingPathComponent:
                      [NSString stringWithFormat:@"%@.%@", base, ext]];
    if (![[NSFileManager defaultManager] fileExistsAtPath:desired.path]) return desired;

    for (NSInteger i = 2; i < 100; i++) {
        NSURL *candidate = [self.request.outputDirectory URLByAppendingPathComponent:
                            [NSString stringWithFormat:@"%@ (%ld).%@", base, (long)i, ext]];
        if (![[NSFileManager defaultManager] fileExistsAtPath:candidate.path]) return candidate;
    }
    return desired;
}

- (BOOL)encodeWav:(NSString *)wavPath to:(NSURL *)destination error:(NSError **)error {
    if (self.request.format == CDRipFormatWAV) {
        [[NSFileManager defaultManager] removeItemAtURL:destination error:NULL];
        return [[NSFileManager defaultManager] moveItemAtPath:wavPath toPath:destination.path error:error];
    }
    return [self encodeFrom:wavPath to:destination error:error];
}

- (BOOL)encodeFrom:(NSString *)sourcePath to:(NSURL *)destination error:(NSError **)error {
    if ([[NSFileManager defaultManager] fileExistsAtPath:destination.path]) {
        [[NSFileManager defaultManager] removeItemAtURL:destination error:NULL];
    }

    NSTask *task = [[NSTask alloc] init];
    task.launchPath = @"/usr/bin/afconvert";
    NSMutableArray *arguments = [NSMutableArray arrayWithArray:[self afconvertArguments]];
    [arguments addObjectsFromArray:@[sourcePath, destination.path]];
    task.arguments = arguments;
    NSPipe *pipe = [NSPipe pipe];
    task.standardOutput = pipe;
    task.standardError = pipe;

    @try {
        [task launch];
    } @catch (NSException *exception) {
        if (error) *error = [NSError errorWithDomain:@"CDRipper" code:1
                                           userInfo:@{NSLocalizedDescriptionKey: exception.reason ?: @"无法启动 afconvert"}];
        return NO;
    }
    [task waitUntilExit];
    NSData *data = [pipe.fileHandleForReading readDataToEndOfFile];
    if (task.terminationStatus != 0) {
        if (error) {
            NSString *output = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"afconvert 失败";
            *error = [NSError errorWithDomain:@"CDRipper" code:2
                                    userInfo:@{NSLocalizedDescriptionKey: output}];
        }
        return NO;
    }
    if (self.request.format != CDRipFormatWAV && self.request.format != CDRipFormatAIFF) {
        [[NSFileManager defaultManager] removeItemAtPath:sourcePath error:NULL];
    }
    return YES;
}

- (BOOL)copyFile:(NSString *)source to:(NSString *)destination throttle:(double)bytesPerSecond
        progress:(void (^)(double))progress {
    [[NSFileManager defaultManager] removeItemAtPath:destination error:NULL];
    [[NSFileManager defaultManager] createFileAtPath:destination contents:nil attributes:nil];

    NSFileHandle *input = [NSFileHandle fileHandleForReadingAtPath:source];
    NSFileHandle *output = [NSFileHandle fileHandleForWritingAtPath:destination];
    if (!input || !output) return NO;

    NSDictionary *attributes = [[NSFileManager defaultManager] attributesOfItemAtPath:source error:NULL];
    double total = [attributes[NSFileSize] doubleValue];
    double written = 0;
    NSDate *started = [NSDate date];

    while (YES) {
        if (self.cancelled) { [input closeFile]; [output closeFile]; return NO; }
        NSData *data = [input readDataOfLength:131072];
        if (data.length == 0) break;
        [output writeData:data];
        written += data.length;
        if (progress && total > 0) progress(MIN(1.0, written / total));
        if (bytesPerSecond > 0) {
            double target = written / bytesPerSecond;
            double elapsed = -[started timeIntervalSinceNow];
            if (target > elapsed) usleep((useconds_t)((target - elapsed) * 1000000.0));
        }
    }
    [input closeFile];
    [output closeFile];
    return YES;
}

- (NSString *)sha1OfFile:(NSString *)path {
    NSFileHandle *handle = [NSFileHandle fileHandleForReadingAtPath:path];
    if (!handle) return @"";
    CC_SHA1_CTX sha;
    CC_SHA1_Init(&sha);
    while (YES) {
        NSData *data = [handle readDataOfLength:1 << 20];
        if (data.length == 0) break;
        CC_SHA1_Update(&sha, data.bytes, (CC_LONG)data.length);
    }
    [handle closeFile];
    unsigned char digest[CC_SHA1_DIGEST_LENGTH];
    CC_SHA1_Final(digest, &sha);
    return [self hexString:digest length:CC_SHA1_DIGEST_LENGTH];
}

- (NSString *)hexString:(const unsigned char *)bytes length:(NSUInteger)length {
    NSMutableString *result = [NSMutableString stringWithCapacity:length * 2];
    for (NSUInteger i = 0; i < length; i++) {
        [result appendFormat:@"%02x", bytes[i]];
    }
    return result;
}

- (long long)fileSize:(NSURL *)url {
    NSDictionary *attributes = [[NSFileManager defaultManager] attributesOfItemAtPath:url.path error:NULL];
    return [attributes[NSFileSize] longLongValue];
}

#pragma mark - CUE / 日志

- (void)writeSidecars {
    if (self.artifacts.count == 0) return;
    CDRipRequest *request = self.request;
    NSString *base = CDSafeFileName(request.album.length ? request.album : @"Extract CD");

    if (request.makeCue) {
        NSMutableString *cue = [NSMutableString string];
        [cue appendFormat:@"REM 由 Extract CD生成\n"];
        [cue appendFormat:@"TITLE \"%@\"\n", request.album.length ? request.album : @"CD"];
        [cue appendFormat:@"PERFORMER \"%@\"\n", request.artist ?: @""];
        for (CDRipArtifact *artifact in self.artifacts) {
            [cue appendFormat:@"FILE \"%@\" WAVE\n", artifact.url.lastPathComponent];
            [cue appendFormat:@"  TRACK %02ld AUDIO\n", (long)artifact.track.number];
            [cue appendFormat:@"    TITLE \"%@\"\n", artifact.track.title];
            if (request.artist.length) [cue appendFormat:@"    PERFORMER \"%@\"\n", request.artist];
            [cue appendString:@"    INDEX 01 00:00:00\n"];
        }
        NSURL *url = [self uniqueSidecarURL:base extension:@"cue"];
        [cue writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        [self log:[NSString stringWithFormat:@"已写入 %@", url.lastPathComponent] level:CDRipLogInfo];
    }

    if (request.makeLog) {
        NSMutableString *log = [NSMutableString string];
        [log appendString:@"Extract CD日志\n"];
        [log appendString:@"============================================================\n"];
        [log appendFormat:@"专辑        : %@\n", request.album];
        [log appendFormat:@"艺术家      : %@\n", request.artist.length ? request.artist : @"未知"];
        [log appendFormat:@"光驱        : %@\n", request.driveName ?: @"未知"];
        [log appendFormat:@"倍速        : %@\n", self.speedLabel ?: @"最大"];
        [log appendFormat:@"输出格式    : %@\n", [CDRipper formatTitle:request.format]];
        [log appendFormat:@"曲目数量    : %lu\n", (unsigned long)self.artifacts.count];
        [log appendString:@"\n曲目明细\n------------------------------------------------------------\n"];
        for (CDRipArtifact *artifact in self.artifacts) {
            [log appendFormat:@" %02ld  %@  ·  %@  ·  SHA1 %@  ·  错误 %ld\n",
             (long)artifact.track.number, artifact.track.title, artifact.track.durationText,
             artifact.sha1 ?: @"-", (long)artifact.errors];
        }
        [log appendString:@"============================================================\n"];
        NSURL *url = [self uniqueSidecarURL:base extension:@"log"];
        [log writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        [self log:[NSString stringWithFormat:@"已写入 %@", url.lastPathComponent] level:CDRipLogInfo];
    }
}

- (NSURL *)uniqueSidecarURL:(NSString *)base extension:(NSString *)ext {
    NSURL *desired = [self.request.outputDirectory URLByAppendingPathComponent:
                      [NSString stringWithFormat:@"%@.%@", base, ext]];
    if (![[NSFileManager defaultManager] fileExistsAtPath:desired.path]) return desired;
    for (NSInteger i = 2; i < 100; i++) {
        NSURL *candidate = [self.request.outputDirectory URLByAppendingPathComponent:
                            [NSString stringWithFormat:@"%@ (%ld).%@", base, (long)i, ext]];
        if (![[NSFileManager defaultManager] fileExistsAtPath:candidate.path]) return candidate;
    }
    return desired;
}

@end
