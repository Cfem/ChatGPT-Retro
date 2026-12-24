#import <UIKit/UIKit.h>
#import "OpenAIClient.h"
#import "RetroAuth.h"
#import "WiFiReturn.h"
#import "ChatMessage.h"
#import "LocalizationManager.h"
#include <curl/curl.h>
#import <CommonCrypto/CommonDigest.h>
#import <Security/Security.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <unistd.h>

NSString *const kChatGPTAuthStateDidChangeNotification = @"ChatGPTAuthStateDidChangeNotification";

static NSString *const kOpenAIApiKeyDefaultsKey      = @"OpenAIClientApiKey";
static NSString *const kOpenAIModelDefaultsKey       = @"OpenAIClientModel";
static NSString *const kOpenAICustomInstructionKey   = @"OpenAIClientCustomInstruction";
static NSString *const kOpenAISystemPromptsListKey   = @"OpenAIClientSystemPromptsList";
static NSString *const kOpenAICachedModelsKey        = @"OpenAIClientCachedModels";

// SIWC Storage Keys
static NSString *const kSIWCHostIdKey                = @"SIWC_HostId";
static NSString *const kSIWCIssuedClientIdKey        = @"SIWC_IssuedClientId";
static NSString *const kSIWCAccessTokenKey           = @"SIWC_AccessToken";
static NSString *const kSIWCRefreshTokenKey          = @"SIWC_RefreshToken";
static NSString *const kSIWCExpiresAtKey             = @"SIWC_ExpiresAt";
static NSString *const kSIWCUserEmailKey             = @"SIWC_UserEmail";
static NSString *const kSIWCUserNameKey              = @"SIWC_UserName";
static NSString *const kSIWCPlanSharingKey           = @"SIWC_PlanSharing";

static NSString *const kSIWCAuthorizeEndpoint        = @"https://auth.openai.com/api/accounts/authorize";
static NSString *const kSIWCTokenEndpoint            = @"https://auth.openai.com/api/accounts/oauth/token";
static NSString *const kSIWCRevokeEndpoint           = @"https://auth.openai.com/api/accounts/oauth/revoke";
static NSString *const kSIWCResource                 = @"https://api.openai.com/v1";
static NSString *const kSIWCScopes                   = @"openid profile email offline_access resource.invoke chatgpt.tokens.use.direct";
static const NSInteger kSIWCRedirectPort             = 8787;

static NSString *const kDefaultModel                 = @"gpt-4o-mini";

struct CurlMemoryStruct {
    char *memory;
    size_t size;
};

static size_t CurlWriteCallback(void *contents, size_t size, size_t nmemb, void *userp) {
    size_t realsize = size * nmemb;
    struct CurlMemoryStruct *mem = (struct CurlMemoryStruct *)userp;
    char *ptr = realloc(mem->memory, mem->size + realsize + 1);
    if (!ptr) return 0;
    mem->memory = ptr;
    memcpy(&(mem->memory[mem->size]), contents, realsize);
    mem->size += realsize;
    mem->memory[mem->size] = 0;
    return realsize;
}

@interface OpenAIClient ()
@property (nonatomic, copy, readwrite) NSString *hostId;
@property (nonatomic, copy, readwrite) NSString *issuedClientId;
@property (nonatomic, copy, readwrite) NSString *oauthAccessToken;
@property (nonatomic, copy, readwrite) NSString *oauthRefreshToken;
@property (nonatomic, copy, readwrite) NSString *userEmail;
@property (nonatomic, copy, readwrite) NSString *userName;
@property (nonatomic, assign, readwrite) BOOL isPlanSharingEnabled;
@property (nonatomic, assign) NSTimeInterval tokenExpiresAt;

@property (nonatomic, copy) NSString *pendingClient;
@property (nonatomic, strong) NSDate *pendingExpiry;
@property (nonatomic, strong) NSMutableArray *refreshWaiters;

// Active OAuth Transaction State
@property (nonatomic, copy) NSString *pendingCodeVerifier;
@property (nonatomic, copy) NSString *pendingState;
@property (nonatomic, copy) NSString *pendingNonce;
@property (nonatomic, copy) NSString *pendingRedirectUri;
@property (atomic, copy) NSString *lastAuthURL;
@property (nonatomic, copy) OpenAISignInHandler pendingSignInCompletion;

// Background Task & Loopback Socket
@property (nonatomic, strong) WiFiReturn *wifi;
@property (nonatomic, copy) NSString *wifiURL;
@property (atomic, assign) int listenSocketFD;
@property (nonatomic, assign) UIBackgroundTaskIdentifier bgTask;
@end

static NSError *authError(NSString *message) {
    return [NSError errorWithDomain:@"SIWC" code:400 userInfo:@{NSLocalizedDescriptionKey:message}];
}

static NSString *messageFor(NSDictionary *json, NSString *fallback) {
    id error = [json isKindOfClass:NSDictionary.class] ? json[@"error"] : nil;
    id code = [error isKindOfClass:NSDictionary.class] ? error[@"code"] : error;
    if (!code && [json isKindOfClass:NSDictionary.class]) code = json[@"code"];
    if ([code isKindOfClass:NSString.class] && [code containsString:@"usage_limit"]) return LocalizedString(@"limit_error");
    if ([code isEqual:@"subscription_sharing_user_not_eligible"]) return LocalizedString(@"plan_ineligible");
    if ([code isEqual:@"subscription_sharing_user_unavailable"] || [code isEqual:@"subscription_sharing_usage_unavailable"]) return LocalizedString(@"plan_unavailable");
    if ([code isEqual:@"chatpass_v2_scope_not_authorized"] || [code isEqual:@"chatpass_v2_invalid_authorization_context"])
        return LocalizedString(@"plan_missing");
    if ([code isEqual:@"subscription_sharing_invalid_user"] || ([code isKindOfClass:NSString.class] && [code containsString:@"workspace"])) return LocalizedString(@"workspace_error");
    id detail = [error isKindOfClass:NSDictionary.class] ? error[@"message"] : (error ? json[@"error_description"] : nil);
    return [detail isKindOfClass:NSString.class] ? detail : fallback;
}

@implementation OpenAIClient

+ (void)initialize {
    if (self == [OpenAIClient class]) {
        curl_global_init(CURL_GLOBAL_ALL);
    }
}

+ (instancetype)sharedClient {
    static OpenAIClient *shared = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        shared = [[OpenAIClient alloc] init];
    });
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _listenSocketFD = -1;
        _bgTask = UIBackgroundTaskInvalid;

        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];

        _selectedModel = [defaults stringForKey:kOpenAIModelDefaultsKey] ?: kDefaultModel;
        _customSystemInstruction = [defaults stringForKey:kOpenAICustomInstructionKey] ?: @"";

        NSArray *savedPrompts = [defaults arrayForKey:kOpenAISystemPromptsListKey];
        if (savedPrompts) {
            _systemPromptsList = [NSMutableArray array];
            for (NSDictionary *dict in savedPrompts) {
                [_systemPromptsList addObject:[dict mutableCopy]];
            }
        } else {
            _systemPromptsList = [NSMutableArray array];
            // Eğer daha önceden kalan customSystemInstruction varsa bunu ilk prompt olarak aktaralım
            if (_customSystemInstruction.length > 0) {
                [_systemPromptsList addObject:[@{
                    @"id": [[NSUUID UUID] UUIDString],
                    @"title": @"Özel Talimatım",
                    @"content": _customSystemInstruction,
                    @"enabled": @YES
                } mutableCopy]];
            }
        }

        if ([defaults objectForKey:@"OpenAI_ReasoningEffortLevel"] != nil) {
            _reasoningEffortLevel = [defaults integerForKey:@"OpenAI_ReasoningEffortLevel"];
        } else {
            _reasoningEffortLevel = 3; // Default: medium
        }
        _enableReasoningSummary = [defaults boolForKey:@"OpenAI_EnableReasoningSummary"];
        _enableWebSearch = [defaults boolForKey:@"enable_chatgpt_web_search"];
        _enableCodeInterpreter = [defaults boolForKey:@"OpenAI_EnableCodeInterpreter"];
        if ([defaults objectForKey:@"OpenAI_ModelTemperature"] != nil) {
            _modelTemperature = [defaults floatForKey:@"OpenAI_ModelTemperature"];
        } else {
            _modelTemperature = 0.7f;
        }

        // Advanced Cost Optimizations
        _enablePromptCaching = [defaults objectForKey:@"Adv_EnablePromptCaching"] ? [defaults boolForKey:@"Adv_EnablePromptCaching"] : YES;
        _enableTruncateAssistant = [defaults boolForKey:@"Adv_EnableTruncateAssistant"];
        _enableKeywordFiltering = [defaults boolForKey:@"Adv_EnableKeywordFiltering"];
        _maxHistoryTurns = [defaults objectForKey:@"Adv_MaxHistoryTurns"] ? [defaults integerForKey:@"Adv_MaxHistoryTurns"] : 8;

        // 1. Prepare App's Host ID (urn:uuid:...) per SIWC DevKit spec
        _hostId = [defaults stringForKey:kSIWCHostIdKey];
        if (!_hostId || ![_hostId hasPrefix:@"urn:uuid:"]) {
            NSString *uuidStr = [[[NSUUID UUID] UUIDString] lowercaseString];
            _hostId = [NSString stringWithFormat:@"urn:uuid:%@", uuidStr];
            [defaults setObject:_hostId forKey:kSIWCHostIdKey];
            [defaults synchronize];
        }

        _apiKey = RetroRead(_hostId)[@"key"] ?: [defaults stringForKey:kOpenAIApiKeyDefaultsKey] ?: [defaults stringForKey:@"openai_api_key"] ?: @"";
        if (_apiKey.length) [self saveApiKey:_apiKey];

        // Legacy tokens came from a connection without TLS or identity verification.
        for (NSString *key in @[kSIWCIssuedClientIdKey, kSIWCAccessTokenKey, kSIWCRefreshTokenKey,
                               kSIWCUserNameKey, kSIWCUserEmailKey, kSIWCPlanSharingKey, kSIWCExpiresAtKey])
            [defaults removeObjectForKey:key];
        NSDictionary *session = RetroRead([_hostId stringByAppendingString:@".session"]);
        if (session[@"client"] && [session[@"client"] isEqual:[defaults stringForKey:@"SIWCActiveClient"]] && [self registrations][session[@"client"]]) [self applySession:session];
    }
    return self;
}

- (void)setEnablePromptCaching:(BOOL)enablePromptCaching {
    _enablePromptCaching = enablePromptCaching;
    [[NSUserDefaults standardUserDefaults] setBool:enablePromptCaching forKey:@"Adv_EnablePromptCaching"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)setEnableTruncateAssistant:(BOOL)enableTruncateAssistant {
    _enableTruncateAssistant = enableTruncateAssistant;
    [[NSUserDefaults standardUserDefaults] setBool:enableTruncateAssistant forKey:@"Adv_EnableTruncateAssistant"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)setEnableKeywordFiltering:(BOOL)enableKeywordFiltering {
    _enableKeywordFiltering = enableKeywordFiltering;
    [[NSUserDefaults standardUserDefaults] setBool:enableKeywordFiltering forKey:@"Adv_EnableKeywordFiltering"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)setMaxHistoryTurns:(NSInteger)maxHistoryTurns {
    if (maxHistoryTurns < 1) maxHistoryTurns = 1;
    if (maxHistoryTurns > 20) maxHistoryTurns = 20;
    _maxHistoryTurns = maxHistoryTurns;
    [[NSUserDefaults standardUserDefaults] setInteger:maxHistoryTurns forKey:@"Adv_MaxHistoryTurns"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

#pragma mark - Context & Cost Optimization Helpers

- (NSSet<NSString *> *)extractKeywordsFromString:(NSString *)text {
    if (!text || text.length == 0) return [NSSet set];
    NSCharacterSet *punctAndSpace = [NSCharacterSet characterSetWithCharactersInString:@" \t\r\n.,;:!?'\"()[]{}<>/\\|@#$%^&*-_+=`~"];
    NSArray *words = [text componentsSeparatedByCharactersInSet:punctAndSpace];
    NSMutableSet *keywords = [NSMutableSet set];
    NSSet *stopWords = [NSSet setWithObjects:@"ve", @"ile", @"bir", @"bu", @"su", @"o", @"de", @"da", @"mi", @"mu", @"mü", @"icin", @"ama", @"fakat", @"gibi", @"kadar", @"the", @"and", @"is", @"in", @"to", @"of", @"it", @"that", @"you", @"was", @"for", @"on", @"are", @"as", @"with", @"at", @"be", @"this", @"have", @"from", nil];

    for (NSString *w in words) {
        NSString *cleaned = [[w lowercaseString] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (cleaned.length >= 3 && ![stopWords containsObject:cleaned]) {
            [keywords addObject:cleaned];
        }
    }
    return keywords;
}

- (NSString *)truncateAssistantMessage:(NSString *)text {
    if (!text || text.length <= 400) return text;
    // İlk 200 karakter + son 150 karakteri alarak aradaki uzun açıklamaları at
    NSString *head = [text substringToIndex:200];
    NSString *tail = [text substringFromIndex:text.length - 150];
    return [NSString stringWithFormat:@"%@\n[...detaylar maliyet tasarrufu için kırpıldı...]\n%@", head, tail];
}

- (NSArray<NSDictionary *> *)prepareOptimizedHistoryMessages:(NSArray *)historyMessages currentPrompt:(NSString *)currentPrompt {
    NSMutableArray<ChatMessage *> *filtered = [NSMutableArray array];
    for (ChatMessage *msg in historyMessages) {
        if ([msg.text containsString:@"iPad Mini 1 (iOS 8.4"] || [msg.text isEqualToString:@"..."]) {
            continue;
        }
        [filtered addObject:msg];
    }

    // 1. Sliding Window (Slider ile seçilen tur sayısı)
    NSInteger turnsLimit = self.maxHistoryTurns > 0 ? self.maxHistoryTurns : 8;
    NSInteger startIndex = 0;
    if ((NSInteger)filtered.count > turnsLimit) {
        startIndex = filtered.count - turnsLimit;
    }

    NSMutableArray<ChatMessage *> *windowedMessages = [NSMutableArray array];
    for (NSInteger i = startIndex; i < (NSInteger)filtered.count; i++) {
        [windowedMessages addObject:filtered[i]];
    }

    // 2. Anahtar Kelime Filtreleme (TF-IDF benzeri eşleşme)
    if (self.enableKeywordFiltering && currentPrompt.length > 0) {
        NSSet *promptKeywords = [self extractKeywordsFromString:currentPrompt];
        NSMutableArray<ChatMessage *> *relevantMessages = [NSMutableArray array];

        for (ChatMessage *msg in windowedMessages) {
            NSSet *msgKeywords = [self extractKeywordsFromString:msg.text];
            NSMutableSet *intersection = [promptKeywords mutableCopy];
            [intersection intersectSet:msgKeywords];

            // Kullanıcının mesajıysa veya ortak anahtar kelime barındırıyorsa tut
            if (msg.sender == ChatMessageSenderUser || intersection.count > 0) {
                [relevantMessages addObject:msg];
            }
        }
        // Eğer hiçbir eşleşme çıkmadıysa son 2 mesajı bari koru
        if (relevantMessages.count == 0 && windowedMessages.count > 0) {
            NSInteger keep = MIN((NSInteger)windowedMessages.count, 2);
            for (NSInteger i = windowedMessages.count - keep; i < (NSInteger)windowedMessages.count; i++) {
                [relevantMessages addObject:windowedMessages[i]];
            }
        }
        windowedMessages = relevantMessages;
    }

    // 3. Mesaj formatına dönüştürme ve (varsa) Asistan yanıtlarını kırpma
    NSMutableArray *result = [NSMutableArray array];
    for (ChatMessage *msg in windowedMessages) {
        NSString *role = (msg.sender == ChatMessageSenderUser) ? @"user" : @"assistant";
        NSString *body = msg.text ?: @"";

        if (self.enableTruncateAssistant && msg.sender == ChatMessageSenderAssistant) {
            body = [self truncateAssistantMessage:body];
        }

        [result addObject:@{
            @"role": role,
            @"content": body
        }];
    }

    return result;
}

- (void)saveApiKey:(NSString *)apiKey {
    _apiKey = [apiKey stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
    BOOL saved = RetroWrite(self.hostId, _apiKey.length ? @{@"key":_apiKey} : nil);
    if (saved || !_apiKey.length) {
        [[NSUserDefaults standardUserDefaults] removeObjectForKey:kOpenAIApiKeyDefaultsKey];
        [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"openai_api_key"];
    }
    if (!saved) dispatch_async(dispatch_get_main_queue(), ^{
        UIAlertView *alert = [[UIAlertView alloc] initWithTitle:LocalizedString(@"apikey_label")
            message:LocalizedString(@"storage_error") delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil];
        [alert show];
    });
}

- (void)saveSelectedModel:(NSString *)model {
    _selectedModel = [model stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: kDefaultModel;
    [[NSUserDefaults standardUserDefaults] setObject:_selectedModel forKey:kOpenAIModelDefaultsKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)saveCustomSystemInstruction:(NSString *)instruction {
    _customSystemInstruction = [instruction stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
    [[NSUserDefaults standardUserDefaults] setObject:_customSystemInstruction forKey:kOpenAICustomInstructionKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)saveSystemPromptsList:(NSArray *)prompts {
    _systemPromptsList = [NSMutableArray array];
    for (NSDictionary *dict in prompts) {
        [_systemPromptsList addObject:[dict mutableCopy]];
    }
    [[NSUserDefaults standardUserDefaults] setObject:_systemPromptsList forKey:kOpenAISystemPromptsListKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (NSString *)effectiveCombinedSystemInstructionWithWebSearch:(BOOL)webSearch {
    NSMutableString *combined = [NSMutableString string];

    // Kullanıcının sistem genelindeki aktif (tikli) talimatları ekleniyor
    for (NSDictionary *promptDict in self.systemPromptsList) {
        if ([promptDict[@"enabled"] boolValue]) {
            NSString *content = [promptDict[@"content"] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (content.length > 0) {
                if (combined.length > 0) {
                    [combined appendString:@"\n\n"];
                }
                [combined appendString:content];
            }
        }
    }

    if (webSearch) {
        if (combined.length > 0) {
            [combined appendString:@"\n\n"];
        }
        if ([[LocalizationManager sharedManager] isTurkish]) {
            [combined appendString:@"Web araması aktif. En güncel bilgilere göre cevap ver ve kaynakları/tarihleri belirt."];
        } else {
            [combined appendString:@"Web search is enabled. Answer using the most up-to-date information and cite sources/dates."];
        }
    }

    return combined;
}

- (void)setReasoningEffortLevel:(NSInteger)reasoningEffortLevel {
    if (reasoningEffortLevel < 0) reasoningEffortLevel = 0;
    if (reasoningEffortLevel > 6) reasoningEffortLevel = 6;
    _reasoningEffortLevel = reasoningEffortLevel;
    [[NSUserDefaults standardUserDefaults] setInteger:_reasoningEffortLevel forKey:@"OpenAI_ReasoningEffortLevel"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)setEnableReasoningSummary:(BOOL)enableReasoningSummary {
    _enableReasoningSummary = enableReasoningSummary;
    [[NSUserDefaults standardUserDefaults] setBool:_enableReasoningSummary forKey:@"OpenAI_EnableReasoningSummary"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)setEnableWebSearch:(BOOL)enableWebSearch {
    _enableWebSearch = enableWebSearch;
    [[NSUserDefaults standardUserDefaults] setBool:_enableWebSearch forKey:@"enable_chatgpt_web_search"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)setEnableCodeInterpreter:(BOOL)enableCodeInterpreter {
    _enableCodeInterpreter = enableCodeInterpreter;
    [[NSUserDefaults standardUserDefaults] setBool:_enableCodeInterpreter forKey:@"OpenAI_EnableCodeInterpreter"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)setModelTemperature:(float)modelTemperature {
    if (modelTemperature < 0.0f) modelTemperature = 0.0f;
    if (modelTemperature > 2.0f) modelTemperature = 2.0f;
    _modelTemperature = modelTemperature;
    [[NSUserDefaults standardUserDefaults] setFloat:_modelTemperature forKey:@"OpenAI_ModelTemperature"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (NSString *)reasoningEffortApiValueForLevel:(NSInteger)level {
    NSArray *levels = @[@"none", @"minimal", @"low", @"medium", @"high", @"xhigh", @"max"];
    if (level >= 0 && level < levels.count) {
        return levels[level];
    }
    return @"medium";
}

- (BOOL)supportsReasoningEffortForModel:(NSString *)model {
    return [self isModernOrReasoningModel:model];
}

- (BOOL)supportsWebSearchForModel:(NSString *)model {
    NSString *m = [model lowercaseString];
    if ([m hasPrefix:@"gpt-3.5"] || [m isEqualToString:@"gpt-4"] || [m hasPrefix:@"gpt-4-0"]) return NO;
    return YES;
}

- (BOOL)supportsCodeInterpreterForModel:(NSString *)model {
    NSString *m = [model lowercaseString];
    if ([m hasPrefix:@"gpt-3.5"]) return NO;
    return YES;
}

- (BOOL)supportsTemperatureForModel:(NSString *)model {
    return ![self isModernOrReasoningModel:model];
}

- (BOOL)isChatGPTAccountLinked {
    return (self.oauthAccessToken.length > 10);
}

- (BOOL)isAuthenticated {
    if ([self isChatGPTAccountLinked]) return YES;
    return (self.apiKey.length > 10);
}

- (NSString *)activeBearerToken {
    if ([self isChatGPTAccountLinked]) {
        return self.oauthAccessToken;
    }
    return self.apiKey;
}

#pragma mark - PKCE & Base64URL Helpers

- (NSString *)base64UrlEncodeData:(NSData *)data {
    NSString *base64 = [data base64EncodedStringWithOptions:0];
    base64 = [base64 stringByReplacingOccurrencesOfString:@"+" withString:@"-"];
    base64 = [base64 stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    base64 = [base64 stringByReplacingOccurrencesOfString:@"=" withString:@""];
    return base64;
}

- (NSString *)generateRandomBase64UrlToken {
    uint8_t bytes[32];
    arc4random_buf(bytes, sizeof(bytes));
    NSData *data = [NSData dataWithBytes:bytes length:32];
    return [self base64UrlEncodeData:data];
}

- (NSString *)sha256Base64Url:(NSString *)input {
    NSData *data = [input dataUsingEncoding:NSUTF8StringEncoding];
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSData *hashData = [NSData dataWithBytes:digest length:CC_SHA256_DIGEST_LENGTH];
    return [self base64UrlEncodeData:hashData];
}

- (NSString *)urlEncode:(NSString *)str {
    if (!str) return @"";
    CFStringRef encoded = CFURLCreateStringByAddingPercentEscapes(kCFAllocatorDefault,
                                                                  (__bridge CFStringRef)str,
                                                                  NULL,
                                                                  CFSTR("!*'();:@&=+$,/?%#[] "),
                                                                  kCFStringEncodingUTF8);
    return (__bridge_transfer NSString *)encoded;
}

- (NSDictionary *)registrations {
    return [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"SIWCRegistrations"] ?: @{};
}

- (void)cancelLogin {
    [self stopLoopbackListener];
    self.pendingState = self.pendingNonce = self.pendingCodeVerifier = nil;
    self.pendingClient = self.pendingRedirectUri = self.lastAuthURL = nil;
    self.pendingExpiry = nil;
    self.pendingSignInCompletion = nil;
}

#pragma mark - Sign in with ChatGPT (Direct Safari + 127.0.0.1 Loopback Server)

- (NSString *)currentAuthorizationURL {
    return self.lastAuthURL ?: @"";
}

- (NSString *)startWiFiReturn {
    if (!self.pendingState.length || self.pendingExpiry.timeIntervalSinceNow <= 0) return nil;
    if (self.wifiURL) return self.wifiURL;
    self.wifi = [WiFiReturn new];
    NSString *attempt = self.pendingState;
    __weak typeof(self) weakSelf = self;
    uint16_t port = [NSURL URLWithString:self.pendingRedirectUri].port.unsignedShortValue;
    self.wifiURL = [self.wifi listenOnPort:port callback:^BOOL(NSString *url) {
        OpenAIClient *client = weakSelf;
        if (![attempt isEqual:client.pendingState] || !client.wifi) return NO;
        NSDictionary *params = RetroCallback(url,client.pendingRedirectUri,attempt,client.pendingExpiry);
        if (![params[@"code"] length] && !params[@"error"]) return NO;
        [client handleIncomingCallbackURLString:url completion:client.pendingSignInCompletion];
        return YES;
    }];
    return self.wifiURL;
}

- (void)stopLoopbackListener {
    [self.wifi stop];
    self.wifi = nil;
    self.wifiURL = nil;
    if (self.listenSocketFD >= 0) {
        shutdown(self.listenSocketFD, SHUT_RDWR);
        close(self.listenSocketFD);
        self.listenSocketFD = -1;
    }
    if (self.bgTask != UIBackgroundTaskInvalid) {
        [[UIApplication sharedApplication] endBackgroundTask:self.bgTask];
        self.bgTask = UIBackgroundTaskInvalid;
    }
}

- (NSString *)prepareLoginForClient:(NSString *)client consent:(BOOL)consent callback:(OpenAISignInHandler)callback {
    [self cancelLogin];
    self.pendingSignInCompletion = callback;
    self.pendingClient = client.length && [self registrations][client] ? client : nil;
    self.pendingExpiry = [NSDate dateWithTimeIntervalSinceNow:600];

    // Generate fresh state, nonce, and PKCE values
    self.pendingState = [self generateRandomBase64UrlToken];
    self.pendingNonce = [self generateRandomBase64UrlToken];
    self.pendingCodeVerifier = [self generateRandomBase64UrlToken];
    NSString *codeChallenge = [self sha256Base64Url:self.pendingCodeVerifier];

    // Start background task so iOS 8 keeps our loopback callback server alive
    UIApplication *app = [UIApplication sharedApplication];
    self.bgTask = [app beginBackgroundTaskWithExpirationHandler:^{
        [self stopLoopbackListener];
    }];

    int serverFD = socket(AF_INET, SOCK_STREAM, 0);
    int opt = 1;
    setsockopt(serverFD, SOL_SOCKET, SO_REUSEADDR, &opt, sizeof(opt));

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    addr.sin_port = htons(kSIWCRedirectPort);

    NSInteger boundPort = kSIWCRedirectPort;
    if (bind(serverFD, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
        // Fallback to any free ephemeral port if 8787 is busy
        addr.sin_port = 0;
        if (bind(serverFD, (struct sockaddr *)&addr, sizeof(addr)) < 0) { close(serverFD); serverFD = -1; }
        socklen_t len = sizeof(addr);
        getsockname(serverFD, (struct sockaddr *)&addr, &len);
        boundPort = ntohs(addr.sin_port);
    }

    if (listen(serverFD, 5) < 0) {
        if (serverFD >= 0) close(serverFD);
        [self cancelLogin];
        return nil;
    }
    self.listenSocketFD = serverFD;
    self.pendingRedirectUri = [NSString stringWithFormat:@"http://127.0.0.1:%ld/auth/callback", (long)boundPort];

    BOOL hasIssuedClient = self.pendingClient.length > 0;
    NSString *clientIdParam = self.pendingClient ?: @"dynamic_agent_client";

    NSMutableString *authUrl = [NSMutableString stringWithFormat:@"%@?client_id=%@&response_type=code&redirect_uri=%@&scope=%@&resource=%@&state=%@&nonce=%@&code_challenge_method=S256&code_challenge=%@&ext_agent_host_id=%@",
                                kSIWCAuthorizeEndpoint,
                                [self urlEncode:clientIdParam],
                                [self urlEncode:self.pendingRedirectUri],
                                [self urlEncode:kSIWCScopes],
                                [self urlEncode:kSIWCResource],
                                [self urlEncode:self.pendingState],
                                [self urlEncode:self.pendingNonce],
                                [self urlEncode:codeChallenge],
                                [self urlEncode:self.hostId]];

    if (!hasIssuedClient) {
        [authUrl appendFormat:@"&agent_name_hint=%@", [self urlEncode:@"ChatGPT Retro"]];
    }
    if (hasIssuedClient && consent) [authUrl appendString:@"&prompt=consent"];

    self.lastAuthURL = authUrl;
    NSString *attempt = self.pendingNonce;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 600 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if ([attempt isEqual:self.pendingNonce] && self.pendingState) [self cancelLogin];
    });

    // Accept callback on background thread
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        while ([self.lastAuthURL isEqual:authUrl] && self.listenSocketFD == serverFD) {
            struct sockaddr_in clientAddr;
            socklen_t clientLen = sizeof(clientAddr);
            int clientFD = accept(serverFD, (struct sockaddr *)&clientAddr, &clientLen);
            if (clientFD < 0) break;

            struct timeval timeout = {5, 0};
            setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
            int noSignal = 1;
            setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, sizeof(noSignal));
            char buffer[16384];
            size_t used = 0;
            while (used < sizeof(buffer)-1) {
                ssize_t n = recv(clientFD, buffer+used, sizeof(buffer)-1-used, 0);
                if (n <= 0) break;
                used += n;
                buffer[used] = 0;
                if (strstr(buffer, "\r\n")) break;
            }
            NSString *request = [[NSString alloc] initWithBytes:buffer length:used encoding:NSUTF8StringEncoding];
            NSArray *fields = [request componentsSeparatedByString:@" "];
            BOOL match = fields.count >= 3 && [fields[0] isEqual:@"GET"] && [fields[1] hasPrefix:@"/auth/callback?"];
            const char *reply = "HTTP/1.1 200 OK\r\nCache-Control: no-store\r\nContent-Type: text/html; charset=utf-8\r\nConnection: close\r\n\r\n<a href='chatgptretro://return'>ChatGPT Retro</a>";
            send(clientFD, reply, strlen(reply), 0);
            close(clientFD);
            if (match) dispatch_async(dispatch_get_main_queue(), ^{
                if (![self.lastAuthURL isEqual:authUrl]) return;
                NSString *url = [NSString stringWithFormat:@"http://127.0.0.1:%ld%@", (long)boundPort, fields[1]];
                [self handleIncomingCallbackURLString:url completion:self.pendingSignInCompletion];
            });
        }
    });
    return authUrl;
}

- (void)handleIncomingCallbackURLString:(NSString *)rawInput completion:(OpenAISignInHandler)completion {
    NSString *raw = [rawInput stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSDictionary *params = RetroCallback(raw, self.pendingRedirectUri, self.pendingState, self.pendingExpiry);
    NSString *code = params[@"code"];
    NSString *effectiveClientId = params[@"client_id"] ?: self.pendingClient;
    if (!params) {
        if (completion) completion(NO, authError(LocalizedString(@"invalid_callback")));
        return;
    }
    NSString *nonce = self.pendingNonce;
    NSString *verifier = self.pendingCodeVerifier;
    NSString *extractedRedirectUri = self.pendingRedirectUri;
    NSString *expectedSubject = self.pendingClient ? [self registrations][self.pendingClient][@"sub"] : nil;
    self.pendingState = self.pendingCodeVerifier = self.lastAuthURL = nil;
    [self stopLoopbackListener];
    if (params[@"error"] || !code.length || !effectiveClientId.length ||
        [effectiveClientId isEqual:@"dynamic_agent_client"] ||
        (self.pendingClient && ![self.pendingClient isEqual:effectiveClientId])) {
        if (completion) completion(NO, authError(messageFor(params, LocalizedString(@"callback_error"))));
        return;
    }
    NSString *formBody = [NSString stringWithFormat:@"grant_type=authorization_code&client_id=%@&code=%@&code_verifier=%@&redirect_uri=%@&resource=%@",
                          [self urlEncode:effectiveClientId],
                          [self urlEncode:code],
                          [self urlEncode:verifier],
                          [self urlEncode:extractedRedirectUri],
                          [self urlEncode:kSIWCResource]];

    NSDictionary *headers = @{
        @"Content-Type": @"application/x-www-form-urlencoded",
        @"Accept": @"application/json"
    };

    [self curlURL:kSIWCTokenEndpoint
                           method:@"POST"
                          headers:headers
                             body:[formBody dataUsingEncoding:NSUTF8StringEncoding]
                       completion:^(NSData *data, NSInteger statusCode, NSError *error, NSTimeInterval serverTime) {
        if (![nonce isEqual:self.pendingNonce]) return;
        NSDictionary *json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if (error || statusCode != 200 || ![json isKindOfClass:NSDictionary.class] || !json[@"id_token"]) {
            if (completion) completion(NO, error ?: authError(messageFor(json, [NSString stringWithFormat:@"%@ (HTTP %ld)", LocalizedString(@"exchange_error"), (long)statusCode])));
            return;
        }
        NSTimeInterval start = NSProcessInfo.processInfo.systemUptime;
        [self performCurlRequestToURL:@"https://auth.openai.com/.well-known/jwks.json" method:@"GET"
                              headers:@{} body:nil completion:^(NSData *keys, NSInteger status, NSError *failure) {
            if (![nonce isEqual:self.pendingNonce]) return;
            NSDictionary *jwks = keys && status == 200 ? [NSJSONSerialization JSONObjectWithData:keys options:0 error:nil] : nil;
            NSTimeInterval now = NSDate.date.timeIntervalSince1970;
            if (serverTime > 0) now = serverTime + NSProcessInfo.processInfo.systemUptime - start;
            NSDictionary *claims = RetroVerifyAt(json[@"id_token"], jwks, effectiveClientId, nonce, now);
            if (!claims || (expectedSubject && ![expectedSubject isEqual:claims[@"sub"]])) {
                if (completion) completion(NO, failure ?: authError(LocalizedString(!jwks ? @"jwks_error" : !claims ? @"identity_error" : @"workspace_error")));
                return;
            }
            if (![self saveSession:json client:effectiveClientId identity:claims]) {
                if (completion) completion(NO, authError(LocalizedString(@"storage_error")));
                return;
            }
            [self cancelLogin];
            [[NSNotificationCenter defaultCenter] postNotificationName:kChatGPTAuthStateDidChangeNotification object:nil];
            if (completion) completion(YES, nil);
        }];
    }];
}

- (void)applySession:(NSDictionary *)session {
    self.issuedClientId = session[@"client"];
    self.oauthAccessToken = session[@"access"];
    self.oauthRefreshToken = session[@"refresh"];
    self.tokenExpiresAt = [session[@"expiry"] doubleValue];
    self.isPlanSharingEnabled = [session[@"sharing"] boolValue];
    NSDictionary *profile = self.issuedClientId ? [self registrations][self.issuedClientId] : nil;
    self.userEmail = profile[@"email"];
    self.userName = profile[@"name"];
}

- (BOOL)saveSession:(NSDictionary *)json client:(NSString *)client identity:(NSDictionary *)claims {
    if (![json[@"access_token"] isKindOfClass:NSString.class] || ![json[@"access_token"] length]) return NO;
    NSString *refresh = json[@"refresh_token"] ?: (claims ? @"" : self.oauthRefreshToken);
    if (![refresh isKindOfClass:NSString.class]) return NO;
    NSString *scope = json[@"scope"];
    BOOL sharing = !claims && !scope ? self.isPlanSharingEnabled :
        [scope isKindOfClass:NSString.class] && [[scope componentsSeparatedByString:@" "] containsObject:@"chatgpt.tokens.use.direct"];
    NSTimeInterval ttl = [json[@"expires_in"] isKindOfClass:NSNumber.class] ? [json[@"expires_in"] doubleValue] : 3600;
    NSDictionary *session = @{@"client":client, @"access":json[@"access_token"], @"refresh":refresh,
                              @"expiry":@(NSDate.date.timeIntervalSince1970 + ttl), @"sharing":@(sharing)};
    NSMutableDictionary *profiles = [[self registrations] mutableCopy];
    if (claims && profiles[client] && ![profiles[client][@"sub"] isEqual:claims[@"sub"]]) return NO;
    if (!RetroWrite([self.hostId stringByAppendingString:@".session"], session)) return NO;
    if (claims) {
        profiles[client] = @{@"sub":claims[@"sub"],
                             @"email":[claims[@"email"] isKindOfClass:NSString.class] ? claims[@"email"] : @"",
                             @"name":[claims[@"name"] isKindOfClass:NSString.class] ? claims[@"name"] : @""};
        [[NSUserDefaults standardUserDefaults] setObject:profiles forKey:@"SIWCRegistrations"];
        [[NSUserDefaults standardUserDefaults] removeObjectForKey:kOpenAICachedModelsKey];
    }
    [[NSUserDefaults standardUserDefaults] setObject:client forKey:@"SIWCActiveClient"];
    [self applySession:session];
    return YES;
}

- (void)refreshOAuthTokenIfNeededWithCompletion:(void (^)(BOOL success))completion {
    if (![self isChatGPTAccountLinked]) {
        if (completion) completion(NO);
        return;
    }

    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if (self.tokenExpiresAt > now + 60.0) {
        if (completion) completion(YES);
        return;
    }

    if (!self.oauthRefreshToken.length || !self.issuedClientId.length) {
        completion(NO);
        return;
    }
    if (self.refreshWaiters) {
        [self.refreshWaiters addObject:[completion copy]];
        return;
    }
    self.refreshWaiters = [NSMutableArray arrayWithObject:[completion copy]];
    NSString *token = self.oauthRefreshToken;
    NSString *client = self.issuedClientId;
    NSString *formBody = [NSString stringWithFormat:@"grant_type=refresh_token&client_id=%@&refresh_token=%@&resource=%@",
                          [self urlEncode:self.issuedClientId],
                          [self urlEncode:self.oauthRefreshToken],
                          [self urlEncode:kSIWCResource]];

    NSDictionary *headers = @{
        @"Content-Type": @"application/x-www-form-urlencoded",
        @"Accept": @"application/json"
    };

    [self performCurlRequestToURL:kSIWCTokenEndpoint
                           method:@"POST"
                          headers:headers
                             body:[formBody dataUsingEncoding:NSUTF8StringEncoding]
                       completion:^(NSData *data, NSInteger statusCode, NSError *error) {
        NSDictionary *json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        BOOL ok = statusCode == 200 && [json isKindOfClass:NSDictionary.class] &&
                  [client isEqual:self.issuedClientId] && [token isEqual:self.oauthRefreshToken] &&
                  [self saveSession:json client:client identity:nil];
        NSArray *waiters = self.refreshWaiters;
        self.refreshWaiters = nil;
        for (void (^callback)(BOOL) in waiters) callback(ok);
    }];
}

- (void)disconnectChatGPTAccountWithCompletion:(void (^)(void))completion {
    NSString *tokenToRevoke = self.oauthRefreshToken.length > 0 ? self.oauthRefreshToken : self.oauthAccessToken;
    NSString *cid = self.issuedClientId;

    [self cancelLogin];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"SIWCActiveClient"];
    [self applySession:nil];
    RetroWrite([self.hostId stringByAppendingString:@".session"], nil);
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:kOpenAICachedModelsKey];

    [[NSNotificationCenter defaultCenter] postNotificationName:kChatGPTAuthStateDidChangeNotification object:nil];

    if (tokenToRevoke.length > 0 && cid.length > 0) {
        NSString *formBody = [NSString stringWithFormat:@"token=%@&token_type_hint=refresh_token&client_id=%@",
                              [self urlEncode:tokenToRevoke],
                              [self urlEncode:cid]];
        NSDictionary *headers = @{ @"Content-Type": @"application/x-www-form-urlencoded" };
        [self performCurlRequestToURL:kSIWCRevokeEndpoint
                               method:@"POST"
                              headers:headers
                                 body:[formBody dataUsingEncoding:NSUTF8StringEncoding]
                           completion:^(NSData *data, NSInteger statusCode, NSError *error) {
            if (completion) completion();
        }];
    } else {
        if (completion) completion();
    }
}

#pragma mark - Model Classification Helpers

- (BOOL)isModernOrReasoningModel:(NSString *)model {
    NSString *m = [model lowercaseString];
    if ([m hasPrefix:@"o1"] || [m hasPrefix:@"o3"] || [m hasPrefix:@"o4"]) return YES;
    if ([m containsString:@"luna"] || [m containsString:@"sol"] || [m containsString:@"terra"] || [m containsString:@"astra"]) return YES;
    if ([m hasPrefix:@"gpt-5"] || [m hasPrefix:@"gpt-6"]) return YES;
    return NO;
}

#pragma mark - cURL Request Engine

// libcurl delivers each header separately. Use only the verified token response's Date.
static size_t tokenDate(char *ptr, size_t size, size_t count, void *context) {
    size_t length = size * count;
    if (length > 6 && length < 128 && !strncasecmp(ptr, "Date:", 5)) {
        char date[128] = {0};
        memcpy(date, ptr + 5, length - 5);
        *(time_t *)context = curl_getdate(date, NULL);
    }
    return length;
}


- (void)performCurlRequestToURL:(NSString *)urlString 
                         method:(NSString *)method 
                        headers:(NSDictionary *)headers 
                           body:(NSData *)bodyData 
                     completion:(void (^)(NSData *data, NSInteger statusCode, NSError *error))completion {

    [self curlURL:urlString method:method headers:headers body:bodyData completion:^(NSData *data, NSInteger status, NSError *error, NSTimeInterval now) {
        if (completion) completion(data, status, error);
    }];
}

- (void)curlURL:(NSString *)urlString method:(NSString *)method headers:(NSDictionary *)headers body:(NSData *)bodyData
     completion:(void (^)(NSData *, NSInteger, NSError *, NSTimeInterval))completion {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        CURL *curl = curl_easy_init();
        if (!curl) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) {
                    NSError *err = [NSError errorWithDomain:@"OpenAIClient" code:-1 userInfo:@{NSLocalizedDescriptionKey: @"cURL başlatılamadı."}];
                    completion(nil, 0, err, 0);
                }
            });
            return;
        }

        struct CurlMemoryStruct chunk;
        chunk.memory = malloc(1);
        chunk.size = 0;

        struct curl_slist *headerList = NULL;
        for (NSString *key in headers) {
            NSString *val = headers[key];
            NSString *combined = [NSString stringWithFormat:@"%@: %@", key, val];
            headerList = curl_slist_append(headerList, [combined UTF8String]);
        }

        curl_easy_setopt(curl, CURLOPT_URL, [urlString UTF8String]);
        curl_easy_setopt(curl, CURLOPT_HTTPHEADER, headerList);
        curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, CurlWriteCallback);
        curl_easy_setopt(curl, CURLOPT_WRITEDATA, (void *)&chunk);
        curl_easy_setopt(curl, CURLOPT_TIMEOUT, 90L);
        curl_easy_setopt(curl, CURLOPT_CONNECTTIMEOUT, 20L);
        curl_easy_setopt(curl, CURLOPT_FOLLOWLOCATION, 0L);
        curl_easy_setopt(curl, CURLOPT_NOSIGNAL, 1L);

        NSString *roots = [[NSBundle mainBundle] pathForResource:@"cacert" ofType:@"pem"];
        curl_easy_setopt(curl, CURLOPT_CAINFO, roots.fileSystemRepresentation ?: "");
        curl_easy_setopt(curl, CURLOPT_SSL_VERIFYPEER, 1L);
        curl_easy_setopt(curl, CURLOPT_SSL_VERIFYHOST, 2L);

        if ([method isEqualToString:@"POST"]) {
            curl_easy_setopt(curl, CURLOPT_POST, 1L);
            if (bodyData && bodyData.length > 0) {
                curl_easy_setopt(curl, CURLOPT_POSTFIELDS, [bodyData bytes]);
                curl_easy_setopt(curl, CURLOPT_POSTFIELDSIZE, (long)[bodyData length]);
            }
        } else {
            curl_easy_setopt(curl, CURLOPT_HTTPGET, 1L);
        }

        time_t received = 0;
        if ([urlString isEqual:kSIWCTokenEndpoint]) {
            curl_easy_setopt(curl, CURLOPT_HEADERFUNCTION, tokenDate);
            curl_easy_setopt(curl, CURLOPT_HEADERDATA, &received);
        }
        CURLcode res = curl_easy_perform(curl);
        long httpCode = 0;
        curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &httpCode);

        NSData *responseData = nil;
        NSError *reqError = nil;

        if (res == CURLE_OK) {
            if (chunk.memory && chunk.size > 0) {
                responseData = [NSData dataWithBytes:chunk.memory length:chunk.size];
            }
        } else {
            const char *errStr = curl_easy_strerror(res);
            NSString *errDesc = [NSString stringWithUTF8String:errStr] ?: @"Bilinmeyen ağ hatası";
            reqError = [NSError errorWithDomain:@"OpenAIClient" code:res userInfo:@{NSLocalizedDescriptionKey: errDesc}];
        }

        if (chunk.memory) {
            free(chunk.memory);
        }
        curl_slist_free_all(headerList);
        curl_easy_cleanup(curl);

        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) {
                completion(responseData, httpCode, reqError, received);
            }
        });
    });
}

#pragma mark - Public API Methods

- (void)fetchAvailableModelsWithCompletion:(OpenAIModelsHandler)completion {
    if (![self isAuthenticated]) {
        if (completion) {
            NSError *err = [NSError errorWithDomain:@"OpenAIClient" 
                                               code:401 
                                           userInfo:@{NSLocalizedDescriptionKey: @"Lütfen önce ChatGPT ile giriş yapın veya bir OpenAI API Anahtarı girin."}];
            completion(nil, err);
        }
        return;
    }

    NSString *requestedClient = self.issuedClientId;
    [self refreshOAuthTokenIfNeededWithCompletion:^(BOOL refreshed) {
        if (requestedClient && (!refreshed || ![requestedClient isEqual:self.issuedClientId] || !self.isPlanSharingEnabled)) {
            if (completion) completion(nil, authError(LocalizedString(refreshed ? @"plan_missing" : @"workspace_error")));
            return;
        }
        NSString *urlString = @"https://api.openai.com/v1/models";
        NSDictionary *headers = @{
            @"Authorization": [NSString stringWithFormat:@"Bearer %@", [self activeBearerToken]],
            @"Accept": @"application/json"
        };

        [self performCurlRequestToURL:urlString 
                               method:@"GET" 
                              headers:headers 
                                 body:nil 
                           completion:^(NSData *data, NSInteger statusCode, NSError *error) {
            
            if (error) {
                if (completion) completion(nil, error);
                return;
            }

            if (statusCode != 200) {
                NSDictionary *body = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
                NSString *errMsg = messageFor(body, [NSString stringWithFormat:@"HTTP %ld", (long)statusCode]);
                NSError *apiErr = [NSError errorWithDomain:@"OpenAIClient" code:statusCode userInfo:@{NSLocalizedDescriptionKey: errMsg}];
                if (completion) completion(nil, apiErr);
                return;
            }

            NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            NSMutableArray *supported = [NSMutableArray array];

            // 1. SIWC Model Catalog format: { "models": [ { "slug": "...", "display_name": "...", "visibility": "list" } ] }
            if ([json[@"models"] isKindOfClass:[NSArray class]]) {
                for (NSDictionary *m in json[@"models"]) {
                    NSString *visibility = m[@"visibility"];
                    NSString *slug = m[@"slug"];
                    if (slug && (!visibility || [visibility isEqualToString:@"list"])) {
                        [supported addObject:slug];
                    }
                }
            }
            // 2. Standard Platform API format: { "data": [ { "id": "..." } ] }
            else if ([json[@"data"] isKindOfClass:[NSArray class]]) {
                for (NSDictionary *m in json[@"data"]) {
                    NSString *modelId = m[@"id"];
                    if ([modelId hasPrefix:@"gpt-"] || [modelId hasPrefix:@"o1"] || [modelId hasPrefix:@"o3"] || [modelId hasPrefix:@"o4"] || [modelId hasPrefix:@"chatgpt-"]) {
                        [supported addObject:modelId];
                    }
                }
                [supported sortUsingSelector:@selector(compare:)];
            }

            if (requestedClient && ![requestedClient isEqual:self.issuedClientId]) {
                if (completion) completion(nil, authError(LocalizedString(@"workspace_error")));
                return;
            }
            if (supported.count > 0) {
                [[NSUserDefaults standardUserDefaults] setObject:supported forKey:kOpenAICachedModelsKey];
                [[NSUserDefaults standardUserDefaults] synchronize];
            }

            if (completion) completion(supported, nil);
        }];
    }];
}

- (void)sendMessage:(NSString *)prompt 
            history:(NSArray *)historyMessages 
          webSearch:(BOOL)webSearch
         completion:(OpenAICompletionHandler)completion {

    if (![self isAuthenticated]) {
        if (completion) {
            NSError *err = [NSError errorWithDomain:@"OpenAIClient" 
                                               code:401 
                                           userInfo:@{NSLocalizedDescriptionKey: @"Kimlik doğrulaması bulunamadı. Lütfen Ayarlar'dan ChatGPT ile giriş yapın veya API Anahtarınızı girin."}];
            completion(nil, err);
        }
        return;
    }

    NSString *requestedClient = self.issuedClientId;
    [self refreshOAuthTokenIfNeededWithCompletion:^(BOOL refreshed) {
        if (requestedClient && (!refreshed || ![requestedClient isEqual:self.issuedClientId] || !self.isPlanSharingEnabled)) {
            if (completion) completion(nil, authError(LocalizedString(refreshed ? @"plan_missing" : @"workspace_error")));
            return;
        }
        if ([self isChatGPTAccountLinked]) {
            [self sendMessageViaResponsesAPI:prompt history:historyMessages webSearch:webSearch completion:completion];
        } else {
            [self sendMessageViaChatCompletionsAPI:prompt history:historyMessages webSearch:webSearch completion:completion];
        }
    }];
}

// SIWC Direct Plan Sharing Endpoint (/v1/responses with SSE streaming as required by SIWC DevKit)
- (void)sendMessageViaResponsesAPI:(NSString *)prompt
                           history:(NSArray *)historyMessages
                         webSearch:(BOOL)webSearch
                        completion:(OpenAICompletionHandler)completion {

    NSString *model = (self.selectedModel.length > 0) ? self.selectedModel : kDefaultModel;
    NSString *urlString = @"https://api.openai.com/v1/responses";

    NSString *instructions = [self effectiveCombinedSystemInstructionWithWebSearch:webSearch];

    // Optimize edilmiş geçmişi al (Sliding window + keyword filter + truncate assistant)
    NSArray *optimizedHistory = [self prepareOptimizedHistoryMessages:historyMessages currentPrompt:prompt];
    NSMutableArray *inputMessages = [NSMutableArray arrayWithArray:optimizedHistory];

    [inputMessages addObject:@{
        @"role": @"user",
        @"content": prompt ?: @""
    }];

    NSMutableDictionary *payloadDict = [NSMutableDictionary dictionary];
    payloadDict[@"model"] = model;
    payloadDict[@"input"] = inputMessages;
    if (instructions.length > 0) {
        payloadDict[@"instructions"] = instructions;
    }
    payloadDict[@"store"] = @NO;
    payloadDict[@"stream"] = @YES;

    // 1. Reasoning Effort & Reasoning Summary (Responses API spec: reasoning: { effort: "...", summary: "auto" })
    if ([self supportsReasoningEffortForModel:model]) {
        NSMutableDictionary *reasoningDict = [NSMutableDictionary dictionary];
        reasoningDict[@"effort"] = [self reasoningEffortApiValueForLevel:self.reasoningEffortLevel];
        if (self.enableReasoningSummary) {
            reasoningDict[@"summary"] = @"auto";
        }
        payloadDict[@"reasoning"] = reasoningDict;
    } else if ([self supportsTemperatureForModel:model]) {
        payloadDict[@"temperature"] = @(self.modelTemperature);
    }

    // 2. Hosted Tools (web_search, code_interpreter)
    NSMutableArray *toolsArray = [NSMutableArray array];
    BOOL effectiveWebSearch = webSearch || self.enableWebSearch;
    if (effectiveWebSearch && [self supportsWebSearchForModel:model]) {
        [toolsArray addObject:@{ @"type": @"web_search" }];
    }
    if (self.enableCodeInterpreter && [self supportsCodeInterpreterForModel:model]) {
        [toolsArray addObject:@{
            @"type": @"code_interpreter",
            @"container": @{ @"type": @"auto" }
        }];
    }
    if (toolsArray.count > 0) {
        payloadDict[@"tools"] = toolsArray;
    }

    NSData *bodyData = [NSJSONSerialization dataWithJSONObject:payloadDict options:0 error:nil];
    NSDictionary *headers = @{
        @"Content-Type": @"application/json; charset=utf-8",
        @"Accept": @"text/event-stream",
        @"Authorization": [NSString stringWithFormat:@"Bearer %@", [self activeBearerToken]]
    };

    [self performCurlRequestToURL:urlString
                           method:@"POST"
                          headers:headers
                             body:bodyData
                       completion:^(NSData *data, NSInteger statusCode, NSError *error) {
        if (error) {
            if (completion) completion(nil, error);
            return;
        }

        NSDictionary *failure = statusCode == 400 && data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        id details = [failure isKindOfClass:NSDictionary.class] ? failure[@"error"] : nil;
        NSString *param = [details isKindOfClass:NSDictionary.class] ? details[@"param"] : nil;
        if ([param isKindOfClass:NSString.class] && ([param hasPrefix:@"tools"] || [param hasPrefix:@"reasoning"]) &&
            (payloadDict[@"tools"] || payloadDict[@"reasoning"])) {
            [payloadDict removeObjectForKey:@"tools"];
            if (payloadDict[@"reasoning"]) {
                // Eğer model none/max gibi uç bir değeri desteklemiyorsa güvenli medium'a veya parametresiz haline düş
                [payloadDict removeObjectForKey:@"reasoning"];
            }
            NSData *fallbackBody = [NSJSONSerialization dataWithJSONObject:payloadDict options:0 error:nil];
            [self performCurlRequestToURL:urlString method:@"POST" headers:headers body:fallbackBody completion:^(NSData *fData, NSInteger fStatus, NSError *fErr) {
                if (fErr) {
                    if (completion) completion(nil, fErr);
                    return;
                }
                [self parseResponsesAPIOutput:fData statusCode:fStatus completion:completion];
            }];
            return;
        }

        [self parseResponsesAPIOutput:data statusCode:statusCode completion:completion];
    }];
}

- (void)parseResponsesAPIOutput:(NSData *)data statusCode:(NSInteger)statusCode completion:(OpenAICompletionHandler)completion {
    if (statusCode != 200) {
        NSDictionary *body = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSString *errMsg = messageFor(body, [NSString stringWithFormat:@"HTTP %ld", (long)statusCode]);
        NSError *apiErr = [NSError errorWithDomain:@"OpenAIClient" code:statusCode userInfo:@{NSLocalizedDescriptionKey: errMsg}];
        if (completion) completion(nil, apiErr);
        return;
    }

    NSString *rawStr = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
    BOOL completed = NO;
    NSMutableString *collectedText = [NSMutableString string];

    NSArray *lines = [rawStr componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    for (NSString *line in lines) {
        NSString *trimmed = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if ([trimmed hasPrefix:@"data:"]) {
            NSString *jsonPart = [[trimmed substringFromIndex:5] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            if ([jsonPart isEqualToString:@"[DONE]"] || jsonPart.length == 0) continue;
            NSData *eventData = [jsonPart dataUsingEncoding:NSUTF8StringEncoding];
            NSDictionary *event = [NSJSONSerialization JSONObjectWithData:eventData options:0 error:nil];
            if ([event isKindOfClass:[NSDictionary class]]) {
                NSString *type = event[@"type"];
                if ([type isEqual:@"response.failed"] || [type isEqual:@"response.incomplete"] || [type isEqual:@"error"]) {
                    if (completion) completion(nil, authError(messageFor(event[@"response"] ?: event, LocalizedString(@"incomplete"))));
                    return;
                }
                if ([type isEqual:@"response.completed"]) {
                    completed = YES;
                    break;
                }
                if ([type isEqualToString:@"response.output_text.delta"] && [event[@"delta"] isKindOfClass:[NSString class]]) {
                    [collectedText appendString:event[@"delta"]];
                }
            }
        }
    }

    if (!completed || !collectedText.length) {
        if (completion) completion(nil, authError(LocalizedString(@"incomplete")));
        return;
    }

    if (completion) {
        completion([collectedText stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]], nil);
    }
}

// Standard Platform API Key Endpoint (/v1/chat/completions)
- (void)sendMessageViaChatCompletionsAPI:(NSString *)prompt
                                 history:(NSArray *)historyMessages
                               webSearch:(BOOL)webSearch
                              completion:(OpenAICompletionHandler)completion {

    NSString *model = (self.selectedModel.length > 0) ? self.selectedModel : kDefaultModel;
    BOOL isModern = [self isModernOrReasoningModel:model];

    NSString *urlString = @"https://api.openai.com/v1/chat/completions";
    NSMutableArray *messages = [NSMutableArray array];

    NSString *instructionRole = isModern ? @"developer" : @"system";
    NSString *systemPrompt = [self effectiveCombinedSystemInstructionWithWebSearch:webSearch];

    if (systemPrompt.length > 0) {
        [messages addObject:@{
            @"role": instructionRole,
            @"content": systemPrompt
        }];
    }

    // Optimize edilmiş geçmişi al (Sliding window + keyword filter + truncate assistant)
    NSArray *optimizedHistory = [self prepareOptimizedHistoryMessages:historyMessages currentPrompt:prompt];
    [messages addObjectsFromArray:optimizedHistory];

    [messages addObject:@{
        @"role": @"user",
        @"content": prompt ?: @""
    }];

    NSMutableDictionary *payloadDict = [NSMutableDictionary dictionary];
    payloadDict[@"model"] = model;
    payloadDict[@"messages"] = messages;

    if ([self supportsReasoningEffortForModel:model]) {
        payloadDict[@"reasoning_effort"] = [self reasoningEffortApiValueForLevel:self.reasoningEffortLevel];
    } else if ([self supportsTemperatureForModel:model]) {
        payloadDict[@"temperature"] = @(self.modelTemperature);
    }

    NSMutableArray *toolsArray = [NSMutableArray array];
    BOOL effectiveWebSearch = webSearch || self.enableWebSearch;
    if (effectiveWebSearch && [self supportsWebSearchForModel:model]) {
        [toolsArray addObject:@{ @"type": @"web_search" }];
    }
    if (toolsArray.count > 0) {
        payloadDict[@"tools"] = toolsArray;
    }

    NSData *bodyData = [NSJSONSerialization dataWithJSONObject:payloadDict options:0 error:nil];

    NSDictionary *headers = @{
        @"Content-Type": @"application/json; charset=utf-8",
        @"Authorization": [NSString stringWithFormat:@"Bearer %@", self.apiKey]
    };

    [self performCurlRequestToURL:urlString 
                           method:@"POST" 
                          headers:headers 
                             body:bodyData 
                       completion:^(NSData *data, NSInteger statusCode, NSError *error) {
        
        if (error) {
            if (completion) completion(nil, error);
            return;
        }

        if (statusCode == 400 && (payloadDict[@"tools"] || payloadDict[@"reasoning_effort"])) {
            [payloadDict removeObjectForKey:@"tools"];
            [payloadDict removeObjectForKey:@"reasoning_effort"];
            NSData *fallbackData = [NSJSONSerialization dataWithJSONObject:payloadDict options:0 error:nil];
            [self performCurlRequestToURL:urlString method:@"POST" headers:headers body:fallbackData completion:^(NSData *fData, NSInteger fStatus, NSError *fErr) {
                if (fErr) {
                    if (completion) completion(nil, fErr);
                    return;
                }
                [self handleChatCompletionsResponseData:fData statusCode:fStatus completion:completion];
            }];
            return;
        }

        [self handleChatCompletionsResponseData:data statusCode:statusCode completion:completion];
    }];
}

- (void)handleChatCompletionsResponseData:(NSData *)data statusCode:(NSInteger)statusCode completion:(OpenAICompletionHandler)completion {
    if (statusCode != 200) {
        NSString *errMsg = [NSString stringWithFormat:@"HTTP Hatası %ld", (long)statusCode];
        if (data.length > 0) {
            NSDictionary *errJson = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if (errJson && errJson[@"error"] && errJson[@"error"][@"message"]) {
                errMsg = errJson[@"error"][@"message"];
            }
        }
        NSError *apiErr = [NSError errorWithDomain:@"OpenAIClient" code:statusCode userInfo:@{NSLocalizedDescriptionKey: errMsg}];
        if (completion) completion(nil, apiErr);
        return;
    }

    NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    NSString *replyText = @"";

    NSArray *choices = json[@"choices"];
    if (choices.count > 0) {
        NSDictionary *choice = choices[0];
        NSDictionary *message = choice[@"message"];
        if (message && message[@"content"]) {
            replyText = message[@"content"];
        }
    }

    if (replyText.length == 0) {
        replyText = @"(Boş yanıt döndü)";
    }

    if (completion) {
        completion([replyText stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]], nil);
    }
}

@end
