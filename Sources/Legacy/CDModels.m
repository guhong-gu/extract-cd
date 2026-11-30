#import "CDModels.h"

@implementation CDDrive

- (NSString *)displayName {
    NSMutableArray *parts = [NSMutableArray array];
    if (self.vendor.length) [parts addObject:[self.vendor stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]];
    if (self.product.length) [parts addObject:[self.product stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]];
    if (parts.count == 0) return [NSString stringWithFormat:@"光驱 %ld", (long)(self.index + 1)];
    return [parts componentsJoinedByString:@" "];
}

- (NSString *)detail {
    NSMutableArray *parts = [NSMutableArray array];
    if (self.bsd.length) [parts addObject:self.bsd];
    [parts addObject:self.hasMedia ? @"已插入光盘" : @"无光盘"];
    return [parts componentsJoinedByString:@" · "];
}

@end

@implementation CDTrack

- (double)duration {
    return self.frames > 0 ? (double)self.frames / 75.0 : 0;
}

- (NSString *)durationText {
    return CDFormattedDuration(self.duration);
}

@end

@implementation CDDisc

- (NSString *)totalDurationText {
    return CDFormattedDuration(self.totalDuration);
}

- (NSArray<CDTrack *> *)audioTracks {
    NSMutableArray *result = [NSMutableArray array];
    for (CDTrack *track in self.tracks) {
        if (track.isAudio) [result addObject:track];
    }
    return result;
}

- (NSString *)signature {
    return [NSString stringWithFormat:@"%@|%@|%lu|%.0f",
            self.mountPath ?: @"-",
            self.deviceBSD ?: @"-",
            (unsigned long)self.tracks.count,
            self.totalDuration];
}

@end

@implementation CDDemoData
+ (CDDisc *)disc {
    NSArray *titles = @[@"Opening Lines", @"Neon Harbour", @"Slow Motion", @"Paper Planes",
                        @"Midnight Drive", @"Velvet Room", @"Ocean Floor", @"Afterglow",
                        @"Static Bloom", @"Homecoming", @"Last Train", @"Outro"];
    NSArray *durations = @[@192, @231, @178, @245, @203, @256, @187, @224, @169, @238, @212, @141];
    NSMutableArray *tracks = [NSMutableArray array];
    double total = 0;
    for (NSUInteger i = 0; i < titles.count; i++) {
        CDTrack *track = [[CDTrack alloc] init];
        track.number = (NSInteger)i + 1;
        track.title = titles[i];
        track.frames = (NSInteger)([durations[i] doubleValue] * 75.0);
        track.isAudio = YES;
        total += track.duration;
        [tracks addObject:track];
    }
    CDDisc *disc = [[CDDisc alloc] init];
    disc.name = @"The Demo Sessions";
    disc.tracks = tracks;
    disc.source = CDDiscSourceDemo;
    disc.totalDuration = total;
    return disc;
}
@end

NSString *CDFormattedDuration(double seconds) {
    if (!(seconds > 0)) return @"--:--";
    NSInteger total = (NSInteger)llround(seconds);
    return [NSString stringWithFormat:@"%ld:%02ld", (long)(total / 60), (long)(total % 60)];
}

NSString *CDFormattedBytes(long long bytes) {
    if (bytes >= 1024LL * 1024LL * 1024LL) {
        return [NSString stringWithFormat:@"%.1f GB", (double)bytes / (1024.0 * 1024.0 * 1024.0)];
    }
    return [NSString stringWithFormat:@"%.1f MB", (double)bytes / (1024.0 * 1024.0)];
}

NSString *CDSafeFileName(NSString *raw) {
    NSString *text = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (text.length == 0) return @"未命名";

    NSArray *illegal = @[@"/", @"\\", @":", @"*", @"?", @"\"", @"<", @">", @"|"];
    for (NSString *token in illegal) {
        text = [text stringByReplacingOccurrencesOfString:token withString:@"-"];
    }
    while ([text rangeOfString:@"--"].location != NSNotFound) {
        text = [text stringByReplacingOccurrencesOfString:@"--" withString:@"-"];
    }
    text = [text stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" .-"]];
    if (text.length > 90) text = [text substringToIndex:90];
    return text.length ? text : @"未命名";
}

@implementation CDMetadata
- (NSString *)albumArtistOrArtist {
    if (self.albumArtist.length) return self.albumArtist;
    return self.artist ?: @"";
}
@end
