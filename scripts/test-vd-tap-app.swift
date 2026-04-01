// ABOUTME: Targeted tap test - opens an app on the virtual display to prove
// ABOUTME: that CGEvent input registers on iPhone Mirroring from a virtual display.
//
// Compile:
//   cd scripts
//   swiftc test-vd-tap-app.swift VirtualDisplayHelper.o \
//     -import-objc-header VirtualDisplayHelper.h \
//     -framework CoreGraphics -framework Foundation -framework ApplicationServices \
//     -framework AppKit -o test-vd-tap-app

import Foundation
import CoreGraphics
import AppKit

func screenshotToFile(_ windowID: Int, _ path: String) -> Bool {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    proc.arguments = ["-l", String(windowID), "-x", path]
    try? proc.run()
    proc.waitUntilExit()
    return proc.terminationStatus == 0
}

func doTap(at point: CGPoint) {
    CGWarpMouseCursorPosition(point)
    Thread.sleep(forTimeInterval: 0.03)
    if let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown,
                           mouseCursorPosition: point, mouseButton: .left),
       let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp,
                         mouseCursorPosition: point, mouseButton: .left) {
        down.post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: 0.08)
        up.post(tap: .cghidEventTap)
    }
}

// Step 1: Activate iPhone Mirroring
print("Activating iPhone Mirroring...")
let act = NSAppleScript(source: """
tell application "iPhone Mirroring" to activate
delay 1
tell application "System Events" to set frontmost of process "iPhone Mirroring" to true
""")
var err: NSDictionary?
act?.executeAndReturnError(&err)
Thread.sleep(forTimeInterval: 1.0)

// Find window
let wl = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
var wID: Int = 0, wPID: pid_t = 0, wX: CGFloat = 0, wY: CGFloat = 0, wW: CGFloat = 0, wH: CGFloat = 0
for w in wl {
    if (w[kCGWindowOwnerName as String] as? String ?? "").contains("iPhone") {
        let b = w[kCGWindowBounds as String] as? [String: CGFloat] ?? [:]
        wID = w[kCGWindowNumber as String] as? Int ?? 0
        wPID = pid_t(w[kCGWindowOwnerPID as String] as? Int ?? 0)
        wX = b["X"] ?? 0; wY = b["Y"] ?? 0; wW = b["Width"] ?? 0; wH = b["Height"] ?? 0
        break
    }
}
guard wID != 0 else { print("FATAL: No window"); exit(1) }
print("Window \(wID) at (\(wX), \(wY)) size \(wW)x\(wH)")

// Step 2: BEFORE screenshot
print("\nTaking BEFORE screenshot...")
screenshotToFile(wID, "/tmp/vd-app-before.png")

// Step 3: Create virtual display
let vdW: UInt32 = UInt32(wW) + 20
let vdH: UInt32 = UInt32(wH) + 20
guard let desc = VDHelper_createDescriptor("Mirroir", vdW, vdH, 100, 225, 0xDE, 0xBE, 1) else { exit(1) }
guard let mode = VDHelper_createMode(vdW, vdH, 60.0) else { exit(1) }
guard let vd = VDHelper_createDisplay(desc) else { exit(1) }
let vdID = VDHelper_displayID(vd)
Thread.sleep(forTimeInterval: 0.5)
VDHelper_applySettings(vd, mode, false)
Thread.sleep(forTimeInterval: 1.5)
let vBounds = CGDisplayBounds(vdID)
print("Virtual display \(vdID): \(vBounds), active=\(CGDisplayIsActive(vdID) != 0)")

guard CGDisplayIsActive(vdID) != 0, vBounds.width > 1 else {
    print("FATAL: virtual display not active"); exit(1)
}

// Step 4: Move window to virtual display
let destX = vBounds.origin.x + 5
let destY = vBounds.origin.y + 5
let axApp = AXUIElementCreateApplication(wPID)
var winRef: AnyObject?
AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &winRef)
guard let axWin = winRef as! AXUIElement? else { print("FATAL: no AX window"); exit(1) }

var pos = CGPoint(x: destX, y: destY)
AXUIElementSetAttributeValue(axWin, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &pos)!)
Thread.sleep(forTimeInterval: 1.0)

// Verify position
var pRef: AnyObject?
AXUIElementCopyAttributeValue(axWin, kAXPositionAttribute as CFString, &pRef)
var newPos = CGPoint.zero
if let pr = pRef { AXValueGetValue(pr as! AXValue, .cgPoint, &newPos) }
print("Window moved to: \(newPos)")

// Re-activate (moving may lose focus)
let react = NSAppleScript(source: "tell application \"iPhone Mirroring\" to activate")
react?.executeAndReturnError(&err)
Thread.sleep(forTimeInterval: 0.5)

// Step 5: Screenshot on virtual display
print("\nScreenshot on virtual display...")
screenshotToFile(wID, "/tmp/vd-app-moved.png")

// Step 6: TAP - target top-left area where first app icon row is
// From the screenshot: the iPhone screen starts after the notch/status bar
// Title bar is about 30pt, status bar ~50pt, first icon row starts ~80-100pt from top
// First icon is roughly at 20% from left edge, 15% from top of phone screen
// iPhone screen area within window: roughly top 30pt is title bar, then phone screen

// Estimate phone screen area within window:
// Title bar height: ~30pt
// Phone screen starts: wY + 30pt
// Phone screen effective area: windowHeight - 30pt (title bar)
// First icon row: about 12-15% down the phone screen
// First icon column: about 12-15% from left

let phoneScreenTop = newPos.y + 30  // Skip title bar
let phoneScreenLeft = newPos.x
let phoneScreenWidth = wW
let phoneScreenHeight = wH - 30

// Target: first app icon (Meteo/Weather) — roughly 12% from left, 13% from top
let iconX = phoneScreenLeft + phoneScreenWidth * 0.12
let iconY = phoneScreenTop + phoneScreenHeight * 0.13

print("\nTapping Weather icon at (\(iconX), \(iconY))...")
print("(phone screen area: \(phoneScreenLeft),\(phoneScreenTop) size \(phoneScreenWidth)x\(phoneScreenHeight))")

let savedCursor = CGEvent(source: nil)?.location ?? .zero
CGDisplayHideCursor(CGMainDisplayID())
CGAssociateMouseAndMouseCursorPosition(0)

doTap(at: CGPoint(x: iconX, y: iconY))

// Wait for app to open
print("Waiting 3s for app to open...")
Thread.sleep(forTimeInterval: 3.0)

CGAssociateMouseAndMouseCursorPosition(1)
CGDisplayShowCursor(CGMainDisplayID())
CGWarpMouseCursorPosition(savedCursor)

// Step 7: AFTER screenshot
print("\nTaking AFTER screenshot...")
screenshotToFile(wID, "/tmp/vd-app-after.png")

// Step 8: Move window back
var restore = CGPoint(x: 600, y: 100)
AXUIElementSetAttributeValue(axWin, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &restore)!)
print("Window restored to main display")

print("""

RESULTS:
  BEFORE: /tmp/vd-app-before.png (home screen)
  ON VD:  /tmp/vd-app-moved.png  (home screen on virtual display)
  AFTER:  /tmp/vd-app-after.png  (should show Weather app if tap worked)

If AFTER shows the Weather app, THE TAP REGISTERED on the virtual display!
""")
