// Copyright 2026 jfarcand@apache.org
// Licensed under the Apache License, Version 2.0
//
// ABOUTME: Manages a headless virtual display for cursor-free input automation.
// ABOUTME: Moves the target window onto a virtual display so CGEvent input is invisible to the user.

import ApplicationServices
import CoreGraphics
import CVirtualDisplay
import Foundation
import HelperLib

/// Global reference for atexit/signal cleanup. Set when a container creates a display.
/// Signal handlers cannot access instance state, so this provides a last-resort path
/// to destroy the virtual display when the process exits abnormally.
private nonisolated(unsafe) var activeVirtualDisplay: AnyObject?

/// Manages the lifecycle of a headless virtual display that hosts the target window.
///
/// When active, CGEvent-based input (tap, swipe, drag) targets coordinates on the
/// virtual display instead of the user's main display. The cursor warps to an
/// invisible location, so the user can work uninterrupted while automation runs.
///
/// Follows the Session Accumulator pattern: lazy creation on first use, persists
/// for the server's lifetime, explicit teardown on shutdown.
final class VirtualDisplayContainer: @unchecked Sendable {

    // MARK: - State

    private let lock = NSLock()
    private nonisolated(unsafe) static var exitHandlerRegistered = false

    /// The CGVirtualDisplay object — retained to keep the display alive.
    private var display: AnyObject?
    private var displayID: CGDirectDisplayID = 0
    private var bounds: CGRect = .zero
    private var originalWindowPosition: CGPoint?
    private var windowMoved = false
    private var creationFailed = false

    /// Padding (pt) around the window on the virtual display.
    private let padding: CGFloat = 10

    // MARK: - VirtualDisplayProviding

    var isActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return display != nil && windowMoved
    }

    var displayBounds: CGRect? {
        lock.lock()
        defer { lock.unlock() }
        guard display != nil else { return nil }
        return bounds
    }

    /// Ensure a virtual display exists and the target window is on it.
    /// Idempotent — returns existing bounds if already set up.
    /// Returns nil on failure (falls back to normal cursor-stealing mode).
    func ensureReady(bridge: any WindowBridging) -> CGRect? {
        lock.lock()
        if display != nil && windowMoved {
            let b = bounds
            lock.unlock()
            return b
        }
        if creationFailed {
            lock.unlock()
            return nil
        }
        lock.unlock()

        // Get window info outside the lock (AX calls are slow)
        guard let info = bridge.getWindowInfo() else {
            DebugLog.log("VirtualDisplay", "no window info, skipping")
            return nil
        }
        guard let axWindow = bridge.getAXWindow() else {
            DebugLog.log("VirtualDisplay", "no AX window, skipping")
            return nil
        }

        lock.lock()
        // Double-check after re-acquiring lock
        if display != nil && windowMoved {
            let b = bounds
            lock.unlock()
            return b
        }
        if creationFailed {
            lock.unlock()
            return nil
        }
        lock.unlock()

        // Create the virtual display (unlocked — these are slow calls)
        return createAndMove(windowSize: info.size, axWindow: axWindow)
    }

    /// Move the window back to the main display and destroy the virtual display.
    func teardown(bridge: any WindowBridging) {
        lock.lock()
        let wasActive = display != nil
        let savedPos = originalWindowPosition
        lock.unlock()

        guard wasActive else { return }

        // Restore window position
        if let axWindow = bridge.getAXWindow(), let pos = savedPos {
            WindowPositionHelper.move(axWindow, to: pos)
            DebugLog.log("VirtualDisplay", "window restored to (\(Int(pos.x)), \(Int(pos.y)))")
        }

        lock.lock()
        display = nil
        displayID = 0
        bounds = .zero
        originalWindowPosition = nil
        windowMoved = false
        lock.unlock()

        // Clear global reference so exit handlers become no-ops.
        activeVirtualDisplay = nil

        DebugLog.log("VirtualDisplay", "destroyed")
    }

    // MARK: - Private

    /// Create the virtual display, move the window, return bounds or nil.
    private func createAndMove(windowSize: CGSize, axWindow: AXUIElement) -> CGRect? {
        // Save the main display ID BEFORE creating the virtual display.
        // The fixup needs this to restore the Dock/menu bar if macOS reassigns them.
        let savedMainDisplay = CGMainDisplayID()

        let vdWidth = UInt32(windowSize.width + padding * 2)
        let vdHeight = UInt32(windowSize.height + padding * 2)

        guard let descriptor = CVD_createDescriptor(
            "Mirroir Automation",
            vdWidth, vdHeight,
            100.0, 225.0,
            0xFF01, 0xFF02, 1
        ) else {
            markFailed("CGVirtualDisplayDescriptor unavailable (macOS too old?)")
            return nil
        }

        guard let mode = CVD_createMode(vdWidth, vdHeight, 60.0) else {
            markFailed("CGVirtualDisplayMode creation failed")
            return nil
        }

        guard let vd = CVD_createDisplay(descriptor) else {
            markFailed("CGVirtualDisplay creation failed")
            return nil
        }

        let vdID = CVD_displayID(vd)
        DebugLog.log("VirtualDisplay", "created display \(vdID), applying settings...")

        // Pump the run loop briefly so WindowServer registers the display.
        // Thread.sleep does NOT process dispatch queues or run loop sources,
        // which CGVirtualDisplay needs for activation callbacks.
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.3))

        let settingsApplied = CVD_applySettings(vd, mode, false)
        if !settingsApplied {
            DebugLog.log("VirtualDisplay", "WARNING: applySettings returned false")
        }

        // Poll for the display to become active, pumping the run loop each iteration.
        var vdBounds = CGRect.zero
        var active: Int32 = 0
        let deadline = Date(timeIntervalSinceNow: 3.0)
        while Date() < deadline {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
            vdBounds = CGDisplayBounds(vdID)
            active = CGDisplayIsActive(vdID)
            if active != 0, vdBounds.width > 1 {
                break
            }
        }

        guard active != 0, vdBounds.width > 1 else {
            markFailed("display \(vdID) not active after creation (bounds: \(vdBounds))")
            return nil
        }

        DebugLog.log("VirtualDisplay", "display \(vdID) active at \(vdBounds)")

        // Fixup: prevent the virtual display from stealing the Dock or becoming
        // the main display. Uses kCGConfigureForAppOnly so the configuration
        // reverts automatically when our process exits — even on crash.
        CVD_fixupDisplayArrangement(vdID, savedMainDisplay)
        DebugLog.log("VirtualDisplay", "display arrangement fixup applied (main=\(savedMainDisplay))")

        // Save original window position before moving
        let originalPos = WindowPositionHelper.getPosition(axWindow)

        // Move window to virtual display
        let destX = vdBounds.origin.x + padding
        let destY = vdBounds.origin.y + padding
        let moved = WindowPositionHelper.move(axWindow, to: CGPoint(x: destX, y: destY))

        guard moved else {
            markFailed("AX move to virtual display failed")
            return nil
        }

        // Re-activate the app after the move (moving can lose focus)
        Thread.sleep(forTimeInterval: 0.3)

        // Verify the window actually moved
        if let newPos = WindowPositionHelper.getPosition(axWindow) {
            let onVD = vdBounds.contains(newPos)
            DebugLog.log("VirtualDisplay", "window at (\(Int(newPos.x)), \(Int(newPos.y))), on VD: \(onVD)")
            if !onVD {
                markFailed("window did not move to virtual display")
                return nil
            }
        }

        lock.lock()
        self.display = vd as AnyObject
        self.displayID = vdID
        self.bounds = vdBounds
        self.originalWindowPosition = originalPos
        self.windowMoved = true
        lock.unlock()

        // Set global reference so atexit/signal handlers can destroy the display
        // even if the container instance is unreachable during abnormal exit.
        activeVirtualDisplay = vd as AnyObject
        Self.registerExitHandlers()

        DebugLog.persist("VirtualDisplay", "active: display \(vdID) at \(vdBounds)")
        return vdBounds
    }

    /// Register atexit and signal handlers to destroy the virtual display on process exit.
    /// Called once when the first display is created. Prevents orphaned virtual displays
    /// that confuse the Dock and other macOS UI when the MCP server is killed.
    private static func registerExitHandlers() {
        guard !exitHandlerRegistered else { return }
        exitHandlerRegistered = true

        // atexit: called on normal exit and Darwin.exit()
        atexit {
            activeVirtualDisplay = nil
        }

        // Signal handlers: SIGTERM (kill), SIGINT (Ctrl-C), SIGHUP (terminal closed)
        // These must be async-signal-safe — setting a global to nil triggers ARC release
        // which deallocates the CGVirtualDisplay, removing it from WindowServer.
        for sig: Int32 in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig) { _ in
                activeVirtualDisplay = nil
                Darwin.exit(0)
            }
        }
    }

    private func markFailed(_ reason: String) {
        DebugLog.log("VirtualDisplay", "FAILED: \(reason) — falling back to direct mode")
        lock.lock()
        creationFailed = true
        lock.unlock()
    }
}

extension VirtualDisplayContainer: VirtualDisplayProviding {}

// MARK: - Window Position Helpers

/// AXUIElement window position manipulation for virtual display moves.
enum WindowPositionHelper {

    /// Get the current position of a window.
    static func getPosition(_ window: AXUIElement) -> CGPoint? {
        var posRef: AnyObject?
        let err = AXUIElementCopyAttributeValue(
            window, kAXPositionAttribute as CFString, &posRef
        )
        guard err == .success, let val = posRef else { return nil }
        var point = CGPoint.zero
        AXValueGetValue(val as! AXValue, .cgPoint, &point)
        return point
    }

    /// Move a window to a new position. Returns true on success.
    @discardableResult
    static func move(_ window: AXUIElement, to point: CGPoint) -> Bool {
        var mutablePoint = point
        guard let posValue = AXValueCreate(.cgPoint, &mutablePoint) else { return false }
        let err = AXUIElementSetAttributeValue(
            window, kAXPositionAttribute as CFString, posValue
        )
        return err == .success
    }
}
