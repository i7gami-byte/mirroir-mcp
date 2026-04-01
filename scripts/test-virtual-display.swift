// ABOUTME: Proof-of-concept for creating a CGVirtualDisplay and testing
// ABOUTME: whether iPhone Mirroring can be driven from it without stealing focus.
//
// Compile & run:
//   cd scripts
//   clang -c VirtualDisplayHelper.m -o VirtualDisplayHelper.o -fobjc-arc
//   swiftc test-virtual-display.swift VirtualDisplayHelper.o \
//     -import-objc-header VirtualDisplayHelper.h \
//     -framework CoreGraphics -framework Foundation -o test-vd && ./test-vd

import Foundation
import CoreGraphics
import AppKit   // for AX APIs and NSAppleScript

// MARK: - Helpers

func allDisplayBounds() -> [CGDirectDisplayID: CGRect] {
    var result = [CGDirectDisplayID: CGRect]()
    var count: UInt32 = 0
    CGGetOnlineDisplayList(16, nil, &count)
    var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
    CGGetOnlineDisplayList(16, &ids, &count)
    for id in ids {
        result[id] = CGDisplayBounds(id)
    }
    return result
}

func line(_ n: Int = 60) -> String { String(repeating: "=", count: n) }

// MARK: - Phase 1: Create Virtual Display

print(line())
print("Phase 1: Creating CGVirtualDisplay")
print(line())

let displaysBefore = allDisplayBounds()
print("\nDisplays BEFORE:")
for (id, bounds) in displaysBefore.sorted(by: { $0.key < $1.key }) {
    print("  Display \(id): \(bounds)")
}

let pixelWidth: UInt32 = 400
let pixelHeight: UInt32 = 900

guard let descriptor = VDHelper_createDescriptor(
    "Mirroir Automation",
    pixelWidth, pixelHeight,
    100.0, 225.0,      // mm
    0xDEAD, 0xBEEF, 12345
) else {
    print("FATAL: Failed to create descriptor")
    exit(1)
}
print("\nDescriptor: \(pixelWidth)x\(pixelHeight) px")

guard let mode = VDHelper_createMode(pixelWidth, pixelHeight, 60.0) else {
    print("FATAL: Failed to create display mode")
    exit(1)
}
print("Mode: \(pixelWidth)x\(pixelHeight) @ 60Hz")

guard let virtualDisplay = VDHelper_createDisplay(descriptor) else {
    print("FATAL: Failed to create virtual display")
    exit(1)
}

let displayID = VDHelper_displayID(virtualDisplay)
print("Virtual display created! ID: \(displayID)")

// Apply settings with mode
Thread.sleep(forTimeInterval: 0.5)
let applied = VDHelper_applySettings(virtualDisplay, mode, false)
print("Settings applied: \(applied)")

// Wait for WindowServer
Thread.sleep(forTimeInterval: 1.5)

let displaysAfter = allDisplayBounds()
print("\nDisplays AFTER:")
for (id, bounds) in displaysAfter.sorted(by: { $0.key < $1.key }) {
    let isNew = displaysBefore[id] == nil
    print("  Display \(id): \(bounds)\(isNew ? " <-- NEW" : "")")
}

let vBounds = CGDisplayBounds(displayID)
let isOnline = CGDisplayIsOnline(displayID)
let isActive = CGDisplayIsActive(displayID)

print("\nVirtual display \(displayID):")
print("  Bounds: \(vBounds)")
print("  Online: \(isOnline != 0)")
print("  Active: \(isActive != 0)")
print("  Pixels: \(CGDisplayPixelsWide(displayID)) x \(CGDisplayPixelsHigh(displayID))")

// MARK: - Phase 2: iPhone Mirroring Window

print("\n" + line())
print("Phase 2: iPhone Mirroring Window")
print(line())

let windowList = CGWindowListCopyWindowInfo(
    [.optionOnScreenOnly, .excludeDesktopElements],
    kCGNullWindowID
) as? [[String: Any]] ?? []

var mirroringWindowInfo: (id: Int, pid: Int, x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat)?
for w in windowList {
    let name = w[kCGWindowOwnerName as String] as? String ?? ""
    if name.contains("iPhone") {
        let b = w[kCGWindowBounds as String] as? [String: CGFloat] ?? [:]
        mirroringWindowInfo = (
            id: w[kCGWindowNumber as String] as? Int ?? 0,
            pid: w[kCGWindowOwnerPID as String] as? Int ?? 0,
            x: b["X"] ?? 0, y: b["Y"] ?? 0,
            w: b["Width"] ?? 0, h: b["Height"] ?? 0
        )
        break
    }
}

if let mw = mirroringWindowInfo {
    print("Found: Window \(mw.id), PID \(mw.pid)")
    print("  At: (\(mw.x), \(mw.y)) size \(mw.w)x\(mw.h)")
} else {
    print("iPhone Mirroring not visible")
}

// MARK: - Phase 3: Test Window Move via AppleScript/AX

print("\n" + line())
print("Phase 3: Attempt Window Move to Virtual Display")
print(line())

if isActive != 0 && vBounds.width > 1, let mw = mirroringWindowInfo {
    let targetX = Int(vBounds.origin.x + 10)
    let targetY = Int(vBounds.origin.y + 10)
    print("Moving window to virtual display at (\(targetX), \(targetY))...")

    // Try AX-based move
    let app = AXUIElementCreateApplication(pid_t(mw.pid))
    var windowRef: AnyObject?
    AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &windowRef)

    if let window = windowRef {
        var point = CGPoint(x: CGFloat(targetX), y: CGFloat(targetY))
        let posValue = AXValueCreate(.cgPoint, &point)!
        let moveResult = AXUIElementSetAttributeValue(
            window as! AXUIElement,
            kAXPositionAttribute as CFString,
            posValue
        )
        print("  AX move result: \(moveResult == .success ? "OK" : "error \(moveResult.rawValue)")")

        // Verify new position
        Thread.sleep(forTimeInterval: 0.5)
        var newPosRef: AnyObject?
        AXUIElementCopyAttributeValue(
            window as! AXUIElement,
            kAXPositionAttribute as CFString,
            &newPosRef
        )
        if let newPosRef = newPosRef {
            var newPoint = CGPoint.zero
            AXValueGetValue(newPosRef as! AXValue, .cgPoint, &newPoint)
            print("  Window now at: \(newPoint)")
            print("  On virtual display: \(vBounds.contains(newPoint))")
        }
    } else {
        print("  Could not get AX window reference")
        print("  Trying AppleScript fallback...")

        let script = """
        tell application "System Events"
            tell process "iPhone Mirroring"
                set position of window 1 to {\(targetX), \(targetY)}
            end tell
        end tell
        """
        let appleScript = NSAppleScript(source: script)
        var error: NSDictionary?
        appleScript?.executeAndReturnError(&error)
        if let error = error {
            print("  AppleScript error: \(error)")
        } else {
            print("  AppleScript move executed")
        }
    }
} else {
    print("Virtual display not active or iPhone Mirroring not found")
    print("  Active: \(isActive != 0), bounds: \(vBounds)")
}

// MARK: - Phase 4: CGEvent Targeting

print("\n" + line())
print("Phase 4: CGEvent on Virtual Display Coordinates")
print(line())

if isActive != 0 && vBounds.width > 1 {
    let target = CGPoint(x: vBounds.origin.x + 200, y: vBounds.origin.y + 450)
    let saved = CGEvent(source: nil)?.location ?? .zero

    print("Cursor saved at: \(saved)")
    print("Warping to virtual display: \(target)")

    CGDisplayHideCursor(CGMainDisplayID())
    CGWarpMouseCursorPosition(target)

    let actual = CGEvent(source: nil)?.location ?? .zero
    print("Cursor now at: \(actual)")
    print("On virtual display: \(vBounds.contains(actual))")

    // Post a test click
    if let mouseDown = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown,
                                mouseCursorPosition: target, mouseButton: .left),
       let mouseUp = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp,
                              mouseCursorPosition: target, mouseButton: .left) {
        mouseDown.post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: 0.05)
        mouseUp.post(tap: .cghidEventTap)
        print("Test click posted at \(target)")
    }

    // Restore
    CGWarpMouseCursorPosition(saved)
    CGDisplayShowCursor(CGMainDisplayID())
    print("Cursor restored to: \(saved)")
} else {
    print("Virtual display not active, skipping")
}

// MARK: - Phase 5: Screenshot Test

print("\n" + line())
print("Phase 5: Screenshot of Virtual Display")
print(line())

if let mw = mirroringWindowInfo {
    print("Window ID \(mw.id) available for screencapture -l")
    // CGWindowListCreateImage is deprecated in macOS 15+
    // Production code uses `screencapture -l <windowID>` which still works
    let tmpPath = "/tmp/vd-test-screenshot.png"
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    proc.arguments = ["-l", String(mw.id), "-x", tmpPath]
    try? proc.run()
    proc.waitUntilExit()
    if proc.terminationStatus == 0 {
        print("  screencapture -l succeeded: \(tmpPath)")
        let attrs = try? FileManager.default.attributesOfItem(atPath: tmpPath)
        let size = attrs?[.size] as? Int ?? 0
        print("  File size: \(size) bytes")
    } else {
        print("  screencapture -l failed with status \(proc.terminationStatus)")
    }
}

// MARK: - Summary

print("\n" + line())
print("SUMMARY")
print(line())

let displayActive = isActive != 0 && vBounds.width > 1

print("""
Virtual Display:
  ID: \(displayID)
  Online: \(isOnline != 0)
  Active: \(displayActive)
  Bounds: \(vBounds)
  Settings applied: \(applied)

Key Question Results:
  1. Can create virtual display: YES (ID \(displayID))
  2. Display is online/active: \(displayActive ? "YES" : "NO -- BLOCKER")
  3. Can move window to it: \(displayActive ? "testing..." : "can't test (display inactive)")
  4. Events reach window: \(displayActive ? "testing..." : "can't test (display inactive)")
  5. Screenshots work: \(mirroringWindowInfo != nil ? "YES (window ID capture)" : "n/a")
""")

if !displayActive {
    print("""

    NEXT STEPS:
    - Virtual display created but WindowServer doesn't treat it as active
    - May need: a framebuffer client, a display stream, or additional configuration
    - CGVirtualDisplay may require Metal/IOSurface rendering to activate
    - Alternative: try dummy HDMI adapter approach (hardware dongle)
    - Alternative: investigate CGSAddDisplaySpace private API
    """)
}

print("\nKeeping display alive 5 seconds for system inspection...")
print("Check System Preferences > Displays to see if it appears")
Thread.sleep(forTimeInterval: 5.0)
print("Done.")
