// ABOUTME: ObjC helper for creating CGVirtualDisplay objects.
// ABOUTME: Needed because Swift can't call multi-arg ObjC selectors via runtime.

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <objc/runtime.h>
#import <objc/message.h>

// CGVirtualDisplay classes are ObjC classes in CoreGraphics but have no public headers.
// We call them via the ObjC runtime.

id VDHelper_createDescriptor(const char *name, uint32_t w, uint32_t h,
                              double mmW, double mmH,
                              uint32_t vendorID, uint32_t productID, uint32_t serial) {
    Class cls = NSClassFromString(@"CGVirtualDisplayDescriptor");
    if (!cls) return nil;
    id desc = [[cls alloc] init];

    // Use typed objc_msgSend casts for setters
    ((void (*)(id, SEL, id))objc_msgSend)(desc, sel_registerName("setName:"),
        [NSString stringWithUTF8String:name]);
    ((void (*)(id, SEL, uint32_t))objc_msgSend)(desc, sel_registerName("setMaxPixelsWide:"), w);
    ((void (*)(id, SEL, uint32_t))objc_msgSend)(desc, sel_registerName("setMaxPixelsHigh:"), h);
    ((void (*)(id, SEL, CGSize))objc_msgSend)(desc, sel_registerName("setSizeInMillimeters:"),
        CGSizeMake(mmW, mmH));
    ((void (*)(id, SEL, id))objc_msgSend)(desc, sel_registerName("setDispatchQueue:"),
        dispatch_get_main_queue());
    ((void (*)(id, SEL, uint32_t))objc_msgSend)(desc, sel_registerName("setVendorID:"), vendorID);
    ((void (*)(id, SEL, uint32_t))objc_msgSend)(desc, sel_registerName("setProductID:"), productID);
    ((void (*)(id, SEL, uint32_t))objc_msgSend)(desc, sel_registerName("setSerialNumber:"), serial);
    return desc;
}

id VDHelper_createMode(uint32_t w, uint32_t h, double refreshRate) {
    Class cls = NSClassFromString(@"CGVirtualDisplayMode");
    if (!cls) return nil;
    id alloc = [cls alloc];
    return ((id (*)(id, SEL, uint32_t, uint32_t, double))objc_msgSend)(
        alloc, sel_registerName("initWithWidth:height:refreshRate:"), w, h, refreshRate);
}

id VDHelper_createDisplay(id descriptor) {
    Class cls = NSClassFromString(@"CGVirtualDisplay");
    if (!cls) return nil;
    id alloc = [cls alloc];
    return ((id (*)(id, SEL, id))objc_msgSend)(
        alloc, sel_registerName("initWithDescriptor:"), descriptor);
}

BOOL VDHelper_applySettings(id display, id mode, BOOL hiDPI) {
    Class cls = NSClassFromString(@"CGVirtualDisplaySettings");
    if (!cls) return NO;
    id settings = [[cls alloc] init];
    ((void (*)(id, SEL, id))objc_msgSend)(settings, sel_registerName("setModes:"), @[mode]);
    ((void (*)(id, SEL, BOOL))objc_msgSend)(settings, sel_registerName("setHiDPI:"), hiDPI);
    return ((BOOL (*)(id, SEL, id))objc_msgSend)(display, sel_registerName("applySettings:"), settings);
}

uint32_t VDHelper_displayID(id display) {
    return ((uint32_t (*)(id, SEL))objc_msgSend)(display, sel_registerName("displayID"));
}
