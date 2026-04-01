// ABOUTME: Header for ObjC virtual display helper functions.
// ABOUTME: Used by test-virtual-display.swift via bridging.

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

id _Nullable VDHelper_createDescriptor(const char * _Nonnull name,
                                        uint32_t w, uint32_t h,
                                        double mmW, double mmH,
                                        uint32_t vendorID, uint32_t productID, uint32_t serial);

id _Nullable VDHelper_createMode(uint32_t w, uint32_t h, double refreshRate);

id _Nullable VDHelper_createDisplay(id _Nonnull descriptor);

BOOL VDHelper_applySettings(id _Nonnull display, id _Nonnull mode, BOOL hiDPI);

uint32_t VDHelper_displayID(id _Nonnull display);
