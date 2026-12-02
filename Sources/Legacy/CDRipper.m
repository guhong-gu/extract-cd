#import "CDRipper.h"
#import <ImageIO/ImageIO.h>

static BOOL CDFLACWriteTags(NSString *path, NSDictionary<NSString *, NSString *> *fields, NSData *cover);
static BOOL CDID3WriteTags(NSString *path, NSDictionary<NSString *, NSString *> *fields, NSData *cover);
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
    if (self.request.securePasses < 2) self.request.securePasses = 2;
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
        [[NSFileManager defaultManager] createDirectoryAtURL:[self albumOutputDirectory]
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

- (NSString *)fileTypeForFormat {
    switch (self.request.format) {
        case CDRipFormatFLAC: return @"flac";
        case CDRipFormatALAC:
        case CDRipFormatAAC:  return @"m4af";
        case CDRipFormatAIFF: return @"AIFF";
        case CDRipFormatWAV:  return @"WAVE";
    }
    return @"flac";
}

- (NSString *)dataFormat {
    CDRipRequest *request = self.request;
    NSString *base = nil;
    switch (request.format) {
        case CDRipFormatFLAC: base = @"flac"; break;
        case CDRipFormatALAC: base = @"alac"; break;
        case CDRipFormatAAC:  base = @"aac"; break;
        case CDRipFormatAIFF: base = request.bitDepth == CDBitDepth24 ? @"BEI24" : @"BEI16"; break;
        case CDRipFormatWAV:  base = request.bitDepth == CDBitDepth24 ? @"LEI24" : @"LEI16"; break;
    }
    if (request.sampleRate != CDSampleRateSource) {
        return [base stringByAppendingFormat:@"@%ld", (long)request.sampleRate];
    }
    return base;
}

- (NSArray<NSString *> *)afconvertArguments {
    NSMutableArray *arguments = [NSMutableArray arrayWithObjects:
                                 @"-f", [self fileTypeForFormat], @"-d", [self dataFormat], nil];
    if (self.request.channels != CDChannelsSource) {
        [arguments addObjectsFromArray:@[@"-c", [NSString stringWithFormat:@"%ld", (long)self.request.channels]]];
    }
    if (self.request.format == CDRipFormatAAC) {
        NSInteger bitrate = self.request.aacBitrate > 0 ? self.request.aacBitrate : 256;
        [arguments addObjectsFromArray:@[@"-b", [NSString stringWithFormat:@"%ld000", (long)bitrate]]];
    }
    if (self.request.format == CDRipFormatFLAC) {
        NSInteger quality = self.request.flacQuality > 0 ? self.request.flacQuality : 64;
        [arguments addObjectsFromArray:@[@"-q", [NSString stringWithFormat:@"%ld", (long)quality]]];
    }
    return arguments;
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
        if (request.normalize) {
            adjusted = [self normalizedPCM:adjusted];
            [self log:@"已进行峰值归一化" level:CDRipLogInfo];
        }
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

        uint32_t crc32 = [self crc32OfData:adjusted];
        NSURL *finalURL = [self outputURLForTrack:track];
        if (!finalURL) {
            [self log:[NSString stringWithFormat:@"跳过已存在文件：%@", track.title] level:CDRipLogInfo];
            [[NSFileManager defaultManager] removeItemAtPath:wavPath error:NULL];
            [self trackState:track.number state:CDTrackStateWarning note:@"已存在，跳过"];
            [self overall:[self overallForIndex:index + 1 fraction:0 total:total]];
            continue;
        }
        NSError *encodeError = nil;
        if (![self encodeWav:wavPath to:finalURL error:&encodeError]) {
            [[NSFileManager defaultManager] removeItemAtPath:wavPath error:NULL];
            [self trackState:track.number state:CDTrackStateFailed note:encodeError.localizedDescription];
            [self log:[NSString stringWithFormat:@"%@ 转码失败：%@", track.title, encodeError.localizedDescription]
                 level:CDRipLogError];
            allOK = NO;
            continue;
        }

        [self writeTagsForTrack:track url:finalURL];
        [self keepRawWAV:wavPath finalURL:finalURL];
        if (request.format != CDRipFormatWAV) {
            [[NSFileManager defaultManager] removeItemAtPath:wavPath error:NULL];
        }

        BOOL hasVerify = NO;
        BOOL verified = NO;
        if (request.qualityMode == CDQualityModeSecure) {
            hasVerify = YES;
            verified = YES;
            NSInteger passes = MAX(2, MIN(4, request.securePasses));
            for (NSInteger pass = 1; pass < passes; pass++) {
                [self status:[NSString stringWithFormat:@"正在安全校验 %@（第 %ld/%ld 遍）",
                              track.title, (long)pass + 1, (long)passes]];
                if (![self verifyTrack:track start:start frames:frames expected:sha1]) {
                    verified = NO;
                    break;
                }
            }
            if (!verified && request.secureStrict) {
                [[NSFileManager defaultManager] removeItemAtURL:finalURL error:NULL];
                [self trackState:track.number state:CDTrackStateFailed note:@"安全模式校验失败"];
                [self log:[NSString stringWithFormat:@"%@ 安全模式无法取得一致读取，严格模式已删除输出", track.title]
                     level:CDRipLogError];
                allOK = NO;
                [self overall:[self overallForIndex:index + 1 fraction:0 total:total]];
                continue;
            }
        }

        CDRipArtifact *artifact = [[CDRipArtifact alloc] init];
        artifact.track = track;
        artifact.url = finalURL;
        artifact.sha1 = sha1;
        artifact.crc32 = crc32;
        artifact.bytes = [self fileSize:finalURL];
        artifact.errors = errors + failedSectors;
        artifact.hasVerify = hasVerify;
        artifact.verified = verified;
        [self.artifacts addObject:artifact];

        CDTrackState state;
        if (hasVerify && !verified) {
            state = CDTrackStateWarning;
        } else if (artifact.errors > 0) {
            state = CDTrackStateWarning;
        } else {
            state = CDTrackStateDone;
        }
        [self trackState:track.number state:state
                    note:(hasVerify && !verified) ? @"二次校验不一致" :
                         (artifact.errors > 0 ? [NSString stringWithFormat:@"读取错误 %ld", (long)artifact.errors] : sha1)];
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
        uint32_t crc32 = [self crc32OfAIFFFile:tempPath];
        NSURL *finalURL = [self outputURLForTrack:track];
        if (!finalURL) {
            [[NSFileManager defaultManager] removeItemAtPath:tempPath error:NULL];
            [self log:[NSString stringWithFormat:@"跳过已存在文件：%@", track.title] level:CDRipLogInfo];
            [self trackState:track.number state:CDTrackStateWarning note:@"已存在，跳过"];
            [self overall:[self overallForIndex:index + 1 fraction:0 total:total]];
            continue;
        }
        NSError *error = nil;
        if (![self encodeFrom:tempPath to:finalURL error:&error]) {
            [[NSFileManager defaultManager] removeItemAtPath:tempPath error:NULL];
            allOK = NO;
            [self trackState:track.number state:CDTrackStateFailed note:error.localizedDescription];
            [self log:[NSString stringWithFormat:@"%@ 转码失败：%@", track.title, error.localizedDescription]
                 level:CDRipLogError];
            continue;
        }
        [[NSFileManager defaultManager] removeItemAtPath:tempPath error:NULL];
        [self writeTagsForTrack:track url:finalURL];

        CDRipArtifact *artifact = [[CDRipArtifact alloc] init];
        artifact.track = track;
        artifact.url = finalURL;
        artifact.sha1 = sha1;
        artifact.crc32 = crc32;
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

        uint32_t crc32 = [self crc32OfWAVFile:wavPath];
        NSURL *finalURL = [self outputURLForTrack:track];
        if (!finalURL) {
            [[NSFileManager defaultManager] removeItemAtPath:wavPath error:NULL];
            [self log:[NSString stringWithFormat:@"跳过已存在文件：%@", track.title] level:CDRipLogInfo];
            [self trackState:track.number state:CDTrackStateWarning note:@"已存在，跳过"];
            [self overall:[self overallForIndex:index + 1 fraction:0 total:total]];
            continue;
        }
        NSError *error = nil;
        if (![self encodeWav:wavPath to:finalURL error:&error]) {
            [self trackState:track.number state:CDTrackStateFailed note:error.localizedDescription];
            return NO;
        }
        [self writeTagsForTrack:track url:finalURL];
        if (self.request.format != CDRipFormatWAV) {
            [[NSFileManager defaultManager] removeItemAtPath:wavPath error:NULL];
        }

        CDRipArtifact *artifact = [[CDRipArtifact alloc] init];
        artifact.track = track;
        artifact.url = finalURL;
        artifact.sha1 = sha1;
        artifact.crc32 = crc32;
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

- (NSURL *)albumOutputDirectory {
    CDRipRequest *request = self.request;
    CDMetadata *metadata = request.metadata;
    NSString *album = metadata.album.length ? metadata.album : (request.album ?: @"");
    NSString *artist = metadata.albumArtistOrArtist.length ? metadata.albumArtistOrArtist : (request.artist ?: @"");
    NSString *albumFolder = CDSafeFileName(album);
    NSString *artistFolder = CDSafeFileName(artist);
    if ([albumFolder isEqualToString:@"未命名"]) albumFolder = @"未知专辑";
    if ([artistFolder isEqualToString:@"未命名"]) artistFolder = @"未知艺术家";

    switch (request.outputLayout) {
        case CDOutputLayoutFlat: return request.outputDirectory;
        case CDOutputLayoutArtist: return [request.outputDirectory URLByAppendingPathComponent:artistFolder isDirectory:YES];
        case CDOutputLayoutAlbum: return [request.outputDirectory URLByAppendingPathComponent:albumFolder isDirectory:YES];
        case CDOutputLayoutArtistAlbum:
            return [[request.outputDirectory URLByAppendingPathComponent:artistFolder isDirectory:YES]
                    URLByAppendingPathComponent:albumFolder isDirectory:YES];
    }
    return request.outputDirectory;
}

- (NSURL *)resolveURL:(NSURL *)desired {
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:desired.path]) return desired;
    switch (self.request.existingPolicy) {
        case CDExistingPolicySkip:
            return nil;
        case CDExistingPolicyOverwrite:
            [fm removeItemAtURL:desired error:NULL];
            return desired;
        case CDExistingPolicyUniquify: {
            NSString *base = desired.pathExtension.length
                ? [desired.lastPathComponent stringByDeletingPathExtension] : desired.lastPathComponent;
            NSString *ext = desired.pathExtension;
            NSURL *dir = [desired URLByDeletingLastPathComponent];
            for (NSInteger i = 2; i < 100; i++) {
                NSString *name = ext.length
                    ? [NSString stringWithFormat:@"%@ (%ld).%@", base, (long)i, ext]
                    : [NSString stringWithFormat:@"%@ (%ld)", base, (long)i];
                NSURL *candidate = [dir URLByAppendingPathComponent:name];
                if (![fm fileExistsAtPath:candidate.path]) return candidate;
            }
            return desired;
        }
    }
    return desired;
}

- (NSURL *)outputURLForTrack:(CDTrack *)track {
    NSString *base = [self fileNameForTrack:track];
    NSString *ext = [CDRipper formatExtension:self.request.format];
    NSURL *desired = [[self albumOutputDirectory] URLByAppendingPathComponent:
                      [NSString stringWithFormat:@"%@.%@", base, ext]];
    return [self resolveURL:desired];
}

- (NSData *)normalizedPCM:(NSData *)pcm {
    if (pcm.length < 4) return pcm;
    const int16_t *samples = pcm.bytes;
    NSUInteger count = pcm.length / sizeof(int16_t);
    NSInteger peak = 0;
    for (NSUInteger i = 0; i < count; i++) {
        NSInteger value = samples[i];
        if (value < 0) value = -value;
        if (value > peak) peak = value;
    }
    if (peak <= 0) return pcm;
    double gain = (0.97 * 32767.0) / (double)peak;
    if (gain > 8.0) return pcm;
    if (gain > 0.999 && gain < 1.001) return pcm;
    NSMutableData *result = [pcm mutableCopy];
    int16_t *out = result.mutableBytes;
    for (NSUInteger i = 0; i < count; i++) {
        double value = (double)out[i] * gain;
        if (value > 32767) value = 32767;
        if (value < -32768) value = -32768;
        out[i] = (int16_t)llround(value);
    }
    return result;
}

- (uint32_t)crc32OfData:(NSData *)data {
    static uint32_t table[256];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (uint32_t i = 0; i < 256; i++) {
            uint32_t value = i;
            for (int j = 0; j < 8; j++) {
                value = (value & 1) ? (value >> 1) ^ 0xEDB88320 : value >> 1;
            }
            table[i] = value;
        }
    });
    uint32_t crc = 0xFFFFFFFF;
    const uint8_t *bytes = data.bytes;
    for (NSUInteger i = 0; i < data.length; i++) {
        crc = (crc >> 8) ^ table[(crc ^ bytes[i]) & 0xFF];
    }
    return crc ^ 0xFFFFFFFF;
}

- (uint32_t)crc32OfWAVFile:(NSString *)path {
    NSFileHandle *handle = [NSFileHandle fileHandleForReadingAtPath:path];
    if (!handle) return 0;
    [handle seekToFileOffset:44];
    uint32_t crc = 0xFFFFFFFF;
    static uint32_t table[256];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (uint32_t i = 0; i < 256; i++) {
            uint32_t value = i;
            for (int j = 0; j < 8; j++) value = (value & 1) ? (value >> 1) ^ 0xEDB88320 : value >> 1;
            table[i] = value;
        }
    });
    while (YES) {
        NSData *chunk = [handle readDataOfLength:1 << 20];
        if (chunk.length == 0) break;
        const uint8_t *bytes = chunk.bytes;
        for (NSUInteger i = 0; i < chunk.length; i++) crc = (crc >> 8) ^ table[(crc ^ bytes[i]) & 0xFF];
    }
    [handle closeFile];
    return crc ^ 0xFFFFFFFF;
}

- (uint32_t)crc32OfAIFFFile:(NSString *)path {
    NSFileHandle *handle = [NSFileHandle fileHandleForReadingAtPath:path];
    if (!handle) return 0;
    NSDictionary *attributes = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL];
    long long total = [attributes[NSFileSize] longLongValue];
    NSData *header = [handle readDataOfLength:12];
    if (header.length != 12) { [handle closeFile]; return 0; }
    long long offset = 12;
    static uint32_t table[256];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (uint32_t i = 0; i < 256; i++) {
            uint32_t value = i;
            for (int j = 0; j < 8; j++) value = (value & 1) ? (value >> 1) ^ 0xEDB88320 : value >> 1;
            table[i] = value;
        }
    });
    while (offset + 8 <= total) {
        [handle seekToFileOffset:(unsigned long long)offset];
        NSData *chunkHeader = [handle readDataOfLength:8];
        if (chunkHeader.length != 8) break;
        NSString *identifier = [[NSString alloc] initWithData:[chunkHeader subdataWithRange:NSMakeRange(0, 4)] encoding:NSASCIIStringEncoding];
        const uint8_t *bytes = chunkHeader.bytes;
        long long size = ((long long)bytes[4] << 24) | ((long long)bytes[5] << 16) | ((long long)bytes[6] << 8) | bytes[7];
        if ([identifier isEqualToString:@"SSND"] && size > 8) {
            long long remaining = size - 8;
            [handle seekToFileOffset:(unsigned long long)(offset + 16)];
            uint32_t crc = 0xFFFFFFFF;
            while (remaining > 0) {
                NSData *data = [handle readDataOfLength:(NSUInteger)MIN(remaining, 1 << 20)];
                if (!data.length) break;
                const uint8_t *p = data.bytes;
                for (NSUInteger i = 0; i < data.length; i++) crc = (crc >> 8) ^ table[(crc ^ p[i]) & 0xFF];
                remaining -= (long long)data.length;
            }
            [handle closeFile];
            return crc ^ 0xFFFFFFFF;
        }
        offset += 8 + size + (size % 2);
    }
    [handle closeFile];
    return 0;
}

- (BOOL)verifyTrack:(CDTrack *)track start:(NSInteger)start frames:(NSInteger)frames expected:(NSString *)expected {
    NSMutableData *pcm = [NSMutableData data];
    NSInteger position = 0;
    int chunkSize = 32;
    while (position < frames) {
        if (self.cancelled) return NO;
        int chunk = (int)MIN((NSInteger)chunkSize, frames - position);
        uint8_t buffer[32 * CD_SECTOR_RAW];
        int bad = 0, c2 = 0, readSectors = chunk, result = CD_ERR_READ;
        for (int attempt = 0; attempt < 4; attempt++) {
            result = cd_read_audio((uint32_t)(start + position), readSectors,
                                   buffer, (int)sizeof(buffer), &bad, &c2, NULL);
            if (result == CD_OK && bad == 0) break;
            if (readSectors > 1) readSectors = MAX(1, readSectors / 2);
        }
        if (result != CD_OK) {
            if (chunk > 1) { chunkSize = MAX(1, chunk / 2); continue; }
            return NO;
        }
        NSMutableData *piece = [NSMutableData dataWithCapacity:(NSUInteger)readSectors * CD_SECTOR_BYTES];
        for (int s = 0; s < readSectors; s++) {
            uint16_t *source = (uint16_t *)(buffer + s * CD_SECTOR_RAW);
            uint16_t swapped[1176];
            for (int i = 0; i < 1176; i++) swapped[i] = (uint16_t)((source[i] >> 8) | (source[i] << 8));
            [piece appendBytes:swapped length:sizeof(swapped)];
        }
        [pcm appendData:piece];
        position += readSectors;
        chunkSize = MIN(32, chunkSize * 2);
    }
    NSData *adjusted = [self adjustPCM:pcm offset:self.request.readOffset startLBA:start frames:frames];
    if (self.request.normalize) adjusted = [self normalizedPCM:adjusted];
    unsigned char digest[CC_SHA1_DIGEST_LENGTH];
    CC_SHA1(adjusted.bytes, (CC_LONG)adjusted.length, digest);
    NSString *sha1 = [self hexString:digest length:CC_SHA1_DIGEST_LENGTH];
    BOOL ok = [sha1 isEqualToString:expected];
    [self log:[NSString stringWithFormat:@"%@ 二次读取校验%@", track.title, ok ? @"一致" : @"不一致"]
         level:ok ? CDRipLogSuccess : CDRipLogWarning];
    return ok;
}

- (void)keepRawWAV:(NSString *)wavPath finalURL:(NSURL *)finalURL {
    if (!self.request.keepRawWAV || self.request.format == CDRipFormatWAV) return;
    if (![[NSFileManager defaultManager] fileExistsAtPath:wavPath]) return;
    NSString *base = [[finalURL.lastPathComponent stringByDeletingPathExtension] stringByAppendingString:@" (PCM).wav"];
    NSURL *desired = [[self albumOutputDirectory] URLByAppendingPathComponent:base];
    NSURL *target = [self resolveURL:desired];
    if (!target) return;
    NSError *error = nil;
    if ([[NSFileManager defaultManager] copyItemAtPath:wavPath toPath:target.path error:&error]) {
        [self log:[NSString stringWithFormat:@"保留原始 PCM：%@", target.lastPathComponent] level:CDRipLogInfo];
    } else {
        [self log:[NSString stringWithFormat:@"保留原始 PCM 失败：%@", error.localizedDescription] level:CDRipLogWarning];
    }
}

- (void)writeTagsForTrack:(CDTrack *)track url:(NSURL *)url {
    if (!self.request.writeTags) return;
    if (self.request.format != CDRipFormatFLAC &&
        self.request.format != CDRipFormatAIFF &&
        self.request.format != CDRipFormatWAV) {
        [self log:[NSString stringWithFormat:@"标签写入目前支持 FLAC / AIFF / WAV；%@ 已跳过", [CDRipper formatTitle:self.request.format]]
             level:CDRipLogInfo];
        return;
    }
    CDMetadata *metadata = self.request.metadata;
    NSMutableDictionary *fields = [NSMutableDictionary dictionary];
    void (^put)(NSString *, NSString *) = ^(NSString *key, NSString *value) {
        if (value.length) fields[key] = value;
    };
    put(@"TITLE", track.title);
    put(@"TRACKNUMBER", [NSString stringWithFormat:@"%ld", (long)track.number]);
    put(@"TRACKTOTAL", [NSString stringWithFormat:@"%lu", (unsigned long)self.request.tracks.count]);
    put(@"ALBUM", metadata.album.length ? metadata.album : self.request.album);
    put(@"ARTIST", metadata.artist.length ? metadata.artist : self.request.artist);
    put(@"ALBUMARTIST", metadata.albumArtist);
    put(@"DATE", metadata.year);
    put(@"GENRE", metadata.genre);
    put(@"COMPOSER", metadata.composer);
    put(@"CONDUCTOR", metadata.conductor);
    put(@"PERFORMER", metadata.performer);
    put(@"LABEL", metadata.label);
    put(@"COPYRIGHT", metadata.copyright);
    put(@"ISRC", metadata.isrc);
    put(@"BARCODE", metadata.upc);
    put(@"DISCNUMBER", metadata.discNumber);
    put(@"LYRICS", metadata.lyrics);
    NSData *cover = self.request.embedCover ? self.request.coverData : nil;
    BOOL ok = self.request.format == CDRipFormatFLAC
        ? CDFLACWriteTags(url.path, fields, cover)
        : CDID3WriteTags(url.path, fields, cover);
    if (ok) {
        [self log:[NSString stringWithFormat:@"已写入 %@ 标签%@",
                   self.request.format == CDRipFormatFLAC ? @"FLAC" : (self.request.format == CDRipFormatAIFF ? @"AIFF" : @"WAV"),
                   cover.length ? @"与封面" : @""]
             level:CDRipLogInfo];
    } else {
        [self log:@"写入标签失败" level:CDRipLogWarning];
    }
}

- (BOOL)encodeWav:(NSString *)wavPath to:(NSURL *)destination error:(NSError **)error {
    if (self.request.format == CDRipFormatWAV) {
        [[NSFileManager defaultManager] removeItemAtURL:destination error:NULL];
        return [[NSFileManager defaultManager] moveItemAtPath:wavPath toPath:destination.path error:error];
    }
    return [self encodeFrom:wavPath to:destination error:error];
}

- (BOOL)runAfconvertWithArguments:(NSArray<NSString *> *)arguments error:(NSError **)error {
    NSTask *task = [[NSTask alloc] init];
    task.launchPath = @"/usr/bin/afconvert";
    task.arguments = arguments;
    NSPipe *pipe = [NSPipe pipe];
    task.standardOutput = pipe;
    task.standardError = pipe;
    @try { [task launch]; }
    @catch (NSException *exception) {
        if (error) *error = [NSError errorWithDomain:@"CDRipper" code:1
                                           userInfo:@{NSLocalizedDescriptionKey: exception.reason ?: @"无法启动 afconvert"}];
        return NO;
    }
    [task waitUntilExit];
    if (task.terminationStatus != 0) {
        NSData *data = [pipe.fileHandleForReading readDataToEndOfFile];
        if (error) {
            NSString *output = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"afconvert 失败";
            *error = [NSError errorWithDomain:@"CDRipper" code:2
                                    userInfo:@{NSLocalizedDescriptionKey: output}];
        }
        return NO;
    }
    return YES;
}

- (BOOL)encodeFrom:(NSString *)sourcePath to:(NSURL *)destination error:(NSError **)error {
    if ([[NSFileManager defaultManager] fileExistsAtPath:destination.path]) {
        [[NSFileManager defaultManager] removeItemAtURL:destination error:NULL];
    }

    NSString *inputPath = sourcePath;
    NSString *temp24 = nil;
    if (self.request.bitDepth == CDBitDepth24 &&
        (self.request.format == CDRipFormatFLAC || self.request.format == CDRipFormatALAC)) {
        temp24 = [self.workDirectory stringByAppendingPathComponent:
                  [NSString stringWithFormat:@"24bit-%@.wav", NSUUID.UUID.UUIDString]];
        if (![self runAfconvertWithArguments:@[@"-f", @"WAVE", @"-d", @"LEI24", sourcePath, temp24]
                                       error:error]) {
            return NO;
        }
        inputPath = temp24;
    }

    NSTask *task = [[NSTask alloc] init];
    task.launchPath = @"/usr/bin/afconvert";
    NSMutableArray *arguments = [NSMutableArray arrayWithArray:[self afconvertArguments]];
    [arguments addObjectsFromArray:@[inputPath, destination.path]];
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
    if (temp24) [[NSFileManager defaultManager] removeItemAtPath:temp24 error:NULL];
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
    CDMetadata *metadata = request.metadata;
    NSString *album = metadata.album.length ? metadata.album : request.album;
    NSString *artist = metadata.artist.length ? metadata.artist : request.artist;
    NSString *base = CDSafeFileName(album.length ? album : @"Extract CD");

    if (request.makeCue) {
        NSMutableString *cue = [NSMutableString string];
        [cue appendFormat:@"REM 由 Extract CD生成\n"];
        [cue appendFormat:@"REM 质量模式：%@\n", request.qualityMode == CDQualityModeSecure ? @"Secure" : @"Burst"];
        if (metadata.albumArtist.length) [cue appendFormat:@"REM ALBUMARTIST \"%@\"\n", metadata.albumArtist];
        if (metadata.year.length) [cue appendFormat:@"REM DATE %@\n", metadata.year];
        if (metadata.genre.length) [cue appendFormat:@"REM GENRE \"%@\"\n", metadata.genre];
        if (metadata.label.length) [cue appendFormat:@"REM LABEL \"%@\"\n", metadata.label];
        if (metadata.upc.length) [cue appendFormat:@"REM UPC %@\n", metadata.upc];
        [cue appendFormat:@"TITLE \"%@\"\n", album.length ? album : @"CD"];
        [cue appendFormat:@"PERFORMER \"%@\"\n", artist ?: @""];
        for (CDRipArtifact *artifact in self.artifacts) {
            [cue appendFormat:@"FILE \"%@\" WAVE\n", artifact.url.lastPathComponent];
            [cue appendFormat:@"  TRACK %02ld AUDIO\n", (long)artifact.track.number];
            [cue appendFormat:@"    TITLE \"%@\"\n", artifact.track.title];
            if (artist.length) [cue appendFormat:@"    PERFORMER \"%@\"\n", artist];
            if (metadata.isrc.length) [cue appendFormat:@"    ISRC %@\n", metadata.isrc];
            [cue appendString:@"    INDEX 01 00:00:00\n"];
        }
        NSURL *url = [self uniqueSidecarURL:base extension:@"cue" directory:[self albumOutputDirectory]];
        [cue writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        [self log:[NSString stringWithFormat:@"已写入 %@", url.lastPathComponent] level:CDRipLogInfo];
    }

    if (request.makeLog) {
        NSMutableString *log = [NSMutableString string];
        [log appendString:@"Extract CD日志\n"];
        [log appendString:@"============================================================\n"];
        [log appendFormat:@"专辑        : %@\n", album];
        [log appendFormat:@"艺术家      : %@\n", artist.length ? artist : @"未知"];
        [log appendFormat:@"专辑艺术家  : %@\n", metadata.albumArtist.length ? metadata.albumArtist : @"-"];
        [log appendFormat:@"年份        : %@\n", metadata.year.length ? metadata.year : @"-"];
        [log appendFormat:@"流派        : %@\n", metadata.genre.length ? metadata.genre : @"-"];
        [log appendFormat:@"厂牌        : %@\n", metadata.label.length ? metadata.label : @"-"];
        [log appendFormat:@"UPC/EAN     : %@\n", metadata.upc.length ? metadata.upc : @"-"];
        [log appendFormat:@"光驱        : %@\n", request.driveName ?: @"未知"];
        [log appendFormat:@"倍速        : %@\n", self.speedLabel ?: @"最大"];
        [log appendFormat:@"质量模式    : %@\n", request.qualityMode == CDQualityModeSecure ? @"Secure（二次校验）" : @"Burst"];
        [log appendFormat:@"输出格式    : %@\n", [CDRipper formatTitle:request.format]];
        [log appendFormat:@"采样率      : %@\n", request.sampleRate == CDSampleRateSource ? @"44.1 kHz" : [NSString stringWithFormat:@"%ld Hz", (long)request.sampleRate]];
        [log appendFormat:@"位深        : %ld bit\n", (long)request.bitDepth];
        [log appendFormat:@"声道        : %@\n", request.channels == CDChannelsMono ? @"单声道" : (request.channels == CDChannelsStereo ? @"立体声" : @"跟随源")];
        [log appendFormat:@"曲目数量    : %lu\n", (unsigned long)self.artifacts.count];
        [log appendString:@"\n曲目明细\n------------------------------------------------------------\n"];
        NSInteger readErrors = 0, retries = 0, verifyFailures = 0, verifyCount = 0;
        for (CDRipArtifact *artifact in self.artifacts) {
            readErrors += artifact.errors;
            retries += artifact.errors;
            if (artifact.hasVerify) {
                verifyCount++;
                if (!artifact.verified) verifyFailures++;
            }
            [log appendFormat:@" %02ld  %@  ·  %@\n", (long)artifact.track.number,
             artifact.track.durationText, artifact.url.lastPathComponent];
            [log appendFormat:@"      SHA1 %@  ·  CRC32 %08X  ·  校验 %@  ·  错误 %ld\n",
             artifact.sha1 ?: @"-", artifact.crc32,
             artifact.hasVerify ? (artifact.verified ? @"OK" : @"不一致") : @"-",
             (long)artifact.errors];
        }
        [log appendString:@"\n质量报告\n------------------------------------------------------------\n"];
        [log appendFormat:@"读取错误合计: %ld\n", (long)readErrors];
        [log appendFormat:@"重读次数合计: %ld\n", (long)retries];
        if (request.qualityMode == CDQualityModeSecure) {
            if (verifyCount == 0) {
                [log appendString:@"二次校验    : 未执行（该读取模式不校验）\n"];
            } else {
                [log appendFormat:@"二次校验    : %@\n", verifyFailures == 0 ? @"全部一致" : [NSString stringWithFormat:@"%ld 首不一致", (long)verifyFailures]];
            }
        } else {
            [log appendString:@"二次校验    : 未启用（Burst 模式）\n"];
        }
        [log appendString:@"C2 错误     : 驱动未提供 C2 指针，已用重读与二次校验替代\n"];
        [log appendString:@"AccurateRip : 未启用（需要 AccurateRip 数据库协议）\n"];
        [log appendString:@"============================================================\n"];
        NSURL *url = [self uniqueSidecarURL:base extension:@"log" directory:[self albumOutputDirectory]];
        [log writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        [self log:[NSString stringWithFormat:@"已写入 %@", url.lastPathComponent] level:CDRipLogInfo];
    }
}

- (NSURL *)uniqueSidecarURL:(NSString *)base extension:(NSString *)ext directory:(NSURL *)directory {
    NSURL *desired = [directory URLByAppendingPathComponent:
                      [NSString stringWithFormat:@"%@.%@", base, ext]];
    if (![[NSFileManager defaultManager] fileExistsAtPath:desired.path]) return desired;
    for (NSInteger i = 2; i < 100; i++) {
        NSURL *candidate = [directory URLByAppendingPathComponent:
                            [NSString stringWithFormat:@"%@ (%ld).%@", base, (long)i, ext]];
        if (![[NSFileManager defaultManager] fileExistsAtPath:candidate.path]) return candidate;
    }
    return desired;
}

@end


#pragma mark - FLAC 标签写入

static void CDAppendLE32(NSMutableData *data, uint32_t value) {
    uint32_t little = value;
    [data appendBytes:&little length:sizeof(little)];
}

static void CDAppendBE32(NSMutableData *data, uint32_t value) {
    uint8_t bytes[4] = { (uint8_t)(value >> 24), (uint8_t)(value >> 16),
                         (uint8_t)(value >> 8), (uint8_t)value };
    [data appendBytes:bytes length:sizeof(bytes)];
}

static void CDAppendBE24(NSMutableData *data, uint32_t value) {
    uint8_t bytes[3] = { (uint8_t)(value >> 16), (uint8_t)(value >> 8), (uint8_t)value };
    [data appendBytes:bytes length:sizeof(bytes)];
}

static BOOL CDFLACWriteTags(NSString *path, NSDictionary<NSString *, NSString *> *fields, NSData *cover) {
    NSData *source = [NSData dataWithContentsOfFile:path];
    if (source.length < 8) return NO;
    if (![[source subdataWithRange:NSMakeRange(0, 4)] isEqualToData:[@"fLaC" dataUsingEncoding:NSUTF8StringEncoding]]) {
        return NO;
    }

    const uint8_t *bytes = source.bytes;
    NSUInteger offset = 4;
    NSData *streamInfo = nil;
    NSMutableArray *preserved = [NSMutableArray array];

    while (offset + 4 <= source.length) {
        uint8_t header = bytes[offset];
        uint8_t type = header & 0x7F;
        BOOL last = (header & 0x80) != 0;
        NSUInteger length = ((NSUInteger)bytes[offset + 1] << 16) |
                            ((NSUInteger)bytes[offset + 2] << 8) |
                            (NSUInteger)bytes[offset + 3];
        if (offset + 4 + length > source.length) return NO;
        NSData *payload = [source subdataWithRange:NSMakeRange(offset + 4, length)];
        if (type == 0) {
            streamInfo = payload;
        } else if (type != 4 && type != 6) {
            [preserved addObject:@[@(type), payload]];
        }
        offset += 4 + length;
        if (last) break;
    }
    if (!streamInfo || offset > source.length) return NO;
    NSData *audio = [source subdataWithRange:NSMakeRange(offset, source.length - offset)];

    NSMutableArray *blocks = [NSMutableArray array];
    [blocks addObject:@[@(0), streamInfo]];
    [blocks addObjectsFromArray:preserved];

    NSString *vendor = @"Extract CD 1.6.1";
    NSMutableData *comments = [NSMutableData data];
    NSData *vendorData = [vendor dataUsingEncoding:NSUTF8StringEncoding];
    CDAppendLE32(comments, (uint32_t)vendorData.length);
    [comments appendData:vendorData];
    NSArray *keys = [[fields allKeys] sortedArrayUsingSelector:@selector(compare:)];
    NSMutableArray *pairs = [NSMutableArray array];
    for (NSString *key in keys) {
        NSString *value = fields[key];
        if (!value.length) continue;
        [pairs addObject:[NSString stringWithFormat:@"%@=%@", key.uppercaseString, value]];
    }
    CDAppendLE32(comments, (uint32_t)pairs.count);
    for (NSString *pair in pairs) {
        NSData *data = [pair dataUsingEncoding:NSUTF8StringEncoding];
        CDAppendLE32(comments, (uint32_t)data.length);
        [comments appendData:data];
    }
    [blocks addObject:@[@(4), comments]];

    if (cover.length > 0) {
        NSMutableData *picture = [NSMutableData data];
        CDAppendBE32(picture, 3);
        BOOL png = cover.length > 4 && ((const uint8_t *)cover.bytes)[0] == 0x89 &&
                   ((const uint8_t *)cover.bytes)[1] == 0x50;
        NSString *mime = png ? @"image/png" : @"image/jpeg";
        NSData *mimeData = [mime dataUsingEncoding:NSUTF8StringEncoding];
        CDAppendBE32(picture, (uint32_t)mimeData.length);
        [picture appendData:mimeData];
        NSData *desc = [@"Cover" dataUsingEncoding:NSUTF8StringEncoding];
        CDAppendBE32(picture, (uint32_t)desc.length);
        [picture appendData:desc];

        NSInteger width = 0, height = 0;
        CGImageSourceRef imageSource = CGImageSourceCreateWithData((__bridge CFDataRef)cover, NULL);
        if (imageSource) {
            CFDictionaryRef props = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, NULL);
            if (props) {
                NSDictionary *dictionary = (__bridge_transfer NSDictionary *)props;
                width = [dictionary[(__bridge NSString *)kCGImagePropertyPixelWidth] integerValue];
                height = [dictionary[(__bridge NSString *)kCGImagePropertyPixelHeight] integerValue];
            }
            CFRelease(imageSource);
        }
        CDAppendBE32(picture, (uint32_t)MAX(0, width));
        CDAppendBE32(picture, (uint32_t)MAX(0, height));
        CDAppendBE32(picture, 24);
        CDAppendBE32(picture, 0);
        CDAppendBE32(picture, (uint32_t)cover.length);
        [picture appendData:cover];
        [blocks addObject:@[@(6), picture]];
    }

    NSMutableData *output = [NSMutableData dataWithData:[@"fLaC" dataUsingEncoding:NSUTF8StringEncoding]];
    for (NSUInteger index = 0; index < blocks.count; index++) {
        NSArray *block = blocks[index];
        uint8_t type = (uint8_t)[block[0] unsignedCharValue];
        NSData *payload = block[1];
        uint8_t header = (index == blocks.count - 1 ? 0x80 : 0x00) | type;
        [output appendBytes:&header length:1];
        CDAppendBE24(output, (uint32_t)payload.length);
        [output appendData:payload];
    }
    [output appendData:audio];
    return [output writeToFile:path atomically:YES];
}


#pragma mark - ID3 标签（AIFF / WAV）

static void CDID3AppendBE32(NSMutableData *data, uint32_t value) {
    uint8_t bytes[4] = { (uint8_t)(value >> 24), (uint8_t)(value >> 16), (uint8_t)(value >> 8), (uint8_t)value };
    [data appendBytes:bytes length:4];
}

static NSData *CDID3UTF16(NSString *text) {
    NSMutableData *data = [NSMutableData dataWithBytes:"\x01\xff\xfe" length:3];
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        uint8_t bytes[2] = { (uint8_t)(c & 0xFF), (uint8_t)(c >> 8) };
        [data appendBytes:bytes length:2];
    }
    return data;
}

static NSData *CDID3TextFrame(NSString *identifier, NSString *value) {
    if (!value.length) return [NSData data];
    NSMutableData *frame = [NSMutableData dataWithData:[identifier dataUsingEncoding:NSASCIIStringEncoding]];
    NSData *body = CDID3UTF16(value);
    CDID3AppendBE32(frame, (uint32_t)body.length);
    uint8_t flags[2] = {0, 0};
    [frame appendBytes:flags length:2];
    [frame appendData:body];
    return frame;
}

static NSData *CDID3UserFrame(NSString *description, NSString *value) {
    if (!value.length) return [NSData data];
    NSMutableData *body = [NSMutableData dataWithBytes:"\x01\xff\xfe" length:3];
    NSData *desc = CDID3UTF16(description);
    [body appendData:[desc subdataWithRange:NSMakeRange(3, desc.length - 3)]];
    uint8_t zero[2] = {0, 0};
    [body appendBytes:zero length:2];
    for (NSUInteger i = 0; i < value.length; i++) {
        unichar c = [value characterAtIndex:i];
        uint8_t bytes[2] = { (uint8_t)(c & 0xFF), (uint8_t)(c >> 8) };
        [body appendBytes:bytes length:2];
    }
    NSMutableData *frame = [NSMutableData dataWithData:[@"TXXX" dataUsingEncoding:NSASCIIStringEncoding]];
    CDID3AppendBE32(frame, (uint32_t)body.length);
    uint8_t flags[2] = {0, 0};
    [frame appendBytes:flags length:2];
    [frame appendData:body];
    return frame;
}

static NSData *CDID3BuildTag(NSDictionary<NSString *, NSString *> *fields, NSData *cover) {
    NSMutableData *frames = [NSMutableData data];
    void (^text)(NSString *, NSString *) = ^(NSString *identifier, NSString *value) {
        [frames appendData:CDID3TextFrame(identifier, value)];
    };
    text(@"TIT2", fields[@"TITLE"]);
    text(@"TPE1", fields[@"ARTIST"]);
    text(@"TALB", fields[@"ALBUM"]);
    text(@"TPE2", fields[@"ALBUMARTIST"]);
    if (fields[@"TRACKNUMBER"].length) {
        NSString *track = fields[@"TRACKNUMBER"];
        if (fields[@"TRACKTOTAL"].length) track = [NSString stringWithFormat:@"%@/%@", track, fields[@"TRACKTOTAL"]];
        text(@"TRCK", track);
    }
    text(@"TPOS", fields[@"DISCNUMBER"]);
    text(@"TYER", fields[@"DATE"]);
    text(@"TCON", fields[@"GENRE"]);
    text(@"TCOM", fields[@"COMPOSER"]);
    text(@"TPE3", fields[@"CONDUCTOR"]);
    text(@"TPUB", fields[@"LABEL"]);
    text(@"TCOP", fields[@"COPYRIGHT"]);
    text(@"TSRC", fields[@"ISRC"]);
    [frames appendData:CDID3UserFrame(@"UPC", fields[@"BARCODE"])];
    [frames appendData:CDID3UserFrame(@"PERFORMER", fields[@"PERFORMER"])];

    if (fields[@"LYRICS"].length) {
        NSMutableData *body = [NSMutableData dataWithBytes:"\x01eng" length:4];
        uint8_t empty[2] = {0xFF, 0xFE};
        [body appendBytes:empty length:2];
        uint8_t zero[2] = {0, 0};
        [body appendBytes:zero length:2];
        for (NSUInteger i = 0; i < [fields[@"LYRICS"] length]; i++) {
            unichar c = [fields[@"LYRICS"] characterAtIndex:i];
            uint8_t bytes[2] = { (uint8_t)(c & 0xFF), (uint8_t)(c >> 8) };
            [body appendBytes:bytes length:2];
        }
        NSMutableData *frame = [NSMutableData dataWithData:[@"USLT" dataUsingEncoding:NSASCIIStringEncoding]];
        CDID3AppendBE32(frame, (uint32_t)body.length);
        uint8_t flags[2] = {0, 0};
        [frame appendBytes:flags length:2];
        [frame appendData:body];
        [frames appendData:frame];
    }

    if (cover.length) {
        NSMutableData *body = [NSMutableData dataWithBytes:"\x00" length:1];
        BOOL png = cover.length > 4 && ((const uint8_t *)cover.bytes)[0] == 0x89;
        NSString *mime = png ? @"image/png" : @"image/jpeg";
        [body appendData:[mime dataUsingEncoding:NSASCIIStringEncoding]];
        uint8_t zero = 0;
        [body appendBytes:&zero length:1];
        uint8_t type = 3;
        [body appendBytes:&type length:1];
        [body appendBytes:&zero length:1];
        [body appendData:cover];
        NSMutableData *frame = [NSMutableData dataWithData:[@"APIC" dataUsingEncoding:NSASCIIStringEncoding]];
        CDID3AppendBE32(frame, (uint32_t)body.length);
        uint8_t flags[2] = {0, 0};
        [frame appendBytes:flags length:2];
        [frame appendData:body];
        [frames appendData:frame];
    }

    if (!frames.length) return [NSData data];
    NSMutableData *tag = [NSMutableData dataWithBytes:"ID3\x03\x00\x00" length:6];
    NSUInteger size = frames.length;
    uint8_t sync[4] = { (uint8_t)((size >> 21) & 0x7F), (uint8_t)((size >> 14) & 0x7F),
                        (uint8_t)((size >> 7) & 0x7F), (uint8_t)(size & 0x7F) };
    [tag appendBytes:sync length:4];
    [tag appendData:frames];
    return tag;
}

static BOOL CDID3WriteTags(NSString *path, NSDictionary<NSString *, NSString *> *fields, NSData *cover) {
    NSData *source = [NSData dataWithContentsOfFile:path];
    if (source.length < 12) return NO;
    BOOL little = [[source subdataWithRange:NSMakeRange(0, 4)] isEqualToData:[@"RIFF" dataUsingEncoding:NSASCIIStringEncoding]];
    BOOL aiff = [[source subdataWithRange:NSMakeRange(0, 4)] isEqualToData:[@"FORM" dataUsingEncoding:NSASCIIStringEncoding]];
    if (!little && !aiff) return NO;

    NSData *tag = CDID3BuildTag(fields, cover);
    if (!tag.length) return NO;

    NSMutableArray *chunks = [NSMutableArray array];
    NSUInteger offset = 12;
    const uint8_t *bytes = source.bytes;
    while (offset + 8 <= source.length) {
        NSString *identifier = [[NSString alloc] initWithData:[source subdataWithRange:NSMakeRange(offset, 4)]
                                                     encoding:NSASCIIStringEncoding];
        uint32_t size = little
            ? (uint32_t)(bytes[offset + 4] | (bytes[offset + 5] << 8) | (bytes[offset + 6] << 16) | ((uint32_t)bytes[offset + 7] << 24))
            : (uint32_t)((bytes[offset + 4] << 24) | (bytes[offset + 5] << 16) | (bytes[offset + 6] << 8) | bytes[offset + 7]);
        if (offset + 8 + size > source.length) return NO;
        if (![identifier isEqualToString:@"id3 "] && ![identifier isEqualToString:@"ID3 "]) {
            [chunks addObject:@[identifier, [source subdataWithRange:NSMakeRange(offset + 8, size)]]];
        }
        offset += 8 + size + (size % 2);
    }

    NSMutableData *output = [NSMutableData data];
    [output appendData:[source subdataWithRange:NSMakeRange(0, 8)]];
    [output appendData:[source subdataWithRange:NSMakeRange(8, 4)]];
    for (NSArray *chunk in chunks) {
        [output appendData:[chunk[0] dataUsingEncoding:NSASCIIStringEncoding]];
        NSUInteger size = [chunk[1] length];
        uint8_t sizeBytes[4];
        if (little) {
            sizeBytes[0] = (uint8_t)(size & 0xFF); sizeBytes[1] = (uint8_t)((size >> 8) & 0xFF);
            sizeBytes[2] = (uint8_t)((size >> 16) & 0xFF); sizeBytes[3] = (uint8_t)((size >> 24) & 0xFF);
        } else {
            sizeBytes[0] = (uint8_t)((size >> 24) & 0xFF); sizeBytes[1] = (uint8_t)((size >> 16) & 0xFF);
            sizeBytes[2] = (uint8_t)((size >> 8) & 0xFF); sizeBytes[3] = (uint8_t)(size & 0xFF);
        }
        [output appendBytes:sizeBytes length:4];
        [output appendData:chunk[1]];
        if (size % 2) { uint8_t zero = 0; [output appendBytes:&zero length:1]; }
    }
    NSString *chunkID = little ? @"id3 " : @"ID3 ";
    [output appendData:[chunkID dataUsingEncoding:NSASCIIStringEncoding]];
    NSUInteger tagSize = tag.length;
    uint8_t sizeBytes[4];
    if (little) {
        sizeBytes[0] = (uint8_t)(tagSize & 0xFF); sizeBytes[1] = (uint8_t)((tagSize >> 8) & 0xFF);
        sizeBytes[2] = (uint8_t)((tagSize >> 16) & 0xFF); sizeBytes[3] = (uint8_t)((tagSize >> 24) & 0xFF);
    } else {
        sizeBytes[0] = (uint8_t)((tagSize >> 24) & 0xFF); sizeBytes[1] = (uint8_t)((tagSize >> 16) & 0xFF);
        sizeBytes[2] = (uint8_t)((tagSize >> 8) & 0xFF); sizeBytes[3] = (uint8_t)(tagSize & 0xFF);
    }
    [output appendBytes:sizeBytes length:4];
    [output appendData:tag];
    if (tagSize % 2) { uint8_t zero = 0; [output appendBytes:&zero length:1]; }

    uint32_t total = (uint32_t)(output.length - 8);
    uint8_t totalBytes[4];
    if (little) {
        totalBytes[0] = (uint8_t)(total & 0xFF); totalBytes[1] = (uint8_t)((total >> 8) & 0xFF);
        totalBytes[2] = (uint8_t)((total >> 16) & 0xFF); totalBytes[3] = (uint8_t)((total >> 24) & 0xFF);
    } else {
        totalBytes[0] = (uint8_t)((total >> 24) & 0xFF); totalBytes[1] = (uint8_t)((total >> 16) & 0xFF);
        totalBytes[2] = (uint8_t)((total >> 8) & 0xFF); totalBytes[3] = (uint8_t)(total & 0xFF);
    }
    [output replaceBytesInRange:NSMakeRange(4, 4) withBytes:totalBytes];
    return [output writeToFile:path atomically:YES];
}
