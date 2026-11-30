#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, CDDiscSource) {
    CDDiscSourceMounted = 0,
    CDDiscSourceDirect,
    CDDiscSourceDemo
};

typedef NS_ENUM(NSInteger, CDTrackState) {
    CDTrackStateIdle = 0,
    CDTrackStateWorking,
    CDTrackStateDone,
    CDTrackStateWarning,
    CDTrackStateFailed
};

@interface CDDrive : NSObject
@property (nonatomic) NSInteger index;
@property (nonatomic, copy) NSString *vendor;
@property (nonatomic, copy) NSString *product;
@property (nonatomic, copy) NSString *revision;
@property (nonatomic, copy) NSString *bsd;
@property (nonatomic) BOOL hasMedia;

- (NSString *)displayName;
- (NSString *)detail;
@end

@interface CDTrack : NSObject
@property (nonatomic) NSInteger number;
@property (nonatomic, copy) NSString *title;
@property (nonatomic) NSInteger startLBA;
@property (nonatomic) NSInteger frames;
@property (nonatomic) BOOL isAudio;
@property (nonatomic, strong) NSURL *sourceURL;

@property (nonatomic) CDTrackState state;
@property (nonatomic) double progress;
@property (nonatomic, copy) NSString *note;
@property (nonatomic, copy) NSString *sha1;

- (double)duration;
- (NSString *)durationText;
@end

@interface CDDisc : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *mountPath;
@property (nonatomic, copy) NSString *deviceBSD;
@property (nonatomic, strong) NSArray<CDTrack *> *tracks;
@property (nonatomic) CDDiscSource source;
@property (nonatomic) double totalDuration;
@property (nonatomic) NSInteger leadoutLBA;

- (NSString *)totalDurationText;
- (NSString *)signature;
- (NSArray<CDTrack *> *)audioTracks;
@end

@interface CDMetadata : NSObject
@property (nonatomic, copy) NSString *album;
@property (nonatomic, copy) NSString *artist;
@property (nonatomic, copy) NSString *albumArtist;
@property (nonatomic, copy) NSString *year;
@property (nonatomic, copy) NSString *genre;
@property (nonatomic, copy) NSString *composer;
@property (nonatomic, copy) NSString *conductor;
@property (nonatomic, copy) NSString *performer;
@property (nonatomic, copy) NSString *label;
@property (nonatomic, copy) NSString *copyright;
@property (nonatomic, copy) NSString *isrc;
@property (nonatomic, copy) NSString *upc;
@property (nonatomic, copy) NSString *discNumber;
@property (nonatomic, copy) NSString *lyrics;
- (NSString *)albumArtistOrArtist;
@end

@interface CDDemoData : NSObject
+ (CDDisc *)disc;
@end

NSString *CDFormattedDuration(double seconds);
NSString *CDFormattedBytes(long long bytes);
NSString *CDSafeFileName(NSString *raw);
