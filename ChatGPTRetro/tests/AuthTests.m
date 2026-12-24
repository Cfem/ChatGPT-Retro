#import "RetroAuth.h"
#include <assert.h>

int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *uri = @"http://127.0.0.1:8787/auth/callback";
        NSString *url = [uri stringByAppendingString:@"?code=a%2Bb&state=attempt&client_id=abc"];
        NSDate *future = NSDate.distantFuture;
        assert([RetroCallback(url, uri, @"attempt", future)[@"code"] isEqual:@"a+b"]);
        assert(!RetroCallback(url, uri, @"other", future));
        assert(!RetroCallback(url, uri, nil, future));
        assert(!RetroCallback(url, uri, @"attempt", NSDate.distantPast));
        assert(!RetroCallback(url, @"http://127.0.0.1:8788/auth/callback", @"attempt", future));
        for (NSString *extra in @[@"&state=attempt", @"&code=second", @"#fragment", @"&iss=wrong"]) {
            assert(!RetroCallback([url stringByAppendingString:extra], uri, @"attempt", future));
        }
        assert(argc == 2);
        NSData *fixture = [NSData dataWithContentsOfFile:@(argv[1])];
        NSDictionary *test = [NSJSONSerialization JSONObjectWithData:fixture options:0 error:nil];
        NSDictionary *keys = test[@"jwks"];
        assert(RetroVerify(test[@"valid"], keys, @"abc", @"attempt"));
        assert(!RetroVerifyAt(test[@"valid"], keys, @"abc", @"attempt", NSDate.date.timeIntervalSince1970 + 3600));
        assert(RetroVerifyAt(test[@"valid"], keys, @"abc", @"attempt", NSDate.date.timeIntervalSince1970));
        assert(!RetroVerify(test[@"valid"], keys, @"wrong", @"attempt"));
        assert(!RetroVerify(test[@"valid"], keys, @"abc", @"other"));
        for (NSString *bad in test[@"invalid"]) assert(!RetroVerify(bad, keys, @"abc", @"attempt"));
        puts("Callback and ID token checks passed");
    }
}
