#import "CDMusicBrainz.h"
#import <CommonCrypto/CommonDigest.h>

static NSString *const kCDMusicBrainzAgent = @"ExtractCDLegacy/1.7.0 (https://github.com/guhong-gu/extract-cd)";

@interface CDMusicBrainzMatch ()
@end

@implementation CDMusicBrainzMatch
@end

@implementation CDMusicBrainz

+ (NSString *)discIDForDisc:(CDDisc *)disc {
    if (!disc || disc.leadoutLBA <= 0) return nil;

    NSMutableArray<CDTrack *> *tracks = [NSMutableArray array];
    for (CDTrack *track in disc.tracks) {
        if (track.isAudio) [tracks addObject:track];
    }
    if (tracks.count == 0) return nil;
    [tracks sortUsingComparator:^NSComparisonResult(CDTrack *a, CDTrack *b) {
        return a.number < b.number ? NSOrderedAscending : (a.number > b.number ? NSOrderedDescending : NSOrderedSame);
    }];

    CDTrack *first = tracks.firstObject;
    CDTrack *last = tracks.lastObject;
    NSMutableString *text = [NSMutableString stringWithFormat:@"%02lX%02lX%08lX",
                             (long)first.number, (long)last.number, (long)(disc.leadoutLBA + 150)];
    for (NSInteger number = 1; number <= 99; number++) {
        CDTrack *found = nil;
        for (CDTrack *track in tracks) {
            if (track.number == number) { found = track; break; }
        }
        if (found) {
            [text appendFormat:@"%08lX", (long)(found.startLBA + 150)];
        } else {
            [text appendString:@"00000000"];
        }
    }

    unsigned char digest[CC_SHA1_DIGEST_LENGTH];
    CC_SHA1(text.UTF8String, (CC_LONG)strlen(text.UTF8String), digest);
    NSData *data = [NSData dataWithBytes:digest length:sizeof(digest)];
    NSString *base64 = [data base64EncodedStringWithOptions:0];
    base64 = [base64 stringByReplacingOccurrencesOfString:@"+" withString:@"."];
    base64 = [base64 stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    base64 = [base64 stringByReplacingOccurrencesOfString:@"=" withString:@"-"];
    return base64;
}

+ (void)lookupDisc:(CDDisc *)disc completion:(void (^)(CDMusicBrainzMatch *, NSError *))completion {
    NSString *discID = [self discIDForDisc:disc];
    if (!discID) {
        NSError *error = [NSError errorWithDomain:@"CDMusicBrainz" code:1
                                         userInfo:@{NSLocalizedDescriptionKey: @"无法计算 Disc ID：TOC 不完整"}];
        completion(nil, error);
        return;
    }

    NSString *encoded = [discID stringByAddingPercentEncodingWithAllowedCharacters:
                         [NSCharacterSet URLPathAllowedCharacterSet]] ?: discID;
    NSString *urlString = [NSString stringWithFormat:
        @"https://musicbrainz.org/ws/2/discid/%@?fmt=json&inc=recordings%%2Bartist-credits%%2Blabels%%2Bgenres", encoded];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlString]];
    [request setValue:kCDMusicBrainzAgent forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    request.timeoutInterval = 20;

    [[[NSURLSession sharedSession] dataTaskWithRequest:request
                                     completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error) {
            NSError *wrapped = [NSError errorWithDomain:@"CDMusicBrainz" code:2
                                               userInfo:@{NSLocalizedDescriptionKey:
                                                              [NSString stringWithFormat:@"网络错误：%@", error.localizedDescription]}];
            completion(nil, wrapped);
            return;
        }
        NSInteger status = [(NSHTTPURLResponse *)response statusCode];
        if (status == 404) {
            NSError *wrapped = [NSError errorWithDomain:@"CDMusicBrainz" code:3
                                               userInfo:@{NSLocalizedDescriptionKey: @"MusicBrainz 中没有这张光盘的记录"}];
            completion(nil, wrapped);
            return;
        }
        if (status < 200 || status >= 300) {
            NSError *wrapped = [NSError errorWithDomain:@"CDMusicBrainz" code:status
                                               userInfo:@{NSLocalizedDescriptionKey:
                                                              [NSString stringWithFormat:@"MusicBrainz 请求失败（HTTP %ld）", (long)status]}];
            completion(nil, wrapped);
            return;
        }

        NSError *jsonError = nil;
        NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError];
        if (![json isKindOfClass:[NSDictionary class]]) {
            NSError *wrapped = [NSError errorWithDomain:@"CDMusicBrainz" code:4
                                               userInfo:@{NSLocalizedDescriptionKey: @"MusicBrainz 返回数据无法解析"}];
            completion(nil, wrapped);
            return;
        }

        NSArray *releases = json[@"releases"];
        if (![releases isKindOfClass:[NSArray class]] || releases.count == 0) {
            NSError *wrapped = [NSError errorWithDomain:@"CDMusicBrainz" code:5
                                               userInfo:@{NSLocalizedDescriptionKey: @"MusicBrainz 中没有这张光盘的记录"}];
            completion(nil, wrapped);
            return;
        }

        NSInteger audioCount = disc.audioTracks.count;
        NSDictionary *chosen = releases.firstObject;
        for (NSDictionary *release in releases) {
            NSInteger total = 0;
            for (NSDictionary *medium in release[@"media"] ?: @[]) {
                total += [medium[@"track-count"] integerValue];
            }
            if (total == audioCount) { chosen = release; break; }
        }

        CDMusicBrainzMatch *match = [[CDMusicBrainzMatch alloc] init];
        match.releaseID = chosen[@"id"] ?: @"";
        match.album = chosen[@"title"] ?: @"";
        NSMutableString *artist = [NSMutableString string];
        for (NSDictionary *credit in chosen[@"artist-credit"] ?: @[]) {
            [artist appendString:credit[@"name"] ?: @""];
            [artist appendString:credit[@"joinphrase"] ?: @""];
        }
        if (artist.length == 0) {
            artist = [NSMutableString stringWithString:(chosen[@"artist"] ?: @{})[@"name"] ?: @""];
        }
        match.artist = artist;
        if ([chosen[@"date"] isKindOfClass:[NSString class]] && [chosen[@"date"] length] >= 4) {
            match.year = [chosen[@"date"] substringToIndex:4];
        }
        NSArray *genres = chosen[@"genres"];
        if ([genres isKindOfClass:[NSArray class]] && genres.count) {
            match.genre = genres.firstObject[@"name"] ?: @"";
        } else {
            NSArray *tags = chosen[@"tags"];
            if ([tags isKindOfClass:[NSArray class]] && tags.count) {
                match.genre = tags.firstObject[@"name"] ?: @"";
            }
        }
        NSArray *labels = chosen[@"label-info"];
        if ([labels isKindOfClass:[NSArray class]] && labels.count) {
            match.label = labels.firstObject[@"label"][@"name"] ?: @"";
        }
        match.upc = [chosen[@"barcode"] isKindOfClass:[NSString class]] ? chosen[@"barcode"] : @"";

        NSMutableDictionary *titles = [NSMutableDictionary dictionary];
        NSInteger fallback = 1;
        for (NSDictionary *medium in chosen[@"media"] ?: @[]) {
            for (NSDictionary *track in medium[@"tracks"] ?: @[]) {
                NSInteger number = [track[@"number"] integerValue];
                if (number <= 0) number = fallback;
                NSString *title = track[@"title"];
                if (!title.length) title = (track[@"recording"] ?: @{})[@"title"];
                if (title.length) titles[@(number)] = title;
                fallback += 1;
            }
        }
        match.trackTitles = titles;

        if (match.album.length == 0) {
            NSError *wrapped = [NSError errorWithDomain:@"CDMusicBrainz" code:6
                                               userInfo:@{NSLocalizedDescriptionKey: @"MusicBrainz 返回的专辑信息为空"}];
            completion(nil, wrapped);
            return;
        }
        completion(match, nil);
    }] resume];
}

+ (void)fetchCoverForRelease:(NSString *)releaseID completion:(void (^)(NSData *))completion {
    if (!releaseID.length) { completion(nil); return; }
    NSString *urlString = [NSString stringWithFormat:@"https://coverartarchive.org/release/%@/front-500", releaseID];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlString]];
    [request setValue:kCDMusicBrainzAgent forHTTPHeaderField:@"User-Agent"];
    request.timeoutInterval = 30;

    [[[NSURLSession sharedSession] dataTaskWithRequest:request
                                     completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger status = [(NSHTTPURLResponse *)response statusCode];
        if (!error && status >= 200 && status < 300 && data.length) {
            completion(data);
        } else {
            completion(nil);
        }
    }] resume];
}

@end
