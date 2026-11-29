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
@end

@interface CDRipArtifact : NSObject
@property (nonatomic, strong) CDTrack *track;
@property (nonatomic, strong) NSURL *url;
@property (nonatomic, copy) NSString *sha1;
@property (nonatomic) long long bytes;
@property (nonatomic) NSInteger errors;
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
