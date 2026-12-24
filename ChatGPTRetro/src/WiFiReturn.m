#import "WiFiReturn.h"
#include <arpa/inet.h>
#include <ifaddrs.h>
#include <sys/socket.h>
#include <unistd.h>

@interface WiFiReturn ()
@property (atomic) int listener;
@end

@implementation WiFiReturn
- (instancetype)init {
    if ((self = [super init])) _listener = -1;
    return self;
}

- (void)stop {
    int fd = self.listener;
    self.listener = -1;
    if (fd >= 0) shutdown(fd, SHUT_RDWR);
}

// No authorization URLs, account details or tokens are served by the iPad.
static NSString *page(void) {
    return @"<!doctype html><meta charset=utf-8><meta name=viewport content='width=device-width,initial-scale=1'>"
    "<title>ChatGPT Retro</title><style>body{font:17px -apple-system,system-ui;background:#efeff4;margin:28px auto;max-width:440px;padding:18px}"
    "input,button{display:block;box-sizing:border-box;width:100%;padding:14px;border:1px solid #ccc;border-radius:8px;font:inherit;background:white;color:#007aff}</style>"
    "<h2>ChatGPT Retro</h2><p id=help>Paste the full 127.0.0.1 return URL here to send it to your iPad. Never enter a password.</p>"
    "<input id=link type=url placeholder='http://127.0.0.1:…' autocomplete=off spellcheck=false autocapitalize=off>"
    "<p><button id=send>Send to iPad</button></p><p id=result></p><script>"
    "const tr=navigator.language.startsWith('tr'),el=id=>document.getElementById(id),box=el('link'),btn=el('send');"
    "if(tr){el('help').textContent='127.0.0.1 ile başlayan tam dönüş adresini buraya yapıştırın. Parola girmeyin.';btn.textContent='iPad’e Gönder'}"
    "async function submit(){if(btn.disabled)return;const v=box.value.trim();if(!v)return;btn.disabled=true;"
    "try{const r=await fetch(location.pathname,{method:'POST',body:v,credentials:'omit',redirect:'error'});"
    "if(!r.ok)throw Error();box.value='';el('result').textContent=tr?'Gönderildi. iPad’i kontrol edin.':'Sent. Check your iPad.'}"
    "catch(e){btn.disabled=false;el('result').textContent=tr?'Gönderilemedi. Adresi ve iPad’i kontrol edin.':'Check the URL and iPad.'}}"
    "btn.onclick=submit;box.onpaste=()=>setTimeout(submit,50)</script>";
}

static void reply(int fd, int status, NSString *body) {
    NSData *data = [body dataUsingEncoding:NSUTF8StringEncoding];
    NSString *header = [NSString stringWithFormat:@"HTTP/1.1 %d %@\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: %lu\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nX-Frame-Options: DENY\r\nContent-Security-Policy: default-src 'none'; connect-src 'self'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'\r\nConnection: close\r\n\r\n", status, status == 200 ? @"OK" : @"Rejected", (unsigned long)data.length];
    NSMutableData *out = [[header dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
    [out appendData:data];
    for (size_t pos = 0; pos < out.length;) {
        ssize_t sent = send(fd, (const char *)out.bytes + pos, out.length - pos, 0);
        if (sent <= 0) break;
        pos += sent;
    }
}

static void receiveReturn(int fd, NSString *host, NSString *path, BOOL (^callback)(NSString *)) {
    int yes = 1;
    struct timeval timeout = {3, 0};
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof(yes));
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));
    char bytes[24577];
    size_t used = 0, offset = 0, length = 0;
    NSTimeInterval end = NSProcessInfo.processInfo.systemUptime + 5;
    while (used < sizeof(bytes)-1 && NSProcessInfo.processInfo.systemUptime < end) {
        ssize_t n = recv(fd, bytes + used, sizeof(bytes)-1-used, 0);
        if (n <= 0) return;
        used += n;
        bytes[used] = 0;
        if (!offset) {
            char *split = strstr(bytes, "\r\n\r\n");
            if (!split) continue;
            offset = split - bytes + 4;
            NSString *header = [[NSString alloc] initWithBytes:bytes length:offset encoding:NSUTF8StringEncoding];
            NSArray *lines = [header componentsSeparatedByString:@"\r\n"];
            NSString *request = lines.firstObject;
            NSMutableDictionary *fields = [NSMutableDictionary dictionary];
            for (NSString *line in lines) {
                NSRange sep = [line rangeOfString:@":"];
                if (sep.location == NSNotFound) continue;
                NSString *key = [line substringToIndex:sep.location].lowercaseString;
                if (fields[key]) return;
                fields[key] = [[line substringFromIndex:NSMaxRange(sep)] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            }
            if (![fields[@"host"] isEqual:host] || fields[@"transfer-encoding"] ||
                (fields[@"origin"] && ![fields[@"origin"] isEqual:[@"http://" stringByAppendingString:host]])) {
                reply(fd,403,@""); return;
            }
            if ([request isEqual:[NSString stringWithFormat:@"GET %@ HTTP/1.1",path]]) {
                reply(fd,200,page()); return;
            }
            length = [fields[@"content-length"] integerValue];
            if (![request isEqual:[NSString stringWithFormat:@"POST %@ HTTP/1.1",path]] || !length || length > 16384) {
                reply(fd,404,@""); return;
            }
        }
        if (used < offset + length) continue;
        NSString *url = [[NSString alloc] initWithBytes:bytes+offset length:length encoding:NSUTF8StringEncoding];
        __block BOOL accepted = NO;
        if (url) dispatch_sync(dispatch_get_main_queue(), ^{ accepted = callback(url); });
        reply(fd,accepted ? 200 : 400,@"");
        return;
    }
}

- (NSString *)listenOnPort:(uint16_t)port callback:(BOOL (^)(NSString *))callback {
    struct ifaddrs *list = NULL;
    if (!port || getifaddrs(&list)) return nil;
    struct sockaddr_in addr = {0};
    uint32_t mask = 0;
    for (struct ifaddrs *i = list; i; i = i->ifa_next) {
        if (i->ifa_addr && i->ifa_netmask && i->ifa_addr->sa_family == AF_INET && !strcmp(i->ifa_name,"en0")) {
            addr = *(struct sockaddr_in *)i->ifa_addr;
            mask = ((struct sockaddr_in *)i->ifa_netmask)->sin_addr.s_addr;
            break;
        }
    }
    freeifaddrs(list);
    uint32_t ip = ntohl(addr.sin_addr.s_addr);
    if (!mask || !((ip >> 24) == 10 || (ip >> 20) == 0xac1 || (ip >> 16) == 0xc0a8)) return nil;
    addr.sin_port = htons(port);
    int fd = socket(AF_INET,SOCK_STREAM,0);
    if (fd < 0) return nil;
    int yes = 1;
    setsockopt(fd,SOL_SOCKET,SO_REUSEADDR,&yes,sizeof(yes));
    if (bind(fd,(struct sockaddr *)&addr,sizeof(addr)) || listen(fd,4)) { close(fd); return nil; }
    self.listener = fd;
    char address[INET_ADDRSTRLEN];
    inet_ntop(AF_INET,&addr.sin_addr,address,sizeof(address));
    NSString *host = [NSString stringWithFormat:@"%s:%u",address,port];
    NSString *path = [@"/" stringByAppendingString:NSUUID.UUID.UUIDString];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0), ^{
        while (self.listener == fd) {
            struct sockaddr_in peer = {0};
            socklen_t size = sizeof(peer);
            int connection = accept(fd,(struct sockaddr *)&peer,&size);
            if (connection < 0) break;
            @autoreleasepool {
                if (self.listener == fd && ((peer.sin_addr.s_addr ^ addr.sin_addr.s_addr) & mask) == 0)
                    receiveReturn(connection,host,path,callback);
            }
            close(connection);
        }
        close(fd);
    });
    return [NSString stringWithFormat:@"http://%@%@",host,path];
}
@end
