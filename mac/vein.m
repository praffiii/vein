// The macOS half of vein: the menu bar item, Spotify over Apple Events, and downloads through
// URLSession. It holds no app state. Everything it learns goes to Blood as one JSON object per
// event, read with vein_next() after the descriptor from vein_start() becomes readable.
#import <Cocoa/Cocoa.h>
#import <ImageIO/ImageIO.h>
#include <fcntl.h>
#include <stdatomic.h>
#include <unistd.h>

static NSString *const SPOTIFY = @"com.spotify.client";
enum { COVER_PX = 192, COVER_BYTES = COVER_PX * COVER_PX * 4, MAX_EVENT = 16384, MAX_DOWNLOAD = 8 << 20 };

static NSMutableArray<NSData *> *g_events;
static NSMutableDictionary<NSString *, NSData *> *g_covers;
static NSLock *g_lock;
static int g_pipe[2] = { -1, -1 };
static dispatch_queue_t g_spotify; // Apple Events block, so they all run here and in order.
static NSStatusItem *g_item;
static NSObject *g_target;

static NSString *text_of(const uint8_t *s, size_t n) {
    return [[NSString alloc] initWithBytes:s length:n encoding:NSUTF8StringEncoding] ?: @"";
}

static void push(NSDictionary *event) {
    NSData *json = [NSJSONSerialization dataWithJSONObject:event options:0 error:nil];
    if (!json || json.length > MAX_EVENT) return;
    [g_lock lock];
    [g_events addObject:json];
    // A full pipe already wakes Blood, which reads until the queue is empty.
    (void)!write(g_pipe[1], "", 1);
    [g_lock unlock];
}

// ---- Spotify ----

static NSRunningApplication *spotify(void) {
    return [NSRunningApplication runningApplicationsWithBundleIdentifier:SPOTIFY].firstObject;
}

static NSAppleEventDescriptor *property(OSType code, NSAppleEventDescriptor *of) {
    NSAppleEventDescriptor *spec = [NSAppleEventDescriptor recordDescriptor];
    [spec setDescriptor:[NSAppleEventDescriptor descriptorWithTypeCode:cProperty] forKeyword:keyAEDesiredClass];
    [spec setDescriptor:of ?: [NSAppleEventDescriptor nullDescriptor] forKeyword:keyAEContainer];
    [spec setDescriptor:[NSAppleEventDescriptor descriptorWithEnumCode:formPropertyID] forKeyword:keyAEKeyForm];
    [spec setDescriptor:[NSAppleEventDescriptor descriptorWithTypeCode:code] forKeyword:keyAEKeyData];
    return [spec coerceToDescriptorType:typeObjectSpecifier];
}

// Sends one event and returns its result. Addressing the process, not the bundle, means an event
// can never launch Spotify. Values travel as descriptors, so there is no script to inject into.
static NSAppleEventDescriptor *send_event(AEEventClass cls, AEEventID event, NSAppleEventDescriptor *direct, NSAppleEventDescriptor *data) {
    NSRunningApplication *app = spotify();
    if (!app) return nil;
    NSAppleEventDescriptor *to = [NSAppleEventDescriptor descriptorWithProcessIdentifier:app.processIdentifier];
    NSAppleEventDescriptor *e = [NSAppleEventDescriptor appleEventWithEventClass:cls eventID:event targetDescriptor:to
                                                                       returnID:kAutoGenerateReturnID transactionID:kAnyTransactionID];
    if (direct) [e setParamDescriptor:direct forKeyword:keyDirectObject];
    if (data) [e setParamDescriptor:data forKeyword:keyAEData];
    return [[e sendEventWithOptions:NSAppleEventSendWaitForReply | NSAppleEventSendNeverInteract timeout:3 error:nil]
        paramDescriptorForKeyword:keyDirectObject];
}

static NSAppleEventDescriptor *get(OSType code, NSAppleEventDescriptor *of) {
    return send_event(kAECoreSuite, kAEGetData, property(code, of), nil);
}

static void set(OSType code, NSAppleEventDescriptor *value) {
    send_event(kAECoreSuite, kAESetData, property(code, nil), value);
}

static bool allowed(pid_t pid) {
    NSAppleEventDescriptor *to = [NSAppleEventDescriptor descriptorWithProcessIdentifier:pid];
    return AEDeterminePermissionToAutomateTarget(to.aeDesc, typeWildCard, typeWildCard, true) != errAEEventNotPermitted;
}

static NSDictionary *read_player(void) {
    NSRunningApplication *app = spotify();
    if (!app) return @{ @"kind" : @"closed" };
    if (!allowed(app.processIdentifier)) return @{ @"kind" : @"denied" };
    NSAppleEventDescriptor *track = property('pTrk', nil);
    NSString *uri = get('ID  ', track).stringValue;
    OSType state = get('pPlS', nil).enumCodeValue;
    if (!uri.length || state == 'kPSS') return @{ @"kind" : @"stopped" };
    return @{
        @"kind" : @"playing",
        @"title" : get('pnam', track).stringValue ?: @"",
        @"artist" : get('pArt', track).stringValue ?: @"",
        @"album" : get('pAlb', track).stringValue ?: @"",
        @"cover" : get('aUrl', track).stringValue ?: @"",
        // Spotify's dictionary says seconds, but it answers in milliseconds.
        @"length" : @(MAX(get('pDur', track).int32Value, 0) / 1000.0),
        @"position" : @(MAX(get('pPos', nil).doubleValue, 0)),
        @"volume" : @(MIN(MAX(get('pVol', nil).int32Value, 0), 100)),
        @"paused" : @((bool)(state != 'kPSP')),
        @"shuffle" : @((bool)get('pShu', nil).booleanValue),
        @"repeat" : @((bool)get('pRep', nil).booleanValue),
    };
}

void vein_refresh(void) {
    static atomic_bool queued;
    if (atomic_exchange(&queued, true)) return;
    dispatch_async(g_spotify, ^{
        atomic_store(&queued, false);
        push(read_player());
    });
}

void vein_play_pause(void) { dispatch_async(g_spotify, ^{ send_event('spfy', 'PlPs', nil, nil); }); }
void vein_next_track(void) { dispatch_async(g_spotify, ^{ send_event('spfy', 'Next', nil, nil); }); }
void vein_previous_track(void) { dispatch_async(g_spotify, ^{ send_event('spfy', 'Prev', nil, nil); }); }

// Nothing is read back after a change: for a moment Spotify still answers with the old value.
void vein_seek(double seconds) {
    dispatch_async(g_spotify, ^{ set('pPos', [NSAppleEventDescriptor descriptorWithDouble:seconds]); });
}

void vein_set_shuffle(uint32_t on) {
    dispatch_async(g_spotify, ^{ set('pShu', [NSAppleEventDescriptor descriptorWithBoolean:on != 0]); });
}

void vein_set_repeat(uint32_t on) {
    dispatch_async(g_spotify, ^{ set('pRep', [NSAppleEventDescriptor descriptorWithBoolean:on != 0]); });
}

// A drag asks for many volumes a second: only the newest one waiting is sent.
void vein_set_volume(uint32_t volume) {
    static atomic_int waiting = -1;
    if (atomic_exchange(&waiting, (int)MIN(volume, 100u)) >= 0) return;
    dispatch_async(g_spotify, ^{ set('pVol', [NSAppleEventDescriptor descriptorWithInt32:atomic_exchange(&waiting, -1)]); });
}

// Spotify jumps in front of every app when it starts a playlist. Unless it was there already, it is
// hidden again when that happens, up to this time.
static CFAbsoluteTime g_hide_until;

void vein_play(const uint8_t *uri, size_t n) {
    NSString *text = text_of(uri, n);
    if (!spotify().active) g_hide_until = CFAbsoluteTimeGetCurrent() + 3;
    dispatch_async(g_spotify, ^{ send_event('spfy', 'PCtx', [NSAppleEventDescriptor descriptorWithString:text], nil); });
}

void vein_open_spotify(void) {
    NSURL *url = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:SPOTIFY];
    if (url) [NSWorkspace.sharedWorkspace openApplicationAtURL:url configuration:[NSWorkspaceOpenConfiguration configuration] completionHandler:nil];
}

void vein_open_settings(void) {
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"]];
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

// COVER_PX square of RGBA8, the image scaled to fill it.
static NSData *cover_pixels(NSData *file) {
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)file, NULL);
    if (!source) return nil;
    NSDictionary *options = @{
        (id)kCGImageSourceCreateThumbnailFromImageAlways : @YES,
        (id)kCGImageSourceThumbnailMaxPixelSize : @(COVER_PX * 2),
    };
    CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    CFRelease(source);
    if (!image) return nil;
    NSMutableData *pixels = [NSMutableData dataWithLength:COVER_BYTES];
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(pixels.mutableBytes, COVER_PX, COVER_PX, 8, COVER_PX * 4, srgb,
                                             (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(srgb);
    if (ctx) {
        CGFloat w = CGImageGetWidth(image), h = CGImageGetHeight(image), k = COVER_PX / MIN(w, h);
        CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
        CGContextDrawImage(ctx, CGRectMake((COVER_PX - w * k) / 2, (COVER_PX - h * k) / 2, w * k, h * k), image);
        CGContextRelease(ctx);
    }
    CGImageRelease(image);
    return ctx ? pixels : nil;
}

void vein_load_cover(const uint8_t *address, size_t n) {
    NSString *key = text_of(address, n);
    NSURL *url = [NSURL URLWithString:key];
    if (!url || !is_cover_url(url)) return;
    download(url, ^(NSData *file) {
        NSData *pixels = file ? cover_pixels(file) : nil;
        if (!pixels) return;
        [g_lock lock];
        g_covers[key] = pixels;
        [g_lock unlock];
        push(@{ @"kind" : @"cover", @"url" : key });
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

// Asks Spotify's public oEmbed service for a playlist's name and cover. It needs no login.
void vein_look_up(const uint8_t *playlist_id, size_t n) {
    NSString *pid = text_of(playlist_id, n);
    NSURLComponents *c = [NSURLComponents componentsWithString:@"https://open.spotify.com/oembed"];
    c.queryItems = @[ [NSURLQueryItem queryItemWithName:@"url" value:[@"https://open.spotify.com/playlist/" stringByAppendingString:pid]] ];
    download(c.URL, ^(NSData *body) {
        id info = body ? [NSJSONSerialization JSONObjectWithData:body options:0 error:nil] : nil;
        id name = [info isKindOfClass:NSDictionary.class] ? info[@"title"] : nil;
        id cover = [info isKindOfClass:NSDictionary.class] ? info[@"thumbnail_url"] : nil;
        if (![name isKindOfClass:NSString.class]) return push(@{ @"kind" : @"not_found" });
        push(@{ @"kind" : @"found", @"id" : pid, @"name" : name, @"cover" : [cover isKindOfClass:NSString.class] ? cover : @"" });
    });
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
- (void)click:(NSStatusBarButton *)button {
    if (NSApp.currentEvent.type != NSEventTypeRightMouseUp) {
        NSRect r = [button.window convertRectToScreen:[button convertRect:button.bounds toView:nil]];
        NSScreen *screen = button.window.screen ?: NSScreen.mainScreen;
        push(@{ @"kind" : @"click", @"x" : @(NSMidX(r)), @"y" : @(NSMinY(r)), @"right" : @(NSMaxX(screen.visibleFrame)) });
        return;
    }
    NSMenu *menu = [[NSMenu alloc] init];
    [menu addItemWithTitle:@"Open Spotify" action:@selector(openSpotify) keyEquivalent:@""].target = self;
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"Quit vein" action:@selector(quit) keyEquivalent:@""].target = self;
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, NSMaxY(button.bounds) + 6) inView:button];
}
- (void)openSpotify { vein_open_spotify(); }
- (void)quit { push(@{ @"kind" : @"quit" }); }
- (void)playerChanged:(NSNotification *)n { (void)n; vein_refresh(); }
- (void)appChanged:(NSNotification *)n {
    NSRunningApplication *app = n.userInfo[NSWorkspaceApplicationKey];
    if (![app.bundleIdentifier isEqualToString:SPOTIFY]) return;
    // Spotify launches a few seconds before it answers.
    bool launched = [n.name isEqualToString:NSWorkspaceDidLaunchApplicationNotification];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, launched ? 3 * NSEC_PER_SEC : 0), dispatch_get_main_queue(), ^{ vein_refresh(); });
}
- (void)appActivated:(NSNotification *)n {
    NSRunningApplication *app = n.userInfo[NSWorkspaceApplicationKey];
    if (![app.bundleIdentifier isEqualToString:SPOTIFY] || CFAbsoluteTimeGetCurrent() > g_hide_until) return;
    g_hide_until = 0;
    [app hide];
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
    g_spotify = dispatch_queue_create("vein.spotify", DISPATCH_QUEUE_SERIAL);

    [VeinApplication sharedApplication];
    VeinTarget *target = [[VeinTarget alloc] init];
    g_target = target;
    g_item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    NSStatusBarButton *button = g_item.button;
    button.image = [NSImage imageWithSystemSymbolName:@"music.note" accessibilityDescription:@"vein"];
    button.imagePosition = NSImageLeading;
    button.target = target;
    button.action = @selector(click:);
    [button sendActionOn:NSEventMaskLeftMouseDown | NSEventMaskRightMouseUp];

    [NSApp addObserver:target forKeyPath:@"effectiveAppearance" options:NSKeyValueObservingOptionInitial context:NULL];
    [NSDistributedNotificationCenter.defaultCenter addObserver:target selector:@selector(playerChanged:)
                                                          name:@"com.spotify.client.PlaybackStateChanged" object:nil
                                            suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
    NSNotificationCenter *apps = NSWorkspace.sharedWorkspace.notificationCenter;
    [apps addObserver:target selector:@selector(appChanged:) name:NSWorkspaceDidLaunchApplicationNotification object:nil];
    [apps addObserver:target selector:@selector(appChanged:) name:NSWorkspaceDidTerminateApplicationNotification object:nil];
    [apps addObserver:target selector:@selector(appActivated:) name:NSWorkspaceDidActivateApplicationNotification object:nil];
    vein_refresh();
    return g_pipe[0];
}

// Copies the oldest event into out and returns its length, or returns 0 once there are none.
size_t vein_next(uint8_t *out, size_t cap) {
    [g_lock lock];
    NSData *event = g_events.firstObject;
    if (event) {
        [g_events removeObjectAtIndex:0];
    } else {
        char sink[256];
        while (read(g_pipe[0], sink, sizeof sink) > 0) {}
    }
    [g_lock unlock];
    if (!event || event.length > cap) return 0;
    memcpy(out, event.bytes, event.length);
    return event.length;
}

void vein_set_title(const uint8_t *title, size_t n) { g_item.button.title = text_of(title, n); }

size_t vein_clipboard(uint8_t *out, size_t cap) {
    NSData *text = [[NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString] dataUsingEncoding:NSUTF8StringEncoding];
    if (!text || text.length > cap) return 0;
    memcpy(out, text.bytes, text.length);
    return text.length;
}
