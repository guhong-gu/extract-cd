#import "CDUpdateManager.h"
#import <AppKit/AppKit.h>
#import <sys/sysctl.h>

static NSString *const kCDUpdateRepository = @"guhong-gu/extract-cd";

@interface CDUpdateManager () <NSURLSessionDownloadDelegate, NSURLSessionTaskDelegate>
@property (nonatomic, readwrite) NSString *status;
@property (nonatomic, readwrite, getter=isChecking) BOOL checking;
@property (nonatomic, readwrite, getter=isInstalling) BOOL installing;
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong) NSString *latestVersion;
@property (nonatomic, strong) NSString *latestNotes;
@property (nonatomic, strong) NSString *latestAssetName;
@property (nonatomic, strong) NSURL *latestDownloadURL;
@property (nonatomic, strong) NSURL *latestPageURL;
@property (nonatomic, strong) NSURLSessionDownloadTask *downloadTask;
@property (nonatomic, strong) NSString *downloadedArchivePath;
@property (nonatomic, copy) NSString *downloadedVersion;
@property (nonatomic) BOOL manualCheck;
@end

@implementation CDUpdateManager

- (NSString *)currentVersion {
    return self.versionOverride.length ? self.versionOverride : _currentVersion;
}
- (NSString *)availableVersion { return self.latestVersion; }
- (NSURL *)availableDownloadURL { return self.latestDownloadURL; }
- (NSString *)availableAssetName { return self.latestAssetName; }

- (instancetype)init {
    self = [super init];
    if (self) {
        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
        if ([defaults objectForKey:@"autoCheckUpdates"] == nil) {
            _autoCheck = YES;
        } else {
            _autoCheck = [defaults boolForKey:@"autoCheckUpdates"];
        }
        _currentVersion = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"1.3.0";
        _status = @"";

        NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        configuration.timeoutIntervalForRequest = 20;
        _session = [NSURLSession sessionWithConfiguration:configuration delegate:self delegateQueue:nil];
    }
    return self;
}

- (void)setAutoCheck:(BOOL)autoCheck {
    _autoCheck = autoCheck;
    [[NSUserDefaults standardUserDefaults] setBool:autoCheck forKey:@"autoCheckUpdates"];
}

#pragma mark - 检查

- (void)autoCheckIfNeeded {
    if (!self.autoCheck) return;
    NSDate *last = [[NSUserDefaults standardUserDefaults] objectForKey:@"lastUpdateCheck"];
    if (last && [[NSDate date] timeIntervalSinceDate:last] < 24 * 60 * 60) return;
    [self checkManual:NO];
}

- (void)checkManual:(BOOL)manual {
    if (self.checking) return;
    self.checking = YES;
    self.manualCheck = manual;
    [self setStatus:@"正在检查更新…"];

    NSString *urlString = [NSString stringWithFormat:@"https://api.github.com/repos/%@/releases/latest", kCDUpdateRepository];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlString]];
    [request setValue:@"application/vnd.github+json" forHTTPHeaderField:@"Accept"];
    [request setValue:[NSString stringWithFormat:@"CDRipperLegacy/%@", self.currentVersion] forHTTPHeaderField:@"User-Agent"];
    request.timeoutInterval = 20;

    [[self.session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self handleCheckResponse:data response:response error:error];
        });
    }] resume];
}

- (void)checkFromJSONPath:(NSString *)path {
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data) { [self setStatus:@"无法读取 JSON 文件"]; return; }
    NSError *error = nil;
    NSDictionary *release = [NSJSONSerialization JSONObjectWithData:data options:0 error:&error];
    if (![release isKindOfClass:[NSDictionary class]]) {
        [self setStatus:[NSString stringWithFormat:@"解析 JSON 失败：%@", error.localizedDescription ?: @"格式错误"]];
        return;
    }
    [self handleRelease:release manual:YES];
}

- (void)handleCheckResponse:(NSData *)data response:(NSURLResponse *)response error:(NSError *)error {
    NSInteger statusCode = [(NSHTTPURLResponse *)response statusCode];
    if (statusCode < 200 || statusCode >= 300) {
        [self finishCheckWithStatus:[NSString stringWithFormat:@"检查更新失败：HTTP %ld", (long)statusCode]];
        return;
    }
    if (error) {
        [self finishCheckWithStatus:[NSString stringWithFormat:@"检查更新失败：%@", error.localizedDescription]];
        return;
    }
    if (!data.length) {
        [self finishCheckWithStatus:@"检查更新失败：没有返回数据"];
        return;
    }

    NSError *jsonError = nil;
    NSDictionary *release = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError];
    if (![release isKindOfClass:[NSDictionary class]]) {
        [self finishCheckWithStatus:[NSString stringWithFormat:@"解析更新信息失败：%@", jsonError.localizedDescription ?: @"格式错误"]];
        return;
    }
    [self handleRelease:release manual:self.manualCheck];
}

- (void)handleRelease:(NSDictionary *)release manual:(BOOL)manual {
    [[NSUserDefaults standardUserDefaults] setObject:[NSDate date] forKey:@"lastUpdateCheck"];
    NSString *tag = release[@"tag_name"] ?: @"";
    NSString *latest = [CDUpdateManager normalizeVersion:tag];
    NSString *body = release[@"body"] ?: @"";
    NSString *htmlURL = release[@"html_url"] ?: @"";

    if (![CDUpdateManager isNewer:latest than:self.currentVersion]) {
        self.latestVersion = nil;
        self.latestDownloadURL = nil;
        [self finishCheckWithStatus:[NSString stringWithFormat:@"已是最新版本（%@）", self.currentVersion]];
        return;
    }

    NSDictionary *asset = [self selectAssetFromRelease:release];
    self.latestVersion = latest;
    self.latestNotes = body;
    self.latestAssetName = asset[@"name"] ?: @"";
    self.latestDownloadURL = asset[@"browser_download_url"] ? [NSURL URLWithString:asset[@"browser_download_url"]] : nil;
    self.latestPageURL = htmlURL.length ? [NSURL URLWithString:htmlURL] : nil;

    self.checking = NO;
    [self setStatus:[NSString stringWithFormat:@"发现新版本 %@", latest]];
    if (manual && !self.latestDownloadURL) {
        [self setStatus:[NSString stringWithFormat:@"发现新版本 %@，但没有可用的安装包", latest]];
    }
    id<CDUpdateDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(updateAvailableVersion:notes:assetName:downloadURL:pageURL:)]) {
        [delegate updateAvailableVersion:latest notes:body assetName:self.latestAssetName
                             downloadURL:self.latestDownloadURL pageURL:self.latestPageURL];
    }
}

- (NSDictionary *)selectAssetFromRelease:(NSDictionary *)release {
    NSArray *assets = release[@"assets"];
    if (![assets isKindOfClass:[NSArray class]]) return @{};

    NSString *token = [CDUpdateManager architectureToken];
    NSMutableArray *pool = [NSMutableArray array];
    for (NSDictionary *asset in assets) {
        NSString *name = [asset[@"name"] lowercaseString] ?: @"";
        if ([name containsString:token]) [pool addObject:asset];
    }
    if (pool.count == 0) pool = [assets mutableCopy];

    NSDictionary *best = nil;
    for (NSString *suffix in @[@".dmg", @".zip"]) {
        for (NSDictionary *asset in pool) {
            NSString *name = [asset[@"name"] lowercaseString] ?: @"";
            if ([name hasSuffix:suffix]) { best = asset; break; }
        }
        if (best) break;
    }
    if (!best) {
        for (NSDictionary *asset in assets) {
            NSString *name = [asset[@"name"] lowercaseString] ?: @"";
            if ([name hasSuffix:@".dmg"] || [name hasSuffix:@".zip"]) { best = asset; break; }
        }
    }
    return best ?: @{};
}

- (void)finishCheckWithStatus:(NSString *)status {
    self.checking = NO;
    [self setStatus:status];
}

- (void)setStatus:(NSString *)status {
    _status = [status copy];
    id<CDUpdateDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(updateStatusChanged:)]) {
        [delegate updateStatusChanged:status];
    }
}

#pragma mark - 下载与安装

- (void)installUpdate {
    if (self.installing || !self.latestDownloadURL) return;
    self.installing = YES;
    [self setStatus:[NSString stringWithFormat:@"正在下载 %@…", self.latestVersion]];
    id<CDUpdateDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(updateInstalling:)]) [delegate updateInstalling:YES];

    self.downloadedVersion = self.latestVersion;
    self.downloadTask = [self.session downloadTaskWithURL:self.latestDownloadURL];
    [self.downloadTask resume];
}

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)downloadTask
      didWriteData:(int64_t)bytesWritten totalBytesWritten:(int64_t)totalBytesWritten
totalBytesExpectedToWrite:(int64_t)totalBytesExpectedToWrite {
    if (totalBytesExpectedToWrite <= 0) return;
    double progress = (double)totalBytesWritten / (double)totalBytesExpectedToWrite;
    dispatch_async(dispatch_get_main_queue(), ^{
        id<CDUpdateDelegate> delegate = self.delegate;
        if ([delegate respondsToSelector:@selector(updateDownloadProgress:)]) {
            [delegate updateDownloadProgress:progress];
        }
    });
}

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)downloadTask
didFinishDownloadingToURL:(NSURL *)location {
    NSString *ext = self.latestAssetName.pathExtension.length ? self.latestAssetName.pathExtension : @"zip";
    NSString *destination = [NSTemporaryDirectory() stringByAppendingPathComponent:
                             [NSString stringWithFormat:@"cdripper-update-%@.%@", NSUUID.UUID.UUIDString, ext]];
    [[NSFileManager defaultManager] removeItemAtPath:destination error:NULL];
    NSError *error = nil;
    if (![[NSFileManager defaultManager] moveItemAtURL:location toURL:[NSURL fileURLWithPath:destination] error:&error]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self failInstall:[NSString stringWithFormat:@"保存安装包失败：%@", error.localizedDescription]];
        });
        return;
    }
    self.downloadedArchivePath = destination;
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if (error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self failInstall:[NSString stringWithFormat:@"下载失败：%@", error.localizedDescription]];
        });
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        [self extractAndInstall];
    });
}

- (void)failInstall:(NSString *)message {
    self.installing = NO;
    [self setStatus:message];
    id<CDUpdateDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(updateInstalling:)]) [delegate updateInstalling:NO];
}

- (void)extractAndInstall {
    if (!self.downloadedArchivePath) {
        [self failInstall:@"下载失败：安装包不存在"];
        return;
    }
    [self setStatus:@"正在校验安装包…"];

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSError *error = nil;
        NSString *appPath = [self extractAppFromArchive:self.downloadedArchivePath error:&error];
        if (!appPath) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [self failInstall:error.localizedDescription ?: @"解压安装包失败"];
            });
            return;
        }

        NSString *plistPath = [appPath stringByAppendingPathComponent:@"Contents/Info.plist"];
        NSDictionary *installedInfo = [NSDictionary dictionaryWithContentsOfFile:plistPath];
        NSString *installedVersion = installedInfo[@"CFBundleShortVersionString"] ?: @"";
        if (![installedVersion isEqualToString:self.downloadedVersion]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [self failInstall:[NSString stringWithFormat:@"安装包版本（%@）与发布版本（%@）不一致",
                                   installedVersion, self.downloadedVersion]];
            });
            return;
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            [self installPreparedApp:appPath];
        });
    });
}

- (NSString *)extractAppFromArchive:(NSString *)archive error:(NSError **)error {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *work = [NSTemporaryDirectory() stringByAppendingPathComponent:
                      [NSString stringWithFormat:@"cdripper-extract-%@", NSUUID.UUID.UUIDString]];
    [fm createDirectoryAtPath:work withIntermediateDirectories:YES attributes:nil error:NULL];

    if ([archive.pathExtension.lowercaseString isEqualToString:@"dmg"]) {
        NSString *mount = [work stringByAppendingPathComponent:@"mnt"];
        [fm createDirectoryAtPath:mount withIntermediateDirectories:YES attributes:nil error:NULL];
        NSTask *attach = [[NSTask alloc] init];
        attach.launchPath = @"/usr/bin/hdiutil";
        attach.arguments = @[@"attach", @"-nobrowse", @"-readonly", @"-mountpoint", mount, archive];
        NSPipe *pipe = [NSPipe pipe];
        attach.standardOutput = pipe;
        attach.standardError = pipe;
        @try { [attach launch]; } @catch (NSException *e) {}
        [attach waitUntilExit];
        if (attach.terminationStatus != 0) {
            if (error) *error = [NSError errorWithDomain:@"CDUpdate" code:1
                                               userInfo:@{NSLocalizedDescriptionKey: @"挂载 DMG 失败"}];
            return nil;
        }
        NSString *app = [self findAppInDirectory:work];
        NSString *copy = [work stringByAppendingPathComponent:@"CDRipper.app"];
        if (app) {
            [fm copyItemAtPath:app toPath:copy error:NULL];
        }
        NSTask *detach = [[NSTask alloc] init];
        detach.launchPath = @"/usr/bin/hdiutil";
        detach.arguments = @[@"detach", mount, @"-force"];
        @try { [detach launch]; } @catch (NSException *e) {}
        [detach waitUntilExit];
        if (!app) {
            if (error) *error = [NSError errorWithDomain:@"CDUpdate" code:2
                                               userInfo:@{NSLocalizedDescriptionKey: @"DMG 中找不到 App"}];
            return nil;
        }
        return copy;
    }

    NSTask *ditto = [[NSTask alloc] init];
    ditto.launchPath = @"/usr/bin/ditto";
    ditto.arguments = @[@"-x", @"-k", archive, work];
    @try { [ditto launch]; } @catch (NSException *e) {}
    [ditto waitUntilExit];
    if (ditto.terminationStatus != 0) {
        if (error) *error = [NSError errorWithDomain:@"CDUpdate" code:3
                                           userInfo:@{NSLocalizedDescriptionKey: @"解压安装包失败"}];
        return nil;
    }
    NSString *app = [self findAppInDirectory:work];
    if (!app && error) {
        *error = [NSError errorWithDomain:@"CDUpdate" code:4
                                 userInfo:@{NSLocalizedDescriptionKey: @"安装包中找不到 App"}];
    }
    return app;
}

- (NSString *)findAppInDirectory:(NSString *)directory {
    NSDirectoryEnumerator *enumerator = [[NSFileManager defaultManager] enumeratorAtPath:directory];
    for (NSString *entry in enumerator) {
        if ([entry.pathExtension isEqualToString:@"app"]) {
            return [directory stringByAppendingPathComponent:entry];
        }
    }
    return nil;
}

- (void)installPreparedApp:(NSString *)newAppPath {
    NSString *target = [[NSBundle mainBundle] bundlePath];
    NSString *parent = [target stringByDeletingLastPathComponent];

    if (![[NSFileManager defaultManager] isWritableFileAtPath:parent]) {
        [self failInstall:@"没有写入权限，请手动把下载的 App 拖进「应用程序」"];
        [[NSWorkspace sharedWorkspace] selectFile:newAppPath inFileViewerRootedAtPath:[newAppPath stringByDeletingLastPathComponent]];
        return;
    }

    [self setStatus:[NSString stringWithFormat:@"正在安装 %@，应用会自动重启…", self.downloadedVersion]];
    NSString *script = @"#!/bin/bash\n"
                       @"TARGET=\"$1\"\n"
                       @"NEW=\"$2\"\n"
                       @"PID=\"$3\"\n"
                       @"sleep 0.8\n"
                       @"while kill -0 \"$PID\" 2>/dev/null; do sleep 0.3; done\n"
                       @"rm -rf \"$TARGET\"\n"
                       @"/usr/bin/ditto \"$NEW\" \"$TARGET\"\n"
                       @"/usr/bin/xattr -dr com.apple.quarantine \"$TARGET\" 2>/dev/null\n"
                       @"if [ -z \"$CDRIPPER_NO_RELAUNCH\" ]; then /usr/bin/open \"$TARGET\"; fi\n";
    NSString *scriptPath = [NSTemporaryDirectory() stringByAppendingPathComponent:
                            [NSString stringWithFormat:@"cdripper-install-%@.sh", NSUUID.UUID.UUIDString]];
    NSError *error = nil;
    if (![script writeToFile:scriptPath atomically:YES encoding:NSUTF8StringEncoding error:&error]) {
        [self failInstall:[NSString stringWithFormat:@"准备安装脚本失败：%@", error.localizedDescription]];
        return;
    }
    [[NSFileManager defaultManager] setAttributes:@{NSFilePosixPermissions: @(0755)}
                                     ofItemAtPath:scriptPath error:NULL];

    NSTask *task = [[NSTask alloc] init];
    task.launchPath = @"/bin/bash";
    task.arguments = @[scriptPath, target, newAppPath,
                       [NSString stringWithFormat:@"%d", getpid()]];
    @try {
        [task launch];
    } @catch (NSException *exception) {
        [self failInstall:[NSString stringWithFormat:@"启动安装脚本失败：%@", exception.reason]];
        return;
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [NSApp terminate:nil];
    });
}

- (void)openReleasePage {
    NSURL *url = self.latestPageURL ?: [NSURL URLWithString:[NSString stringWithFormat:@"https://github.com/%@/releases/latest", kCDUpdateRepository]];
    if (url) [[NSWorkspace sharedWorkspace] openURL:url];
}

#pragma mark - 版本与架构

+ (NSString *)normalizeVersion:(NSString *)tag {
    NSString *text = [tag stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([text hasPrefix:@"v"] || [text hasPrefix:@"V"]) text = [text substringFromIndex:1];
    return text;
}

+ (BOOL)isNewer:(NSString *)candidate than:(NSString *)current {
    NSArray *left = [self parts:candidate];
    NSArray *right = [self parts:current];
    NSUInteger count = MAX(left.count, right.count);
    for (NSUInteger i = 0; i < count; i++) {
        NSInteger a = i < left.count ? [left[i] integerValue] : 0;
        NSInteger b = i < right.count ? [right[i] integerValue] : 0;
        if (a != b) return a > b;
    }
    return NO;
}

+ (NSArray<NSNumber *> *)parts:(NSString *)version {
    NSMutableArray *result = [NSMutableArray array];
    for (NSString *component in [version componentsSeparatedByString:@"."]) {
        NSInteger value = 0;
        NSScanner *scanner = [NSScanner scannerWithString:component];
        [scanner scanInteger:&value];
        [result addObject:@(value)];
    }
    return result;
}

+ (NSString *)architectureToken {
    const char *forced = getenv("CDRIPPER_FORCE_ARCH");
    if (forced && strlen(forced) > 0) {
        NSString *value = [NSString stringWithUTF8String:forced];
        return [value.lowercaseString containsString:@"arm"] ? @"arm64" : @"x86_64";
    }
    int value = 0;
    size_t size = sizeof(value);
    if (sysctlbyname("hw.optional.arm64", &value, &size, NULL, 0) == 0 && value == 1) {
        return @"arm64";
    }
    return @"x86_64";
}

@end
