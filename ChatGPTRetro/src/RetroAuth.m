#import "RetroAuth.h"
#import <Security/Security.h>
#import <CommonCrypto/CommonDigest.h>

// Only the public ABI used from the project's bundled OpenSSL libcrypto.
typedef struct rsa_st RSA;
extern RSA *d2i_RSAPublicKey(RSA **, const unsigned char **, long);
extern int RSA_verify(int, const unsigned char *, unsigned int, const unsigned char *, unsigned int, RSA *);
extern void RSA_free(RSA *);

static NSMutableDictionary *query(NSString *account) {
    return [@{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,
              (__bridge id)kSecAttrService:@"com.retro.chatgpt.credentials",
              (__bridge id)kSecAttrAccount:account} mutableCopy];
}

NSDictionary *RetroRead(NSString *account) {
    NSMutableDictionary *q = query(account);
    q[(__bridge id)kSecReturnData] = @YES;
    CFTypeRef result = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)q, &result) != errSecSuccess) return nil;
    id value = [NSJSONSerialization JSONObjectWithData:CFBridgingRelease(result) options:0 error:nil];
    return [value isKindOfClass:NSDictionary.class] ? value : nil;
}

BOOL RetroWrite(NSString *account, NSDictionary *value) {
    NSMutableDictionary *q = query(account);
    if (!value) {
        OSStatus status = SecItemDelete((__bridge CFDictionaryRef)q);
        return status == errSecSuccess || status == errSecItemNotFound;
    }
    NSData *data = [NSJSONSerialization dataWithJSONObject:value options:0 error:nil];
    if (!data) return NO;
    NSDictionary *attrs = @{(__bridge id)kSecValueData:data,
                            (__bridge id)kSecAttrAccessible:(__bridge id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly};
    OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)q, (__bridge CFDictionaryRef)attrs);
    if (status != errSecItemNotFound) return status == errSecSuccess;
    [q addEntriesFromDictionary:attrs];
    return SecItemAdd((__bridge CFDictionaryRef)q, NULL) == errSecSuccess;
}

static NSData *decode(id s) {
    if (![s isKindOfClass:NSString.class] || ![s length]) return nil;
    NSString *b = [[s stringByReplacingOccurrencesOfString:@"-" withString:@"+"]
                   stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
    while (b.length % 4) b = [b stringByAppendingString:@"="];
    return [[NSData alloc] initWithBase64EncodedString:b options:0];
}

static NSDictionary *object(NSString *s) {
    NSData *data = decode(s);
    id obj = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    return [obj isKindOfClass:NSDictionary.class] ? obj : nil;
}

// DER for the two unsigned RSA integers in an OpenAI JWK.
static NSData *der(uint8_t tag, NSData *bytes) {
    NSUInteger n = bytes.length;
    uint8_t header[] = {tag, n < 128 ? n : (n < 256 ? 0x81 : 0x82), n >> 8, n};
    if (n < 256) header[2] = n;
    NSMutableData *data = [NSMutableData dataWithBytes:header length:n < 128 ? 2 : n < 256 ? 3 : 4];
    [data appendData:bytes];
    return data;
}

static NSData *integer(NSData *bytes) {
    NSMutableData *positive = [NSMutableData dataWithLength:((const uint8_t *)bytes.bytes)[0] >> 7];
    [positive appendData:bytes];
    return der(2, positive);
}

NSDictionary *RetroVerify(NSString *token, NSDictionary *jwks, NSString *client, NSString *nonce) {
    return RetroVerifyAt(token, jwks, client, nonce, NSDate.date.timeIntervalSince1970);
}

NSDictionary *RetroVerifyAt(NSString *token, NSDictionary *jwks, NSString *client, NSString *nonce, NSTimeInterval now) {
    if (now <= 0) return nil;
    if (![token isKindOfClass:NSString.class] || ![jwks isKindOfClass:NSDictionary.class] ||
        ![jwks[@"keys"] isKindOfClass:NSArray.class] || !client.length || !nonce.length) return nil;
    NSArray *parts = [token componentsSeparatedByString:@"."];
    if (parts.count != 3) return nil;
    NSDictionary *h = object(parts[0]);
    NSData *sig = decode(parts[2]);
    if (![h[@"alg"] isEqual:@"RS256"] || ![h[@"kid"] isKindOfClass:NSString.class] || !sig.length) return nil;
    NSData *input = [[NSString stringWithFormat:@"%@.%@", parts[0], parts[1]] dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(input.bytes, (CC_LONG)input.length, hash);
    for (NSDictionary *k in jwks[@"keys"]) {
        if (![k isKindOfClass:NSDictionary.class] || ![k[@"kid"] isEqual:h[@"kid"]] ||
            ![k[@"kty"] isEqual:@"RSA"] || (k[@"alg"] && ![k[@"alg"] isEqual:@"RS256"]) ||
            (k[@"use"] && ![k[@"use"] isEqual:@"sig"])) continue;
        NSData *n = decode(k[@"n"]), *e = decode(k[@"e"]);
        if (n.length < 256 || n.length > 1024 || !e.length || e.length > 8 || sig.length != n.length) continue;
        NSMutableData *pair = [integer(n) mutableCopy];
        [pair appendData:integer(e)];
        NSData *key = der(0x30, pair);
        const unsigned char *cursor = key.bytes;
        RSA *rsa = d2i_RSAPublicKey(NULL, &cursor, key.length);
        if (!rsa) continue;
        int valid = RSA_verify(672 /* NID_sha256 */, hash, sizeof(hash), sig.bytes, (unsigned int)sig.length, rsa);
        RSA_free(rsa);
        if (valid != 1) continue;
        NSDictionary *c = object(parts[1]);
        id aud = c[@"aud"];
        BOOL audience = [aud isEqual:client] || ([aud isKindOfClass:NSArray.class] && [aud containsObject:client] &&
                        ([aud count] == 1 || [c[@"azp"] isEqual:client]));
        if (!audience || (c[@"azp"] && ![c[@"azp"] isEqual:client]) ||
            ![c[@"iss"] isEqual:@"https://auth.openai.com"] || ![c[@"nonce"] isEqual:nonce] ||
            ![c[@"exp"] isKindOfClass:NSNumber.class] || [c[@"exp"] doubleValue] <= now ||
            ![c[@"sub"] isKindOfClass:NSString.class] || ![c[@"sub"] length]) return nil;
        return c;
    }
    return nil;
}

NSDictionary *RetroCallback(NSString *raw, NSString *redirect, NSString *state, NSDate *expiry) {
    if (!state.length || !redirect.length || expiry.timeIntervalSinceNow <= 0 ||
        ![raw hasPrefix:[redirect stringByAppendingString:@"?"]]) return nil;
    NSURLComponents *url = [NSURLComponents componentsWithString:raw];
    if (url.fragment) return nil;
    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    for (NSURLQueryItem *item in url.queryItems) {
        if (params[item.name] || !item.value) return nil;
        params[item.name] = item.value;
    }
    if (![params[@"state"] isEqual:state] ||
        (params[@"iss"] && ![params[@"iss"] isEqual:@"https://auth.openai.com"])) return nil;
    return params;
}
