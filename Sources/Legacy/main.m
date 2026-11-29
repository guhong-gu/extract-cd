#import <Cocoa/Cocoa.h>
#import "CDAppDelegate.h"
#import "CDMainController.h"
#import "CDScanner.h"
#import "CDRipper.h"
#import "CDUpdateManager.h"
#import "CDMusicBrainz.h"

static NSMutableDictionary *CDParseArguments(NSArray<NSString *> *arguments) {
    NSMutableDictionary *options = [NSMutableDictionary dictionary];
    for (NSUInteger i = 1; i < arguments.count; i++) {
        NSString *arg = arguments[i];
        if ([arg isEqualToString:@"--demo"]) {
            options[@"demo"] = @YES;
        } else if ([arg isEqualToString:@"--probe"]) {
            options[@"probe"] = @YES;
        } else if ([arg isEqualToString:@"--snapshot"] && i + 1 < arguments.count) {
            options[@"snapshot"] = arguments[++i];
        } else if ([arg isEqualToString:@"--selftest"] && i + 1 < arguments.count) {
            options[@"selftest"] = arguments[++i];
        } else if ([arg isEqualToString:@"--format"] && i + 1 < arguments.count) {
            options[@"format"] = arguments[++i];
        } else if ([arg isEqualToString:@"--check-update"]) {
            options[@"checkUpdate"] = @YES;
        } else if ([arg isEqualToString:@"--check-update-json"] && i + 1 < arguments.count) {
            options[@"checkUpdateJSON"] = arguments[++i];
            options[@"checkUpdate"] = @YES;
        } else if ([arg isEqualToString:@"--current-version"] && i + 1 < arguments.count) {
            options[@"currentVersion"] = arguments[++i];
        } else if ([arg isEqualToString:@"--version-test"]) {
            options[@"versionTest"] = @YES;
        } else if ([arg isEqualToString:@"--mb-test"]) {
            options[@"mbTest"] = @YES;
        } else if ([arg isEqualToString:@"--appearance"] && i + 1 < arguments.count) {
            options[@"appearance"] = arguments[++i];
        }
    }
    return options;
}

static CDRipFormat CDParseFormat(NSString *name) {
    NSString *text = name.lowercaseString;
    if ([text isEqualToString:@"alac"]) return CDRipFormatALAC;
    if ([text isEqualToString:@"aiff"]) return CDRipFormatAIFF;
    if ([text isEqualToString:@"wav"]) return CDRipFormatWAV;
    if ([text isEqualToString:@"aac"]) return CDRipFormatAAC;
    return CDRipFormatFLAC;
}

static void CDRunLoopUntil(BOOL (^condition)(void), NSTimeInterval timeout) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while (!condition() && [deadline timeIntervalSinceNow] > 0) {
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode
                                 beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
    }
}

@interface CDSelfTestDelegate : NSObject <CDRipDelegate>
@property (nonatomic) BOOL finished;
@property (nonatomic) BOOL success;
@property (nonatomic, strong) NSString *message;
@property (nonatomic, strong) NSArray *artifacts;
@end

@implementation CDSelfTestDelegate

- (void)ripperLog:(NSString *)text level:(CDRipLogLevel)level {
    NSLog(@"[%ld] %@", (long)level, text);
}

- (void)ripperTrack:(NSInteger)number progress:(double)progress {}
- (void)ripperTrack:(NSInteger)number state:(CDTrackState)state note:(NSString *)note {}
- (void)ripperOverall:(double)progress {}
- (void)ripperStatus:(NSString *)status {}

- (void)ripperFinished:(BOOL)success message:(NSString *)message artifacts:(NSArray<CDRipArtifact *> *)artifacts {
    self.finished = YES;
    self.success = success;
    self.message = message;
    self.artifacts = artifacts;
}

@end

static int CDRunProbe(void) {
    NSArray<CDDrive *> *drives = [CDScanner drives];
    printf("drives: %lu\n", (unsigned long)drives.count);
    for (CDDrive *drive in drives) {
        printf("  [%ld] %s bsd=%s media=%d\n", (long)drive.index,
               drive.displayName.UTF8String, drive.bsd.UTF8String, drive.hasMedia ? 1 : 0);
    }
    NSArray<CDAudioMount *> *mounts = [CDScanner audioMounts];
    printf("mounts: %lu\n", (unsigned long)mounts.count);
    for (CDAudioMount *mount in mounts) {
        printf("  %s device=%s\n", mount.mountPath.UTF8String, mount.device.UTF8String);
    }
    CDDisc *disc = nil;
    if (mounts.count) disc = [CDScanner discFromMount:mounts[0]];
    if (!disc) {
        for (CDDrive *drive in drives) {
            if (drive.hasMedia) { disc = [CDScanner directDiscForDrive:drive]; break; }
        }
    }
    if (disc) {
        printf("disc: %s tracks=%lu duration=%s source=%ld\n",
               disc.name.UTF8String, (unsigned long)disc.tracks.count,
               disc.totalDurationText.UTF8String, (long)disc.source);
    } else {
        printf("disc: none\n");
    }
    return 0;
}

static int CDRunSelfTest(NSString *directory, NSString *formatName) {
    CDDisc *disc = [CDDemoData disc];
    CDRipRequest *request = [[CDRipRequest alloc] init];
    request.disc = disc;
    request.tracks = disc.tracks;
    request.album = @"Self Test Album";
    request.artist = @"CD Ripper";
    request.outputDirectory = [NSURL fileURLWithPath:directory isDirectory:YES];
    request.format = CDParseFormat(formatName ?: @"flac");
    request.speedMultiple = 4;
    request.engine = CDRipEngineAuto;
    request.driveName = @"自检";
    request.makeCue = YES;
    request.makeLog = YES;
    request.isDemo = YES;

    CDSelfTestDelegate *delegate = [[CDSelfTestDelegate alloc] init];
    CDRipper *ripper = [[CDRipper alloc] init];
    [ripper startWithRequest:request delegate:delegate];

    CDRunLoopUntil(^BOOL { return delegate.finished; }, 240);
    if (!delegate.finished) {
        printf("SELFTEST FAILED: timeout\n");
        return 1;
    }
    if (!delegate.success) {
        printf("SELFTEST FAILED: %s\n", delegate.message.UTF8String);
        return 1;
    }
    printf("SELFTEST OK tracks=%lu engine=demo format=%s\n",
           (unsigned long)delegate.artifacts.count,
           [CDRipper formatTitle:request.format].UTF8String);
    for (CDRipArtifact *artifact in delegate.artifacts) {
        printf("  %s  %lld bytes  sha1=%s\n",
               artifact.url.lastPathComponent.UTF8String,
               artifact.bytes,
               artifact.sha1.UTF8String);
    }
    NSArray *contents = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:directory error:NULL];
    printf("OUTPUT: %s\n", [[contents componentsJoinedByString:@", "] UTF8String]);
    return 0;
}

static int CDRunMBTest(void) {
    NSArray *offsets = @[@182, @14957, @33825, @47195, @63957, @77557,
                         @93757, @111007, @128232, @145792, @161587];
    NSMutableArray *tracks = [NSMutableArray array];
    for (NSUInteger i = 0; i < offsets.count; i++) {
        CDTrack *track = [[CDTrack alloc] init];
        track.number = (NSInteger)i + 1;
        track.title = @"Track";
        track.startLBA = [offsets[i] integerValue] - 150;
        track.frames = 1000;
        track.isAudio = YES;
        [tracks addObject:track];
    }
    CDDisc *disc = [[CDDisc alloc] init];
    disc.tracks = tracks;
    disc.source = CDDiscSourceDirect;
    disc.leadoutLBA = 180000;

    NSString *identifier = [CDMusicBrainz discIDForDisc:disc];
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
                               @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-"];
    BOOL valid = identifier.length == 28;
    for (NSInteger i = 0; valid && i < (NSInteger)identifier.length; i++) {
        unichar c = [identifier characterAtIndex:i];
        if (![allowed characterIsMember:c]) valid = NO;
    }
    printf("discid: %s (length %lu)\n", identifier.UTF8String, (unsigned long)identifier.length);
    printf(valid ? "MB TEST OK\n" : "MB TEST FAILED\n");
    return valid ? 0 : 1;
}

static int CDRunVersionTest(void) {
    NSArray *cases = @[@[@"1.2.0", @"1.1.0", @YES], @[@"1.1.0", @"1.2.0", @NO],
                       @[@"1.10.0", @"1.9.9", @YES], @[@"1.2", @"1.2.0", @NO],
                       @[@"v1.2.0", @"1.1.9", @YES]];
    NSInteger failed = 0;
    for (NSArray *item in cases) {
        BOOL result = [CDUpdateManager isNewer:[CDUpdateManager normalizeVersion:item[0]]
                                          than:[CDUpdateManager normalizeVersion:item[1]]];
        if (result != [item[2] boolValue]) {
            printf("VERSION TEST FAILED: %s vs %s\n", [item[0] UTF8String], [item[1] UTF8String]);
            failed++;
        }
    }
    printf(failed == 0 ? "VERSION TEST OK\n" : "VERSION TEST FAILED\n");
    return failed == 0 ? 0 : 1;
}

static int CDRunCheckUpdate(NSDictionary *options) {
    CDUpdateManager *manager = [[CDUpdateManager alloc] init];
    if (options[@"currentVersion"]) manager.versionOverride = options[@"currentVersion"];
    if (options[@"checkUpdateJSON"]) {
        [manager checkFromJSONPath:options[@"checkUpdateJSON"]];
    } else {
        [manager checkManual:YES];
    }
    CDRunLoopUntil(^BOOL { return !manager.isChecking; }, 40);
    printf("status: %s\n", manager.status.UTF8String);
    if (manager.availableVersion) {
        printf("available: %s asset=%s url=%s\n",
               manager.availableVersion.UTF8String,
               manager.availableAssetName.UTF8String,
               manager.availableDownloadURL.absoluteString.UTF8String);
    } else {
        printf("available: none\n");
    }
    return [manager.status hasPrefix:@"检查更新失败"] ? 1 : 0;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSMutableDictionary *options = CDParseArguments(NSProcessInfo.processInfo.arguments);

        if (options[@"versionTest"]) {
            return CDRunVersionTest();
        }
        if (options[@"mbTest"]) {
            return CDRunMBTest();
        }
        if (options[@"probe"]) {
            return CDRunProbe();
        }
        if (options[@"selftest"]) {
            return CDRunSelfTest(options[@"selftest"], options[@"format"]);
        }
        if (options[@"checkUpdate"]) {
            return CDRunCheckUpdate(options);
        }

        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        if (options[@"appearance"]) {
            if (@available(macOS 10.14, *)) {
                NSString *name = [options[@"appearance"] isEqualToString:@"dark"] ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua;
                app.appearance = [NSAppearance appearanceNamed:name];
            }
        }

        if (options[@"snapshot"]) {
            CDMainController *controller = [[CDMainController alloc] initWithOptions:@{@"demo": @YES}];
            [controller showWindow];
            NSString *path = options[@"snapshot"];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [controller captureSnapshotTo:path];
                [app terminate:nil];
            });
            [app run];
            return 0;
        }

        CDAppDelegate *delegate = [[CDAppDelegate alloc] init];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
