#import "DisplayBridge.h"
#import <ColorSync/ColorSync.h>

NSDictionary<NSString *, NSURL *> *PDProfileURLs(CGDirectDisplayID display) {
    CFUUIDRef uuid = CGDisplayCreateUUIDFromDisplayID(display);
    if (!uuid) return nil;
    NSDictionary *info = CFBridgingRelease(ColorSyncDeviceCopyDeviceInfo(kColorSyncDisplayDeviceClass, uuid));
    CFRelease(uuid);
    NSDictionary *factory = info[(__bridge NSString *)kColorSyncFactoryProfiles];
    NSString *key = factory[(__bridge NSString *)kColorSyncDeviceDefaultProfileID];
    if (!key) return nil;
    NSURL *original = factory[key][(__bridge NSString *)kColorSyncDeviceProfileURL];
    NSURL *custom = info[(__bridge NSString *)kColorSyncCustomProfiles][key];
    if (![original isKindOfClass:NSURL.class]) return nil;
    if ([custom isKindOfClass:NSURL.class]) return @{@"active":custom, @"custom":custom, @"factory":original};
    return @{@"active":original, @"factory":original};
}

BOOL PDSetProfileURL(CGDirectDisplayID display, NSURL *url) {
    CFUUIDRef uuid = CGDisplayCreateUUIDFromDisplayID(display);
    if (!uuid) return NO;
    NSDictionary *selection = @{(__bridge NSString *)kColorSyncDeviceDefaultProfileID:url ?: (id)NSNull.null};
    BOOL ok=ColorSyncDeviceSetCustomProfiles(kColorSyncDisplayDeviceClass,uuid,(__bridge CFDictionaryRef)selection);
    CFRelease(uuid);
    return ok;
}
