#import <Foundation/Foundation.h>

@interface WiFiReturn : NSObject
- (NSString *)listenOnPort:(uint16_t)port callback:(BOOL (^)(NSString *url))callback;
- (void)stop;
@end
