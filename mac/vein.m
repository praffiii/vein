// The macOS half of vein: the menu bar item, the player's process and socket, and downloads. It holds no app state. Everything it learns goes to Blood as one JSON object per
// event, read with vein_next() after the descriptor from vein_start() becomes readable.
#import <AuthenticationServices/AuthenticationServices.h>
#import <Cocoa/Cocoa.h>
#import <ImageIO/ImageIO.h>
#import <MediaPlayer/MediaPlayer.h>
#include <fcntl.h>
#include <unistd.h>

enum { MAX_DOWNLOAD = 8 << 20 };

static NSMutableArray<NSData *> *g_events;
static NSMutableDictionary<NSString *, NSData *> *g_covers;
static NSLock *g_lock;
static int g_pipe[2] = { -1, -1 };
static NSStatusItem *g_item;
static NSObject *g_target;

static NSString *text_of(const uint8_t *s, size_t n) {
    return [[NSString alloc] initWithBytes:s length:n encoding:NSUTF8StringEncoding] ?: @"";
}

static void push(NSDictionary *event) {
    NSData *json = [NSJSONSerialization dataWithJSONObject:event options:0 error:nil];
    if (!json) return;
    [g_lock lock];
    [g_events addObject:json];
    // A full pipe already wakes Blood, which reads until the queue is empty.
    (void)!write(g_pipe[1], "", 1);
    [g_lock unlock];
}

// ---- The player ----

// Used on the main thread only.
static NSTask *g_player;
static NSPipe *g_player_stdin; // Closed by any end of vein, which makes player.sh stop Soloist.
static NSURLSessionWebSocketTask *g_socket;

static void connect_player(NSTask *player);

static void hear(NSTask *player, NSURLSessionWebSocketTask *socket) {
    [socket receiveMessageWithCompletionHandler:^(NSURLSessionWebSocketMessage *message, NSError *error) {
        if (message.string) push(@{ @"kind" : @"heard", @"text" : message.string });
        dispatch_async(dispatch_get_main_queue(), ^{
            if (socket != g_socket) return;
            if (error) connect_player(player);
            else hear(player, socket);
        });
    }];
}

// Soloist picks a free port and writes it to a file once it listens, so this tries until it gets
// through or the player ends.
static void connect_player(NSTask *player) {
    g_socket = nil;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 5), dispatch_get_main_queue(), ^{
        if (player != g_player || !player.running || g_socket) return;
        NSString *file = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/vein/soloist/ws.port"];
        int port = [NSString stringWithContentsOfFile:file encoding:NSUTF8StringEncoding error:nil].intValue;
        if (port <= 0) return connect_player(player);
        NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"ws://127.0.0.1:%d", port]];
        g_socket = [NSURLSession.sharedSession webSocketTaskWithURL:url];
        [g_socket resume];
        hear(player, g_socket);
    });
}

void vein_tell(const uint8_t *message, size_t n) {
    NSURLSessionWebSocketMessage *m = [[NSURLSessionWebSocketMessage alloc] initWithString:text_of(message, n)];
    // A lost socket is noticed by hear().
    [g_socket sendMessage:m completionHandler:^(NSError *error) { (void)error; }];
}

// macOS sends the media keys to the app that last said it plays something and takes these commands.
static void take_media_keys(void) {
    MPRemoteCommandCenter *c = MPRemoteCommandCenter.sharedCommandCenter;
    void (^on)(MPRemoteCommand *, NSDictionary *) = ^(MPRemoteCommand *command, NSDictionary *event) {
        [command addTargetWithHandler:^(MPRemoteCommandEvent *e) {
            (void)e;
            push(event);
            return MPRemoteCommandHandlerStatusSuccess;
        }];
    };
    on(c.togglePlayPauseCommand, @{ @"kind" : @"toggle" });
    on(c.playCommand, @{ @"kind" : @"set_paused", @"paused" : @NO });
    on(c.pauseCommand, @{ @"kind" : @"set_paused", @"paused" : @YES });
    on(c.nextTrackCommand, @{ @"kind" : @"skip", @"forward" : @YES });
    on(c.previousTrackCommand, @{ @"kind" : @"skip", @"forward" : @NO });
    [c.changePlaybackPositionCommand addTargetWithHandler:^(MPRemoteCommandEvent *e) {
        push(@{ @"kind" : @"seek_to", @"seconds" : @(((MPChangePlaybackPositionCommandEvent *)e).positionTime) });
        return MPRemoteCommandHandlerStatusSuccess;
    }];
}

void vein_keep_volume(uint32_t percent) { [NSUserDefaults.standardUserDefaults setInteger:percent forKey:@"volume"]; }

void vein_start_player(const uint8_t *key, size_t n) {
    NSData *line = n ? [[text_of(key, n) stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding] : nil;
    NSTask *old = g_player;
    g_player = nil;
    [g_player_stdin.fileHandleForWriting closeFile];
    if (old.running) [old waitUntilExit];
    NSString *volume = [NSUserDefaults.standardUserDefaults stringForKey:@"volume"] ?: @"40";
    NSTask *player = [[NSTask alloc] init];
    player.executableURL = [NSBundle.mainBundle URLForResource:@"player" withExtension:@"sh"];
    player.arguments = @[ line ? @"setup" : @"run", volume ];
    g_player_stdin = [NSPipe pipe];
    player.standardInput = g_player_stdin;
    player.terminationHandler = ^(NSTask *ended) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (ended == g_player) push(@{ @"kind" : @"player_exit", @"code" : @(ended.terminationStatus) });
        });
    };
    g_player = player;
    if (!player.executableURL || ![player launchAndReturnError:nil]) return push(@{ @"kind" : @"player_exit", @"code" : @1 });
    if (line) [g_player_stdin.fileHandleForWriting writeData:line error:nil];
    connect_player(player);
}

void vein_open(const uint8_t *url, size_t n) {
    NSURL *address = [NSURL URLWithString:text_of(url, n)];
    if (address) [NSWorkspace.sharedWorkspace openURL:address];
}

// ---- Downloads ----

static bool is_cover_url(NSURL *url) {
    if (![url.scheme isEqualToString:@"https"]) return false;
    for (NSString *domain in @[ @"scdn.co", @"spotifycdn.com" ]) {
        if ([url.host isEqualToString:domain] || [url.host hasSuffix:[@"." stringByAppendingString:domain]]) return true;
    }
    return false;
}

// Calls done with the body of a 200, or with nil.
static void download(NSURL *url, void (^done)(NSData *)) {
    [[NSURLSession.sharedSession dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *r, NSError *error) {
        bool ok = !error && [r isKindOfClass:NSHTTPURLResponse.class] && ((NSHTTPURLResponse *)r).statusCode == 200
            && data.length <= MAX_DOWNLOAD;
        done(ok ? data : nil);
    }] resume];
}

// A square of side by side pixels in RGBA8, the image scaled to fill it.
static NSData *cover_pixels(NSData *file, size_t side) {
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)file, NULL);
    if (!source) return nil;
    NSDictionary *options = @{
        (id)kCGImageSourceCreateThumbnailFromImageAlways : @YES,
        (id)kCGImageSourceThumbnailMaxPixelSize : @(side * 2),
    };
    CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    CFRelease(source);
    if (!image) return nil;
    NSMutableData *pixels = [NSMutableData dataWithLength:side * side * 4];
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(pixels.mutableBytes, side, side, 8, side * 4, srgb,
                                             (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(srgb);
    if (ctx) {
        CGFloat w = CGImageGetWidth(image), h = CGImageGetHeight(image), k = side / MIN(w, h);
        CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
        CGContextDrawImage(ctx, CGRectMake((side - w * k) / 2, (side - h * k) / 2, w * k, h * k), image);
        CGContextRelease(ctx);
    }
    CGImageRelease(image);
    return ctx ? pixels : nil;
}

void vein_load_cover(const uint8_t *address, size_t n, uint64_t px) {
    NSString *key = text_of(address, n);
    NSURL *url = [NSURL URLWithString:key];
    if (!url || !is_cover_url(url)) return;
    download(url, ^(NSData *file) {
        NSData *pixels = file ? cover_pixels(file, px) : nil;
        if (!pixels) return push(@{ @"kind" : @"no_cover", @"url" : key });
        [g_lock lock];
        g_covers[key] = pixels;
        [g_lock unlock];
        push(@{ @"kind" : @"cover", @"url" : key, @"px" : @(px) });
    });
}

// Copies the pixels of a loaded cover into out and forgets them. Returns 0 if there are none.
size_t vein_take_cover(const uint8_t *address, size_t n, uint8_t *out, size_t cap) {
    NSString *key = text_of(address, n);
    [g_lock lock];
    NSData *pixels = g_covers[key];
    [g_covers removeObjectForKey:key];
    [g_lock unlock];
    if (!pixels || pixels.length > cap) return 0;
    memcpy(out, pixels.bytes, pixels.length);
    return pixels.length;
}

// ---- What macOS shows as playing ----

// Used on the main thread only. The artwork is nil until the cover at g_artwork_url has arrived.
static NSString *g_artwork_url;
static MPMediaItemArtwork *g_artwork;
static NSImage *g_logo;
static NSImage *g_menu_cover; // Comes and goes with g_artwork.
static bool g_playing;

// The menu bar shows the cover while a song plays, and the logo otherwise.
static void update_item(void) {
    NSImage *image = g_playing && g_menu_cover ? g_menu_cover : g_logo;
    if (g_item.button.image != image) g_item.button.image = image;
}

static NSImage *menu_cover(NSImage *cover) {
    NSImage *image = [NSImage imageWithSize:NSMakeSize(18, 18) flipped:NO drawingHandler:^BOOL(NSRect r) {
        [[NSBezierPath bezierPathWithRoundedRect:r xRadius:4 yRadius:4] addClip];
        NSGraphicsContext.currentContext.imageInterpolation = NSImageInterpolationHigh;
        NSSize all = cover.size;
        CGFloat side = MIN(all.width, all.height);
        NSRect middle = NSMakeRect((all.width - side) / 2, (all.height - side) / 2, side, side);
        [cover drawInRect:r fromRect:middle operation:NSCompositingOperationSourceOver fraction:1];
        return YES;
    }];
    image.accessibilityDescription = @"vein";
    return image;
}

static void load_artwork(NSString *address) {
    g_artwork_url = address;
    g_artwork = nil;
    g_menu_cover = nil;
    NSURL *url = [NSURL URLWithString:address];
    if (!url || !is_cover_url(url)) return;
    download(url, ^(NSData *file) {
        NSImage *image = file ? [[NSImage alloc] initWithData:file] : nil;
        if (!image) return;
        // By itself it goes by the file's DPI, and macOS would show some covers small and blurred.
        image.size = NSMakeSize(image.representations[0].pixelsWide, image.representations[0].pixelsHigh);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (![address isEqualToString:g_artwork_url]) return; // Another song plays by now.
            g_artwork = [[MPMediaItemArtwork alloc] initWithBoundsSize:image.size requestHandler:^(CGSize size) {
                (void)size;
                return image;
            }];
            // An image of its own, because macOS asks for the other one on any thread.
            g_menu_cover = menu_cover([[NSImage alloc] initWithData:file]);
            update_item();
            NSMutableDictionary *info = [MPNowPlayingInfoCenter.defaultCenter.nowPlayingInfo mutableCopy];
            info[MPMediaItemPropertyArtwork] = g_artwork;
            MPNowPlayingInfoCenter.defaultCenter.nowPlayingInfo = info;
        });
    });
}

void vein_now_playing(const uint8_t *title, size_t title_n, const uint8_t *artist, size_t artist_n, const uint8_t *cover, size_t cover_n, double length, double position, uint32_t paused) {
    NSString *address = text_of(cover, cover_n);
    if (![address isEqualToString:g_artwork_url]) load_artwork(address);
    g_playing = !paused;
    update_item();
    NSMutableDictionary *info = [@{
        MPMediaItemPropertyTitle : text_of(title, title_n),
        MPMediaItemPropertyArtist : text_of(artist, artist_n),
        MPMediaItemPropertyPlaybackDuration : @(length),
        MPNowPlayingInfoPropertyElapsedPlaybackTime : @(position),
        MPNowPlayingInfoPropertyPlaybackRate : @(paused ? 0.0 : 1.0),
    } mutableCopy];
    info[MPMediaItemPropertyArtwork] = g_artwork;
    MPNowPlayingInfoCenter *center = MPNowPlayingInfoCenter.defaultCenter;
    center.nowPlayingInfo = info;
    center.playbackState = paused ? MPNowPlayingPlaybackStatePaused : MPNowPlayingPlaybackStatePlaying;
}

// Asks Spotify's public oEmbed service for a playlist's name and cover. It needs no login.
void vein_look_up(const uint8_t *playlist_id, size_t n) {
    NSString *pid = text_of(playlist_id, n);
    NSURLComponents *c = [NSURLComponents componentsWithString:@"https://open.spotify.com/oembed"];
    c.queryItems = @[ [NSURLQueryItem queryItemWithName:@"url" value:[@"https://open.spotify.com/playlist/" stringByAppendingString:pid]] ];
    download(c.URL, ^(NSData *body) {
        id json = body ? [NSJSONSerialization JSONObjectWithData:body options:0 error:nil] : nil;
        NSDictionary *info = [json isKindOfClass:NSDictionary.class] ? json : nil;
        id name = info[@"title"];
        id cover = info[@"thumbnail_url"];
        if (![name isKindOfClass:NSString.class]) return push(@{ @"kind" : @"not_found" });
        push(@{ @"kind" : @"found", @"id" : pid, @"name" : name, @"cover" : [cover isKindOfClass:NSString.class] ? cover : @"" });
    });
}

// ---- Spotify's Web API ----

// Nothing of the person's account is written to a cache.
static NSURLSession *api(void) {
    static NSURLSession *session;
    if (!session) session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
    return session;
}

void vein_fetch(const uint8_t *method, size_t method_n, const uint8_t *url, size_t url_n,
                const uint8_t *token, size_t token_n, const uint8_t *body, size_t body_n) {
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:text_of(url, url_n)]];
    r.HTTPMethod = text_of(method, method_n);
    r.timeoutInterval = 20;
    if (token_n) [r setValue:[@"Bearer " stringByAppendingString:text_of(token, token_n)] forHTTPHeaderField:@"Authorization"];
    if (body_n) {
        r.HTTPBody = [NSData dataWithBytes:body length:body_n];
        [r setValue:body[0] == '{' ? @"application/json" : @"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    }
    [[api() dataTaskWithRequest:r completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        long status = error ? 0 : ((NSHTTPURLResponse *)response).statusCode;
        NSString *text = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
        push(@{ @"kind" : @"answer", @"status" : @(status), @"text" : text ?: @"" });
    }] resume];
}

@interface VeinLogin : NSObject <ASWebAuthenticationPresentationContextProviding>
@end
@implementation VeinLogin
- (ASPresentationAnchor)presentationAnchorForWebAuthenticationSession:(ASWebAuthenticationSession *)session {
    (void)session;
    return NSApp.windows.firstObject;
}
@end

// The person's own browser shows the page, so vein never sees the password, and closes it by itself.
void vein_log_in(const uint8_t *address, size_t n) {
    static ASWebAuthenticationSession *session;
    static VeinLogin *login;
    login = [[VeinLogin alloc] init];
    session = [[ASWebAuthenticationSession alloc] initWithURL:[NSURL URLWithString:text_of(address, n)]
                                                     callback:[ASWebAuthenticationSessionCallback callbackWithCustomScheme:@"vein-login"]
                                            completionHandler:^(NSURL *back, NSError *error) {
        (void)error;
        push(@{ @"kind" : @"returned", @"url" : back.absoluteString ?: @"" });
    }];
    session.presentationContextProvider = login;
    if (![session start]) push(@{ @"kind" : @"returned", @"url" : @"" });
}

// ---- Menu bar ----

// The ui package asks for a Dock icon while it starts. A menu bar app never has one.
@interface VeinApplication : NSApplication
@end
@implementation VeinApplication
- (BOOL)setActivationPolicy:(NSApplicationActivationPolicy)policy {
    (void)policy;
    return [super setActivationPolicy:NSApplicationActivationPolicyAccessory];
}
@end

@interface VeinTarget : NSObject
@end
@implementation VeinTarget
// The ui package answers macOS's quit request by closing the window, which would stop a logout.
// Nothing is left to save: pins are written at once, and the player stops by itself.
- (void)takeOverQuit:(NSNotification *)n {
    (void)n;
    [NSAppleEventManager.sharedAppleEventManager setEventHandler:self andSelector:@selector(quit) forEventClass:kCoreEventClass andEventID:kAEQuitApplication];
}
- (void)quit { exit(0); }
- (void)click:(NSStatusBarButton *)button {
    if (NSApp.currentEvent.type != NSEventTypeRightMouseUp) {
        NSRect r = [button.window convertRectToScreen:[button convertRect:button.bounds toView:nil]];
        NSScreen *screen = button.window.screen ?: NSScreen.mainScreen;
        push(@{ @"kind" : @"click", @"x" : @(NSMidX(r)), @"y" : @(NSMinY(r)), @"right" : @(NSMaxX(screen.visibleFrame)) });
        return;
    }
    NSMenu *menu = [[NSMenu alloc] init];
    [menu addItemWithTitle:@"Quit vein" action:@selector(quit) keyEquivalent:@""].target = self;
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, NSMaxY(button.bounds) + 6) inView:button];
}
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    (void)path, (void)object, (void)change, (void)context;
    NSAppearanceName best = [NSApp.effectiveAppearance bestMatchFromAppearancesWithNames:@[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]];
    push(@{ @"kind" : @"appearance", @"dark" : @([best isEqualToString:NSAppearanceNameDarkAqua]) });
}
@end

// Call once, on the main thread, before any ui window opens. Returns the descriptor to watch.
int32_t vein_start(void) {
    if (pipe(g_pipe) != 0) return -1;
    for (int i = 0; i < 2; i++) {
        fcntl(g_pipe[i], F_SETFL, O_NONBLOCK);
        fcntl(g_pipe[i], F_SETFD, FD_CLOEXEC);
    }
    g_lock = [[NSLock alloc] init];
    g_events = [NSMutableArray array];
    g_covers = [NSMutableDictionary dictionary];

    [VeinApplication sharedApplication];
    VeinTarget *target = [[VeinTarget alloc] init];
    g_target = target;
    g_item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    NSStatusBarButton *button = g_item.button;
    g_logo = [[NSImage alloc] initWithContentsOfFile:[NSBundle.mainBundle pathForResource:@"logo" ofType:@"svg"]];
    g_logo.template = YES;
    g_logo.accessibilityDescription = @"vein";
    update_item();
    button.target = target;
    button.action = @selector(click:);
    [button sendActionOn:NSEventMaskLeftMouseDown | NSEventMaskRightMouseUp];

    // Not earlier: AppKit sets its own handler while the app launches.
    [NSNotificationCenter.defaultCenter addObserver:target selector:@selector(takeOverQuit:) name:NSApplicationDidFinishLaunchingNotification object:nil];
    [NSApp addObserver:target forKeyPath:@"effectiveAppearance" options:NSKeyValueObservingOptionInitial context:NULL];
    take_media_keys();
    return g_pipe[0];
}

// Copies the oldest event into out and returns its length, or returns 0 once there are none. An
// event that doesn't fit stays, and its length is returned.
size_t vein_next(uint8_t *out, size_t cap) {
    [g_lock lock];
    NSData *event = g_events.firstObject;
    if (event) {
        if (event.length <= cap) [g_events removeObjectAtIndex:0];
    } else {
        char sink[256];
        while (read(g_pipe[0], sink, sizeof sink) > 0) {}
    }
    [g_lock unlock];
    if (event.length <= cap) memcpy(out, event.bytes, event.length);
    return event.length;
}

// An empty title means that there is no song.
void vein_set_title(const uint8_t *title, size_t n) {
    g_item.button.toolTip = n ? text_of(title, n) : @"vein";
    if (n) return;
    g_playing = false;
    update_item();
}

size_t vein_clipboard(uint8_t *out, size_t cap) {
    NSData *text = [[NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString] dataUsingEncoding:NSUTF8StringEncoding];
    if (!text || text.length > cap) return 0;
    memcpy(out, text.bytes, text.length);
    return text.length;
}
