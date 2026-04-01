// ABOUTME: C-callable wrappers for the CGVirtualDisplay private ObjC API in CoreGraphics.
// ABOUTME: Swift cannot call objc_msgSend directly; this bridge exposes typed C functions.

#ifndef CVirtualDisplay_h
#define CVirtualDisplay_h

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

/// Create a CGVirtualDisplayDescriptor configured with the given parameters.
/// Returns nil if the CGVirtualDisplayDescriptor class is unavailable (older macOS).
id _Nullable CVD_createDescriptor(const char * _Nonnull name,
                                   uint32_t pixelsWide, uint32_t pixelsHigh,
                                   double mmWidth, double mmHeight,
                                   uint32_t vendorID, uint32_t productID,
                                   uint32_t serialNumber);

/// Create a CGVirtualDisplayMode for the given resolution and refresh rate.
id _Nullable CVD_createMode(uint32_t width, uint32_t height, double refreshRate);

/// Create a CGVirtualDisplay from a descriptor.
/// The returned object must be retained to keep the display alive.
id _Nullable CVD_createDisplay(id _Nonnull descriptor);

/// Apply settings (mode list, HiDPI flag) to a virtual display.
/// Returns true on success.
_Bool CVD_applySettings(id _Nonnull display, id _Nonnull mode, _Bool hiDPI);

/// Get the CGDirectDisplayID assigned to a virtual display.
CGDirectDisplayID CVD_displayID(id _Nonnull display);

/// Post-creation fixup: prevent the virtual display from stealing the Dock
/// or becoming the main display. Restores the real main display's origin,
/// breaks accidental mirroring, and uses kCGConfigureForAppOnly so the
/// configuration is automatically reverted when the process exits.
/// Call immediately after the virtual display becomes active.
///
/// - Parameters:
///   - virtualDisplayID: The virtual display's CGDirectDisplayID.
///   - savedMainDisplayID: The main display ID captured BEFORE creation.
void CVD_fixupDisplayArrangement(CGDirectDisplayID virtualDisplayID,
                                  CGDirectDisplayID savedMainDisplayID);

#endif /* CVirtualDisplay_h */
