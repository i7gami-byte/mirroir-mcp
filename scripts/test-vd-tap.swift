// ABOUTME: Tests whether a CGEvent tap on iPhone Mirroring on a virtual display
// ABOUTME: actually registers as a touch on the iPhone.
//
// Compile:
//   cd scripts
//   swiftc test-vd-tap.swift VirtualDisplayHelper.o \
//     -import-objc-header VirtualDisplayHelper.h \
//     -framework CoreGraphics -framework Foundation -framework ApplicationServices \
//     -framework AppKit -o test-vd-tap

import Foundation
import CoreGraphics
import AppKit

func line(_ n: Int = 60) -> String { String(repeating: "=", count: n) }

func screenshotToFile(_ windowID: Int, _ path: String) -> Bool {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    proc.arguments = ["-l", String(windowID), "-x", path]
    try? proc.run()
    proc.waitUntilExit()
    return proc.terminationStatus == 0
}

// MARK: - Step 1: Activate iPhone Mirroring

print(line())
print("Step 1: Activate iPhone Mirroring")
print(line())

let activateScript = NSAppleScript(source: """
tell application "iPhone Mirroring" to activate
delay 1
tell application "System Events"
    tell process "iPhone Mirroring"
        set frontmost to true
    end tell
end tell
""")
var scriptError: NSDictionary?
activateScript?.executeAndReturnError(&scriptError)
Thread.sleep(forTimeInterval: 1.0)

// Find window
let windowList = CGWindowListCopyWindowInfo(
    [.optionOnScreenOnly, .excludeDesktopElements],
    kCGNullWindowID
) as? [[String: Any]] ?? []

var windowID: Int = 0
var windowPID: pid_t = 0
var windowPos = CGPoint.zero
var windowSize = CGSize.zero

for w in windowList {
    let name = w[kCGWindowOwnerName as String] as? String ?? ""
    if name.contains("iPhone") {
        let b = w[kCGWindowBounds as String] as? [String: CGFloat] ?? [:]
        windowID = w[kCGWindowNumber as String] as? Int ?? 0
        windowPID = pid_t(w[kCGWindowOwnerPID as String] as? Int ?? 0)
        windowPos = CGPoint(x: b["X"] ?? 0, y: b["Y"] ?? 0)
        windowSize = CGSize(width: b["Width"] ?? 0, height: b["Height"] ?? 0)
        break
    }
}

guard windowID != 0 else {
    print("FATAL: iPhone Mirroring window not found")
    exit(1)
}
print("Window \(windowID), PID \(windowPID)")
print("Position: \(windowPos), Size: \(windowSize)")

// MARK: - Step 2: Take BEFORE screenshot

print("\n" + line())
print("Step 2: Screenshot BEFORE")
print(line())

let beforePath = "/tmp/vd-tap-before.png"
if screenshotToFile(windowID, beforePath) {
    print("Saved: \(beforePath)")
}

// MARK: - Step 3: Create virtual display

print("\n" + line())
print("Step 3: Create Virtual Display")
print(line())

let vdWidth: UInt32 = UInt32(windowSize.width) + 20
let vdHeight: UInt32 = UInt32(windowSize.height) + 20

guard let descriptor = VDHelper_createDescriptor(
    "Mirroir Automation", vdWidth, vdHeight, 100.0, 225.0, 0xDEAD, 0xBEEF, 12345
) else { fatalError("Descriptor") }

guard let mode = VDHelper_createMode(vdWidth, vdHeight, 60.0) else { fatalError("Mode") }
guard let virtualDisplay = VDHelper_createDisplay(descriptor) else { fatalError("Display") }

let displayID = VDHelper_displayID(virtualDisplay)
Thread.sleep(forTimeInterval: 0.5)
let applied = VDHelper_applySettings(virtualDisplay, mode, false)
Thread.sleep(forTimeInterval: 1.0)

let vBounds = CGDisplayBounds(displayID)
print("Virtual display \(displayID): \(vBounds)")
print("Active: \(CGDisplayIsActive(displayID) != 0)")

guard CGDisplayIsActive(displayID) != 0, vBounds.width > 1 else {
    print("FATAL: Virtual display not active")
    exit(1)
}

// MARK: - Step 4: Move iPhone Mirroring to virtual display

print("\n" + line())
print("Step 4: Move Window to Virtual Display")
print(line())

let targetX = vBounds.origin.x + 10
let targetY = vBounds.origin.y + 10

let app = AXUIElementCreateApplication(windowPID)
var windowRef: AnyObject?
AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &windowRef)

guard let axWindow = windowRef else {
    print("FATAL: Can't get AX window")
    exit(1)
}

var point = CGPoint(x: targetX, y: targetY)
let posValue = AXValueCreate(.cgPoint, &point)!
let moveResult = AXUIElementSetAttributeValue(
    axWindow as! AXUIElement, kAXPositionAttribute as CFString, posValue
)
print("AX move to (\(targetX), \(targetY)): \(moveResult == .success ? "OK" : "error")")

Thread.sleep(forTimeInterval: 1.0)

// Verify position
var posRef: AnyObject?
AXUIElementCopyAttributeValue(axWindow as! AXUIElement, kAXPositionAttribute as CFString, &posRef)
if let posRef = posRef {
    var newPos = CGPoint.zero
    AXValueGetValue(posRef as! AXValue, .cgPoint, &newPos)
    print("Window now at: \(newPos)")
}

// MARK: - Step 5: Screenshot on virtual display (verify rendering)

print("\n" + line())
print("Step 5: Screenshot on Virtual Display")
print(line())

let movedPath = "/tmp/vd-tap-moved.png"
if screenshotToFile(windowID, movedPath) {
    let attrs = try? FileManager.default.attributesOfItem(atPath: movedPath)
    let size = attrs?[.size] as? Int ?? 0
    print("Saved: \(movedPath) (\(size) bytes)")
    print(">> VERIFY: Does this screenshot show the iPhone screen?")
}

// MARK: - Step 6: TAP TEST

print("\n" + line())
print("Step 6: TAP on Virtual Display")
print(line())

// We need to activate iPhone Mirroring again since moving might have lost focus
let reactivate = NSAppleScript(source: """
tell application "iPhone Mirroring" to activate
""")
reactivate?.executeAndReturnError(&scriptError)
Thread.sleep(forTimeInterval: 0.5)

// Calculate tap point: center of window on virtual display
// The window is at (targetX, targetY) with size windowSize
// We want to tap the center of the iPhone screen
let tapX = targetX + windowSize.width / 2
let tapY = targetY + windowSize.height / 2

print("Tap target: (\(tapX), \(tapY)) — center of window on virtual display")

// Save cursor, hide it, warp, tap, restore
let savedCursor = CGEvent(source: nil)?.location ?? .zero
print("Cursor saved at: \(savedCursor)")

// Engage cursor
CGDisplayHideCursor(CGMainDisplayID())
CGAssociateMouseAndMouseCursorPosition(0)

// Warp to tap position
CGWarpMouseCursorPosition(CGPoint(x: tapX, y: tapY))
Thread.sleep(forTimeInterval: 0.05)

let actualPos = CGEvent(source: nil)?.location ?? .zero
print("Cursor warped to: \(actualPos)")

// Post mouseDown + mouseUp at tap position
if let mouseDown = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown,
                            mouseCursorPosition: CGPoint(x: tapX, y: tapY), mouseButton: .left),
   let mouseUp = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp,
                          mouseCursorPosition: CGPoint(x: tapX, y: tapY), mouseButton: .left) {
    mouseDown.post(tap: .cghidEventTap)
    Thread.sleep(forTimeInterval: 0.08)
    mouseUp.post(tap: .cghidEventTap)
    print("Click posted via HID at (\(tapX), \(tapY))")
}

// Wait for iPhone to respond
Thread.sleep(forTimeInterval: 1.5)

// Disengage cursor
CGAssociateMouseAndMouseCursorPosition(1)
CGDisplayShowCursor(CGMainDisplayID())
CGWarpMouseCursorPosition(savedCursor)
print("Cursor restored")

// MARK: - Step 7: Screenshot AFTER

print("\n" + line())
print("Step 7: Screenshot AFTER tap")
print(line())

let afterPath = "/tmp/vd-tap-after.png"
if screenshotToFile(windowID, afterPath) {
    let attrs = try? FileManager.default.attributesOfItem(atPath: afterPath)
    let size = attrs?[.size] as? Int ?? 0
    print("Saved: \(afterPath) (\(size) bytes)")
}

// MARK: - Step 8: Move window back to main display

print("\n" + line())
print("Step 8: Restore Window to Main Display")
print(line())

var restorePoint = CGPoint(x: 600, y: 100)
let restoreValue = AXValueCreate(.cgPoint, &restorePoint)!
let restoreResult = AXUIElementSetAttributeValue(
    axWindow as! AXUIElement, kAXPositionAttribute as CFString, restoreValue
)
print("Restored to main display: \(restoreResult == .success ? "OK" : "error")")

print("\n" + line())
print("RESULTS")
print(line())
print("""
Screenshots saved:
  BEFORE: \(beforePath)
  ON VD:  \(movedPath)
  AFTER:  \(afterPath)

Compare BEFORE and AFTER screenshots.
If AFTER is different from BEFORE, the tap WORKED on the virtual display!
If they're identical, the tap did NOT register.
""")

print("Virtual display will be destroyed now.")
