// ABOUTME: ObjC implementation of CGVirtualDisplay wrappers using the ObjC runtime.
// ABOUTME: CGVirtualDisplay is a private ObjC API in CoreGraphics with no public headers.

#import "include/CVirtualDisplay.h"
#import <objc/runtime.h>
#import <objc/message.h>

id CVD_createDescriptor(const char *name, uint32_t w, uint32_t h,
                         double mmW, double mmH,
                         uint32_t vendorID, uint32_t productID, uint32_t serial) {
    Class cls = NSClassFromString(@"CGVirtualDisplayDescriptor");
    if (!cls) return nil;
    id desc = [[cls alloc] init];

    ((void (*)(id, SEL, id))objc_msgSend)(desc, sel_registerName("setName:"),
        [NSString stringWithUTF8String:name]);
    ((void (*)(id, SEL, uint32_t))objc_msgSend)(desc, sel_registerName("setMaxPixelsWide:"), w);
    ((void (*)(id, SEL, uint32_t))objc_msgSend)(desc, sel_registerName("setMaxPixelsHigh:"), h);
    ((void (*)(id, SEL, CGSize))objc_msgSend)(desc, sel_registerName("setSizeInMillimeters:"),
        CGSizeMake(mmW, mmH));
    // Use a dedicated serial queue — the main queue may be blocked by the
    // MCP server's stdin read loop, preventing display activation callbacks.
    dispatch_queue_t vdQueue = dispatch_queue_create("mirroir.virtualdisplay", DISPATCH_QUEUE_SERIAL);
    ((void (*)(id, SEL, id))objc_msgSend)(desc, sel_registerName("setDispatchQueue:"), vdQueue);
    ((void (*)(id, SEL, uint32_t))objc_msgSend)(desc, sel_registerName("setVendorID:"), vendorID);
    ((void (*)(id, SEL, uint32_t))objc_msgSend)(desc, sel_registerName("setProductID:"), productID);
    ((void (*)(id, SEL, uint32_t))objc_msgSend)(desc, sel_registerName("setSerialNumber:"), serial);
    return desc;
}

id CVD_createMode(uint32_t w, uint32_t h, double refreshRate) {
    Class cls = NSClassFromString(@"CGVirtualDisplayMode");
    if (!cls) return nil;
    id alloc = [cls alloc];
    return ((id (*)(id, SEL, uint32_t, uint32_t, double))objc_msgSend)(
        alloc, sel_registerName("initWithWidth:height:refreshRate:"), w, h, refreshRate);
}

id CVD_createDisplay(id descriptor) {
    Class cls = NSClassFromString(@"CGVirtualDisplay");
    if (!cls) return nil;
    id alloc = [cls alloc];
    return ((id (*)(id, SEL, id))objc_msgSend)(
        alloc, sel_registerName("initWithDescriptor:"), descriptor);
}

_Bool CVD_applySettings(id display, id mode, _Bool hiDPI) {
    Class cls = NSClassFromString(@"CGVirtualDisplaySettings");
    if (!cls) return false;
    id settings = [[cls alloc] init];
    ((void (*)(id, SEL, id))objc_msgSend)(settings, sel_registerName("setModes:"), @[mode]);
    ((void (*)(id, SEL, _Bool))objc_msgSend)(settings, sel_registerName("setHiDPI:"), hiDPI);
    return ((bool (*)(id, SEL, id))objc_msgSend)(display, sel_registerName("applySettings:"), settings);
}

CGDirectDisplayID CVD_displayID(id display) {
    return ((CGDirectDisplayID (*)(id, SEL))objc_msgSend)(display, sel_registerName("displayID"));
}

void CVD_fixupDisplayArrangement(CGDirectDisplayID virtualDisplayID,
                                  CGDirectDisplayID savedMainDisplayID) {
    CGDisplayConfigRef config;
    CGBeginDisplayConfiguration(&config);

    // Fix 1: If the virtual display became the main display, restore the real one.
    // The main display is whichever has origin (0,0). Creating a virtual display
    // can steal this position, moving the Dock and menu bar to the invisible display.
    CGDirectDisplayID currentMain = CGMainDisplayID();
    if (currentMain == virtualDisplayID && currentMain != savedMainDisplayID) {
        CGConfigureDisplayOrigin(config, savedMainDisplayID, 0, 0);
    }

    // Fix 2: If the real display accidentally started mirroring the virtual one,
    // break that mirror so both displays are independent.
    CGDirectDisplayID mirrorSource = CGDisplayMirrorsDisplay(savedMainDisplayID);
    if (mirrorSource == virtualDisplayID) {
        CGConfigureDisplayMirrorOfDisplay(config, mirrorSource, kCGNullDirectDisplay);
    }

    // Fix 3: Move the virtual display ABOVE the main display instead of to the left.
    // macOS auto-places new displays to the left, which steals the Dock when
    // the user has Dock position set to "Left". Placing above avoids this.
    CGRect mainBounds = CGDisplayBounds(savedMainDisplayID);
    CGRect vdBounds = CGDisplayBounds(virtualDisplayID);
    int32_t aboveY = (int32_t)(mainBounds.origin.y - vdBounds.size.height);
    CGConfigureDisplayOrigin(config, virtualDisplayID, (int32_t)mainBounds.origin.x, aboveY);

    // kCGConfigureForAppOnly: configuration reverts automatically when our process exits.
    // This is the critical safety net — even if we crash, the display arrangement is restored.
    CGCompleteDisplayConfiguration(config, kCGConfigureForAppOnly);
}
