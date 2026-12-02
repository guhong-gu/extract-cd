#import <Foundation/Foundation.h>
#import "CDModels.h"

typedef NS_ENUM(NSInteger, CDRipFormat) {
    CDRipFormatFLAC = 0,
    CDRipFormatALAC,
    CDRipFormatAIFF,
    CDRipFormatWAV,
    CDRipFormatAAC
};

typedef NS_ENUM(NSInteger, CDRipEngine) {
    CDRipEngineAuto = 0,
    CDRipEngineVolume,
    CDRipEngineDirect
};

typedef NS_ENUM(NSInteger, CDSampleRate) {
    CDSampleRateSource = 0,
    CDSampleRate44100 = 44100,
    CDSampleRate48000 = 48000,
    CDSampleRate96000 = 96000
};

typedef NS_ENUM(NSInteger, CDBitDepth) {
    CDBitDepth16 = 16,
    CDBitDepth24 = 24
};

typedef NS_ENUM(NSInteger, CDChannels) {
    CDChannelsSource = 0,
    CDChannelsMono = 1,
    CDChannelsStereo = 2
};

typedef NS_ENUM(NSInteger, CDQualityMode) {
    CDQualityModeSecure = 0,
    CDQualityModeBurst
};

typedef NS_ENUM(NSInteger, CDOutputLayout) {
    CDOutputLayoutFlat = 0,
    CDOutputLayoutArtist,
    CDOutputLayoutAlbum,
    CDOutputLayoutArtistAlbum
};

typedef NS_ENUM(NSInteger, CDExistingPolicy) {
    CDExistingPolicySkip = 0,
    CDExistingPolicyOverwrite,
    CDExistingPolicyUniquify
};

typedef NS_ENUM(NSInteger, CDRipLogLevel) {
    CDRipLogInfo = 0,
    CDRipLogSuccess,
    CDRipLogWarning,
    CDRipLogError
};

@interface CDRipRequest : NSObject
@property (nonatomic, strong) CDDisc *disc;
@property (nonatomic, strong) NSArray<CDTrack *> *tracks;
@property (nonatomic, copy) NSString *album;
@property (nonatomic, copy) NSString *artist;
@property (nonatomic, strong) NSURL *outputDirectory;
@property (nonatomic) CDRipFormat format;
@property (nonatomic) NSInteger speedMultiple;
@property (nonatomic) CDRipEngine engine;
@property (nonatomic) NSInteger driveIndex;
@property (nonatomic, copy) NSString *driveName;
@property (nonatomic, copy) NSString *mountPath;
@property (nonatomic, copy) NSString *deviceBSD;
@property (nonatomic) BOOL makeCue;
@property (nonatomic) BOOL makeLog;
@property (nonatomic) BOOL isDemo;
@property (nonatomic, copy) NSString *fileNamePattern;
@property (nonatomic) NSInteger readOffset;
@property (nonatomic, strong) CDMetadata *metadata;
@property (nonatomic) CDSampleRate sampleRate;
@property (nonatomic) CDBitDepth bitDepth;
@property (nonatomic) CDChannels channels;
@property (nonatomic) NSInteger aacBitrate;
@property (nonatomic) NSInteger flacQuality;
@property (nonatomic) BOOL normalize;
@property (nonatomic) BOOL keepRawWAV;
@property (nonatomic) CDQualityMode qualityMode;
@property (nonatomic) NSInteger securePasses;
@property (nonatomic) BOOL secureStrict;
@property (nonatomic) CDOutputLayout outputLayout;
@property (nonatomic) CDExistingPolicy existingPolicy;
@property (nonatomic) BOOL writeTags;
@property (nonatomic) BOOL embedCover;
@property (nonatomic, strong) NSData *coverData;
@end

@interface CDRipArtifact : NSObject
@property (nonatomic, strong) CDTrack *track;
@property (nonatomic, strong) NSURL *url;
@property (nonatomic, copy) NSString *sha1;
@property (nonatomic) long long bytes;
@property (nonatomic) NSInteger errors;
@property (nonatomic) uint32_t crc32;
@property (nonatomic) BOOL verified;
@property (nonatomic) BOOL hasVerify;
@end

@protocol CDRipDelegate <NSObject>
- (void)ripperLog:(NSString *)text level:(CDRipLogLevel)level;
- (void)ripperTrack:(NSInteger)number progress:(double)progress;
- (void)ripperTrack:(NSInteger)number state:(CDTrackState)state note:(NSString *)note;
- (void)ripperOverall:(double)progress;
- (void)ripperStatus:(NSString *)status;
- (void)ripperFinished:(BOOL)success message:(NSString *)message artifacts:(NSArray<CDRipArtifact *> *)artifacts;
@end

@interface CDRipper : NSObject
- (void)startWithRequest:(CDRipRequest *)request delegate:(id<CDRipDelegate>)delegate;
- (void)cancel;
+ (NSString *)formatTitle:(CDRipFormat)format;
+ (NSString *)formatExtension:(CDRipFormat)format;
+ (NSString *)engineTitle:(CDRipEngine)engine;
@end
