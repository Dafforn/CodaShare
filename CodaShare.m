//
//  CodaShare.m — Coda 分享图插件 v0.6.2
//  CodaVer|Share|0.6.2
//
//  背景（对 Coda 0.1.7 源码核对过）：Coda 本身有「分享 / 复制链接」
//  （播放页更多菜单、歌曲列表长按菜单，分享的是各平台直链），但没有
//  单曲的带专辑图分享图；只有听歌报告能生成分享卡片。本插件补这一块。
//
//  形态：单个 arm64 dylib，导入 LiveContainer 的 Coda 专属模块文件夹
//  （与 CodaEQ / CodaTweak 同一个文件夹），由 TweakLoader 在 Coda
//  进程内加载。不是官方 .codaplugin（JS 插件没有自定义界面能力）。
//
//  取当前歌曲两条路互相校验：
//    1) Coda 自己的 player-state.json（Application Support/Coda/），
//       里有 session.tracks + currentTrack 下标，含平台与各平台 ID，
//       直链按 Coda 的 musicShareURL 同一套规则拼（网易云用无 # 的
//       直链形式）；
//    2) MPNowPlayingInfoCenter：歌名/歌手/专辑/封面图。
//  两边歌名不一致时以正在播放信息为准展示，再回队列里按歌名找直链，
//  找不到就只分享图 + 文案，不编造链接。
//
//  入口：悬浮「分享」按钮（可拖动、记位置），点开预览面板：
//  三种卡面（经典 / 纸面 / 唱片，经典为大封面排版），卡面带专辑图与直链二维码；
//  可分享图+链接、复制直链、复制文案、保存图片。
//

#if __has_include(<UIKit/UIKit.h>)
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <MediaPlayer/MediaPlayer.h>
#import <CoreImage/CoreImage.h>
#import <Photos/Photos.h>
#import <objc/runtime.h>
#import <dispatch/dispatch.h>
#include <math.h>
#include <string.h>
#else
#import "CodaShareStub.h"
double fabs(double);
void *memset(void *, int, size_t);
#endif

static NSString *const CodaShareVersionMark = @"CodaVer|Share|0.6.2";
static const NSInteger CodaShareButtonTag = 0x53483130; // 'SH10'
static BOOL gShareButtonHiddenForSession = NO;

static CGFloat CSClamp(CGFloat v, CGFloat lo, CGFloat hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}
static NSString *CSString(id value) {
    return [value isKindOfClass:[NSString class]] && [(NSString *)value length] > 0
        ? (NSString *)value : nil;
}
static NSDictionary *CSDict(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? (NSDictionary *)value : nil;
}
static NSArray *CSArray(id value) {
    return [value isKindOfClass:[NSArray class]] ? (NSArray *)value : nil;
}

#pragma mark - 当前歌曲

// 归一化后的当前歌曲，键：title/artist/album/platform/link/cover/duration
static NSMutableDictionary *CSMakeTrack(NSString *title, NSString *artist,
                                        NSString *album, NSString *platform,
                                        NSString *link, NSString *cover,
                                        double duration) {
    NSMutableDictionary *t = [NSMutableDictionary dictionary];
    if (title) [t setObject:title forKey:@"title"];
    if (artist) [t setObject:artist forKey:@"artist"];
    if (album) [t setObject:album forKey:@"album"];
    if (platform) [t setObject:platform forKey:@"platform"];
    if (link) [t setObject:link forKey:@"link"];
    if (cover) [t setObject:cover forKey:@"cover"];
    [t setObject:[NSNumber numberWithDouble:duration] forKey:@"duration"];
    return t;
}

// 来源 id 可能是旧五家（netease/qq/kugou/qishui/bodian），也可能是
// 插件自有 id（如 bodian-music 这类带平台名的），按包含关系认。
static NSString *CSPlatformKind(NSString *source) {
    if (!source) return nil;
    NSString *s = [source lowercaseString];
    if ([s containsString:@"netease"] || [s containsString:@"163"] ||
        [s containsString:@"ncm"]) return @"netease";
    if ([s containsString:@"qq"]) return @"qq";
    if ([s containsString:@"kugou"]) return @"kugou";
    if ([s containsString:@"qishui"] || [s containsString:@"soda"] ||
        [s containsString:@"douyin"]) return @"qishui";
    if ([s containsString:@"bodian"] || [s containsString:@"kuwo"]) return @"bodian";
    return nil;
}

static NSString *CSPlatformLabel(NSString *source) {
    NSString *kind = CSPlatformKind(source);
    if (!source || [kind isEqualToString:@"netease"]) return @"网易云音乐";
    if ([kind isEqualToString:@"qq"]) return @"QQ 音乐";
    if ([kind isEqualToString:@"kugou"]) return @"酷狗音乐";
    if ([kind isEqualToString:@"qishui"]) return @"汽水音乐";
    if ([kind isEqualToString:@"bodian"]) return @"波点音乐";
    return nil;
}

static BOOL CSIsAllDigits(NSString *value) {
    if (!value || [value length] == 0) return NO;
    for (NSUInteger i = 0; i < [value length]; i++) {
        unichar c = [value characterAtIndex:i];
        if (c < '0' || c > '9') return NO;
    }
    return YES;
}

static BOOL CSIsHex(NSString *value, NSUInteger length) {
    if (!value || [value length] != length) return NO;
    for (NSUInteger i = 0; i < [value length]; i++) {
        unichar c = [value characterAtIndex:i];
        BOOL ok = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
        if (!ok) return NO;
    }
    return YES;
}

// 与 Coda Track.musicShareURL 同一套规则（网易云换成无 # 的直链），
// 并补上插件平台的歌曲：Coda 0.1.7 各平台都是插件，歌曲的平台 ID
// 存在 platformSong.pluginData._id（及 qqMid/kugouHash 等同名字段），
// 顶层平铺字段往往没有——v0.1.0 只看顶层，插件歌曲就拼不出链接。
static NSString *CSShareLink(NSDictionary *track) {
    NSDictionary *song = CSDict([track objectForKey:@"platformSong"]);
    if (!song) {
        NSNumber *tid = [track objectForKey:@"id"];
        if ([tid isKindOfClass:[NSNumber class]] && [tid integerValue] > 0) {
            return [NSString stringWithFormat:@"https://music.163.com/song?id=%ld",
                    (long)[tid integerValue]];
        }
        return nil;
    }
    NSDictionary *data = CSDict([song objectForKey:@"pluginData"]);
    NSString *source = CSString([song objectForKey:@"source"]);
    NSString *kind = CSPlatformKind(source);
    NSString *handle = CSString([data objectForKey:@"_id"]);
    if (!handle) {
        NSNumber *hid = [data objectForKey:@"_id"];
        if ([hid isKindOfClass:[NSNumber class]]) {
            handle = [NSString stringWithFormat:@"%ld", (long)[hid integerValue]];
        }
    }
    NSString *mid = CSString([song objectForKey:@"qqMid"]) ?: CSString([data objectForKey:@"qqMid"]);
    if (!mid && [kind isEqualToString:@"qq"]) mid = handle;
    if (mid) return [NSString stringWithFormat:@"https://y.qq.com/n/ryqq/songDetail/%@", mid];
    NSString *hash = CSString([song objectForKey:@"kugouHash"]) ?: CSString([data objectForKey:@"kugouHash"]);
    if (!hash && [kind isEqualToString:@"kugou"]) hash = handle;
    if (hash) return [NSString stringWithFormat:@"https://www.kugou.com/song/#hash=%@", hash];
    if ([kind isEqualToString:@"qishui"]) {
        NSString *tid = CSString([CSDict([song objectForKey:@"qishui"]) objectForKey:@"trackID"])
            ?: CSString([CSDict([data objectForKey:@"qishui"]) objectForKey:@"trackID"]) ?: handle;
        if (tid) return [NSString stringWithFormat:
            @"https://music.douyin.com/qishui/share/track?track_id=%@", tid];
        return nil;
    }
    if ([kind isEqualToString:@"bodian"]) {
        NSString *mid2 = CSString([CSDict([song objectForKey:@"bodian"]) objectForKey:@"musicID"])
            ?: CSString([CSDict([data objectForKey:@"bodian"]) objectForKey:@"musicID"]) ?: handle;
        if (mid2) return [NSString stringWithFormat:@"https://www.kuwo.cn/play_detail/%@", mid2];
        return nil;
    }
    if (!source || [kind isEqualToString:@"netease"]) {
        NSString *tid = CSIsAllDigits(handle) ? handle : nil;
        if (!tid) {
            NSNumber *num = [song objectForKey:@"id"];
            if (![num isKindOfClass:[NSNumber class]]) num = [track objectForKey:@"id"];
            if ([num isKindOfClass:[NSNumber class]] && [num integerValue] > 0) {
                tid = [NSString stringWithFormat:@"%ld", (long)[num integerValue]];
            }
        }
        if (tid) return [NSString stringWithFormat:@"https://music.163.com/song?id=%@", tid];
        return nil;
    }
    // 来源认不出时按 ID 形状兜底：32 位 hex 是酷狗 hash，
    // 字母数字混合的十几位是 QQ mid。纯数字不猜（多家都是数字）。
    if (CSIsHex(handle, 32)) {
        return [NSString stringWithFormat:@"https://www.kugou.com/song/#hash=%@", handle];
    }
    if (handle && [handle length] >= 12 && [handle length] <= 16 && !CSIsAllDigits(handle)) {
        return [NSString stringWithFormat:@"https://y.qq.com/n/ryqq/songDetail/%@", handle];
    }
    return nil;
}

static NSMutableDictionary *CSTrackFromStateTrack(NSDictionary *track) {
    if (!track) return nil;
    NSDictionary *song = CSDict([track objectForKey:@"platformSong"]);
    NSString *title = CSString([track objectForKey:@"name"]) ?: CSString([song objectForKey:@"name"]);
    if (!title) return nil;
    NSMutableArray *names = [NSMutableArray array];
    NSArray *artists = CSArray([track objectForKey:@"ar"]) ?: CSArray([track objectForKey:@"artists"]);
    for (NSUInteger i = 0; i < [artists count]; i++) {
        NSString *name = CSString([CSDict([artists objectAtIndex:i]) objectForKey:@"name"]);
        if (name) [names addObject:name];
    }
    NSString *lyricHint = nil;
    NSString *artist = [names count] > 0 ? [names componentsJoinedByString:@" / "]
                                         : CSString([song objectForKey:@"artists"]);
    NSDictionary *albumDict = CSDict([track objectForKey:@"al"]) ?: CSDict([track objectForKey:@"album"]);
    NSString *album = CSString([albumDict objectForKey:@"name"]) ?: CSString([song objectForKey:@"album"]);
    NSString *cover = CSString([albumDict objectForKey:@"picUrl"]) ?: CSString([song objectForKey:@"coverURL"]);
    double duration = 0;
    NSNumber *dt = [track objectForKey:@"dt"];
    if ([dt isKindOfClass:[NSNumber class]]) duration = [dt doubleValue] / 1000.0;
    if (duration <= 0) {
        NSNumber *sd = [song objectForKey:@"duration"];
        if ([sd isKindOfClass:[NSNumber class]]) duration = [sd doubleValue];
    }
    // 有些来源的元数据是：歌名字段放歌词钩子、歌手字段是「原曲名 · 歌手」、
    // 专辑字段是原曲名（真机实测：《念想》被写成歌名「我就会勇敢」、
    // 歌手「念想 · 易烊千玺」、专辑「念想」，Coda 里显示的是《念想》）。
    // 命中这个形状时把歌名还原成原曲名，歌手只留歌手。
    if (artist && album) {
        NSString *prefix = [NSString stringWithFormat:@"%@ · ", album];
        if ([artist hasPrefix:prefix]) {
            artist = [artist substringFromIndex:[prefix length]];
            if (![title isEqualToString:album]) lyricHint = title;
            title = album;
        }
    }
    NSMutableDictionary *result = CSMakeTrack(title, artist, album,
                       CSPlatformLabel(CSString([song objectForKey:@"source"])),
                       CSShareLink(track), cover, duration);
    NSString *source = CSString([song objectForKey:@"source"]);
    if (source) [result setObject:source forKey:@"source"];
    if (lyricHint) [result setObject:lyricHint forKey:@"lyricHint"];
    return result;
}

// 读 player-state.json，返回 {current: 归一化歌曲, tracks: [原始 Track...]}
static NSDictionary *CSReadPlayerState(void) {
    NSMutableArray *candidates = [NSMutableArray array];
    NSArray *support = NSSearchPathForDirectoriesInDomains(14, 1, YES); // ApplicationSupport
    if ([support count] > 0) {
        [candidates addObject:[[[support objectAtIndex:0]
            stringByAppendingPathComponent:@"Coda"]
            stringByAppendingPathComponent:@"player-state.json"]];
    }
    [candidates addObject:[[[[NSHomeDirectory()
        stringByAppendingPathComponent:@"Library"]
        stringByAppendingPathComponent:@"Application Support"]
        stringByAppendingPathComponent:@"Coda"]
        stringByAppendingPathComponent:@"player-state.json"]];
    for (NSUInteger i = 0; i < [candidates count]; i++) {
        NSData *data = [NSData dataWithContentsOfFile:[candidates objectAtIndex:i]];
        if (!data) continue;
        NSDictionary *root = CSDict([NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]);
        NSDictionary *session = CSDict([root objectForKey:@"session"]);
        NSArray *tracks = CSArray([session objectForKey:@"tracks"]);
        if (!tracks || [tracks count] == 0) continue;
        NSInteger index = -1;
        NSNumber *current = [session objectForKey:@"currentTrack"];
        if ([current isKindOfClass:[NSNumber class]]) index = [current integerValue];
        NSMutableDictionary *result = [NSMutableDictionary dictionary];
        [result setObject:tracks forKey:@"tracks"];
        if (index >= 0 && index < (NSInteger)[tracks count]) {
            NSMutableDictionary *cur = CSTrackFromStateTrack(
                CSDict([tracks objectAtIndex:(NSUInteger)index]));
            if (cur) [result setObject:cur forKey:@"current"];
        }
        return result;
    }
    return nil;
}

// 汇总当前歌曲；artworkOut 带回系统正在播放的封面图（可能为 nil）。
static NSMutableDictionary *CSCurrentTrack(UIImage **artworkOut) {
    if (artworkOut) *artworkOut = nil;
    NSDictionary *state = CSReadPlayerState();
    NSMutableDictionary *fromState = [state objectForKey:@"current"];

    NSDictionary *info = nil;
    Class centerClass = objc_getClass("MPNowPlayingInfoCenter");
    if (centerClass) {
        id center = [centerClass defaultCenter];
        if ([center respondsToSelector:@selector(nowPlayingInfo)]) {
            info = CSDict([center nowPlayingInfo]);
        }
    }
    NSString *npTitle = CSString([info objectForKey:MPMediaItemPropertyTitle]);
    if (artworkOut && info) {
        id artwork = [info objectForKey:MPMediaItemPropertyArtwork];
        if ([artwork respondsToSelector:@selector(imageWithSize:)]) {
            *artworkOut = [artwork imageWithSize:CGSizeMake(1024, 1024)];
        }
    }
    double elapsed = 0;
    NSNumber *elapsedNum = [info objectForKey:MPNowPlayingInfoPropertyElapsedPlaybackTime];
    if ([elapsedNum isKindOfClass:[NSNumber class]]) elapsed = [elapsedNum doubleValue];
    if (!npTitle) {
        if (fromState && elapsed > 0) {
            [fromState setObject:[NSNumber numberWithDouble:elapsed] forKey:@"elapsed"];
        }
        return fromState;
    }
    // 展示字段以正在播放信息为准（它就是 Coda 当前歌曲的歌名/歌手/专辑），
    // 落盘状态只提供直链、平台、封面。两者歌名一致时直接用落盘的完整信息，
    // 但展示字段仍以正在播放覆盖，避免元数据形状差异把歌词行当歌名。
    NSString *npArtist = CSString([info objectForKey:MPMediaItemPropertyArtist]);
    NSString *npAlbum = CSString([info objectForKey:MPMediaItemPropertyAlbumTitle]);
    if (fromState && [npTitle isEqualToString:[fromState objectForKey:@"title"]]) {
        if (npArtist) [fromState setObject:npArtist forKey:@"artist"];
        if (npAlbum) [fromState setObject:npAlbum forKey:@"album"];
        if (elapsed > 0) {
            [fromState setObject:[NSNumber numberWithDouble:elapsed] forKey:@"elapsed"];
        }
        return fromState;
    }
    NSString *link = nil, *platform = nil, *cover = nil, *source = nil;
    NSArray *tracks = CSArray([state objectForKey:@"tracks"]);
    for (NSUInteger i = 0; i < [tracks count]; i++) {
        NSDictionary *raw = CSDict([tracks objectAtIndex:i]);
        NSMutableDictionary *match = CSTrackFromStateTrack(raw);
        if (!match) continue;
        BOOL sameTitle = [npTitle isEqualToString:[match objectForKey:@"title"]];
        BOOL sameAlbum = npAlbum && [npAlbum isEqualToString:[match objectForKey:@"album"]];
        if (sameTitle || sameAlbum) {
            link = [match objectForKey:@"link"];
            platform = [match objectForKey:@"platform"];
            cover = [match objectForKey:@"cover"];
            source = [match objectForKey:@"source"];
            break;
        }
    }
    if (!link && fromState) {
        link = [fromState objectForKey:@"link"];
        platform = [fromState objectForKey:@"platform"];
        cover = [fromState objectForKey:@"cover"];
        source = [fromState objectForKey:@"source"];
    }
    double duration = 0;
    NSNumber *pd = [info objectForKey:MPMediaItemPropertyPlaybackDuration];
    if ([pd isKindOfClass:[NSNumber class]]) duration = [pd doubleValue];
    NSMutableDictionary *result = CSMakeTrack(npTitle, npArtist, npAlbum,
                                              platform, link, cover, duration);
    if (source) [result setObject:source forKey:@"source"];
    if (elapsed > 0) {
        [result setObject:[NSNumber numberWithDouble:elapsed] forKey:@"elapsed"];
    }
    return result;
}


// 元数据形状修正：歌名字段是歌词行、歌手是「原曲名 · 歌手」、专辑是原曲名时，
// 大字必须是原曲名，歌手只留歌手（真机实测《念想》）。
static void CSNormalizeTrack(NSMutableDictionary *track) {
    NSString *title = [track objectForKey:@"title"];
    NSString *artist = [track objectForKey:@"artist"];
    NSString *album = [track objectForKey:@"album"];
    if (!title || !artist) return;
    NSRange sep = [artist rangeOfString:@" · "];
    if (sep.location == NSNotFound) return;
    NSString *prefix = [artist substringToIndex:sep.location];
    NSString *suffix = [artist substringFromIndex:sep.location + sep.length];
    if ([prefix length] == 0 || [suffix length] == 0) return;
    // 歌名字段是歌词行、歌手是「原曲名 · 歌手」时还原。原曲名与专辑名
    // 可能带版本后缀差异（如念想 / 念想（钢琴版）），互为前缀也算命中。
    // 不再要求与专辑名对上（真机实测专辑名常对不上）；歌手字段呈
    // 「原曲名 · 歌手」单分隔形状就还原，合作歌手被误伤的概率远低于
    // 歌词行顶替歌名的概率。
    if ([suffix rangeOfString:@" · "].location != NSNotFound) return;
    if (![title isEqualToString:prefix]) {
        if (![track objectForKey:@"lyricHint"]) {
            [track setObject:title forKey:@"lyricHint"];
        }
        [track setObject:prefix forKey:@"title"];
    }
    [track setObject:suffix forKey:@"artist"];
}

#pragma mark - 分享图渲染（1080×1350）

static const CGFloat CSCardW = 1080, CSCardH = 1350;

static UIColor *CSColor(CGFloat r, CGFloat g, CGFloat b, CGFloat a) {
    return [UIColor colorWithRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:a];
}

static void CSDrawText(NSString *text, CGRect rect, UIFont *font, UIColor *color,
                       NSInteger alignment, CGFloat kern, CGFloat lineSpacing) {
    if (!text || [text length] == 0) return;
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.alignment = alignment;
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    style.lineSpacing = lineSpacing;
    NSMutableDictionary *attrs = [NSMutableDictionary dictionary];
    [attrs setObject:font forKey:NSFontAttributeName];
    [attrs setObject:color forKey:NSForegroundColorAttributeName];
    [attrs setObject:style forKey:NSParagraphStyleAttributeName];
    if (kern > 0) [attrs setObject:[NSNumber numberWithDouble:kern] forKey:NSKernAttributeName];
    [text drawInRect:rect withAttributes:attrs];
}

static void CSFillRounded(CGRect rect, CGFloat radius, UIColor *color) {
    [color setFill];
    [[UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:radius] fill];
}

// 封面按 aspect-fill 裁进 rect（可带圆角与阴影）。
static void CSDrawCover(UIImage *cover, CGRect rect, CGFloat radius, BOOL shadow) {
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (shadow) {
        CGContextSaveGState(ctx);
        CGContextSetShadowWithColor(ctx, CGSizeMake(0, 24), 56,
            CSColor(0, 0, 0, 0.45).CGColor);
        CSFillRounded(rect, radius, CSColor(20, 20, 24, 1));
        CGContextRestoreGState(ctx);
    }
    CGContextSaveGState(ctx);
    [[UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:radius] addClip];
    if (cover && cover.size.width > 0 && cover.size.height > 0) {
        CGFloat scale = MAX(rect.size.width / cover.size.width,
                            rect.size.height / cover.size.height);
        CGSize size = CGSizeMake(cover.size.width * scale, cover.size.height * scale);
        [cover drawInRect:CGRectMake(rect.origin.x + (rect.size.width - size.width) / 2,
                                     rect.origin.y + (rect.size.height - size.height) / 2,
                                     size.width, size.height)];
    } else {
        [CSColor(38, 38, 46, 1) setFill];
        UIRectFill(rect);
        CSDrawText(@"♪", rect, [UIFont systemFontOfSize:rect.size.width * 0.34],
                   CSColor(255, 255, 255, 0.35), NSTextAlignmentCenter, 0, 0);
    }
    CGContextRestoreGState(ctx);
}

static UIImage *CSQRCode(NSString *link) {
    if (!link) return nil;
    CIFilter *filter = [CIFilter filterWithName:@"CIQRCodeGenerator"];
    if (!filter) return nil;
    [filter setValue:[link dataUsingEncoding:NSUTF8StringEncoding] forKey:@"inputMessage"];
    [filter setValue:@"M" forKey:@"inputCorrectionLevel"];
    CIImage *output = filter.outputImage;
    if (!output) return nil;
    CIImage *scaled = [output imageByApplyingTransform:CGAffineTransformMakeScale(16, 16)];
    CGImageRef cg = [[CIContext context] createCGImage:scaled fromRect:scaled.extent];
    if (!cg) return nil;
    UIImage *result = [UIImage imageWithCGImage:cg];
    CGImageRelease(cg);
    return result;
}

// 封面平均色（1×1 采样），唱片卡面取色用。
static UIColor *CSAverageColor(UIImage *image) {
    if (!image || !image.CGImage) return CSColor(28, 28, 34, 1);
    unsigned char pixel[4] = {0, 0, 0, 0};
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(pixel, 1, 1, 8, 4, space,
        (uint32_t)1 /* kCGImageAlphaPremultipliedLast */);
    if (!ctx) { CGColorSpaceRelease(space); return CSColor(28, 28, 34, 1); }
    CGContextDrawImage(ctx, CGRectMake(0, 0, 1, 1), image.CGImage);
    CGContextRelease(ctx);
    CGColorSpaceRelease(space);
    return CSColor(pixel[0], pixel[1], pixel[2], 1);
}


// 卡面底部一行：左 CODA 字标 + 平台，右二维码 + 扫码听歌。
// 封面色板：0 深封面色 / 1 封面色 / 2 黑色 / 3 浅封面色（封面匹配色点）
static void CSColorComponents(UIColor *color, CGFloat *r, CGFloat *g, CGFloat *b) {
    *r = 0.16; *g = 0.16; *b = 0.20;
    if (color) [color getRed:r green:g blue:b alpha:NULL];
}

static UIColor *CSPaletteColor(UIImage *cover, NSInteger index) {
    CGFloat r, g, b;
    CSColorComponents(CSAverageColor(cover), &r, &g, &b);
    // 平均色偏灰时先提一点饱和：往远离灰度的方向推
    CGFloat gray = (r + g + b) / 3;
    r = CSClamp(gray + (r - gray) * 1.5, 0, 1);
    g = CSClamp(gray + (g - gray) * 1.5, 0, 1);
    b = CSClamp(gray + (b - gray) * 1.5, 0, 1);
    switch (index) {
        case 1: return [UIColor colorWithRed:CSClamp(r * 0.85 + 0.08, 0, 1)
                                       green:CSClamp(g * 0.85 + 0.08, 0, 1)
                                        blue:CSClamp(b * 0.85 + 0.08, 0, 1) alpha:1];
        case 2: return CSColor(10, 10, 12, 1);
        case 3: return [UIColor colorWithRed:CSClamp(r + (1 - r) * 0.55, 0, 1)
                                       green:CSClamp(g + (1 - g) * 0.55, 0, 1)
                                        blue:CSClamp(b + (1 - b) * 0.55, 0, 1) alpha:1];
        default: return [UIColor colorWithRed:r * 0.42 green:g * 0.42 blue:b * 0.42 alpha:1];
    }
}

static BOOL CSColorIsLight(UIColor *color) {
    CGFloat r, g, b;
    CSColorComponents(color, &r, &g, &b);
    return (0.299 * r + 0.587 * g + 0.114 * b) > 0.62;
}


// Coda 官方图标（用户提供的 IPA 图标）：蓝版 / 白版 / 黑版内嵌
static UIImage *CSCodaIcon(NSInteger variant) {
    static UIImage *cache[3];
    if (cache[variant]) return cache[variant];
    NSString *b64 = variant == 0 ? @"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" : variant == 1 ? @"iVBORw0KGgoAAAANSUhEUgAAAEEAAABSCAYAAAALtblwAAAEV0lEQVR4nO3cW4hVVRzH8c+MY423SlJKbSZJKDWzcbLoQSqhIoJ6KMiIMHqslyJ6yogg6DGwhyAiegyCIrpfCAsigsgR8pJRWKMlJF5iTEeNdg//czhnDmdyxlnrzDnO/sHmHPblt/b/u/a6nHXW2l1FUZghmoulWIHlOISPMNozjTeVU3PQj1VYV9lWCQhz6857F5u6zoMnoRd9WC2CHah876scO5s2dtqT0ItlIlcH1XK4X+T+uWhFO0O4EFdgpcjdQZHD/cY+0lNVd7tAuEDkcDXgdbgWV2Je7sSnA8JsUUFdI4IdVAt4/jTcT3YIPWoBD6gFvBwLMqc9YeWCsBEPY70I+KJM6SRRDgjP4AV0Z/DOotQ3eh2ez+CbValv9jZR8XWUUkNYnNivJUoNoSuxX0vUUWU3l0oISggoIaCEgBICpudXZCv0N4axB9uxWwy6bBFjEmN0PkA4IQLejR0YEsEfwKmGc0fxdqNBp0E4if0i4CFjAx6dwPXDzXa2M4RREfAeEex2tYBPpkyoXSCcUgt4hwh6V2Vf0oCbaTognBa5Wc3hHSLgYVG+W65WQfgOX+B7UZ5/EzV4W6gVELbiafzTgrTOSbk7S2fwqjYGQH4IozieOY0pq+w2KyGghIASAkoIKCGghIASAkoIKCGghIASAkoIKCGghIASAkoIKCGghICZB6FpvDMNwvJmO2cShDl4vNmBmQDhctyND3BrsxPa5Q/ZVLoUV2Mtbqh8rsCi/7uo0yHMEjPp78QtWCNyflLqVAiz8RAew42mWKw7EcJKvCLWVCRRagi5oQ7gPbHcL5lStw5XJfar1yK8KTEA0kJYjTsS+jVqiygKyZUCwiW4F+9gYQK/ZurDo5m8i8mW4fmi67lGrGwbELmT/BFt0F24OJP36bNB6MH1oibeINY49Wn9Ep+bM3r/NR6EBdiMR0SOz8p4ExPR0ky+/+L3ZhBux0si19tFuZYV/YlfGiFsFhOtJrLkvpX6I5PvNzha3zps1J4A4NtMvm9QayLn4WXtCQA+xrHEntvwCTUI94lmL7VSvaZjP15P5AVH8ITK/MoqhAcSJlCvM2Iucwq9iJ0JfEZE3fdDdUe3aA7XJjBvpuPSzWE+ggexbwoee3EPPqzf2S26urm6uwelnci9SwygfDbJ6/aLlfwb8FXjwR4BItdY407p6oWqfhZjhveLztx6MaxW7dCN4jB+FUsJtonAD49n2FUUxUIx/X7Sw1IT0Ca8lcG3XotFj3KBqIOOik7QsYka9FRO/kl6CAfweWLPZjpU2c5Z3eJxfT/J7YzVVpErba/qG7eWiPJzWSLfr0UFln39UgpVK8SDeC6R54+iHe4IAIxtFV4Tj/BU9KWouafSlrdeRVHUb91FUTxbFMWJYnLaVxTFU0VR9Db4dcQ23lv4bsKTYuC02V9YI2IJ35B4p+GnokfXkTrbqwiXiDHEZeKFcCOi/hiufKb6XTCt+g/DUotc10qJxwAAAABJRU5ErkJggg==" : @"iVBORw0KGgoAAAANSUhEUgAAAEEAAABSCAYAAAALtblwAAAER0lEQVR4nO3cW2gcVRzH8U/SVHuLRmxBWxODAW1rrWms4kNRAyoq6IOCikjFR31R1CeLIgg+ChUURMQnEQRFvF+QKogIYlOwFxXFmlSLlt5ItWmrxof/LrsJG3M7Z7PbzA+GDTOzvzP/73/OZU/mTEtHx3LzREuwEj3oxgG8j5G2ObyonFqMLqzBhtK2RkBYUnXeW7ir5TS4ExahE2tFsL2lvztLxyZTf7PdCYuwSmS1TyXDXSL7M1FPI0M4Exdgtchun8hwl7G39GzV2igQzhAZLge8AZfiQizNXfhcQFgoGqhLRLB9KgEvm4PryQ6hTSXgXpWAu9GeuewpKxeEftyLjSLgszKVk0Q5IDyOp9GawTuLUl/oZXgqg29Wpb7Y60TD11RKDWFFYr+6KDWElsR+dVFT1d1cKiAoIKCAgAICCgiYm1+R9dCfGMQebMduMemyRcxJjNHpAOEvEfBu7MCACH4fTow7dwRvjDdoNgjHMSQCHjA24JEpfH+w1s5GhjAiAt4jgt2uEvDxlAU1CoQTKgHvEEHvKu1LGnAtzQWEkyKb5QzvEAEPivpdd9ULwtf4FN+I+vyLaMEbQvWAsBWP4e86lDUj5R4sncKLGhgA+SGM4FjmMmatYtisgIACAgoIKCCggIACAgoIKCCggIACAgoIKCCggIACAgoIKCCggIACAuYfhJrxzjcI3bV2zicIi/FgrQPzAcJ5uAXv4tpaJzTKP2RT6VxcjPW4ovTZg/9d49TsEBaIJ+lvxDVYJzI/LTUrhIW4Bw/gSrOs1s0IYTVeEGsqkig1hNxQe/G2WO6XTKl7h4sS+1VrOV6TGABpIazFDQn9xmuLqArJlQJCB27DmzgngV8tdeL+TN6j063Dy8TQc51Y2dYrspP8Fh2nm3B2Ju+Tk0Fow+WiJd4k1jh1qv8Sn6szeh+dCEI7NuM+kfEFGS9iKlqZyfdf/FoLwvV4VmS9UZRrWdEf+Gk8hM3iQaupLLmvp37L5PslDlf3Dv0aEwB8lcn3FSpd5FI8pzEBwAc4kthzGz6kAuF20e2l1mginyG8nMgLDuEhpecryxDuTFhAtU6JZ5lT6BnsTOAzLNq+b8s7WkV3uD6BeS0dk+4Z5kO4Gz/PwuN73Ir3qne2iqFuruHufmkf5N4lJlA+nub3hsRK/k34fPzBNgEi11zjTunahbJ+FHOGd4jB3EYxrVYe0I3gIPaKpQTbROAHJzJsw1FRT3K8u+STDJ7wD14vbSvEiLJdtEGHxSDoyFTN2kon/2AGc3OTaJ98EKp1oLTNWK3idn0nyeWM1VaRlYZXuS14Fb8n9P0Czyf0y6oyhP14MpHnd6Ifzr6AK5Wqe4WXxC08G30mWu7Z9OV1VzWEUTyCJ0w/i3vxKG7WZABgorfwXYWHxcRprROGxRK+AfFOw4/EiK4pNdmrCM8Xc4irxAvhhkX7MVj6TPW7YE71H37rsnh4Ww+UAAAAAElFTkSuQmCC";
    NSData *data = [[NSData alloc] initWithBase64EncodedString:b64 options:0];
    cache[variant] = data ? [UIImage imageWithData:data] : nil;
    return cache[variant];
}


static UIFont *CSRoundedBold(CGFloat size) {
    UIFont *font = [UIFont fontWithName:@"SFProRounded-Bold" size:size];
    return font ?: [UIFont boldSystemFontOfSize:size];
}

static void CSDrawLogo(CGFloat x, CGFloat y, BOOL darkText) {
    // 圆圈打底，音符图标压在圆里，旁边圆润字体字样
    UIColor *circle = darkText ? CSColor(16, 16, 20, 1) : CSColor(255, 255, 255, 1);
    [circle setFill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(x, y - 3, 56, 56)] fill];
    UIImage *icon = CSCodaIcon(darkText ? 1 : 2);
    if (icon) [icon drawInRect:CGRectMake(x + 15, y + 8, 26, 34)];
    CSDrawText(@"Coda", CGRectMake(x + 68, y - 2, 300, 52),
               CSRoundedBold(42),
               darkText ? CSColor(16, 16, 20, 1) : CSColor(255, 255, 255, 1),
               NSTextAlignmentLeft, 0, 0);
}

// 二维码与 logo 同排、内收对齐，不再贴右下角；不带文字标签
static void CSDrawQRBox(NSString *link, CGFloat rightX, CGFloat centerY) {
    UIImage *qr = CSQRCode(link);
    if (!qr) return;
    CGRect box = CGRectMake(rightX - 148, centerY - 74, 148, 148);
    CSFillRounded(box, 22, CSColor(255, 255, 255, 1));
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSaveGState(ctx);
    CGContextSetInterpolationQuality(ctx, 1 /* kCGInterpolationNone */);
    [qr drawInRect:CGRectMake(box.origin.x + 13, box.origin.y + 13, 122, 122)];
    CGContextRestoreGState(ctx);
}

// mode: 0 歌曲卡 / 1 歌词卡（歌曲/歌词双卡面）；colorIndex 见色板；
// showQR 控制二维码是否上卡；lyricText 仅歌词卡用。
static UIImage *CSRenderCard(NSDictionary *track, UIImage *cover, NSInteger mode,
                             NSInteger colorIndex, BOOL showQR, NSString *lyricText,
                             NSInteger bgMode, NSInteger textStyle, BOOL backdrop) {
    CGFloat cardH = mode == 1 ? 1120 : CSCardH;
    // backdrop=YES（分享到其他应用）：整图不透明，卡面内收浮在同色渐变
    // 背景上，圆角外是背景色——对方应用把透明压成黑角也无从下手。
    // backdrop=NO（预览/保存到照片）：圆角外真透明。
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(CSCardW, cardH), backdrop, 1.0);
    if (backdrop) {
        UIColor *top = CSPaletteColor(cover, 1);
        UIColor *bottom = CSPaletteColor(cover, 0);
        CGFloat tr, tg, tb, br, bgc, bb;
        CSColorComponents(top, &tr, &tg, &tb);
        CSColorComponents(bottom, &br, &bgc, &bb);
        NSInteger strips = 160;
        for (NSInteger i = 0; i < strips; i++) {
            CGFloat t = (CGFloat)i / (strips - 1);
            [[UIColor colorWithRed:tr + (br - tr) * t
                             green:tg + (bgc - tg) * t
                              blue:tb + (bb - tb) * t alpha:1] setFill];
            UIRectFill(CGRectMake(0, cardH * i / strips, CSCardW, cardH / strips + 1));
        }
        CGContextRef ctx = UIGraphicsGetCurrentContext();
        CGFloat inset = 36;
        CGContextTranslateCTM(ctx, inset, inset);
        CGFloat scale = (CSCardW - inset * 2) / CSCardW;
        CGContextScaleCTM(ctx, scale, scale);
    }
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, CSCardW, cardH)
                                cornerRadius:48] addClip];
    NSString *title = [track objectForKey:@"title"] ?: @"未知歌曲";
    NSString *artist = [track objectForKey:@"artist"] ?: @"";
    BOOL gradient = colorIndex == 4;
    UIColor *bg = CSPaletteColor(cover, gradient ? 1 : colorIndex);
    BOOL lightBG = !gradient && CSColorIsLight(bg);
    if (bgMode == 1 && cover) {
        // 专辑图做背景：铺满 + 压暗，文字转白
        CSDrawCover(cover, CGRectMake(0, 0, CSCardW, cardH), 0, NO);
        [CSColor(0, 0, 0, 0.55) setFill];
        UIRectFill(CGRectMake(0, 0, CSCardW, cardH));
        lightBG = NO;
    } else if (gradient) {
        // 背景相似色渐变：封面色 -> 深封面色
        UIColor *top = CSPaletteColor(cover, 1);
        UIColor *bottom = CSPaletteColor(cover, 0);
        CGFloat tr, tg, tb, br, bgc, bb;
        CSColorComponents(top, &tr, &tg, &tb);
        CSColorComponents(bottom, &br, &bgc, &bb);
        NSInteger strips = 160;
        for (NSInteger i = 0; i < strips; i++) {
            CGFloat t = (CGFloat)i / (strips - 1);
            [[UIColor colorWithRed:tr + (br - tr) * t
                             green:tg + (bgc - tg) * t
                              blue:tb + (bb - tb) * t alpha:1] setFill];
            UIRectFill(CGRectMake(0, cardH * i / strips, CSCardW, cardH / strips + 1));
        }
    } else {
        [bg setFill];
        UIRectFill(CGRectMake(0, 0, CSCardW, cardH));
    }

    if (mode == 1) {
        // 歌词卡：小封面 + 歌名/歌手小字，歌词大字占满中段
        UIColor *fg = lightBG ? CSColor(14, 14, 16, 1) : CSColor(255, 255, 255, 1);
        UIColor *sub = lightBG ? CSColor(14, 14, 16, 0.62) : CSColor(255, 255, 255, 0.62);
        CGFloat headX = 90;
        if (YES) {
            CSDrawCover(cover, CGRectMake(90, 84, 132, 132), 20, NO);
            headX = 252;
        }
        CSDrawText(title, CGRectMake(headX, 92, 990 - headX, 62),
                   [UIFont boldSystemFontOfSize:52], fg, NSTextAlignmentLeft, 0, 0);
        CSDrawText(artist, CGRectMake(headX, 162, 990 - headX, 46),
                   [UIFont systemFontOfSize:36], sub, NSTextAlignmentLeft, 0, 0);
        NSString *lyric = lyricText && [lyricText length] > 0 ? lyricText : title;
        CGFloat fontSize = [lyric length] <= 24 ? 98
            : [lyric length] <= 48 ? 84 : [lyric length] <= 80 ? 68 : 56;
        UIFont *lyricFont = [UIFont boldSystemFontOfSize:fontSize];
        CGFloat kern = 0;
        if (textStyle == 1) { // 宽阔
            kern = 6;
            lyricFont = [UIFont boldSystemFontOfSize:fontSize * 0.94];
        } else if (textStyle == 2) { // 狭窄
            lyricFont = [UIFont fontWithName:@"HelveticaNeue-CondensedBold"
                                        size:fontSize * 1.08] ?: lyricFont;
        } else if (textStyle == 3) { // 倾斜
            lyricFont = [UIFont fontWithName:@"HelveticaNeue-BoldItalic"
                                        size:fontSize] ?: lyricFont;
        }
        CSDrawText(lyric, CGRectMake(90, 290, 900, 640),
                   lyricFont, fg, NSTextAlignmentLeft, kern, 20);
        CSDrawLogo(90, 1006, lightBG);
        if (showQR) CSDrawQRBox([track objectForKey:@"link"], 930, 896);
    } else {
        // 歌曲卡：色底 + 内层卡（深底黑卡 / 浅底白卡），大封面 + 歌名大字
        BOOL lightCard = lightBG;
        UIColor *cardBG = lightCard ? CSColor(255, 255, 255, 1) : CSColor(12, 12, 14, 1);
        UIColor *fg = lightCard ? CSColor(14, 14, 16, 1) : CSColor(255, 255, 255, 1);
        UIColor *sub = lightCard ? CSColor(14, 14, 16, 0.58) : CSColor(255, 255, 255, 0.62);
        CSFillRounded(CGRectMake(110, 90, 860, 1170), 44, cardBG);
        CSDrawCover(cover, CGRectMake(170, 150, 740, 740), 32, NO);
        CSDrawText(title, CGRectMake(170, 932, 740, 150),
                   [UIFont boldSystemFontOfSize:64], fg, NSTextAlignmentLeft, 0, 4);
        CGFloat artistY = [title length] <= 11 ? 1018 : 1086;
        CSDrawText(artist, CGRectMake(170, artistY, 560, 48),
                   [UIFont systemFontOfSize:38], sub, NSTextAlignmentLeft, 0, 0);
        CSDrawLogo(170, 1168, lightCard);
        if (showQR) CSDrawQRBox([track objectForKey:@"link"], 864, 1086);
    }
    UIImage *card = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return card;
}


#pragma mark - 直链兜底搜索

// 本地拼不出直链时（来源 id 认不出、插件没给平台 ID），按歌名/歌手/时长
// 去酷我、网易云、QQ 公开搜索接口严格匹配一首，匹配上才用它的直链，
// 宁可没有也不给错歌。匹配条件：歌名等于标题或专辑名、歌手对得上、
// 时长差不超过 3 秒（本地有时长时）。
static NSString *CSQueryEncode(NSString *value) {
    return [value stringByAddingPercentEncodingWithAllowedCharacters:
        [NSCharacterSet URLQueryAllowedCharacterSet]];
}

static void CSFetchJSON(NSString *urlString, void (^done)(id json)) {
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) { done(nil); return; }
    [[[NSURLSession sharedSession] dataTaskWithURL:url
        completionHandler:^(NSData *data, id response, id error) {
            id json = nil;
            if (data) {
                json = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
                if (!json) {
                    // 酷我搜索返回单引号伪 JSON，换成双引号再解析。
                    NSString *text = [[NSString alloc] initWithData:data
                                                           encoding:NSUTF8StringEncoding];
                    NSString *fixed = [text stringByReplacingOccurrencesOfString:@"'"
                                                                      withString:@"\""];
                    NSData *fixedData = [fixed dataUsingEncoding:NSUTF8StringEncoding];
                    if (fixedData) {
                        json = [NSJSONSerialization JSONObjectWithData:fixedData
                                                               options:0 error:NULL];
                    }
                }
            }
            done(json);
        }] resume];
}

static BOOL CSDurationMatches(double candidate, double expected) {
    if (expected <= 0 || candidate <= 0) return YES;
    double diff = candidate - expected;
    if (diff < 0) diff = -diff;
    return diff <= 3;
}

static BOOL CSNameMatches(NSString *candidate, NSString *title, NSString *album) {
    if (!candidate) return NO;
    NSString *name = [candidate stringByReplacingOccurrencesOfString:@"&nbsp;" withString:@" "];
    if (title && ([name isEqualToString:title] || [name containsString:title])) return YES;
    if (album && [name containsString:album]) return YES;
    return NO;
}

static BOOL CSArtistMatches(NSString *candidate, NSString *artist) {
    if (!artist || !candidate) return YES;
    NSString *name = [candidate stringByReplacingOccurrencesOfString:@"&nbsp;" withString:@" "];
    return [name containsString:artist] || [artist containsString:name];
}

typedef void (^CSLinkDone)(NSString *link, NSString *platform);

static void CSResolveLinkKuwo(NSDictionary *track, CSLinkDone done);
static void CSResolveLinkNetease(NSDictionary *track, CSLinkDone done);
static void CSResolveLinkQQ(NSDictionary *track, CSLinkDone done);

static void CSResolveLinkFallback(NSDictionary *track, CSLinkDone done) {
    CSResolveLinkKuwo(track, ^(NSString *link, NSString *platform) {
        if (link) { done(link, platform); return; }
        CSResolveLinkNetease(track, ^(NSString *link2, NSString *platform2) {
            if (link2) { done(link2, platform2); return; }
            CSResolveLinkQQ(track, done);
        });
    });
}

static void CSResolveLinkKuwo(NSDictionary *track, CSLinkDone done) {
    NSString *title = [track objectForKey:@"title"];
    NSString *artist = [track objectForKey:@"artist"] ?: @"";
    NSString *album = [track objectForKey:@"album"];
    double duration = [[track objectForKey:@"duration"] doubleValue];
    NSString *query = [NSString stringWithFormat:@"%@ %@",
        album && [album length] > 0 ? album : title, artist];
    NSString *url = [NSString stringWithFormat:
        @"https://search.kuwo.cn/r.s?all=%@&ft=music&itemset=web_2013&client=kt&pn=0&rn=10&rformat=json&encoding=utf8",
        CSQueryEncode(query)];
    CSFetchJSON(url, ^(id json) {
        NSArray *list = [CSDict(json) objectForKey:@"abslist"];
        if ([list isKindOfClass:[NSArray class]]) {
            for (NSUInteger i = 0; i < [list count]; i++) {
                NSDictionary *item = CSDict([list objectAtIndex:i]);
                if (!item) continue;
                if (!CSNameMatches(CSString([item objectForKey:@"NAME"]), title, album)) continue;
                if (!CSArtistMatches(CSString([item objectForKey:@"ARTIST"]), artist)) continue;
                double dur = [CSString([item objectForKey:@"DURATION"]) doubleValue];
                if (!CSDurationMatches(dur, duration)) continue;
                NSString *rid = CSString([item objectForKey:@"MUSICRID"]);
                if (rid && [rid hasPrefix:@"MUSIC_"]) {
                    done([NSString stringWithFormat:@"https://www.kuwo.cn/play_detail/%@",
                          [rid substringFromIndex:6]], @"酷我音乐");
                    return;
                }
            }
        }
        done(nil, nil);
    });
}

static void CSResolveLinkNetease(NSDictionary *track, CSLinkDone done) {
    NSString *title = [track objectForKey:@"title"];
    NSString *artist = [track objectForKey:@"artist"] ?: @"";
    NSString *album = [track objectForKey:@"album"];
    double duration = [[track objectForKey:@"duration"] doubleValue];
    NSString *url = [NSString stringWithFormat:
        @"https://music.163.com/api/cloudsearch/pc?s=%@&type=1&limit=10",
        CSQueryEncode([NSString stringWithFormat:@"%@ %@", title, artist])];
    CSFetchJSON(url, ^(id json) {
        NSArray *list = [CSDict([CSDict(json) objectForKey:@"result"]) objectForKey:@"songs"];
        if ([list isKindOfClass:[NSArray class]]) {
            for (NSUInteger i = 0; i < [list count]; i++) {
                NSDictionary *item = CSDict([list objectAtIndex:i]);
                if (!item) continue;
                if (!CSNameMatches(CSString([item objectForKey:@"name"]), title, album)) continue;
                NSArray *ars = [item objectForKey:@"ar"];
                BOOL artistOK = [artist length] == 0;
                if ([ars isKindOfClass:[NSArray class]]) {
                    for (NSUInteger j = 0; j < [ars count]; j++) {
                        if (CSArtistMatches(CSString([CSDict([ars objectAtIndex:j])
                                                      objectForKey:@"name"]), artist)) {
                            artistOK = YES;
                            break;
                        }
                    }
                }
                if (!artistOK) continue;
                double dur = [[item objectForKey:@"dt"] doubleValue] / 1000;
                if (!CSDurationMatches(dur, duration)) continue;
                NSNumber *tid = [item objectForKey:@"id"];
                if ([tid isKindOfClass:[NSNumber class]]) {
                    done([NSString stringWithFormat:@"https://music.163.com/song?id=%ld",
                          (long)[tid integerValue]], @"网易云音乐");
                    return;
                }
            }
        }
        done(nil, nil);
    });
}

static void CSResolveLinkQQ(NSDictionary *track, CSLinkDone done) {
    NSString *title = [track objectForKey:@"title"];
    NSString *artist = [track objectForKey:@"artist"] ?: @"";
    NSString *album = [track objectForKey:@"album"];
    double duration = [[track objectForKey:@"duration"] doubleValue];
    NSString *url = [NSString stringWithFormat:
        @"https://c.y.qq.com/soso/fcgi-bin/client_search_cp?w=%@&p=1&n=10&format=json&cr=1&g_tk=5381",
        CSQueryEncode([NSString stringWithFormat:@"%@ %@", title, artist])];
    CSFetchJSON(url, ^(id json) {
        NSDictionary *data = CSDict([CSDict(json) objectForKey:@"data"]);
        NSArray *list = [CSDict([data objectForKey:@"song"]) objectForKey:@"list"];
        if ([list isKindOfClass:[NSArray class]]) {
            for (NSUInteger i = 0; i < [list count]; i++) {
                NSDictionary *item = CSDict([list objectAtIndex:i]);
                if (!item) continue;
                if (!CSNameMatches(CSString([item objectForKey:@"songname"]), title, album)) continue;
                NSArray *singers = [item objectForKey:@"singer"];
                BOOL artistOK = [artist length] == 0;
                if ([singers isKindOfClass:[NSArray class]]) {
                    for (NSUInteger j = 0; j < [singers count]; j++) {
                        if (CSArtistMatches(CSString([CSDict([singers objectAtIndex:j])
                                                      objectForKey:@"name"]), artist)) {
                            artistOK = YES;
                            break;
                        }
                    }
                }
                if (!artistOK) continue;
                double dur = [[item objectForKey:@"interval"] doubleValue];
                if (!CSDurationMatches(dur, duration)) continue;
                NSString *mid = CSString([item objectForKey:@"songmid"]);
                if (mid) {
                    done([NSString stringWithFormat:@"https://y.qq.com/n/ryqq/songDetail/%@", mid],
                         @"QQ 音乐");
                    return;
                }
            }
        }
        done(nil, nil);
    });
}


#pragma mark - 歌词获取

// 按直链的平台 ID 拉歌词（网易云 / QQ / 酷我公开接口），取当前播放
// 位置附近的几行。拉不到返回 nil，面板里可手动编辑歌词兜底。
static NSString *CSLinkTail(NSString *link, NSString *marker) {
    if (!link) return nil;
    NSRange range = [link rangeOfString:marker];
    if (range.location == NSNotFound) return nil;
    NSString *tail = [link substringFromIndex:range.location + range.length];
    NSRange amp = [tail rangeOfString:@"&"];
    if (amp.location != NSNotFound) tail = [tail substringWithRange:NSMakeRange(0, amp.location)];
    return [tail length] > 0 ? tail : nil;
}

static NSString *CSPickLyricLines(NSArray *times, NSArray *lines, double elapsed) {
    if ([lines count] == 0) return nil;
    NSInteger start = 0;
    for (NSUInteger i = 0; i < [times count] && i < [lines count]; i++) {
        if ([[times objectAtIndex:i] doubleValue] <= elapsed + 1) start = (NSInteger)i;
    }
    NSMutableArray *picked = [NSMutableArray array];
    for (NSInteger i = start; i < (NSInteger)[lines count] && [picked count] < 4; i++) {
        NSString *line = [lines objectAtIndex:(NSUInteger)i];
        if ([line length] > 0) [picked addObject:line];
    }
    if ([picked count] == 0) return nil;
    return [picked componentsJoinedByString:@"\n"];
}

static NSString *CSParseLRC(NSString *lrc, double elapsed) {
    if (!lrc) return nil;
    NSMutableArray *times = [NSMutableArray array];
    NSMutableArray *lines = [NSMutableArray array];
    NSArray *rawLines = [lrc componentsSeparatedByString:@"\n"];
    for (NSUInteger i = 0; i < [rawLines count]; i++) {
        NSString *raw = [rawLines objectAtIndex:i];
        if ([raw length] < 10 || [raw characterAtIndex:0] != '[') continue;
        NSRange close = [raw rangeOfString:@"]"];
        if (close.location == NSNotFound || close.location < 6) continue;
        NSString *stamp = [raw substringWithRange:NSMakeRange(1, close.location - 1)];
        NSArray *parts = [stamp componentsSeparatedByString:@":"];
        if ([parts count] != 2) continue;
        double time = [[parts objectAtIndex:0] doubleValue] * 60
                    + [[parts objectAtIndex:1] doubleValue];
        NSString *text = [raw substringFromIndex:close.location + 1];
        if ([text length] == 0) continue;
        [times addObject:[NSNumber numberWithDouble:time]];
        [lines addObject:text];
    }
    return CSPickLyricLines(times, lines, elapsed);
}

static void CSFetchLyrics(NSDictionary *track, void (^done)(NSString *lyric)) {
    NSString *link = [track objectForKey:@"link"];
    double elapsed = [[track objectForKey:@"elapsed"] doubleValue];
    NSString *neteaseID = CSLinkTail(link, @"music.163.com/song?id=");
    NSString *qqMid = CSLinkTail(link, @"songDetail/");
    NSString *kuwoID = CSLinkTail(link, @"kuwo.cn/play_detail/");
    if (neteaseID) {
        NSString *url = [NSString stringWithFormat:
            @"https://music.163.com/api/song/lyric?id=%@&lv=1&kv=1&tv=-1", neteaseID];
        CSFetchJSON(url, ^(id json) {
            NSString *lrc = CSString([CSDict([CSDict(json) objectForKey:@"lrc"])
                                      objectForKey:@"lyric"]);
            done(CSParseLRC(lrc, elapsed));
        });
    } else if (qqMid) {
        NSString *url = [NSString stringWithFormat:
            @"https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg?songmid=%@&format=json&nobase64=1&g_tk=5381",
            qqMid];
        CSFetchJSON(url, ^(id json) {
            NSString *lrc = CSString([CSDict(json) objectForKey:@"lyric"]);
            if (lrc && [lrc rangeOfString:@"["].location == NSNotFound) {
                NSData *decoded = [[NSData alloc] initWithBase64EncodedString:lrc options:0];
                if (decoded) {
                    lrc = [[NSString alloc] initWithData:decoded encoding:NSUTF8StringEncoding];
                }
            }
            done(CSParseLRC(lrc, elapsed));
        });
    } else if (kuwoID) {
        NSString *url = [NSString stringWithFormat:
            @"https://m.kuwo.cn/newh5/singles/songinfoandlrc?musicId=%@", kuwoID];
        CSFetchJSON(url, ^(id json) {
            NSArray *list = [CSDict([CSDict(json) objectForKey:@"data"])
                             objectForKey:@"lrclist"];
            NSMutableArray *times = [NSMutableArray array];
            NSMutableArray *lines = [NSMutableArray array];
            if ([list isKindOfClass:[NSArray class]]) {
                for (NSUInteger i = 0; i < [list count]; i++) {
                    NSDictionary *item = CSDict([list objectAtIndex:i]);
                    NSString *text = CSString([item objectForKey:@"lineLyric"]);
                    if (!text || [text length] == 0) continue;
                    [times addObject:[NSNumber numberWithDouble:
                        [CSString([item objectForKey:@"time"]) doubleValue]]];
                    [lines addObject:text];
                }
            }
            done(CSPickLyricLines(times, lines, elapsed));
        });
    } else {
        done(nil);
    }
}


#pragma mark - 预览面板

static UIWindow *CSKeyWindow(void);

@interface CodaShareViewController : UIViewController {
    NSMutableDictionary *_track;
    UIImage *_cover;
    UIImage *_card;
    NSInteger _mode;       // 0 歌曲 / 1 歌词
    NSInteger _colorIndex; // 色板 0-3
    BOOL _showQR;
    NSInteger _bgMode;
    NSInteger _textStyle;
    NSString *_lyricText;
    UIScrollView *_scroll;
    UIImageView *_preview;
    UILabel *_status;
    UILabel *_headline;
    NSMutableArray *_modeButtons;
    NSMutableArray *_colorButtons;
    UIButton *_qrButton;
    UITextView *_lyricEditor;
    UIButton *_doneButton;
    NSMutableArray *_toolButtons;
}
@end

@implementation CodaShareViewController

- (UIButton *)makeButton:(NSString *)title primary:(BOOL)primary action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:primary ? [UIColor whiteColor] : [UIColor labelColor]
                 forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    button.backgroundColor = primary ? CSColor(24, 24, 30, 1)
                                     : CSColor(127, 127, 140, 0.16);
    button.layer.cornerRadius = 16;
    button.layer.masksToBounds = YES;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [_scroll addSubview:button];
    return button;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    _modeButtons = [NSMutableArray array];
    _toolButtons = [NSMutableArray array];
    _colorButtons = [NSMutableArray array];
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    _mode = [d integerForKey:@"CodaShare.mode"];
    if (_mode < 0 || _mode > 1) _mode = 0;
    _colorIndex = [d objectForKey:@"CodaShare.color"] ? [d integerForKey:@"CodaShare.color"] : 0;
    if (_colorIndex < 0 || _colorIndex > 4) _colorIndex = 0;
    _showQR = [d objectForKey:@"CodaShare.showQR"] ? [d boolForKey:@"CodaShare.showQR"] : YES;
    _bgMode = [d integerForKey:@"CodaShare.bgMode"];
    _textStyle = [d integerForKey:@"CodaShare.textStyle"];

    _scroll = [[UIScrollView alloc] initWithFrame:self.view.bounds];
    _scroll.alwaysBounceVertical = YES;
    [self.view addSubview:_scroll];

    _headline = [[UILabel alloc] initWithFrame:CGRectZero];
    _headline.font = [UIFont boldSystemFontOfSize:20];
    _headline.textColor = [UIColor labelColor];
    _headline.numberOfLines = 2;
    [_scroll addSubview:_headline];

    _preview = [[UIImageView alloc] initWithFrame:CGRectZero];
    _preview.contentMode = UIViewContentModeScaleAspectFit;
    _preview.layer.cornerRadius = 20;
    _preview.layer.masksToBounds = YES;
    _preview.backgroundColor = CSColor(127, 127, 140, 0.14);
    [_scroll addSubview:_preview];

    // 歌曲 / 歌词 分段
    NSArray *modes = [NSArray arrayWithObjects:@"歌曲", @"歌词", nil];
    for (NSUInteger i = 0; i < [modes count]; i++) {
        UIButton *chip = [UIButton buttonWithType:UIButtonTypeCustom];
        chip.tag = 100 + (NSInteger)i;
        [chip setTitle:[modes objectAtIndex:i] forState:UIControlStateNormal];
        chip.titleLabel.font = [UIFont boldSystemFontOfSize:15];
        chip.layer.cornerRadius = 19;
        chip.layer.masksToBounds = YES;
        [chip addTarget:self action:@selector(modeTapped:)
            forControlEvents:UIControlEventTouchUpInside];
        [_scroll addSubview:chip];
        [_modeButtons addObject:chip];
    }
    // 封面色点
    for (NSInteger i = 0; i < 5; i++) {
        UIButton *dot = [UIButton buttonWithType:UIButtonTypeCustom];
        dot.tag = 110 + i;
        dot.layer.cornerRadius = 19;
        dot.layer.masksToBounds = YES;
        dot.layer.borderWidth = 2;
        if (i == 4) {
            [dot setTitle:@"渐" forState:UIControlStateNormal];
            [dot setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
            dot.titleLabel.font = [UIFont boldSystemFontOfSize:14];
        }
        [dot addTarget:self action:@selector(colorTapped:)
            forControlEvents:UIControlEventTouchUpInside];
        [_scroll addSubview:dot];
        [_colorButtons addObject:dot];
    }
    _qrButton = [self makeButton:@"" primary:NO action:@selector(qrTapped)];
    _qrButton.titleLabel.font = [UIFont boldSystemFontOfSize:14];

    _lyricEditor = [[UITextView alloc] initWithFrame:CGRectZero];
    _lyricEditor.font = [UIFont systemFontOfSize:16];
    _lyricEditor.textColor = [UIColor labelColor];
    _lyricEditor.backgroundColor = CSColor(127, 127, 140, 0.12);
    _lyricEditor.layer.cornerRadius = 14;
    _lyricEditor.layer.masksToBounds = YES;
    _lyricEditor.delegate = self;
    [_scroll addSubview:_lyricEditor];
    _doneButton = [self makeButton:@"完成编辑" primary:NO action:@selector(doneEditingTapped)];
    _doneButton.titleLabel.font = [UIFont boldSystemFontOfSize:14];

    NSArray *tools = [NSArray arrayWithObjects:@"图像", @"文本", @"刷新歌词", nil];
    for (NSUInteger i = 0; i < [tools count]; i++) {
        UIButton *tool = [self makeButton:[tools objectAtIndex:i] primary:NO
                                   action:@selector(toolTapped:)];
        tool.tag = 120 + (NSInteger)i;
        [_toolButtons addObject:tool];
    }
    [self makeButton:@"分享到其他应用" primary:YES action:@selector(shareTapped)].tag = 200;
    [self makeButton:@"分享到 Instagram 快拍" primary:NO action:@selector(storyTapped)].tag = 206;
    [self makeButton:@"复制直链" primary:NO action:@selector(copyLinkTapped)].tag = 201;
    [self makeButton:@"保存图片" primary:NO action:@selector(saveTapped)].tag = 202;
    [self makeButton:@"复制文案" primary:NO action:@selector(copyTextTapped)].tag = 203;
    [self makeButton:@"关闭" primary:NO action:@selector(closeTapped)].tag = 204;
    [self makeButton:@"隐藏悬浮按钮" primary:NO action:@selector(hideTapped)].tag = 205;

    _status = [[UILabel alloc] initWithFrame:CGRectZero];
    _status.font = [UIFont systemFontOfSize:14];
    _status.textColor = [UIColor secondaryLabelColor];
    _status.textAlignment = NSTextAlignmentCenter;
    _status.numberOfLines = 3;
    _status.text = @"CodaShare v0.6.2";
    [_scroll addSubview:_status];

    [self loadTrack];
}

- (void)loadTrack {
    UIImage *artwork = nil;
    _track = CSCurrentTrack(&artwork);
    if (_track) CSNormalizeTrack(_track);
    _cover = artwork;
    if (!_track) {
        _headline.text = @"还没有正在播放的歌曲";
        _status.text = @"先在 Coda 里播一首歌，再点分享按钮。";
        [self refreshControls];
        return;
    }
    NSString *artist = [_track objectForKey:@"artist"];
    _headline.text = artist
        ? [NSString stringWithFormat:@"%@\n%@", [_track objectForKey:@"title"], artist]
        : [_track objectForKey:@"title"];
    _lyricText = [_track objectForKey:@"lyricHint"];
    _lyricEditor.text = _lyricText ?: @"";
    if (![_track objectForKey:@"link"]) {
        _status.text = @"本地没拼出直链，正在按歌名/歌手/时长去各平台搜索匹配…";
        __weak CodaShareViewController *weakSelf = self;
        CSResolveLinkFallback(_track, ^(NSString *link, NSString *platform) {
            dispatch_async(dispatch_get_main_queue(), ^{
                CodaShareViewController *strongSelf = weakSelf;
                if (!strongSelf) return;
                if (link) {
                    [strongSelf->_track setObject:link forKey:@"link"];
                    if (platform) [strongSelf->_track setObject:platform forKey:@"platform"];
                    strongSelf->_status.text =
                        [NSString stringWithFormat:@"直链已由%@搜索匹配：%@", platform, link];
                    [strongSelf renderCard];
                    [strongSelf fetchLyrics];
                } else {
                    NSString *source = [strongSelf->_track objectForKey:@"source"];
                    strongSelf->_status.text = source
                        ? [NSString stringWithFormat:
                           @"没找到可匹配的直链（来源 id：%@），只能分享图片和文案。", source]
                        : @"没找到可匹配的直链，只能分享图片和文案。";
                }
            });
        });
    } else {
        [self fetchLyrics];
    }
    [self renderCard];
    // 系统封面还没就绪时，按封面地址补下载一张再重渲染。
    NSString *coverURL = [_track objectForKey:@"cover"];
    if (!_cover && coverURL) {
        NSURL *url = [NSURL URLWithString:coverURL];
        if (url) {
            __weak CodaShareViewController *weakSelf = self;
            [[[NSURLSession sharedSession] dataTaskWithURL:url
                completionHandler:^(NSData *data, id response, id error) {
                    UIImage *image = data ? [UIImage imageWithData:data] : nil;
                    if (!image) return;
                    dispatch_async(dispatch_get_main_queue(), ^{
                        CodaShareViewController *strongSelf = weakSelf;
                        if (!strongSelf) return;
                        strongSelf->_cover = image;
                        [strongSelf renderCard];
                    });
                }] resume];
        }
    }
}

- (void)fetchLyrics { [self fetchLyricsForce:NO]; }
- (void)fetchLyricsForce:(BOOL)force {
    if (!_track || ![_track objectForKey:@"link"]) return;
    // 每次拉歌词都读最新播放进度，不用打开面板时的旧值
    NSDictionary *npInfo = [[MPNowPlayingInfoCenter defaultCenter] nowPlayingInfo];
    NSNumber *elapsedNow = [npInfo objectForKey:MPNowPlayingInfoPropertyElapsedPlaybackTime];
    if (elapsedNow) [_track setObject:elapsedNow forKey:@"elapsed"];
    __weak CodaShareViewController *weakSelf = self;
    CSFetchLyrics(_track, ^(NSString *lyric) {
        dispatch_async(dispatch_get_main_queue(), ^{
            CodaShareViewController *strongSelf = weakSelf;
            if (!strongSelf || !lyric) return;
            // 用户已经手改过歌词就不覆盖
            if (!force && strongSelf->_lyricText &&
                ![strongSelf->_lyricText isEqualToString:
                    [strongSelf->_track objectForKey:@"lyricHint"] ?: @""]) return;
            strongSelf->_lyricText = lyric;
            strongSelf->_lyricEditor.text = lyric;
            if (strongSelf->_mode == 1) [strongSelf renderCard];
        });
    });
}

- (void)renderCard {
    if (!_track) { [self refreshControls]; return; }
    _card = CSRenderCard(_track, _cover, _mode, _colorIndex, _showQR, _lyricText, _bgMode, _textStyle, NO);
    _preview.image = _card;
    [self refreshControls];
    [self.view setNeedsLayout];
}

- (void)refreshControls {
    for (NSUInteger i = 0; i < [_modeButtons count]; i++) {
        UIButton *chip = [_modeButtons objectAtIndex:i];
        BOOL selected = (NSInteger)i == _mode;
        chip.backgroundColor = selected ? CSColor(24, 24, 30, 1)
                                        : CSColor(127, 127, 140, 0.16);
        [chip setTitleColor:selected ? [UIColor whiteColor] : [UIColor labelColor]
                   forState:UIControlStateNormal];
    }
    for (NSUInteger i = 0; i < [_colorButtons count]; i++) {
        UIButton *dot = [_colorButtons objectAtIndex:i];
        dot.backgroundColor = CSPaletteColor(_cover, i == 4 ? 1 : (NSInteger)i);
        UIColor *border = (NSInteger)i == _colorIndex
            ? [UIColor labelColor] : CSColor(127, 127, 140, 0.4);
        dot.layer.borderColor = border.CGColor;
    }
    [_qrButton setTitle:_showQR ? @"二维码：开" : @"二维码：关"
               forState:UIControlStateNormal];
    _lyricEditor.hidden = _mode != 1;
    _doneButton.hidden = _mode != 1;
    for (NSUInteger i = 0; i < [_toolButtons count]; i++) {
        UIButton *tool = [_toolButtons objectAtIndex:i];
        tool.hidden = _mode != 1;
        if (i == 0) {
            [tool setTitle:_bgMode == 1 ? @"图像：专辑背景" : @"图像：颜色背景"
                  forState:UIControlStateNormal];
        } else if (i == 1) {
            NSArray *styles = [NSArray arrayWithObjects:
                @"文本：经典", @"文本：宽阔", @"文本：狭窄", @"文本：倾斜", nil];
            [tool setTitle:[styles objectAtIndex:(NSUInteger)_textStyle]
                  forState:UIControlStateNormal];
        }
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat W = self.view.bounds.size.width;
    CGFloat H = self.view.bounds.size.height;
    _scroll.frame = self.view.bounds;
    CGFloat margin = 24;
    CGFloat contentW = MIN(W - margin * 2, 420);
    CGFloat x = (W - contentW) / 2;
    CGFloat y = 28;
    _headline.frame = CGRectMake(x, y, contentW, 56);
    y += 66;
    CGFloat ratio = _card && _card.size.width > 0
        ? _card.size.height / _card.size.width : (CSCardH / CSCardW);
    CGFloat previewH = contentW * ratio;
    _preview.frame = CGRectMake(x, y, contentW, previewH);
    y += previewH + 18;
    CGFloat chipW = (contentW - 10) / 2;
    for (NSUInteger i = 0; i < [_modeButtons count]; i++) {
        UIButton *chip = [_modeButtons objectAtIndex:i];
        chip.frame = CGRectMake(x + i * (chipW + 10), y, chipW, 38);
    }
    y += 52;
    // 色点居中 + 二维码开关在右侧
    CGFloat dotsW = 5 * 38 + 4 * 12;
    CGFloat dotX = x + (contentW - dotsW - 118) / 2;
    for (NSUInteger i = 0; i < [_colorButtons count]; i++) {
        UIButton *dot = [_colorButtons objectAtIndex:i];
        dot.frame = CGRectMake(dotX + i * (38 + 12), y, 38, 38);
    }
    _qrButton.frame = CGRectMake(x + contentW - 118, y, 118, 38);
    y += 52;
    if (_mode == 1) {
        CGFloat toolW = (contentW - 24) / 3;
        for (NSUInteger i = 0; i < [_toolButtons count]; i++) {
            UIButton *tool = [_toolButtons objectAtIndex:i];
            tool.frame = CGRectMake(x + i * (toolW + 12), y, toolW, 44);
        }
        y += 56;
        _lyricEditor.frame = CGRectMake(x, y, contentW, 96);
        y += 106;
        _doneButton.frame = CGRectMake(x + contentW - 118, y, 118, 36);
        y += 48;
    }
    UIView *share = [_scroll viewWithTag:200];
    share.frame = CGRectMake(x, y, contentW, 52);
    y += 64;
    [_scroll viewWithTag:206].frame = CGRectMake(x, y, contentW, 48);
    y += 60;
    CGFloat halfW = (contentW - 12) / 2;
    [_scroll viewWithTag:201].frame = CGRectMake(x, y, halfW, 48);
    [_scroll viewWithTag:202].frame = CGRectMake(x + halfW + 12, y, halfW, 48);
    y += 60;
    [_scroll viewWithTag:203].frame = CGRectMake(x, y, halfW, 48);
    [_scroll viewWithTag:204].frame = CGRectMake(x + halfW + 12, y, halfW, 48);
    y += 60;
    [_scroll viewWithTag:205].frame = CGRectMake(x, y, contentW, 44);
    y += 56;
    _status.frame = CGRectMake(x, y, contentW, 64);
    y += 76;
    _scroll.contentSize = CGSizeMake(W, MAX(y, H));
}

- (NSString *)shareText {
    NSString *title = [_track objectForKey:@"title"] ?: @"";
    NSString *artist = [_track objectForKey:@"artist"];
    NSString *link = [_track objectForKey:@"link"];
    NSMutableString *text = [NSMutableString stringWithFormat:@"《%@》", title];
    if (artist) [text appendFormat:@" — %@", artist];
    if (_mode == 1 && _lyricText && [_lyricText length] > 0) {
        [text appendFormat:@"\n%@", _lyricText];
    }
    if (link) [text appendFormat:@"\n%@", link];
    return text;
}

- (void)saveDefaults {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    [d setInteger:_mode forKey:@"CodaShare.mode"];
    [d setInteger:_colorIndex forKey:@"CodaShare.color"];
    [d setBool:_showQR forKey:@"CodaShare.showQR"];
    [d setInteger:_bgMode forKey:@"CodaShare.bgMode"];
    [d setInteger:_textStyle forKey:@"CodaShare.textStyle"];
    [d synchronize];
}

- (void)modeTapped:(UIButton *)button {
    _mode = button.tag - 100;
    [self saveDefaults];
    [self renderCard];
    // 切到歌词卡时按当前进度重新拉歌词
    if (_mode == 1) [self fetchLyricsForce:YES];
}

- (void)colorTapped:(UIButton *)button {
    _colorIndex = button.tag - 110;
    // 点色点即切回颜色背景（专辑背景模式下色点原本不生效，像坏了）
    _bgMode = 0;
    [self saveDefaults];
    [self renderCard];
}

- (void)qrTapped {
    _showQR = !_showQR;
    [self saveDefaults];
    [self renderCard];
}

- (void)toolTapped:(UIButton *)button {
    if (button.tag == 120) {
        // 图像：颜色背景 / 专辑图做背景 二选一
        _bgMode = _bgMode == 1 ? 0 : 1;
        [self saveDefaults];
        [self renderCard];
    } else if (button.tag == 121) {
        // 文本：经典 / 宽阔 / 狭窄 / 倾斜 循环
        _textStyle = (_textStyle + 1) % 4;
        [self saveDefaults];
        [self renderCard];
    } else {
        [self fetchLyricsForce:YES];
    }
}

- (void)textViewDidChange:(id)textView {
    _lyricText = _lyricEditor.text;
    if (_mode == 1) [self renderCard];
}

- (void)doneEditingTapped {
    [_lyricEditor resignFirstResponder];
}

- (NSString *)hexOfColor:(UIColor *)color {
    CGFloat r, g, b;
    CSColorComponents(color, &r, &g, &b);
    return [NSString stringWithFormat:@"#%02X%02X%02X",
            (int)(r * 255), (int)(g * 255), (int)(b * 255)];
}

// Instagram 快拍贴纸通道：透明圆角原样保留，背景渐变由快拍渲染，
// 效果与主流音乐应用分享到快拍一致（普通分享面板会被压成黑角）。
- (void)storyTapped {
    if (!_card) { _status.text = @"先播一首歌再分享。"; return; }
    NSURL *url = [NSURL URLWithString:
        @"instagram-stories://share?source_application=wow.caicai.coda"];
    // 不用 canOpenURL 预检：Coda 的 Info.plist 没声明 instagram-stories
    // scheme，预检必然失败（真机实测误报没装）。直接打开，失败再提示。
    NSData *png = UIImagePNGRepresentation(_card);
    if (!png) { _status.text = @"图片生成失败。"; return; }
    // 快拍背景跟随面板选的背景色：渐变用封面色->深封面色，
    // 单色上下同色，专辑背景用深封面色
    UIColor *topColor, *bottomColor;
    if (_bgMode == 1) {
        topColor = bottomColor = CSPaletteColor(_cover, 0);
    } else if (_colorIndex == 4) {
        topColor = CSPaletteColor(_cover, 1);
        bottomColor = CSPaletteColor(_cover, 0);
    } else {
        topColor = bottomColor = CSPaletteColor(_cover, _colorIndex);
    }
    NSDictionary *item = [NSDictionary dictionaryWithObjectsAndKeys:
        png, @"com.instagram.sharedSticker.stickerImage",
        [self hexOfColor:topColor],
            @"com.instagram.sharedSticker.backgroundTopColor",
        [self hexOfColor:bottomColor],
            @"com.instagram.sharedSticker.backgroundBottomColor",
        nil];
    [[UIPasteboard generalPasteboard]
        setItems:[NSArray arrayWithObject:item] options:nil];
    __weak CodaShareViewController *weakSelf = self;
    [[UIApplication sharedApplication] openURL:url options:nil
        completionHandler:^(BOOL success) {
            if (success) return;
            dispatch_async(dispatch_get_main_queue(), ^{
                CodaShareViewController *strongSelf = weakSelf;
                if (strongSelf) {
                    strongSelf->_status.text =
                        @"打开 Instagram 失败，可能没装或被系统拦截。";
                }
            });
        }];
}

- (void)shareTapped {
    if (!_card) { _status.text = @"先播一首歌再分享。"; return; }
    [_lyricEditor resignFirstResponder];
    NSMutableArray *items = [NSMutableArray array];
    UIImage *shareCard = CSRenderCard(_track, _cover, _mode, _colorIndex,
                                      _showQR, _lyricText, _bgMode, _textStyle, YES);
    NSData *png = UIImagePNGRepresentation(shareCard ?: _card);
    [items addObject:png ?: (id)_card];
    [items addObject:[self shareText]];
    UIActivityViewController *activity =
        [[UIActivityViewController alloc] initWithActivityItems:items
                                          applicationActivities:nil];
    if (activity.popoverPresentationController) {
        UIView *anchor = [_scroll viewWithTag:200];
        activity.popoverPresentationController.sourceView = anchor;
        activity.popoverPresentationController.sourceRect = anchor.bounds;
    }
    [self presentViewController:activity animated:YES completion:nil];
}

- (void)copyLinkTapped {
    NSString *link = [_track objectForKey:@"link"];
    if (!link) { _status.text = @"这首歌还没有可用的直链。"; return; }
    [UIPasteboard generalPasteboard].string = link;
    _status.text = [NSString stringWithFormat:@"直链已复制：%@", link];
}

- (void)copyTextTapped {
    if (!_track) { _status.text = @"先播一首歌再分享。"; return; }
    [UIPasteboard generalPasteboard].string = [self shareText];
    _status.text = @"文案已复制（歌名 — 歌手 + 直链）。";
}

- (void)saveTapped {
    if (!_card) { _status.text = @"先播一首歌再保存。"; return; }
    NSData *png = UIImagePNGRepresentation(_card);
    if (!png) { _status.text = @"图片生成失败。"; return; }
    __weak CodaShareViewController *weakSelf = self;
    [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
        PHAssetCreationRequest *request = [PHAssetCreationRequest creationRequestForAsset];
        [request addResourceWithType:1 data:png options:nil]; // PHAssetResourceTypePhoto
    } completionHandler:^(BOOL success, id error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            CodaShareViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf->_status.text = success
                ? @"已保存到照片（圆角透明）。"
                : @"保存失败，请检查照片权限。";
        });
    }];
}

- (void)image:(UIImage *)image didFinishSavingWithError:(id)error contextInfo:(void *)contextInfo {
    _status.text = error ? @"保存失败，可能是照片权限没开（设置 › Coda › 照片）。"
                         : @"分享图已保存到照片。";
}

- (void)closeTapped {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)hideTapped {
    gShareButtonHiddenForSession = YES;
    UIWindow *window = CSKeyWindow();
    UIView *button = window ? [window viewWithTag:CodaShareButtonTag] : nil;
    if (button) button.hidden = YES;
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end


#pragma mark - 悬浮按钮

@interface CodaShareController : NSObject {
    UIButton *_button;
    double _lastDragEnd;
    BOOL _dragged;
    BOOL _dockedHidden;
    NSInteger _hideToken;
}
- (void)installButton;
@end

static CodaShareController *gShareController;

static UIWindow *CSKeyWindow(void) {
    UIApplication *app = [UIApplication sharedApplication];
    NSArray *scenes = [[app connectedScenes] allObjects];
    for (NSUInteger i = 0; i < [scenes count]; i++) {
        id scene = [scenes objectAtIndex:i];
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        NSArray *windows = [(UIWindowScene *)scene windows];
        for (NSUInteger j = 0; j < [windows count]; j++) {
            UIWindow *window = [windows objectAtIndex:j];
            if ([window isKeyWindow]) return window;
        }
    }
    for (NSUInteger i = 0; i < [scenes count]; i++) {
        id scene = [scenes objectAtIndex:i];
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        UIWindow *window = [[(UIWindowScene *)scene windows] firstObject];
        if (window) return window;
    }
    return nil;
}

@implementation CodaShareController

- (void)installButton {
    if (gShareButtonHiddenForSession) return;
    UIWindow *window = CSKeyWindow();
    if (!window) return;
    if (!_button) {
        _button = [UIButton buttonWithType:UIButtonTypeCustom];
        _button.tag = CodaShareButtonTag;
        [_button setTitle:@"分享" forState:UIControlStateNormal];
        [_button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        _button.titleLabel.font = [UIFont boldSystemFontOfSize:14];
        _button.backgroundColor = CSColor(21, 82, 23, 0.33);
        _button.layer.cornerRadius = 26;
        _button.layer.masksToBounds = YES;
        _button.layer.borderWidth = 1;
        _button.layer.borderColor = CSColor(255, 255, 255, 0.35).CGColor;
        [_button addTarget:self action:@selector(buttonTapped)
            forControlEvents:UIControlEventTouchUpInside];
        UIPanGestureRecognizer *pan =
            [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(buttonPanned:)];
        pan.cancelsTouchesInView = NO;
        [_button addGestureRecognizer:pan];
    }
    CGFloat W = window.bounds.size.width;
    CGFloat H = window.bounds.size.height;
    if (_button.superview != window) {
        [_button removeFromSuperview];
        NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
        // 默认停在 EQ 按钮上方一截，两个插件同时装也不重叠。
        float rx = [d objectForKey:@"CodaShare.buttonX"] ? [d floatForKey:@"CodaShare.buttonX"] : 0.88f;
        float ry = [d objectForKey:@"CodaShare.buttonY"] ? [d floatForKey:@"CodaShare.buttonY"] : 0.62f;
        _button.frame = CGRectMake(0, 0, 52, 52);
        _button.center = CGPointMake(CSClamp(rx, 0.06f, 0.94f) * W,
                                     CSClamp(ry, 0.06f, 0.94f) * H);
        [window addSubview:_button];
    }
    _button.hidden = NO;
    [window bringSubviewToFront:_button];
    [self dockToEdgeAnimated:NO];
    [self scheduleAutoHide];
}

// 吸附到最近的屏幕边（左右），只留一条边在屏内
- (void)dockToEdgeAnimated:(BOOL)animated {
    UIWindow *window = CSKeyWindow();
    if (!window || !_button) return;
    CGFloat W = window.bounds.size.width;
    CGFloat H = window.bounds.size.height;
    BOOL left = _button.center.x < W / 2;
    CGFloat x = left ? 26 : W - 26;
    CGFloat y = CSClamp(_button.center.y, 80, H - 80);
    [_button setTitle:@"分享" forState:UIControlStateNormal];
    _button.layer.cornerRadius = 26;
    _button.backgroundColor = CSColor(21, 82, 23, 0.33);
    _button.layer.borderColor = CSColor(255, 255, 255, 0.35).CGColor;
    void (^move)(void) = ^{
        _button.frame = CGRectMake(x - 26, y - 26, 52, 52);
        _button.alpha = 1.0;
    };
    if (animated) [UIView animateWithDuration:0.28 animations:move];
    else move();
    _dockedHidden = NO;
}

- (void)hideToEdge {
    UIWindow *window = CSKeyWindow();
    if (!window || !_button || _dockedHidden) return;
    CGFloat W = window.bounds.size.width;
    BOOL left = _button.center.x < W / 2;
    CGFloat cy = _button.center.y;
    [_button setTitle:@"" forState:UIControlStateNormal];
    _button.layer.cornerRadius = 6;
    [UIView animateWithDuration:0.32 animations:^{
        // 吸附形态：一条液态玻璃竖条贴在屏幕边，不带圆弧
        _button.frame = CGRectMake(left ? 0 : W - 12, cy - 36, 12, 72);
        _button.backgroundColor = CSColor(255, 255, 255, 0.28);
        _button.layer.borderWidth = 0;
        _button.alpha = 1.0;
    }];
    _dockedHidden = YES;
}

- (void)scheduleAutoHide {
    NSInteger token = ++_hideToken;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (token == _hideToken) [self hideToEdge];
    });
}

- (void)revealButton {
    _hideToken++;
    [self dockToEdgeAnimated:YES];
    [self scheduleAutoHide];
}

- (void)buttonPanned:(UIPanGestureRecognizer *)pan {
    UIWindow *window = CSKeyWindow();
    if (!window || !_button) return;
    CGPoint translation = [pan translationInView:window];
    if (pan.state == UIGestureRecognizerStateBegan) {
        _dragged = NO;
        _hideToken++;
        if (_dockedHidden) [self dockToEdgeAnimated:YES];
        _dockedHidden = NO;
        _button.alpha = 1.0;
    }
    if (fabs(translation.x) + fabs(translation.y) > 6) _dragged = YES;
    CGPoint center = _button.center;
    center.x = CSClamp(center.x + translation.x, 30, window.bounds.size.width - 30);
    center.y = CSClamp(center.y + translation.y, 60, window.bounds.size.height - 40);
    _button.center = center;
    [pan setTranslation:CGPointMake(0, 0) inView:window];
    if (pan.state == UIGestureRecognizerStateEnded ||
        pan.state == UIGestureRecognizerStateCancelled) {
        _lastDragEnd = CACurrentMediaTime();
        NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
        [d setFloat:_button.center.x / window.bounds.size.width forKey:@"CodaShare.buttonX"];
        [d setFloat:_button.center.y / window.bounds.size.height forKey:@"CodaShare.buttonY"];
        [d synchronize];
        [self dockToEdgeAnimated:YES];
        [self scheduleAutoHide];
    }
}

- (void)buttonTapped {
    if (_dragged && CACurrentMediaTime() - _lastDragEnd < 0.35) return;
    if (_dockedHidden) { [self revealButton]; return; }
    _hideToken++;
    UIWindow *window = CSKeyWindow();
    UIViewController *top = window ? window.rootViewController : nil;
    while (top && top.presentedViewController) top = top.presentedViewController;
    if (!top || [top isKindOfClass:[CodaShareViewController class]]) return;
    CodaShareViewController *panel = [[CodaShareViewController alloc] init];
    panel.modalPresentationStyle = UIModalPresentationPageSheet;
    [top presentViewController:panel animated:YES completion:nil];
}

- (void)keepButtonFront {
    if (gShareButtonHiddenForSession) return;
    UIWindow *window = CSKeyWindow();
    if (!window) return;
    if (!_button || _button.superview != window) {
        [self installButton];
        return;
    }
    if (!_button.hidden) [window bringSubviewToFront:_button];
}

- (void)appBecameActive:(NSNotification *)note {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ [self installButton]; });
}

@end

#pragma mark - 入口

__attribute__((constructor))
static void CodaShareInitialize(void) {
    @autoreleasepool {
        NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier] ?: @"";
        NSString *bundlePath = [[NSBundle mainBundle] bundlePath] ?: @"";
        BOOL isCoda = [bundleID isEqualToString:@"wow.caicai.coda"] ||
                      [bundleID isEqualToString:@"wow.caicai.coda.dev"] ||
                      [bundlePath containsString:@"CodaIOS.app"];
        if (!isCoda) {
            NSLog(@"[CodaShare] 非 Coda 进程 (%@ %@)，不启用", bundleID, bundlePath);
            return;
        }
        gShareController = [[CodaShareController alloc] init];
        [NSTimer scheduledTimerWithTimeInterval:1.5 target:gShareController
                                       selector:@selector(keepButtonFront)
                                       userInfo:nil repeats:YES];
        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        [center addObserver:gShareController selector:@selector(appBecameActive:)
                       name:UIApplicationDidBecomeActiveNotification object:nil];
        [center addObserver:gShareController selector:@selector(appBecameActive:)
                       name:UIApplicationDidFinishLaunchingNotification object:nil];
        double delays[] = {1.0, 3.0, 6.0};
        for (int i = 0; i < 3; i++) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delays[i] * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ [gShareController installButton]; });
        }
        NSLog(@"[CodaShare] 已加载 %@", CodaShareVersionMark);
    }
}
