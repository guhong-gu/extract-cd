#import <Foundation/Foundation.h>
#import "CDModels.h"

@interface CDMusicBrainzMatch : NSObject
@property (nonatomic, copy) NSString *releaseID;
@property (nonatomic, copy) NSString *album;
@property (nonatomic, copy) NSString *artist;
@property (nonatomic, copy) NSString *year;
@property (nonatomic, copy) NSString *genre;
@property (nonatomic, copy) NSString *label;
@property (nonatomic, copy) NSString *upc;
@property (nonatomic, strong) NSDictionary<NSNumber *, NSString *> *trackTitles;
@end

@interface CDMusicBrainz : NSObject

+ (NSString *)discIDForDisc:(CDDisc *)disc;
+ (void)lookupDisc:(CDDisc *)disc completion:(void (^)(CDMusicBrainzMatch *match, NSError *error))completion;
+ (void)fetchCoverForRelease:(NSString *)releaseID completion:(void (^)(NSData *data))completion;

@end
