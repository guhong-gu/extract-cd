#import <Foundation/Foundation.h>

@protocol CDUpdateDelegate <NSObject>
@optional
- (void)updateStatusChanged:(NSString *)status;
- (void)updateAvailableVersion:(NSString *)version
                         notes:(NSString *)notes
                     assetName:(NSString *)assetName
                   downloadURL:(NSURL *)downloadURL
                       pageURL:(NSURL *)pageURL;
- (void)updateDownloadProgress:(double)progress;
- (void)updateInstalling:(BOOL)installing;
@end

@interface CDUpdateManager : NSObject {
    NSString *_currentVersion;
}

@property (nonatomic) BOOL autoCheck;
@property (nonatomic, readonly) NSString *currentVersion;
@property (nonatomic, copy) NSString *versionOverride;
@property (nonatomic, readonly) NSString *status;
@property (nonatomic, readonly, getter=isChecking) BOOL checking;
@property (nonatomic, readonly, getter=isInstalling) BOOL installing;
@property (nonatomic, weak) id<CDUpdateDelegate> delegate;
@property (nonatomic, readonly) NSString *availableVersion;
@property (nonatomic, readonly) NSURL *availableDownloadURL;
@property (nonatomic, readonly) NSString *availableAssetName;

- (void)autoCheckIfNeeded;
- (void)checkManual:(BOOL)manual;
- (void)installUpdate;
- (void)openReleasePage;
- (void)checkFromJSONPath:(NSString *)path;

+ (BOOL)isNewer:(NSString *)candidate than:(NSString *)current;
+ (NSString *)normalizeVersion:(NSString *)tag;

@end
