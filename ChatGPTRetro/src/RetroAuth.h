#import <Foundation/Foundation.h>

NSDictionary *RetroRead(NSString *account);
BOOL RetroWrite(NSString *account, NSDictionary *value);
NSDictionary *RetroVerify(NSString *token, NSDictionary *jwks, NSString *client, NSString *nonce);
NSDictionary *RetroCallback(NSString *raw, NSString *redirect, NSString *state, NSDate *expiry);
NSDictionary *RetroVerifyAt(NSString *token, NSDictionary *jwks, NSString *client, NSString *nonce, NSTimeInterval now);
