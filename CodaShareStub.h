// Minimal declarations used ONLY when building without an Apple SDK
// (Linux cross-compile with -undefined dynamic_lookup). On macOS with
// Xcode, CodaShare.m imports the real headers and this file is not used.
// Every declaration mirrors the public SDK ABI; property getters use
// their real names (isHidden / isOn style traps from CodaEQ apply here).
#pragma once
typedef unsigned long size_t;
typedef unsigned long uintptr_t;
typedef long long int64_t;
typedef unsigned int uint32_t;

typedef signed char BOOL;
#define YES ((BOOL)1)
#define NO ((BOOL)0)
#ifndef nil
#define nil ((id)0)
#endif
#ifndef NULL
#define NULL ((void *)0)
#endif
#define CGRectZero CGRectMake(0, 0, 0, 0)
typedef long NSInteger;
typedef unsigned long NSUInteger;
typedef double NSTimeInterval;
typedef double CGFloat;
typedef struct objc_class *Class;
typedef struct objc_selector *SEL;
typedef id (*IMP)(id, SEL, ...);

typedef struct { CGFloat x, y; } CGPoint;
typedef struct { CGFloat width, height; } CGSize;
typedef struct { CGPoint origin; CGSize size; } CGRect;
typedef struct { CGFloat a, b, c, d, tx, ty; } CGAffineTransform;
static inline CGRect CGRectMake(CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
    CGRect r; r.origin.x = x; r.origin.y = y; r.size.width = w; r.size.height = h; return r;
}
static inline CGPoint CGPointMake(CGFloat x, CGFloat y) { CGPoint p; p.x = x; p.y = y; return p; }
static inline CGSize CGSizeMake(CGFloat w, CGFloat h) { CGSize s; s.width = w; s.height = h; return s; }
static inline CGAffineTransform CGAffineTransformMakeScale(CGFloat sx, CGFloat sy) {
    CGAffineTransform t; t.a = sx; t.b = 0; t.c = 0; t.d = sy; t.tx = 0; t.ty = 0; return t;
}

typedef struct CGColor *CGColorRef;
typedef struct CGContext *CGContextRef;
typedef struct CGImage *CGImageRef;
typedef struct CGColorSpace *CGColorSpaceRef;
void CGContextSaveGState(CGContextRef c);
void CGContextTranslateCTM(CGContextRef c, CGFloat tx, CGFloat ty);
void CGContextScaleCTM(CGContextRef c, CGFloat sx, CGFloat sy);
void CGContextRestoreGState(CGContextRef c);
void CGContextSetShadowWithColor(CGContextRef c, CGSize offset, CGFloat blur, CGColorRef color);
void CGContextSetInterpolationQuality(CGContextRef c, int quality);
CGColorSpaceRef CGColorSpaceCreateDeviceRGB(void);
CGContextRef CGBitmapContextCreate(void *data, size_t width, size_t height,
    size_t bitsPerComponent, size_t bytesPerRow, CGColorSpaceRef space, uint32_t bitmapInfo);
void CGContextDrawImage(CGContextRef c, CGRect rect, CGImageRef image);
void CGContextRelease(CGContextRef c);
void CGColorSpaceRelease(CGColorSpaceRef s);
void CGImageRelease(CGImageRef image);

// libdispatch: dispatch_get_main_queue() is a macro for &_dispatch_main_q.
typedef struct dispatch_queue_s *dispatch_queue_t;
typedef int64_t dispatch_time_t;
#define DISPATCH_TIME_NOW 0
#define NSEC_PER_SEC 1000000000ULL
extern struct dispatch_queue_s _dispatch_main_q;
#define dispatch_get_main_queue() ((dispatch_queue_t)&_dispatch_main_q)
dispatch_time_t dispatch_time(dispatch_time_t when, int64_t delta);
void dispatch_async(dispatch_queue_t queue, void (^block)(void));
void dispatch_after(dispatch_time_t when, dispatch_queue_t queue, void (^block)(void));

Class objc_getClass(const char *name);

@class NSString, NSMutableString, NSArray, NSMutableArray, NSDictionary, NSMutableDictionary;
@class NSNumber, NSSet, NSNotification, NSNotificationCenter, NSUserDefaults;
@class NSData, NSURL, NSURLSession, NSURLSessionDataTask, NSFileManager;
@class UIColor, UIFont, UIView, UIWindow, UIViewController, UILabel;
@class UIButton, UIScrollView, UIImage, UIImageView, UIPasteboard;
@class UIGestureRecognizer, UIPanGestureRecognizer, CALayer, UIApplication;
@class UIScene, UIWindowScene, UIBezierPath, NSMutableParagraphStyle;
@class UIActivityViewController, UIPopoverPresentationController;
@class CIFilter, CIImage, CIContext;

__attribute__((objc_root_class))
@interface NSObject { Class isa; }
+ (id)alloc;
+ (Class)class;
- (id)init;
- (Class)class;
- (BOOL)isKindOfClass:(Class)aClass;
- (BOOL)respondsToSelector:(SEL)aSelector;
- (id)copy;
- (void)setValue:(id)value forKey:(NSString *)key;
- (id)valueForKey:(NSString *)key;
@end

@class NSCharacterSet;
typedef unsigned short unichar;
typedef struct { NSUInteger location; NSUInteger length; } NSRange;
#define NSMakeRange(loc, len) ((NSRange){(loc), (len)})
#define NSNotFound ((NSUInteger)9223372036854775807L)

@interface NSCharacterSet : NSObject
+ (NSCharacterSet *)URLQueryAllowedCharacterSet;
@end

@interface NSString : NSObject
- (NSString *)lowercaseString;
- (double)doubleValue;
- (NSArray *)componentsSeparatedByString:(NSString *)separator;
- (NSRange)rangeOfString:(NSString *)string;
- (NSString *)substringWithRange:(NSRange)range;
- (BOOL)hasPrefix:(NSString *)prefix;
- (NSString *)substringFromIndex:(NSUInteger)index;
- (NSString *)substringToIndex:(NSUInteger)index;
- (unichar)characterAtIndex:(NSUInteger)index;
- (NSString *)stringByAddingPercentEncodingWithAllowedCharacters:(NSCharacterSet *)set;
- (NSString *)stringByReplacingOccurrencesOfString:(NSString *)target withString:(NSString *)replacement;
- (id)initWithData:(NSData *)data encoding:(NSUInteger)encoding;
+ (id)stringWithFormat:(NSString *)format, ...;
- (NSUInteger)length;
- (BOOL)isEqualToString:(NSString *)aString;
- (BOOL)containsString:(NSString *)aString;
- (NSString *)stringByAppendingPathComponent:(NSString *)str;
- (NSString *)stringByAppendingString:(NSString *)aString;
- (NSData *)dataUsingEncoding:(NSUInteger)encoding;
- (void)drawInRect:(CGRect)rect withAttributes:(NSDictionary *)attrs;
@end
enum { NSUTF8StringEncoding = 4 };

@interface NSNumber : NSObject
+ (id)numberWithDouble:(double)value;
+ (id)numberWithInteger:(NSInteger)value;
- (double)doubleValue;
- (NSArray *)componentsSeparatedByString:(NSString *)separator;
- (NSRange)rangeOfString:(NSString *)string;
- (NSString *)substringWithRange:(NSRange)range;
- (NSInteger)integerValue;
@end

@interface NSMutableString : NSString
- (void)appendFormat:(NSString *)format, ...;
@end

@interface NSArray : NSObject
+ (id)arrayWithObjects:(id)firstObj, ...;
+ (NSArray *)arrayWithObject:(id)object;
- (NSUInteger)count;
- (id)objectAtIndex:(NSUInteger)index;
- (id)firstObject;
- (NSString *)componentsJoinedByString:(NSString *)separator;
@end
@interface NSMutableArray : NSArray
+ (id)array;
- (void)addObject:(id)anObject;
@end

@interface NSDictionary : NSObject
+ (NSDictionary *)dictionaryWithObjectsAndKeys:(id)firstObject, ...;
- (id)objectForKey:(id)aKey;
@end
@interface NSMutableDictionary : NSDictionary
+ (id)dictionary;
- (void)setObject:(id)anObject forKey:(id)aKey;
@end

@interface NSSet : NSObject
- (NSArray *)allObjects;
@end

@interface NSData : NSObject
- (id)initWithBase64EncodedString:(NSString *)string options:(NSUInteger)options;
+ (id)dataWithContentsOfFile:(NSString *)path;
@end

@interface NSURL : NSObject
+ (id)URLWithString:(NSString *)URLString;
- (NSString *)absoluteString;
@end

@interface NSURLSessionDataTask : NSObject
- (void)resume;
@end
@interface NSURLSession : NSObject
+ (id)sharedSession;
- (NSURLSessionDataTask *)dataTaskWithURL:(NSURL *)url
    completionHandler:(void (^)(NSData *data, id response, id error))completionHandler;
@end

@interface NSJSONSerialization : NSObject
+ (id)JSONObjectWithData:(NSData *)data options:(NSUInteger)opt error:(id *)error;
@end

NSString *NSHomeDirectory(void);
NSArray *NSSearchPathForDirectoriesInDomains(NSUInteger directory, NSUInteger domainMask, BOOL expandTilde);

@interface NSNotification : NSObject
@end
@interface NSNotificationCenter : NSObject
+ (id)defaultCenter;
- (void)addObserver:(id)observer selector:(SEL)aSelector name:(NSString *)aName object:(id)anObject;
@end
extern NSString *const UIApplicationDidFinishLaunchingNotification;
extern NSString *const UIApplicationDidBecomeActiveNotification;

@interface NSUserDefaults : NSObject
+ (id)standardUserDefaults;
- (id)objectForKey:(NSString *)defaultName;
- (float)floatForKey:(NSString *)defaultName;
- (NSInteger)integerForKey:(NSString *)defaultName;
- (BOOL)boolForKey:(NSString *)defaultName;
- (void)setBool:(BOOL)value forKey:(NSString *)defaultName;
- (void)setFloat:(float)value forKey:(NSString *)defaultName;
- (void)setInteger:(NSInteger)value forKey:(NSString *)defaultName;
- (BOOL)synchronize;
@end

void NSLog(NSString *format, ...);
double CACurrentMediaTime(void);

@interface NSBundle : NSObject
+ (id)mainBundle;
- (NSString *)bundleIdentifier;
- (NSString *)bundlePath;
@end

extern NSString *const NSFontAttributeName;
extern NSString *const NSForegroundColorAttributeName;
extern NSString *const NSParagraphStyleAttributeName;
extern NSString *const NSKernAttributeName;

@interface NSMutableParagraphStyle : NSObject
@property NSInteger alignment;
@property NSInteger lineBreakMode;
@property CGFloat lineSpacing;
@end
enum { NSTextAlignmentLeft = 0, NSTextAlignmentCenter = 1, NSTextAlignmentRight = 2 };
enum { NSLineBreakByWordWrapping = 0, NSLineBreakByTruncatingTail = 4 };

// QuartzCore
@interface CALayer : NSObject
@property CGFloat cornerRadius;
@property CGFloat borderWidth;
@property CGColorRef borderColor;
@property BOOL masksToBounds;
@property CGFloat shadowOpacity;
@property CGFloat shadowRadius;
@property CGSize shadowOffset;
@property CGColorRef shadowColor;
@end

// UIKit
typedef NSUInteger UIControlState;
typedef NSUInteger UIControlEvents;
enum { UIControlStateNormal = 0 };
enum { UIControlEventTouchUpInside = 1 << 6 };
typedef NSInteger UIButtonType;
enum { UIButtonTypeCustom = 0, UIButtonTypeSystem = 1 };
typedef NSInteger UIGestureRecognizerState;
enum { UIGestureRecognizerStatePossible = 0, UIGestureRecognizerStateBegan = 1,
       UIGestureRecognizerStateChanged = 2, UIGestureRecognizerStateEnded = 3,
       UIGestureRecognizerStateCancelled = 4 };
typedef NSInteger UIModalPresentationStyle;
enum { UIModalPresentationFullScreen = 0, UIModalPresentationPageSheet = 1 };

@interface UIColor : NSObject
- (BOOL)getRed:(CGFloat *)red green:(CGFloat *)green blue:(CGFloat *)blue alpha:(CGFloat *)alpha;
+ (id)whiteColor;
+ (id)blackColor;
+ (id)clearColor;
+ (id)systemBackgroundColor;
+ (id)labelColor;
+ (id)secondaryLabelColor;
+ (id)colorWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
+ (id)colorWithWhite:(CGFloat)white alpha:(CGFloat)alpha;
- (void)setFill;
- (void)setStroke;
@property (readonly) CGColorRef CGColor;
@end

@interface UIFont : NSObject
+ (UIFont *)fontWithName:(NSString *)name size:(CGFloat)size;
+ (id)systemFontOfSize:(CGFloat)fontSize;
+ (id)boldSystemFontOfSize:(CGFloat)fontSize;
@end

@interface UIImage : NSObject
+ (id)imageWithData:(NSData *)data;
+ (id)imageWithCGImage:(CGImageRef)cgImage;
@property (readonly) CGSize size;
@property (readonly) CGImageRef CGImage;
- (void)drawInRect:(CGRect)rect;
@end

void UIGraphicsBeginImageContextWithOptions(CGSize size, BOOL opaque, CGFloat scale);
UIImage *UIGraphicsGetImageFromCurrentImageContext(void);
void UIGraphicsEndImageContext(void);
CGContextRef UIGraphicsGetCurrentContext(void);
void UIRectFill(CGRect rect);
void UIImageWriteToSavedPhotosAlbum(UIImage *image, id completionTarget, SEL completionSelector, void *contextInfo);

@interface UIBezierPath : NSObject
+ (id)bezierPathWithRoundedRect:(CGRect)rect cornerRadius:(CGFloat)cornerRadius;
+ (id)bezierPathWithOvalInRect:(CGRect)rect;
+ (id)bezierPathWithRect:(CGRect)rect;
- (void)addClip;
- (void)fill;
- (void)stroke;
@property CGFloat lineWidth;
@end

@interface UIGestureRecognizer : NSObject
- (id)initWithTarget:(id)target action:(SEL)action;
@property (readonly) UIGestureRecognizerState state;
@property BOOL cancelsTouchesInView;
@end
@interface UIPanGestureRecognizer : UIGestureRecognizer
- (CGPoint)translationInView:(UIView *)view;
- (void)setTranslation:(CGPoint)translation inView:(UIView *)view;
@end

@interface UIView : NSObject
- (BOOL)resignFirstResponder;
- (BOOL)becomeFirstResponder;
- (void)setNeedsLayout;
- (id)initWithFrame:(CGRect)frame;
@property CGRect frame;
@property (readonly) CGRect bounds;
@property CGPoint center;
@property NSInteger tag;
@property (getter=isHidden) BOOL hidden;
@property CGFloat alpha;
+ (void)animateWithDuration:(double)duration animations:(void (^)(void))animations;
@property (retain) UIColor *backgroundColor;
@property (readonly) CALayer *layer;
@property (readonly) UIView *superview;
@property BOOL clipsToBounds;
- (void)addSubview:(UIView *)view;
- (void)removeFromSuperview;
- (void)addGestureRecognizer:(UIGestureRecognizer *)gestureRecognizer;
- (void)bringSubviewToFront:(UIView *)view;
- (UIView *)viewWithTag:(NSInteger)tag;
@end

@interface UILabel : UIView
@property (retain) NSString *text;
@property (retain) UIFont *font;
@property (retain) UIColor *textColor;
@property NSInteger textAlignment;
@property NSInteger numberOfLines;
@end

@interface UIImageView : UIView
@property (retain) UIImage *image;
@property NSInteger contentMode;
@end
enum { UIViewContentModeScaleToFill = 0, UIViewContentModeScaleAspectFit = 1,
       UIViewContentModeScaleAspectFill = 2 };

@interface UIControl : UIView
- (void)addTarget:(id)target action:(SEL)action forControlEvents:(UIControlEvents)controlEvents;
@end

@interface UIButton : UIControl
+ (id)buttonWithType:(UIButtonType)buttonType;
- (void)setTitle:(NSString *)title forState:(UIControlState)state;
- (void)setTitleColor:(UIColor *)color forState:(UIControlState)state;
@property (readonly) UILabel *titleLabel;
@end

@interface UITextView : UIView
@property (nonatomic, copy) NSString *text;
@property (nonatomic, strong) UIFont *font;
@property (nonatomic, strong) UIColor *textColor;
@property (nonatomic, assign) id delegate;
@end

@interface UIScrollView : UIView
@property CGSize contentSize;
@property BOOL alwaysBounceVertical;
@end

@interface UIPasteboard : NSObject
+ (UIPasteboard *)generalPasteboard;
@property (retain) NSString *string;
- (void)setItems:(NSArray *)items options:(NSDictionary *)options;
@end

@interface UIPopoverPresentationController : NSObject
@property (retain) UIView *sourceView;
@property CGRect sourceRect;
@end

@interface UIViewController : NSObject
@property (retain) UIView *view;
@property (readonly) UIViewController *presentedViewController;
@property UIModalPresentationStyle modalPresentationStyle;
@property (readonly) UIPopoverPresentationController *popoverPresentationController;
- (void)viewDidLoad;
- (void)viewDidLayoutSubviews;
- (void)presentViewController:(UIViewController *)viewControllerToPresent animated:(BOOL)flag completion:(void (^)(void))completion;
- (void)dismissViewControllerAnimated:(BOOL)flag completion:(void (^)(void))completion;
@end

@interface UIActivityViewController : UIViewController
- (id)initWithActivityItems:(NSArray *)activityItems applicationActivities:(NSArray *)applicationActivities;
@end

@interface UIWindow : UIView
@property (readonly) BOOL isKeyWindow;
@property (retain) UIViewController *rootViewController;
@end

@interface UIScene : NSObject
@end
@interface UIWindowScene : UIScene
@property (readonly) NSArray *windows;
@end

@interface UIApplication : NSObject
+ (id)sharedApplication;
- (BOOL)canOpenURL:(NSURL *)url;
- (void)openURL:(NSURL *)url options:(NSDictionary *)options
    completionHandler:(void (^)(BOOL success))completion;
@property (readonly) NSSet *connectedScenes;
@end

// MediaPlayer
extern NSString *const MPMediaItemPropertyTitle;
extern NSString *const MPMediaItemPropertyArtist;
extern NSString *const MPMediaItemPropertyAlbumTitle;
extern NSString *const MPMediaItemPropertyArtwork;
extern NSString *const MPMediaItemPropertyPlaybackDuration;
extern NSString *const MPNowPlayingInfoPropertyElapsedPlaybackTime;

@interface MPMediaItemArtwork : NSObject
- (UIImage *)imageWithSize:(CGSize)size;
@end
@interface MPNowPlayingInfoCenter : NSObject
+ (id)defaultCenter;
@property (readonly) NSDictionary *nowPlayingInfo;
@end

// CoreImage
@interface CIImage : NSObject
+ (CIImage *)imageWithCGImage:(CGImageRef)image;
- (CIImage *)imageByApplyingTransform:(CGAffineTransform)transform;
@property (readonly) CGRect extent;
@end
@interface CIFilter : NSObject
+ (CIFilter *)filterWithName:(NSString *)name;
@property (readonly) CIImage *outputImage;
@end
@interface CIContext : NSObject
+ (CIContext *)context;
- (CGImageRef)createCGImage:(CIImage *)image fromRect:(CGRect)fromRect;
@end

#ifndef MIN
#define MIN(a,b) ((a) < (b) ? (a) : (b))
#endif
#ifndef MAX
#define MAX(a,b) ((a) > (b) ? (a) : (b))
#endif

// Photos（保存带透明圆角的 PNG，UIImageWriteToSavedPhotosAlbum 会压成白底）
@interface PHAssetCreationRequest : NSObject
+ (PHAssetCreationRequest *)creationRequestForAsset;
- (void)addResourceWithType:(NSInteger)type data:(NSData *)data options:(id)options;
@end
@interface PHPhotoLibrary : NSObject
+ (PHPhotoLibrary *)sharedPhotoLibrary;
- (void)performChanges:(void (^)(void))changeBlock
     completionHandler:(void (^)(BOOL success, id error))completionHandler;
@end
NSData *UIImagePNGRepresentation(UIImage *image);

@interface NSTimer : NSObject
+ (NSTimer *)scheduledTimerWithTimeInterval:(double)interval target:(id)target
                                   selector:(SEL)selector userInfo:(id)userInfo repeats:(BOOL)repeats;
@end
