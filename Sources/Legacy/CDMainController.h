#import <Cocoa/Cocoa.h>
#import "CDModels.h"
#import "CDRipper.h"
#import "CDUpdateManager.h"

@interface CDMainController : NSObject <NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, CDRipDelegate, CDUpdateDelegate>

@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, strong) NSMutableArray<CDDrive *> *drives;
@property (nonatomic, strong) CDDisc *disc;
@property (nonatomic, copy) NSString *outputPath;
@property (nonatomic) CDRipFormat format;
@property (nonatomic) CDRipEngine engine;
@property (nonatomic) NSInteger speedMultiple;
@property (nonatomic) BOOL makeCue;
@property (nonatomic) BOOL makeLog;
@property (nonatomic, copy) NSString *fileNamePattern;
@property (nonatomic, strong) CDMetadata *metadata;
@property (nonatomic) CDSampleRate sampleRate;
@property (nonatomic) CDBitDepth bitDepth;
@property (nonatomic) CDChannels channels;
@property (nonatomic) NSInteger aacBitrate;
@property (nonatomic) NSInteger flacQuality;
@property (nonatomic) BOOL normalizeAudio;
@property (nonatomic) BOOL keepRawWAV;
@property (nonatomic) CDQualityMode qualityMode;
@property (nonatomic) CDOutputLayout outputLayout;
@property (nonatomic) CDExistingPolicy existingPolicy;
@property (nonatomic) BOOL writeTags;
@property (nonatomic) BOOL embedCover;
@property (nonatomic, strong) NSPopUpButton *sampleRatePopup;
@property (nonatomic, strong) NSPopUpButton *bitDepthPopup;
@property (nonatomic, strong) NSPopUpButton *channelsPopup;
@property (nonatomic, strong) NSPopUpButton *qualityPopup;
@property (nonatomic, strong) NSPopUpButton *layoutPopup;
@property (nonatomic, strong) NSPopUpButton *policyPopup;
@property (nonatomic, strong) NSTextField *aacField;
@property (nonatomic, strong) NSPopUpButton *flacQualityPopup;
@property (nonatomic, strong) NSButton *normalizeCheck;
@property (nonatomic, strong) NSButton *keepRawCheck;
@property (nonatomic, strong) NSButton *writeTagsCheck;
@property (nonatomic, strong) NSButton *embedCoverCheck;
@property (nonatomic, strong) NSWindow *advancedWindow;
@property (nonatomic, strong) NSWindow *metadataWindow;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSTextField *> *metadataEditorFields;
@property (nonatomic, strong) NSImageView *metadataCoverView;
@property (nonatomic, strong) NSImage *coverImage;
@property (nonatomic) NSInteger readOffset;
@property (nonatomic, strong) NSButton *metadataButton;
@property (nonatomic, strong) NSTextField *metadataStatusLabel;
@property (nonatomic, strong) NSImageView *coverImageView;
@property (nonatomic, strong) NSTextField *fileNameField;
@property (nonatomic, strong) NSTextField *offsetField;
@property (nonatomic, strong) CDUpdateManager *updates;
@property (nonatomic) BOOL isRipping;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *selectedTracks;
@property (nonatomic, copy) NSString *lastOutput;

- (instancetype)initWithOptions:(NSDictionary *)options;
- (void)showWindow;
- (void)loadDemoDisc;
- (void)showPlayerWindow:(id)sender;
- (void)showInstallHelp:(id)sender;
- (void)checkFirstLaunchInstallNotice;
- (void)togglePlayback:(id)sender;
- (void)nextTrack:(id)sender;
- (void)previousTrack:(id)sender;
- (void)refreshDrivesAndDisc:(BOOL)force;
- (void)openSettings:(id)sender;
- (void)checkForUpdates:(id)sender;
- (void)captureSnapshotTo:(NSString *)path;
- (void)revealOutput:(id)sender;
- (void)diagnostics:(id)sender;

@end
