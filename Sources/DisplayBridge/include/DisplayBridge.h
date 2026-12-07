#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN
@interface PDVirtualScreen : NSObject
@property(nonatomic, readonly) CGDirectDisplayID displayID;
+ (nullable instancetype)screenWithWidth:(NSUInteger)width height:(NSUInteger)height
                                    rate:(double)rate serial:(uint32_t)serial NS_SWIFT_NAME(make(width:height:rate:serial:));
@end

BOOL PDReadBacklight(CGDirectDisplayID display, float *value);
BOOL PDWriteBacklight(CGDirectDisplayID display, float value);
NS_ASSUME_NONNULL_END

NSDictionary<NSString *, NSURL *> * _Nullable PDProfileURLs(CGDirectDisplayID display);
BOOL PDSetProfileURL(CGDirectDisplayID display, NSURL * _Nullable url);
