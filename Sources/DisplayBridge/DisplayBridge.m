#import "DisplayBridge.h"
#import <dlfcn.h>
#import <math.h>

// Optional system interfaces. Resolving them at runtime keeps the native
// resolution picker and software dimmer usable when an interface is absent.
typedef int32_t (*ReadBrightness)(CGDirectDisplayID, float *);
typedef int32_t (*WriteBrightness)(CGDirectDisplayID, float);
typedef bool (*CanChangeBrightness)(CGDirectDisplayID);
static ReadBrightness readBrightness;
static WriteBrightness writeBrightness;
static CanChangeBrightness canChangeBrightness;

static void loadBacklight(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *lib = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY);
        if (!lib) return;
        readBrightness = dlsym(lib, "DisplayServicesGetBrightness");
        writeBrightness = dlsym(lib, "DisplayServicesSetBrightness");
        canChangeBrightness = dlsym(lib, "DisplayServicesCanChangeBrightness");
    });
}

BOOL PDReadBacklight(CGDirectDisplayID display, float *value) {
    loadBacklight();
    if (!readBrightness || !writeBrightness || (canChangeBrightness && !canChangeBrightness(display))) return NO;
    return readBrightness(display, value) == 0 && isfinite(*value) && *value >= 0 && *value <= 1;
}

BOOL PDWriteBacklight(CGDirectDisplayID display, float value) {
    loadBacklight();
    return writeBrightness && isfinite(value) && value >= 0 && value <= 1 &&
        (!canChangeBrightness || canChangeBrightness(display)) && writeBrightness(display, value) == 0;
}

@protocol PDSystemVirtualDisplay
- (instancetype)initWithDescriptor:(id)descriptor;
- (BOOL)applySettings:(id)settings;
- (CGDirectDisplayID)displayID;
@end
@protocol PDSystemVirtualMode
- (instancetype)initWithWidth:(NSUInteger)width height:(NSUInteger)height refreshRate:(double)rate;
@end

@implementation PDVirtualScreen {
    NSObject<PDSystemVirtualDisplay> *_screen;
}
+ (instancetype)screenWithWidth:(NSUInteger)width height:(NSUInteger)height rate:(double)rate serial:(uint32_t)serial {
    Class descriptorClass = NSClassFromString(@"CGVirtualDisplayDescriptor");
    Class screenClass = NSClassFromString(@"CGVirtualDisplay");
    Class settingsClass = NSClassFromString(@"CGVirtualDisplaySettings");
    Class modeClass = NSClassFromString(@"CGVirtualDisplayMode");
    if (!descriptorClass || !settingsClass || ![screenClass instancesRespondToSelector:@selector(initWithDescriptor:)] ||
        ![screenClass instancesRespondToSelector:@selector(applySettings:)] ||
        ![screenClass instancesRespondToSelector:@selector(displayID)] ||
        ![modeClass instancesRespondToSelector:@selector(initWithWidth:height:refreshRate:)] ||
        !width || !height || width > 4096 || height > 4096 || !isfinite(rate) || rate <= 0) return nil;

    @try {
        NSObject *desc = [descriptorClass new];
        [desc setValue:@"PixelDial HiDPI" forKey:@"name"];
        [desc setValue:@(0x5044) forKey:@"vendorID"];
        [desc setValue:@(0x4844) forKey:@"productID"];
        [desc setValue:@(serial ?: 1) forKey:@"serialNum"];
        [desc setValue:@(2 * width) forKey:@"maxPixelsWide"];
        [desc setValue:@(2 * height) forKey:@"maxPixelsHigh"];
        CGSize size = CGSizeMake(width * 25.4 / 110., height * 25.4 / 110.);
        [desc setValue:[NSValue valueWithSize:size] forKey:@"sizeInMillimeters"];
        NSObject<PDSystemVirtualDisplay> *system = [(NSObject<PDSystemVirtualDisplay> *)[screenClass alloc] initWithDescriptor:desc];
        if (!system) return nil;
        id native = [(id<PDSystemVirtualMode>)[modeClass alloc] initWithWidth:width * 2 height:height * 2 refreshRate:rate];
        id retina = [(id<PDSystemVirtualMode>)[modeClass alloc] initWithWidth:width height:height refreshRate:rate];
        if (!native || !retina) return nil;
        NSObject *settings = [settingsClass new];
        [settings setValue:@YES forKey:@"hiDPI"];
        [settings setValue:@[native, retina] forKey:@"modes"];
        if (![system applySettings:settings] || !system.displayID) return nil;
        PDVirtualScreen *handle = [self new];
        handle->_screen = system;
        return handle;
    } @catch (NSException *exception) {
        return nil;
    }
}
- (CGDirectDisplayID)displayID { return _screen.displayID; }
@end
