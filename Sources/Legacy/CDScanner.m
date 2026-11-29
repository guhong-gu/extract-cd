#import "CDScanner.h"
#import <AudioToolbox/AudioToolbox.h>
#import <sys/mount.h>
#import <sys/param.h>
#include "cd_drive.h"

@implementation CDAudioMount
- (NSString *)bsd {
    return self.device.lastPathComponent ?: @"";
}
@end

@implementation CDScanner

+ (NSArray<CDDrive *> *)drives {
    cd_drives_rescan();
    int count = cd_drive_count();
    NSMutableArray *result = [NSMutableArray array];
    for (int i = 0; i < count; i++) {
        CDDrive *drive = [[CDDrive alloc] init];
        drive.index = i;
        drive.vendor = [self stringFromC:cd_drive_vendor(i)];
        drive.product = [self stringFromC:cd_drive_product(i)];
        drive.revision = [self stringFromC:cd_drive_revision(i)];
        drive.bsd = [self stringFromC:cd_drive_bsd(i)];
        drive.hasMedia = cd_drive_media_present(i) != 0;
        [result addObject:drive];
    }
    return result;
}

+ (NSString *)stringFromC:(const char *)text {
    return text ? [NSString stringWithUTF8String:text] : @"";
}

+ (NSArray<CDAudioMount *> *)audioMounts {
    struct statfs *mounts = NULL;
    int count = getmntinfo(&mounts, MNT_NOWAIT);
    NSMutableArray *result = [NSMutableArray array];
    for (int i = 0; i < count; i++) {
        struct statfs entry = mounts[i];
        NSString *type = [NSString stringWithUTF8String:entry.f_fstypename];
        if (![type isEqualToString:@"cddafs"] && ![type isEqualToString:@"cdda"]) continue;

        CDAudioMount *mount = [[CDAudioMount alloc] init];
        mount.mountPath = [NSString stringWithUTF8String:entry.f_mntonname];
        mount.device = [NSString stringWithUTF8String:entry.f_mntfromname];
        mount.volumeName = mount.mountPath.lastPathComponent;
        [result addObject:mount];
    }
    return result;
}

+ (BOOL)isAudioFile:(NSURL *)url {
    NSString *ext = url.pathExtension.lowercaseString;
    return [ext isEqualToString:@"aiff"] || [ext isEqualToString:@"aif"] ||
           [ext isEqualToString:@"aifc"] || [ext isEqualToString:@"wav"];
}

+ (CDDisc *)discFromMount:(CDAudioMount *)mount {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *entries = [fm contentsOfDirectoryAtURL:[NSURL fileURLWithPath:mount.mountPath]
                         includingPropertiesForKeys:nil
                                            options:NSDirectoryEnumerationSkipsHiddenFiles
                                              error:NULL];
    if (!entries) return nil;

    NSMutableArray *files = [NSMutableArray array];
    for (NSURL *url in entries) {
        if ([self isAudioFile:url]) [files addObject:url];
    }
    if (files.count == 0) return nil;

    [files sortUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
        return [a.lastPathComponent localizedStandardCompare:b.lastPathComponent];
    }];

    NSDictionary *cdText = [self cdTextTitles];
    NSMutableArray *tracks = [NSMutableArray array];
    double total = 0;
    for (NSUInteger i = 0; i < files.count; i++) {
        NSURL *url = files[i];
        NSInteger number = (NSInteger)i + 1;
        CDTrack *track = [[CDTrack alloc] init];
        track.number = number;
        track.title = [self cleanTitle:url.lastPathComponent.stringByDeletingPathExtension number:number];
        NSString *text = cdText[@(number)];
        if (text.length) track.title = text;
        track.sourceURL = url;
        track.isAudio = YES;

        double duration = [self durationOfAudioFile:url];
        track.frames = (NSInteger)llround(duration * 75.0);
        total += duration;
        [tracks addObject:track];
    }

    CDDisc *disc = [[CDDisc alloc] init];
    disc.name = mount.volumeName.length ? mount.volumeName : @"音频 CD";
    disc.mountPath = mount.mountPath;
    disc.deviceBSD = mount.bsd;
    disc.tracks = tracks;
    disc.source = CDDiscSourceMounted;
    disc.totalDuration = total;
    return [self enrichDiscWithTOC:disc];
}

+ (double)durationOfAudioFile:(NSURL *)url {
    AudioFileID fileID = NULL;
    OSStatus status = AudioFileOpenURL((__bridge CFURLRef)url, kAudioFileReadPermission, 0, &fileID);
    if (status != noErr) {
        status = AudioFileOpenURL((__bridge CFURLRef)url, kAudioFileReadPermission, kAudioFileAIFFType, &fileID);
    }
    if (status != noErr || !fileID) return 0;

    Float64 duration = 0;
    UInt32 size = sizeof(duration);
    if (AudioFileGetProperty(fileID, kAudioFilePropertyEstimatedDuration, &size, &duration) != noErr) {
        duration = 0;
    }
    AudioFileClose(fileID);
    return duration > 0 ? duration : 0;
}

+ (CDDisc *)directDiscForDrive:(CDDrive *)drive {
    if (cd_open((int)drive.index) != CD_OK) return nil;

    cd_toc toc;
    memset(&toc, 0, sizeof(toc));
    int status = cd_read_toc(&toc);
    if (status != CD_OK) {
        cd_close();
        return nil;
    }

    int count = cd_toc_count(&toc);
    NSDictionary *cdText = [self cdTextTitles];
    NSMutableArray *tracks = [NSMutableArray array];
    double total = 0;

    for (int i = 0; i < count; i++) {
        int number = cd_toc_number(&toc, i);
        int start = cd_toc_start(&toc, i);
        int end = cd_toc_end(&toc, i);
        int isAudio = cd_toc_is_audio(&toc, i);
        if (!isAudio) continue;

        CDTrack *track = [[CDTrack alloc] init];
        track.number = number;
        track.startLBA = start;
        track.frames = MAX(0, end - start + 1);
        track.isAudio = YES;
        track.title = [NSString stringWithFormat:@"Track %02d", number];
        NSString *text = cdText[@(number)];
        if (text.length) track.title = text;
        total += track.duration;
        [tracks addObject:track];
    }

    cd_close();
    if (tracks.count == 0) return nil;

    CDDisc *disc = [[CDDisc alloc] init];
    disc.name = @"音频 CD";
    disc.deviceBSD = drive.bsd;
    disc.tracks = tracks;
    disc.source = CDDiscSourceDirect;
    disc.totalDuration = total;
    disc.leadoutLBA = cd_toc_leadout(&toc);
    return disc;
}

+ (CDDisc *)enrichDiscWithTOC:(CDDisc *)disc {
    if (!disc.deviceBSD.length) return disc;
    CDDrive *drive = nil;
    for (CDDrive *candidate in [self drives]) {
        if ([candidate.bsd isEqualToString:disc.deviceBSD]) { drive = candidate; break; }
    }
    if (!drive) return disc;
    if (cd_open((int)drive.index) != CD_OK) return disc;

    cd_toc toc;
    memset(&toc, 0, sizeof(toc));
    if (cd_read_toc(&toc) != CD_OK) {
        cd_close();
        return disc;
    }

    int count = cd_toc_count(&toc);
    NSMutableDictionary *byNumber = [NSMutableDictionary dictionary];
    for (int i = 0; i < count; i++) {
        byNumber[@(cd_toc_number(&toc, i))] = @{ @"start": @(cd_toc_start(&toc, i)),
                                                  @"frames": @(MAX(0, cd_toc_end(&toc, i) - cd_toc_start(&toc, i) + 1)) };
    }
    disc.leadoutLBA = cd_toc_leadout(&toc);
    cd_close();

    NSInteger matched = 0;
    for (CDTrack *track in disc.tracks) {
        NSDictionary *info = byNumber[@(track.number)];
        if (info) {
            track.startLBA = [info[@"start"] integerValue];
            track.frames = [info[@"frames"] integerValue];
            matched++;
        }
    }
    return matched == (NSInteger)disc.tracks.count ? disc : disc;
}

+ (NSDictionary<NSNumber *, NSString *> *)cdTextTitles {
    NSTask *task = [[NSTask alloc] init];
    task.launchPath = @"/usr/bin/drutil";
    task.arguments = @[@"-drive", @"1", @"cdtext"];
    NSPipe *pipe = [NSPipe pipe];
    task.standardOutput = pipe;
    task.standardError = pipe;

    NSMutableDictionary *titles = [NSMutableDictionary dictionary];
    @try {
        [task launch];
        NSData *data = [pipe.fileHandleForReading readDataToEndOfFile];
        [task waitUntilExit];
        if (task.terminationStatus != 0 || data.length == 0) return titles;

        NSString *output = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (!output.length) return titles;

        NSArray *patterns = @[@"^(?:track|曲目|音轨)\\s*0*(\\d{1,2})\\s*[:\\-–\\.]\\s*(.+)$",
                              @"^0*(\\d{1,2})\\s*[:\\-–\\.]\\s*(.+)$"];
        for (NSString *line in [output componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
            NSString *trimmed = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            if (!trimmed.length) continue;
            for (NSString *pattern in patterns) {
                NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:pattern
                                                                                       options:NSRegularExpressionCaseInsensitive
                                                                                         error:NULL];
                NSTextCheckingResult *match = [regex firstMatchInString:trimmed options:0
                                                                  range:NSMakeRange(0, trimmed.length)];
                if (!match || match.numberOfRanges < 3) continue;
                NSString *numberText = [trimmed substringWithRange:[match rangeAtIndex:1]];
                NSString *title = [[trimmed substringWithRange:[match rangeAtIndex:2]]
                                    stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                NSInteger number = numberText.integerValue;
                if (number >= 1 && number <= 99 && title.length && !titles[@(number)]) {
                    titles[@(number)] = title;
                }
                break;
            }
        }
    } @catch (NSException *exception) {
        return titles;
    }
    return titles;
}

+ (NSString *)cleanTitle:(NSString *)raw number:(NSInteger)number {
    NSString *text = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (!text.length) return [NSString stringWithFormat:@"Track %02ld", (long)number];

    NSRegularExpression *placeholder = [NSRegularExpression regularExpressionWithPattern:
        @"^(track|曲目|音轨|audio)\\s*[-_ ]?\\d{1,2}$" options:NSRegularExpressionCaseInsensitive error:NULL];
    if ([placeholder firstMatchInString:text options:0 range:NSMakeRange(0, text.length)]) {
        return [NSString stringWithFormat:@"Track %02ld", (long)number];
    }

    NSRegularExpression *prefix = [NSRegularExpression regularExpressionWithPattern:@"^\\d{1,2}\\s*[-_.]?\\s*"
                                                                            options:0 error:NULL];
    NSTextCheckingResult *match = [prefix firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
    if (match && match.range.location == 0) {
        NSString *stripped = [[text substringFromIndex:NSMaxRange(match.range)]
                              stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (stripped.length) text = stripped;
    }

    if (!text.length) return [NSString stringWithFormat:@"Track %02ld", (long)number];
    return text;
}

@end
