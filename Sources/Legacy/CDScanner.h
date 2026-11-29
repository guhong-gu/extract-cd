#import <Foundation/Foundation.h>
#import "CDModels.h"

@interface CDAudioMount : NSObject
@property (nonatomic, copy) NSString *mountPath;
@property (nonatomic, copy) NSString *device;
@property (nonatomic, copy) NSString *volumeName;
- (NSString *)bsd;
@end

@interface CDScanner : NSObject

+ (NSArray<CDDrive *> *)drives;
+ (NSArray<CDAudioMount *> *)audioMounts;
+ (CDDisc *)discFromMount:(CDAudioMount *)mount;
+ (CDDisc *)directDiscForDrive:(CDDrive *)drive;
+ (NSDictionary<NSNumber *, NSString *> *)cdTextTitles;
+ (NSString *)cleanTitle:(NSString *)raw number:(NSInteger)number;

@end
