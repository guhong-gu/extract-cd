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
- (void)refreshDrivesAndDisc:(BOOL)force;
- (void)openSettings:(id)sender;
- (void)checkForUpdates:(id)sender;
- (void)captureSnapshotTo:(NSString *)path;
- (void)revealOutput:(id)sender;
- (void)diagnostics:(id)sender;

@end
