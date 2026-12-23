#import "CDUpdateManager.h"
#import <AppKit/AppKit.h>
#import <sys/sysctl.h>
#include <sys/utsname.h>

static NSString *const kCDUpdateRepository = @"guhong-gu/extract-cd";

@interface CDUpdateManager () <NSURLSessionDownloadDelegate, NSURLSessionTaskDelegate>
@property (nonatomic, strong) NSNumber *downloadRetries;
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
        configuration.timeoutIntervalForRequest = 60;
        configuration.timeoutIntervalForResource = 600;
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
    if (pool.count == 0) return @{};

    NSDictionary *best = nil;
    for (NSString *suffix in @[@".dmg", @".zip"]) {
        for (NSDictionary *asset in pool) {
            NSString *name = [asset[@"name"] lowercaseString] ?: @"";
            if ([name hasSuffix:suffix]) { best = asset; break; }
        }
        if (best) break;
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
    self.downloadRetries = @0;
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:self.latestDownloadURL
                                                        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                    timeoutInterval:60];
    [req setValue:[NSString stringWithFormat:@"ExtractCD/%@", self.currentVersion] forHTTPHeaderField:@"User-Agent"];
    self.downloadTask = [self.session downloadTaskWithRequest:req];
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
            self.downloadRetries = @((self.downloadRetries ? self.downloadRetries.integerValue : 0) + 1);
            if (error.code == NSURLErrorTimedOut || error.code == NSURLErrorNetworkConnectionLost ||
                error.code == NSURLErrorCannotConnectToHost) {
                if (self.downloadRetries.integerValue <= 1 && self.latestDownloadURL) {
                    [self setStatus:@"下载超时，正在重试…"];
                    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:self.latestDownloadURL
                                                                        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                                    timeoutInterval:60];
                    [req setValue:[NSString stringWithFormat:@"ExtractCD/%@", self.currentVersion] forHTTPHeaderField:@"User-Agent"];
                    self.downloadTask = [self.session downloadTaskWithRequest:req];
                    [self.downloadTask resume];
                    return;
                }
            }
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

- (BOOL)runTool:(NSString *)tool args:(NSArray<NSString *> *)args output:(NSString **)outOutput timeout:(NSTimeInterval)timeout {
    NSTask *task = [[NSTask alloc] init];
    task.launchPath = tool;
    task.arguments = args;
    NSPipe *pipe = [NSPipe pipe];
    task.standardOutput = pipe;
    task.standardError = pipe;
    @try { [task launch]; } @catch (NSException *e) { return NO; }
    // 输出很小（KB 级），先读完避免管道缓冲满导致死锁
    NSData *data = [[pipe fileHandleForReading] readDataToEndOfFile];
    [task waitUntilExit];
    if (outOutput) {
        NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
        text = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (text.length > 400) text = [text substringFromIndex:text.length - 400];
        *outOutput = text;
    }
    return task.terminationStatus == 0;
}

- (BOOL)isZipArchive:(NSString *)path {
    NSFileHandle *handle = [NSFileHandle fileHandleForReadingAtPath:path];
    NSData *head = [handle readDataOfLength:4];
    [handle closeFile];
    if (head.length == 4) {
        const uint8_t *b = head.bytes;
        return b[0] == 0x50 && b[1] == 0x4B && (b[2] == 3 || b[2] == 5 || b[2] == 7);
    }
    return [[path.pathExtension lowercaseString] isEqualToString:@"zip"];
}

- (NSString *)extractAppFromArchive:(NSString *)archive error:(NSError **)error {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *work = [NSTemporaryDirectory() stringByAppendingPathComponent:
                      [NSString stringWithFormat:@"cdripper-extract-%@", NSUUID.UUID.UUIDString]];
    [fm createDirectoryAtPath:work withIntermediateDirectories:YES attributes:nil error:NULL];

    NSError *firstError = nil;
    NSString *found = nil;
    if ([self isZipArchive:archive]) {
        found = [self extractZip:archive into:work error:error];
    } else {
        found = [self extractDMG:archive into:work error:&firstError];
        if (!found) found = [self extractZip:archive into:work error:error];
        if (found == nil && firstError && error && !*error) *error = firstError;
    }
    if (!found) {
        [fm removeItemAtPath:work error:NULL];
        return nil;
    }
    return found;
}

- (NSString *)extractDMG:(NSString *)dmg into:(NSString *)work error:(NSError **)error {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *mount = [NSTemporaryDirectory() stringByAppendingPathComponent:
                       [NSString stringWithFormat:@"cdripper-mnt-%@", NSUUID.UUID.UUIDString]];
    [fm createDirectoryAtPath:mount withIntermediateDirectories:YES attributes:nil error:NULL];

    NSString *attachOut = @"";
    BOOL mounted = [self runTool:@"/usr/bin/hdiutil"
                            args:@[@"attach", @"-nobrowse", @"-readonly", @"-noverify",
                                   @"-mountpoint", mount, dmg]
                          output:&attachOut timeout:120];
    if (!mounted) {
        [fm removeItemAtPath:mount error:NULL];
        if (error) *error = [NSError errorWithDomain:@"CDUpdate" code:1
                                            userInfo:@{NSLocalizedDescriptionKey:
                                                [NSString stringWithFormat:@"挂载 DMG 失败：%@", attachOut]}];
        return nil;
    }

    NSString *app = [self findAppInDirectory:mount];
    NSString *copy = nil;
    NSString *copyOut = @"";
    if (app) {
        copy = [work stringByAppendingPathComponent:app.lastPathComponent];
        if (![self runTool:@"/usr/bin/ditto" args:@[app, copy] output:&copyOut timeout:180]) {
            copy = nil;
        } else {
            [self runTool:@"/bin/chmod" args:@[@"-R", @"u+w", copy] output:nil timeout:60];
        }
    }

    [self runTool:@"/usr/bin/hdiutil" args:@[@"detach", mount, @"-force"] output:nil timeout:60];
    [fm removeItemAtPath:mount error:NULL];

    if (!copy) {
        if (error) *error = [NSError errorWithDomain:@"CDUpdate" code:2
                                            userInfo:@{NSLocalizedDescriptionKey:
                                                app ? [NSString stringWithFormat:@"从 DMG 复制 App 失败：%@", copyOut]
                                                    : @"DMG 中找不到 Extract CD.app"}];
        return nil;
    }
    return copy;
}

- (NSString *)extractZip:(NSString *)zip into:(NSString *)work error:(NSError **)error {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dir = [work stringByAppendingPathComponent:@"zip-extracted"];
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *out = @"";
    BOOL ok = [self runTool:@"/usr/bin/ditto" args:@[@"-x", @"-k", zip, dir] output:&out timeout:180];
    if (!ok) {
        if (error) *error = [NSError errorWithDomain:@"CDUpdate" code:3
                                            userInfo:@{NSLocalizedDescriptionKey:
                                                [NSString stringWithFormat:@"解压安装包失败：%@", out]}];
        return nil;
    }
    NSString *app = [self findAppInDirectory:dir];
    if (!app && error) {
        *error = [NSError errorWithDomain:@"CDUpdate" code:4
                                 userInfo:@{NSLocalizedDescriptionKey: @"安装包中找不到 Extract CD.app"}];
    }
    return app;
}

- (NSString *)findAppInDirectory:(NSString *)directory {
    NSDirectoryEnumerator *enumerator = [[NSFileManager defaultManager] enumeratorAtPath:directory];
    for (NSString *entry in enumerator) {
        if ([entry.lastPathComponent isEqualToString:@"mnt"]) {
            [enumerator skipDescendants];
            continue;
        }
        if ([entry.pathExtension isEqualToString:@"app"]) {
            NSString *full = [directory stringByAppendingPathComponent:entry];
            NSString *plist = [full stringByAppendingPathComponent:@"Contents/Info.plist"];
            if ([[NSFileManager defaultManager] fileExistsAtPath:plist]) return full;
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
    NSString *payloadDir = [newAppPath stringByDeletingLastPathComponent];
    NSString *script = @"#!/bin/bash\n"
                       @"set -u\n"
                       @"TARGET=\"$1\"\n"
                       @"NEW=\"$2\"\n"
                       @"PID=\"$3\"\n"
                       @"PAYLOAD_DIR=\"$4\"\n"
                       @"STAGE=\"${TARGET}.new-update\"\n"
                       @"BACKUP=\"${TARGET}.old-update\"\n"
                       @"sleep 0.8\n"
                       @"while kill -0 \"$PID\" 2>/dev/null; do sleep 0.3; done\n"
                       @"chmod -R u+w \"$NEW\" 2>/dev/null || true\n"
                       @"rm -rf \"$STAGE\" \"$BACKUP\"\n"
                       @"if ! /usr/bin/ditto \"$NEW\" \"$STAGE\"; then exit 1; fi\n"
                       @"/usr/bin/xattr -dr com.apple.quarantine \"$STAGE\" 2>/dev/null || true\n"
                       @"if [ -d \"$TARGET\" ]; then chmod -R u+w \"$TARGET\" 2>/dev/null || true; mv \"$TARGET\" \"$BACKUP\" || exit 1; fi\n"
                       @"if mv \"$STAGE\" \"$TARGET\"; then rm -rf \"$BACKUP\"; else [ -d \"$BACKUP\" ] && mv \"$BACKUP\" \"$TARGET\"; exit 1; fi\n"
                       @"if [ -n \"$PAYLOAD_DIR\" ] && [[ \"$PAYLOAD_DIR\" == *cdripper-extract-* ]]; then rm -rf \"$PAYLOAD_DIR\"; fi\n"
                       @"rm -f \"$0\"\n"
                       @"if [ -z \"${CDRIPPER_NO_RELAUNCH:-}\" ]; then /usr/bin/open \"$TARGET\"; fi\n";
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
                       [NSString stringWithFormat:@"%d", getpid()], payloadDir];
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
    struct utsname info;
    if (uname(&info) == 0) {
        NSString *machine = [NSString stringWithUTF8String:info.machine];
        if ([machine isEqualToString:@"arm64"]) return @"arm64";
    }
    return @"x86_64";
}

@end
