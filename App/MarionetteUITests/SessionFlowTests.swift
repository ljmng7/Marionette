// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import XCTest

/// End-to-end flows against the simulated back end.
final class SessionFlowTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testConnectTypeClickZoomAndDisconnect() {
        let app = XCUIApplication.marionette()
        app.buttons["computer-Studio Mac"].waitToExist().tap()
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))

        app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clicks"))

        app.showInputPanel("System Keyboard")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.typeText("hi")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “hi”"))
        app.showInputPanel("Hidden")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10))

        XCTAssertTrue(app.waitForRemoteDisplay(containing: "touch mode"))
        let before = app.remoteDisplay.value as? String ?? ""
        app.remoteDisplay.pinch(withScale: 2.5, velocity: 2)
        let predicate = NSPredicate(format: "value != %@", before)
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: app.remoteDisplay)], timeout: 10), .completed)
        XCTAssertTrue((app.remoteDisplay.value as? String ?? "").contains("1 clicks"), "a pinch must not click")

        app.buttons["toggle-input-mode"].tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "trackpad mode"))

        app.buttons["close-session"].tap()
        app.buttons["computer-Studio Mac"].waitToExist()
    }

    /// A display fitted to an HDR screen is HDR, and the title menu says so under the connection.
    /// The Studio Mac shows the Mac's own displays, which are never HDR, until it fits this device.
    @MainActor
    func testTheTitleMenuSaysHDROnlyWhileADisplayIsHDR() {
        let app = XCUIApplication.marionette(extra: ["-MarionetteHDRScreen"])
        func openTitleMenu() {
            let bar = app.navigationBars.firstMatch
            let title = bar.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Studio Mac")).firstMatch
            if title.exists { title.tap() } else { bar.staticTexts["Studio Mac"].firstMatch.waitToExist().tap() }
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Direct Connection")).firstMatch.waitToExist()
        }

        app.buttons["computer-Studio Mac"].waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        openTitleMenu()
        XCTAssertFalse(app.buttons["HDR"].exists, "the Mac's own displays are SDR")
        // Away from the menu to close it, then out of the session.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        app.buttons["close-session"].waitToExist().tap()

        // Just after a session closes, a long press sometimes opens no context menu on iPad.
        let edit = app.buttons["Edit"]
        for _ in 0..<3 {
            app.buttons["computer-Studio Mac"].waitToExist().press(forDuration: 1.0)
            if edit.waitForExistence(timeout: 3) { break }
        }
        edit.waitToExist().tap()
        let display = app.staticTexts["Display"]
        for _ in 0..<4 where !display.isHittable { app.swipeUp() }
        display.waitToExist().tap()
        // On a short screen (the iPhone Duo's outer display) the section opens below the fold.
        let show = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Show")).firstMatch
        for _ in 0..<4 where !show.waitForExistence(timeout: 1) { app.swipeUp() }
        show.waitToExist().tap()
        app.buttons["Fit This Device"].waitToExist().tap()
        // Scrolled down, the sheet's bar leaves its buttons out of the hierarchy.
        let save = app.buttons["Save"]
        for _ in 0..<4 where !save.waitForExistence(timeout: 1) { app.swipeDown() }
        save.waitToExist().tap()

        app.buttons["computer-Studio Mac"].waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        // HDR follows the screen's report once the session is up, a display change later; the
        // menu shows what was true when it opened, so it is opened again until the row comes.
        for _ in 0..<5 {
            openTitleMenu()
            if app.buttons["HDR"].waitForExistence(timeout: 2) { break }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        }
        XCTAssertTrue(app.buttons["HDR"].exists)

        // Turned off in the More menu, the display goes back to SDR, and the title menu says so.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        app.buttons["more-menu"].waitToExist().tap()
        app.descendants(matching: .any)["high-dynamic-range"].waitToExist().tap()
        // The menu shows what was true when it opened, so it is opened again until the row goes.
        let hdrRow = app.buttons["HDR"]
        for _ in 0..<5 {
            openTitleMenu()
            let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: hdrRow)
            if XCTWaiter().wait(for: [gone], timeout: 2) == .completed { break }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        }
        XCTAssertFalse(hdrRow.exists)
    }

    @MainActor
    func testWrongPasswordShowsInlineErrorThenConnects() {
        let app = XCUIApplication.marionette(scenario: "bad-password", autoConnect: true)
        app.element("prompt-error").waitToExist()
        let password = app.secureTextFields["prompt-password"].waitToExist()
        password.tap()
        password.typeText("demo")
        app.buttons["Connect"].tap()
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
    }

    @MainActor
    func testChangedHostKeyOffersCancelAsTheSafeChoice() {
        let app = XCUIApplication.marionette(scenario: "host-key-changed", autoConnect: true)
        app.buttons["Connect Anyway"].waitToExist()
        // No toolbar confirmation button on the warning; stopping is the prominent action.
        XCTAssertFalse(app.buttons["Trust"].exists)
        app.buttons["Cancel Connection"].tap()
        app.element("connection-failure").waitToExist()
        XCTAssertTrue(app.staticTexts["Host Key Not Trusted"].exists)
    }

    @MainActor
    func testFailureOffersRecoveryActions() {
        let app = XCUIApplication.marionette(scenario: "hp-unavailable", autoConnect: true)
        app.buttons["Connect in Standard Mode"].waitToExist().tap()
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "Standard"))
    }

    @MainActor
    func testCancelWhileConnectingReturnsToTheLibrary() {
        let app = XCUIApplication.marionette(scenario: "slow", autoConnect: true)
        app.element("connecting").waitToExist()
        app.buttons["Cancel"].tap()
        app.buttons["computer-Studio Mac"].waitToExist()
    }

    /// There is always one empty address field, and only one.
    @MainActor
    func testAddressFieldsComeAndGoAsTheyAreFilledIn() {
        let app = XCUIApplication.marionette()
        app.buttons["computer-Studio Mac"].waitToExist()
        app.buttons["Add Computer"].waitToExist().tap()
        let first = app.textFields["address"].waitToExist(), second = app.textFields["address-2"], third = app.textFields["address-3"]
        XCTAssertFalse(second.exists)
        first.typeText("a.local")
        second.waitToExist().tap()
        second.typeText("192.0.2.20")
        third.waitToExist()
        // Emptied, the field stays while it is being edited, and goes with Return.
        first.tap()
        first.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 7))
        XCTAssertTrue(third.waitForNonExistence(timeout: 5))
        first.typeText("\n")
        XCTAssertEqual(first.value as? String, "192.0.2.20")
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        XCTAssertFalse(third.exists)
    }

    @MainActor
    func testConnectingToAFoundComputerAndSavingIt() {
        let app = XCUIApplication.marionette(scenario: "first-launch")
        app.staticTexts["Add a Computer"].waitToExist()
        // What is behind the tip stays usable: tapping a Mac closes the tip and connects.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Kitchen iMac")).firstMatch.waitToExist().tap()
        let save = app.switches["prompt-save-computer"].waitToExist()
        XCTAssertEqual(save.value as? String, "1")
        let username = app.textFields["prompt-username"].waitToExist()
        username.tap()
        username.typeText("demo")
        app.secureTextFields["prompt-password"].tap()
        app.secureTextFields["prompt-password"].typeText("demo")
        app.buttons["Connect"].tap()
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.answerSavePasswordPrompt()
        app.buttons["close-session"].tap()
        // Saved, with its password: it is now a computer of the library, and connects without asking.
        let saved = app.buttons["computer-Kitchen iMac"].waitToExist()
        saved.tap()
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        XCTAssertFalse(app.secureTextFields["prompt-password"].exists)
    }

    @MainActor
    func testKeyboardControlFullScreenAndStripCarryOverToTheNextSession() {
        let app = XCUIApplication.marionette(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))

        let control = app.buttons["input-panel"].waitToExist()
        XCTAssertEqual(control.value as? String, "Hidden")
        app.showInputPanel("Mac Keyboard")
        app.element("mac-keyboard").waitToExist()
        // The Mac keyboard is the app's own: no system keyboard, and no bar of Mac keys with it.
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        XCTAssertFalse(app.element("keyboard-accessory").exists)
        control.tap()
        XCTAssertEqual(control.value as? String, "Hidden")
        XCTAssertTrue(app.element("mac-keyboard").waitForNonExistence(timeout: 5))
        control.tap()
        XCTAssertEqual(control.value as? String, "Mac Keyboard")
        app.showInputPanel("System Keyboard")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.element("keyboard-accessory").waitToExist()
        XCTAssertTrue(app.element("mac-keyboard").waitForNonExistence(timeout: 5))
        XCTAssertTrue(control.isHittable)
        XCTAssertLessThanOrEqual(app.element("control-strip").frame.maxY, app.element("keyboard-accessory").frame.minY + 1)
        control.tap()
        XCTAssertEqual(control.value as? String, "Hidden")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        app.showInputPanel("Mac Keyboard")

        app.enterFullScreen()
        XCTAssertFalse(app.buttons["close-session"].isHittable)
        app.buttons["exit-full-screen"].waitToExist()

        app.buttons["collapse-controls"].tap()
        let handle = app.buttons["expand-controls"].waitToExist()
        XCTAssertTrue(app.buttons["input-panel"].waitForNonExistence(timeout: 5))
        XCTAssertGreaterThan(handle.frame.midX, app.remoteDisplay.frame.midX, "the handle sits at the side of the screen")

        // Leave with the strip folded, in full screen, on the Mac keyboard: the next session
        // starts the same way.
        handle.tap()
        app.buttons["more-menu"].waitToExist().tap()
        app.buttons["Disconnect"].waitToExist().tap()

        app.buttons["computer-Studio Mac"].waitToExist().tap()
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.element("mac-keyboard").waitToExist()
        XCTAssertFalse(app.buttons["enter-full-screen"].exists, "still in full screen")
        app.buttons["exit-full-screen"].waitToExist()
        app.exitFullScreen()
        app.buttons["close-session"].waitToExist()
    }

    @MainActor
    func testAddingAComputerFromTheEmptyLibrary() {
        let app = XCUIApplication.marionette(scenario: "empty")
        app.staticTexts["No Computers"].waitToExist()
        // The tip points at +, and + works at once while it does.
        app.staticTexts["Add a Computer"].waitToExist()
        app.buttons["Add Computer"].firstMatch.tap()
        let address = app.textFields["address"].waitToExist()
        XCTAssertFalse(app.buttons["Add"].isEnabled)
        address.tap()
        address.typeText("studio-mac.local")
        XCTAssertTrue(app.buttons["Add"].isEnabled)
        app.buttons["Add"].tap()
        app.buttons["computer-studio-mac.local"].waitToExist()
    }

    @MainActor
    func testKeyboardAccessory() {
        let app = XCUIApplication.marionette(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.showInputPanel("System Keyboard")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))

        // ⌘ latched on the bar applies to the next key typed on the system keyboard, then lets go.
        let command = app.element("modifier-command").waitToExist()
        command.tap()
        XCTAssertEqual(command.value as? String, "On for the next key")
        app.typeText("c")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "2 key presses"))
        XCTAssertEqual(command.value as? String, "Off")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “”"), "⌘C types nothing")

        app.element("key-Escape").tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "3 key presses"))

        app.element("accessory-page-functionKeys").tap()
        app.element("key-F5").waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "4 key presses"))
        app.element("accessory-page-moreKeys").tap()
        app.element("key-Page Down").waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "5 key presses"))
        app.element("accessory-page-keys").tap()
        app.element("key-Escape").waitToExist()

        app.element("accessory-dismiss").tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10))
    }

    /// Scale to Fit stays fitted and is disabled while it is; Actual Size is a zoom like any other.
    @MainActor
    func testZoomButtonsScaleToFitAndActualSize() {
        let app = XCUIApplication.marionette(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let fitted = app.remoteDisplay.value as? String ?? ""
        app.showControls()
        let fit = app.buttons["scale-to-fit"].waitToExist()
        XCTAssertFalse(fit.isEnabled, "already fitted")
        app.buttons["actual-size"].tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "zoom 100 %"))
        XCTAssertTrue(fit.isEnabled)
        fit.tap()
        let zoom = fitted.components(separatedBy: ", ").first { $0.hasPrefix("zoom ") } ?? "zoom"
        XCTAssertTrue(app.waitForRemoteDisplay(containing: zoom), "back to the fitted zoom")
        XCTAssertFalse(fit.isEnabled)
        // With one display and no monitor, the View menu has nothing to hold and is left out.
        app.buttons["more-menu"].tap()
        app.buttons["open-files"].waitToExist()
        XCTAssertFalse(app.buttons["view-menu"].exists)
    }

    /// Guards against a pinch right after switching displays doing nothing until the pointer moves.
    @MainActor
    func testPinchRightAfterSwitchingDisplays() {
        let app = XCUIApplication.marionette(scenario: "two-displays", autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "zoom"))
        let first = app.remoteDisplay.value as? String ?? ""
        app.openViewMenu()
        app.buttons["External Display"].firstMatch.waitToExist().tap()
        // The other display is a different size, so the report changes once it is showing.
        XCTAssertTrue(waitForRemoteDisplayValue(app) { $0 != first }, "the display did not switch")
        let zoom = { (value: String) in value.components(separatedBy: ", ").first { $0.hasPrefix("zoom") } }
        let before = zoom(app.remoteDisplay.value as? String ?? "")
        app.remoteDisplay.pinch(withScale: 2.5, velocity: 2)
        XCTAssertTrue(waitForRemoteDisplayValue(app) { zoom($0) != before }, "the pinch did not zoom: \(app.remoteDisplay.value ?? "")")
    }

    /// Waits until the remote display's accessibility value passes the test.
    @MainActor
    private func waitForRemoteDisplayValue(_ app: XCUIApplication, timeout: TimeInterval = 10, _ test: @escaping (String) -> Bool) -> Bool {
        let predicate = NSPredicate { object, _ in test((object as? XCUIElement)?.value as? String ?? "") }
        return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: app.remoteDisplay)], timeout: timeout) == .completed
    }

    @MainActor
    func testSettingsInputAndClipboard() {
        let app = XCUIApplication.marionette()
        app.buttons["computer-Studio Mac"].waitToExist()
        openLibraryMenuItem(app, "Settings")
        let natural = app.switches["natural-scrolling"].waitToExist()
        XCTAssertEqual(natural.value as? String, "1", "natural scrolling is on by default")
        app.buttons["Automatically"].waitToExist().tap()
        app.buttons["When You Paste"].waitToExist().tap()
        XCTAssertFalse(app.buttons["SSH Keys"].exists, "SSH keys have their own page")
    }

    @MainActor
    func testSSHKeysAreMadeImportedAndListed() {
        let app = XCUIApplication.marionette()
        app.buttons["computer-Studio Mac"].waitToExist()
        openLibraryMenuItem(app, "SSH Keys")
        app.staticTexts["No SSH Keys"].waitToExist()

        // A new key: an older type warns about its strength, and an unnamed key gets a generic name.
        app.buttons["New Key"].firstMatch.waitToExist().tap()
        app.navigationBars["New SSH Key"].waitToExist()
        app.buttons["ssh-key-type"].waitToExist().tap()
        app.buttons["RSA"].waitToExist().tap()
        app.buttons["ssh-key-strength"].waitToExist().tap()
        app.buttons["1024"].waitToExist().tap()
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "A 1024-bit RSA key can be broken.")).firstMatch.waitToExist()
        app.buttons["Create"].tap()
        app.element("ssh-key-RSA 1024 Key").waitToExist()
        XCTAssertTrue(app.buttons["Copy Public Key"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "SHA256:")).firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Backed Up"].exists, "backed up, and out of iCloud Keychain, unless chosen")

        // The Secure Enclave keeps a key out of backups and iCloud Keychain.
        app.buttons["add-ssh-key"].tap()
        app.buttons["New Key"].waitToExist().tap()
        app.staticTexts["Storage"].waitToExist().tap()
        let enclave = app.switches["secure-enclave"].waitToExist()
        flip(enclave)
        XCTAssertEqual(app.switches["include-in-backups"].value as? String, "0")
        XCTAssertEqual(app.switches["include-in-icloud"].value as? String, "0")
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "The key is stored in the Secure Enclave")).firstMatch.waitToExist()
        flip(app.switches["require-owner"])
        app.textFields["ssh-key-name"].tap()
        app.textFields["ssh-key-name"].typeText("Enclave")
        app.buttons["Create"].tap()
        app.element("ssh-key-Enclave").waitToExist()
        XCTAssertTrue(app.staticTexts["Secure Enclave · Face ID"].exists)

        // What is not a private key is refused, in the form.
        app.buttons["add-ssh-key"].tap()
        app.buttons["Import Existing Key"].waitToExist().tap()
        app.navigationBars["Import SSH Key"].waitToExist()
        XCTAssertFalse(app.buttons["Import"].isEnabled, "nothing pasted yet")
        XCTAssertTrue(app.buttons["choose-ssh-key-file"].exists)
        let text = app.textViews["ssh-key-text"].waitToExist()
        text.tap()
        text.typeText("ssh-ed25519 AAAA not-a-private-key")
        app.buttons["Import"].tap()
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "This isn’t an SSH private key.")).firstMatch.waitToExist()
        app.buttons["Cancel"].tap()

        app.buttons["Known Hosts"].waitToExist().tap()
        app.staticTexts["No Known Hosts"].waitToExist()
    }

    @MainActor
    func testPasswordSecurityKeepsPasswordsOnThisDevice() {
        let app = XCUIApplication.marionette()
        app.buttons["computer-Studio Mac"].waitToExist().press(forDuration: 1.0)
        app.buttons["Edit"].waitToExist().tap()
        app.staticTexts["Password Security"].waitToExist().tap()
        let owner = app.switches["require-owner"].waitToExist()
        let backups = app.switches["include-in-backups"]
        XCTAssertEqual(owner.value as? String, "0")
        XCTAssertEqual(backups.value as? String, "1")
        XCTAssertFalse(app.switches["include-in-icloud"].exists, "passwords stay out of iCloud Keychain")
        flip(owner)
        XCTAssertEqual(owner.value as? String, "1")
        XCTAssertEqual(backups.value as? String, "1", "Face ID and backups go together")

        // Without a password there is nothing to keep.
        let password = app.secureTextFields["password"]
        password.tap()
        password.press(forDuration: 1.2)
        if app.menuItems["Select All"].waitForExistence(timeout: 2) { app.menuItems["Select All"].tap() }
        password.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertFalse(app.switches["require-owner"].isEnabled)
    }

    /// Taps a switch where its control is: tapping a form row's title does not toggle it.
    @MainActor
    private func flip(_ toggle: XCUIElement) {
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    }

    @MainActor
    private func openLibraryMenuItem(_ app: XCUIApplication, _ title: String) {
        if !app.buttons[title].exists { app.buttons["More"].firstMatch.tap() }
        app.buttons[title].waitToExist().tap()
    }

    /// A hardware keyboard's combinations go to the remote machine as key codes, not as text.
    @MainActor
    func testHardwareKeyCombination() {
        let app = XCUIApplication.marionette(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        // A plain key first: on the iOS 26.1 simulator the first ⌘ combination XCUITest types after a
        // launch never reaches the app.
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"), "the remote display takes hardware keys: \(app.remoteDisplay.value ?? "")")
        app.typeFirstHardwareKey()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 key presses"))
        app.typeKey("a", modifierFlags: .command)
        // ⌘ down and A down: two more key presses, and nothing more typed.
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "3 key presses"))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “b”"))
    }

    /// This device's clipboard goes to the remote computer when the user pastes: with the system
    /// paste control on the keyboard bar, then with ⌘V on a hardware keyboard.
    ///
    /// The clipboard is set by this runner, so to the app it is another app's. The system paste
    /// control hands it over without iOS asking. ⌘V and the strip's own paste glyph read it in the
    /// press; on iOS 26.1 such a read, triggered by XCUITest, can block the app's main thread until
    /// the test times out, so the ⌘V half runs on iOS 27 and later.
    @MainActor
    func testClipboardHardwarePasteAndPasteControl() {
        let app = XCUIApplication.marionette(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        // The simulated Mac puts something on the clipboard as it connects; let that land first.
        Thread.sleep(forTimeInterval: 2)
        XCTAssertFalse(app.element("clipboard-changed").exists, "a remote copy is not news")

        // A plain key first: on a freshly booted simulator the first ⌘ combination XCUITest types is
        // dropped before it reaches the app.
        app.typeFirstHardwareKey()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 key presses"))

        UIPasteboard.general.string = "from the phone"
        app.element("clipboard-changed").waitToExist(10)
        app.showInputPanel("System Keyboard")
        app.element("accessory-paste").waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clipboard sends"))
        // ⌘ down, then V down: the paste reached the Mac as ⌘V.
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "3 key presses"))
        XCTAssertTrue(app.element("clipboard-changed").waitForNonExistence(timeout: 5))
        app.element("accessory-dismiss").tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10))

        guard #available(iOS 27, *) else { return }
        // The remote display takes the hardware keyboard back from the system keyboard's field a
        // moment after that has gone; a key pressed before then is lost.
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        app.typeKey("v", modifierFlags: .command)
        // The simulator loses a hardware key now and then. Pressed again only if nothing at all
        // arrived: a ⌘V that came as keys without the clipboard is a failure, not a lost key.
        if !app.waitForRemoteDisplay(containing: "2 clipboard sends", timeout: 5),
           (app.remoteDisplay.value as? String ?? "").contains("3 key presses") {
            app.typeKey("v", modifierFlags: .command)
        }
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "2 clipboard sends"), "\(app.remoteDisplay.value ?? "")")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "5 key presses"), "\(app.remoteDisplay.value ?? "")")
        XCTAssertFalse(app.element("clipboard-changed").exists)
    }

    @MainActor
    func testFilesBrowseAndDownload() {
        let app = XCUIApplication.marionette(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.buttons["more-menu"].waitToExist().tap()
        app.buttons["open-files"].waitToExist().tap()
        // The simulated Mac's home folder.
        app.element("file-Documents").waitToExist().tap()
        app.element("file-Readme.txt").waitToExist().tap()
        let transfer = app.element("transfer-Readme.txt").waitToExist()
        let saved = NSPredicate(format: "label CONTAINS %@", "Saved to Files")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: saved, object: transfer)], timeout: 15), .completed)
        app.buttons["files-up"].tap()
        app.element("file-Documents").waitToExist()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.remoteDisplay.waitForExistence(timeout: 5))
    }

    @MainActor
    func testAppShortcutsFromAHardwareKeyboard() {
        let app = XCUIApplication.marionette(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        // A plain key first: the simulator drops the first modified key after a launch.
        app.typeFirstHardwareKey()

        // ⌃⌥⌘F is the app's own: full screen, and the Mac never sees an F.
        let chord: XCUIElement.KeyModifierFlags = [.control, .option, .command]
        app.typeKey("f", modifierFlags: chord)
        app.buttons["exit-full-screen"].waitToExist()
        XCTAssertFalse(app.buttons["enter-full-screen"].exists)
        app.typeKey("f", modifierFlags: chord)
        app.buttons["enter-full-screen"].waitToExist()
        // ⌃⌥⌘K presses the keyboard control: the on-screen input from Settings comes, then goes.
        app.typeKey("k", modifierFlags: chord)
        XCTAssertEqual(app.buttons["input-panel"].waitToExist().value as? String, "System Keyboard")
        app.typeKey("k", modifierFlags: chord)
        XCTAssertEqual(app.buttons["input-panel"].waitToExist().value as? String, "Hidden")
        XCTAssertTrue((app.remoteDisplay.value as? String ?? "").contains("typed “b”,"), "only the b was typed at the Mac: \(app.remoteDisplay.value ?? "")")

        // Any other combination is the Mac's, ⌘ ones included: ⌘W closes a window there, not this session.
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(app.remoteDisplay.exists)
        app.buttons["close-session"].waitToExist()

        // ⌃⌥⌘W disconnects; in the library the usual ⌘N adds a computer.
        app.typeKey("w", modifierFlags: chord, until: app.buttons["computer-Studio Mac"])
        app.typeKey("n", modifierFlags: .command, until: app.textFields["address"])
    }

    @MainActor
    func testLibraryShortcutsFromAHardwareKeyboard() {
        let app = XCUIApplication.marionette()
        app.buttons["computer-Studio Mac"].waitToExist()
        // ⌘N first: iOS has no use of its own for it, so it can be pressed again when the simulator
        // loses the first key after a launch.
        app.typeKey("n", modifierFlags: .command, until: app.textFields["address"])
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.textFields["address"].waitForNonExistence(timeout: 5))
        // iOS sometimes takes ⌘, for itself and opens the Settings app at its top level: about half
        // the time on the iPhone 17 simulator, now and then on the iPad Pro (both iOS 27.0). Not yet
        // checked on a device.
        XCTExpectFailure("iOS can take ⌘, and open the Settings app", options: .nonStrict())
        addTeardownBlock { @MainActor in XCUIApplication(bundleIdentifier: "com.apple.Preferences").terminate() }
        app.typeKey(",", modifierFlags: .command)
        app.switches["natural-scrolling"].waitToExist()
    }

    @MainActor
    func testInAWindowTheSessionIsAlwaysFullScreen() {
        let app = XCUIApplication.marionette(autoConnect: true, extra: ["-MarionetteWindowed"])
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        // No title bar, and nothing that leaves full screen: the session is the window.
        app.buttons["more-menu"].waitToExist()
        XCTAssertFalse(app.buttons["enter-full-screen"].exists)
        XCTAssertFalse(app.buttons["close-session"].exists && app.buttons["close-session"].isHittable)
        XCTAssertFalse(app.buttons["exit-full-screen"].exists)
        app.buttons["scale-to-fit"].waitToExist()
        XCTAssertFalse(app.buttons["Full Screen"].exists)
        app.buttons["more-menu"].waitToExist().tap()
        app.buttons["Disconnect"].waitToExist().tap()
        app.buttons["computer-Studio Mac"].waitToExist()
    }

    @MainActor
    func testControlStripOpensToTheLeftOfButtonsThatStay() {
        // Upright, the strip is on the deck and has nothing to switch.
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication.marionette(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let mode = app.buttons["toggle-input-mode"].waitToExist()
        let keyboard = app.buttons["input-panel"].waitToExist()
        let handle = app.buttons["expand-controls"].waitToExist()
        XCTAssertFalse(app.buttons["more-menu"].exists)
        XCTAssertFalse(app.buttons["floating-input-mode"].exists)

        // From the top: fold button, touch mode, keyboard, halfway down the right edge.
        let (foldFrame, modeFrame, keyboardFrame) = (handle.frame, mode.frame, keyboard.frame)
        XCTAssertLessThan(foldFrame.maxY, modeFrame.minY)
        XCTAssertLessThanOrEqual(modeFrame.maxY, keyboardFrame.minY)
        XCTAssertEqual(foldFrame.midX, modeFrame.midX, accuracy: 1)
        XCTAssertEqual(modeFrame.midX, keyboardFrame.midX, accuracy: 1)
        XCTAssertEqual((foldFrame.minY + keyboardFrame.maxY) / 2, app.frame.midY, accuracy: 8)
        XCTAssertGreaterThan(keyboardFrame.midX, app.frame.midX)

        handle.tap()
        app.buttons["more-menu"].waitToExist()
        let collapse = app.buttons["collapse-controls"].waitToExist()
        XCTAssertLessThan(app.element("control-strip").frame.maxX, collapse.frame.minX)
        XCTAssertEqual(collapse.frame.midX, foldFrame.midX, accuracy: 1)
        XCTAssertEqual(collapse.frame.midY, foldFrame.midY, accuracy: 1)
        XCTAssertEqual(mode.frame, modeFrame)
        XCTAssertEqual(keyboard.frame, keyboardFrame)
        collapse.tap()
        XCTAssertTrue(app.buttons["more-menu"].waitForNonExistence(timeout: 5))

        keyboard.tap()
        app.element("keyboard-accessory").waitToExist()
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertLessThanOrEqual(keyboard.frame.maxY, app.element("keyboard-accessory").frame.minY)
        XCTAssertGreaterThanOrEqual(app.buttons["expand-controls"].frame.minY, 0)
        // None of this clicks anything on the Mac.
        XCTAssertTrue((app.remoteDisplay.value as? String ?? "").contains("0 clicks"))
    }

    @MainActor
    func testDeckTrackpadAndMacKeyboard() throws {
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication.marionette(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        try app.turnToLandscape()

        app.showInputPanel("Mac Keyboard")
        // The keys stand at the bottom edge; whatever they leave is trackpad, never over one.
        let trackpad = app.element("deck-trackpad").waitToExist()
        XCTAssertFalse(trackpad.frame.intersects(app.element("mac-key-a").frame))
        trackpad.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clicks"))
        let command = app.element("mac-keyboard").descendants(matching: .any).matching(identifier: "modifier-command").firstMatch
        command.waitToExist()
        command.tap()
        XCTAssertEqual(command.value as? String, "On for the next key")
        command.tap()
        XCTAssertEqual(command.value as? String, "Locked")
        command.tap()
        XCTAssertEqual(command.value as? String, "Off")
        app.element("mac-key-a").tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “a”"))
        let shift = app.element("mac-keyboard").descendants(matching: .any).matching(identifier: "modifier-shift").firstMatch
        shift.tap()
        app.element("mac-key-a").tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “aA”"))
        XCTAssertEqual(shift.value as? String, "Off", "a one-shot modifier is used up by the key")
        app.showInputPanel("Hidden")
        XCTAssertTrue(app.element("mac-keyboard").waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testFoldedLikeALaptopTheLowerPaneFollowsTheKeyboardControl() {
        let app = XCUIApplication.marionette(autoConnect: true, extra: ["-MarionetteFoldOverride", "docked"])
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        // Docked, the strip folds itself away, and nothing at the bottom becomes the Mac keyboard.
        app.buttons["expand-controls"].waitToExist()
        XCTAssertFalse(app.buttons["collapse-controls"].exists)
        app.element("mac-keyboard").waitToExist()
        app.showControls()
        let panel = app.buttons["input-panel"].waitToExist()
        XCTAssertEqual(panel.value as? String, "Mac Keyboard")
        // The pointer control is about the picture alone.
        app.buttons["toggle-input-mode"].tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "trackpad mode"))
        XCTAssertTrue(app.element("mac-keyboard").exists)
        panel.tap()
        XCTAssertTrue(app.element("mac-keyboard").waitForNonExistence(timeout: 5))
        app.element("deck-trackpad").waitToExist()
        // The trackpad's own button brings the keys back, as the keyboard control does.
        app.buttons["show-mac-keyboard"].waitToExist().tap()
        app.element("mac-keyboard").waitToExist()
        XCTAssertEqual(panel.value as? String, "Mac Keyboard")
        XCTAssertFalse(app.buttons["show-mac-keyboard"].exists)
        panel.tap()
        XCTAssertTrue(app.element("mac-keyboard").waitForNonExistence(timeout: 5))
        // A long press lists all four; the two the pane cannot hold cannot be chosen.
        panel.press(forDuration: 1.0)
        let system = app.buttons["System Keyboard"].firstMatch.waitToExist()
        XCTAssertFalse(system.isEnabled)
        XCTAssertFalse(app.buttons["Hidden"].firstMatch.isEnabled)
        XCTAssertTrue(app.buttons["Mac Keyboard"].firstMatch.isEnabled)
        app.buttons["Mac Keyboard"].firstMatch.tap()
        app.element("mac-keyboard").waitToExist()
    }

    /// On its side an iPhone's deck is short and wide, and gives a column beside the keys to the
    /// trackpad; an iPad's has a band under them.
    @MainActor
    func testTheTrackpadBesideTheMacKeyboardGrowsOverTheKeysWhileAFingerCrossesThem() throws {
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication.marionette(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        try app.turnToLandscape()

        app.showInputPanel("Mac Keyboard")
        app.element("mac-keyboard").waitToExist()
        let trackpad = app.element("deck-trackpad").waitToExist()
        XCTAssertFalse(trackpad.frame.intersects(app.element("mac-key-a").frame), "the trackpad is beside the keys")
        trackpad.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clicks"))
        app.element("mac-key-a").tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “a”"))

        // From the trackpad into the keys and up again there: the pointer goes with the finger, and
        // no key is pressed where it lifts.
        let start = trackpad.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: app.element("mac-key-g").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “a”,"), "\(app.remoteDisplay.value ?? "")")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 1 clicks"), "\(app.remoteDisplay.value ?? "")")
        // With the finger up the keys are keys again.
        app.element("mac-key-g").tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “ag”"), "\(app.remoteDisplay.value ?? "")")
    }

    /// On its side the Mac keyboard goes to the left, the right or all along the bottom edge, and the
    /// room beside it is trackpad.
    @MainActor
    func testTheMacKeyboardGoesWhereItsMenuPutsIt() throws {
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication.marionette(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        try app.turnToLandscape()
        let control = app.buttons["input-panel"].waitToExist()
        func place(_ title: String) -> CGRect {
            control.press(forDuration: 1.0)
            app.buttons[title].firstMatch.waitToExist().tap()
            Thread.sleep(forTimeInterval: 1)
            return app.element("mac-keyboard").waitToExist().frame
        }
        control.press(forDuration: 1.0)
        app.buttons["Hidden"].firstMatch.waitToExist()
        XCTAssertFalse(app.buttons["Trackpad"].exists, "the trackpad comes with the keyboard")
        app.buttons["Hidden"].firstMatch.tap()

        let left = place("Mac Keyboard (Left)"), right = place("Mac Keyboard (Right)"), full = place("Mac Keyboard (Full Width)")
        XCTAssertLessThan(left.minX, right.minX)
        XCTAssertLessThan(left.maxX, right.maxX)
        XCTAssertEqual(left.width, right.width, accuracy: 1)
        XCTAssertGreaterThan(full.width, left.width)
        XCTAssertEqual(left.maxY, full.maxY, accuracy: 1)
        XCTAssertTrue((app.remoteDisplay.value as? String ?? "").contains("0 clicks"))
    }

    /// Upright the fold button and the keyboard are in the trackpad's top right corner, off the picture,
    /// and stay there; the rest of the controls open to their left.
    @MainActor
    func testUprightTheButtonsAreInTheTrackpadsCorner() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication.marionette(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let keyboard = app.buttons["input-panel"].waitToExist(), fold = app.buttons["expand-controls"].waitToExist()
        Thread.sleep(forTimeInterval: 8)
        XCTAssertTrue(fold.isHittable && keyboard.isHittable, "the buttons do not go away by themselves")
        XCTAssertFalse(app.buttons["toggle-input-mode"].exists)
        let trackpad = app.element("deck-trackpad").waitToExist().frame
        XCTAssertTrue(trackpad.contains(fold.frame) && trackpad.contains(keyboard.frame))
        XCTAssertLessThan(fold.frame.maxX, keyboard.frame.minX)
        XCTAssertEqual(fold.frame.midY, keyboard.frame.midY, accuracy: 1)
        XCTAssertEqual(trackpad.maxX - keyboard.frame.maxX, keyboard.frame.minY - trackpad.minY, accuracy: 2)
        XCTAssertLessThan(keyboard.frame.minY - trackpad.minY, 20)

        let (foldFrame, keyboardFrame) = (fold.frame, keyboard.frame)
        fold.tap()
        app.buttons["more-menu"].waitToExist()
        XCTAssertLessThan(app.element("control-strip").frame.maxX, foldFrame.minX)
        XCTAssertGreaterThanOrEqual(app.element("control-strip").frame.minX, trackpad.minX)
        XCTAssertEqual(app.buttons["collapse-controls"].frame.midY, foldFrame.midY, accuracy: 1)
        XCTAssertEqual(keyboard.frame, keyboardFrame)
        XCTAssertTrue((app.remoteDisplay.value as? String ?? "").contains("0 clicks"))
    }

    /// Upright a keyboard is always up, and the control goes between the system's and the Mac's.
    @MainActor
    func testUprightTheKeyboardControlGoesBetweenTheTwoKeyboards() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication.marionette(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.element("deck-trackpad").waitToExist()
        Thread.sleep(forTimeInterval: 1)
        let control = app.buttons["input-panel"]
        func choose(_ title: String) {
            control.waitToExist().press(forDuration: 1.0)
            let option = app.buttons[title].firstMatch.waitToExist()
            XCTAssertFalse(app.buttons["Hidden"].exists)
            XCTAssertFalse(app.buttons["Mac Keyboard (Left)"].exists)
            option.tap()
        }
        choose("System Keyboard")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.element("mac-keyboard").waitForNonExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 2)
        XCTAssertTrue(app.keyboards.firstMatch.exists, "the keyboard stays up")
        // A finger that slides from the trackpad down to the keyboard gets its room, for as long as it
        // is down.
        let trackpad = app.element("deck-trackpad").waitToExist()
        let height = trackpad.frame.height
        let start = trackpad.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: height)), withVelocity: .default, thenHoldForDuration: 0.5)
        XCTAssertGreaterThan(app.element("deck-trackpad").frame.height, height)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the keyboard comes back")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(app.element("deck-trackpad").frame.height, height, accuracy: 2)
        choose("Mac Keyboard")
        app.element("mac-keyboard").waitToExist()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10))
        app.element("mac-key-a").tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “a”"))
    }

    @MainActor
    func testTurningSidewaysRestoresTheLandscapeKeyboard() throws {
        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication.marionette(autoConnect: true, extra: [
            "-input.defaultPanel", "deckKeyboard",
            "-session.uprightKeyboard", "systemKeyboard",
        ])
        app.remoteDisplay.waitToExist()
        try app.turnToLandscape()
        let keyboard = app.keyboards.firstMatch
        let macKeyboard = app.element("mac-keyboard")
        let control = app.buttons["input-panel"]

        app.showControls()
        let hiddenValue = try XCTUnwrap(control.value as? String)
        XCTAssertFalse(keyboard.exists)
        XCTAssertFalse(macKeyboard.exists)

        func turnUpright() {
            XCUIDevice.shared.orientation = .portrait
            XCTAssertTrue(keyboard.waitForExistence(timeout: 10))
        }

        turnUpright()
        try app.turnToLandscape()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        app.showControls()
        XCTAssertEqual(control.value as? String, hiddenValue)
        XCTAssertFalse(macKeyboard.exists)

        control.tap()
        macKeyboard.waitToExist()
        turnUpright()
        try app.turnToLandscape()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        macKeyboard.waitToExist()
    }

    @MainActor
    func testTheMacKeyboardAcceptsRapidRepeatedTaps() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication.marionette(autoConnect: true, extra: ["-session.uprightKeyboard", "deckKeyboard"])
        let a = app.element("mac-key-a").waitToExist()
        let s = app.element("mac-key-s").waitToExist()
        a.doubleTap()
        s.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "“aas”"))
    }

    /// Pinyin is composed here, over the system keyboard, and only the words chosen for it are typed at
    /// the Mac. Needs a simulator with the Pinyin keyboard.
    @MainActor
    func testAnInputMethodComposesBeforeItTypes() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication.marionette(autoConnect: true, extra: [
            "-session.uprightKeyboard", "systemKeyboard",
            "-AppleLanguages", "(en, zh-Hans)",
        ])
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let keyboard = app.keyboards.firstMatch.waitToExist()
        Thread.sleep(forTimeInterval: 1)
        let composition = app.element("composition")
        let delete = keyboard.descendants(matching: .any).matching(NSPredicate(format: "label ==[c] 'delete' OR label == '删除'")).firstMatch
        let nextKeyboard = app.buttons.matching(NSPredicate(format: "label ==[c] 'next keyboard' OR label == '下一个键盘'")).firstMatch
        for _ in 0..<4 {
            if keyboard.keys["n"].exists {
                keyboard.keys["n"].tap()
                if composition.waitForExistence(timeout: 2) { break }
                delete.tap()
            }
            guard nextKeyboard.exists else { break }
            nextKeyboard.tap()
            Thread.sleep(forTimeInterval: 1)
        }
        try XCTSkipUnless(composition.exists, "the simulator has no Pinyin keyboard")
        // The search for the keyboard may have typed at the Mac.
        let before = app.remoteDisplay.value as? String
        keyboard.keys["i"].tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(app.remoteDisplay.value as? String, before, "letters being composed stay here")
        app.cells["你"].firstMatch.waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "你”,"), "\(app.remoteDisplay.value ?? "")")
        XCTAssertTrue(composition.waitForNonExistence(timeout: 5))

        let chosen = app.remoteDisplay.value as? String
        // Delete takes a letter from the composition before anything from the Mac.
        keyboard.keys["n"].tap()
        composition.waitToExist()
        delete.tap()
        XCTAssertTrue(composition.waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.remoteDisplay.value as? String, chosen)

        // With ⌘ down a letter is a shortcut.
        app.element("modifier-command").tap()
        keyboard.keys["c"].tap()
        XCTAssertTrue(composition.waitForNonExistence(timeout: 2))
        XCTAssertNotEqual(app.remoteDisplay.value as? String, chosen, "⌘C is pressed")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "你”,"), "⌘C types nothing")
    }

    /// The system keyboard's delete key repeats for as long as it is held.
    @MainActor
    func testTheSystemKeyboardsDeleteKeyRepeats() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication.marionette(autoConnect: true, extra: ["-session.uprightKeyboard", "systemKeyboard"])
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let keyboard = app.keyboards.firstMatch.waitToExist()
        Thread.sleep(forTimeInterval: 1)
        app.typeFirstHardwareKey()
        for key in ["c", "d"] { app.typeKey(key, modifierFlags: []) }
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “bcd”"), "\(app.remoteDisplay.value ?? "")")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 3 key presses"))
        keyboard.descendants(matching: .any).matching(NSPredicate(format: "label ==[c] 'delete' OR label == '删除'")).firstMatch.press(forDuration: 2)
        XCTAssertFalse(app.waitForRemoteDisplay(containing: " 4 key presses", timeout: 2), "one delete is all that came")
        XCTAssertFalse(app.waitForRemoteDisplay(containing: " 3 key presses", timeout: 1), "no delete came")
    }

    /// The magnifier enlarges the picture to look at: a drag moves it, and nothing on it clicks.
    @MainActor
    func testTheMagnifierMovesThePictureAndClicksNothing() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication.marionette(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.showControls()
        let button = app.buttons["magnifier"].waitToExist()
        button.tap()
        let map = app.element("magnifier-map").waitToExist()
        XCTAssertEqual(map.value as? String, "2.0×")
        let exit = app.buttons["exit-magnifier"].waitToExist()
        XCTAssertLessThan(map.frame.maxX, exit.frame.minX)
        Thread.sleep(forTimeInterval: 1.5)
        let center = app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        center.tap()
        center.press(forDuration: 0.05, thenDragTo: center.withOffset(CGVector(dx: -80, dy: -30)))
        app.remoteDisplay.pinch(withScale: 1.6, velocity: 1)
        XCTAssertNotEqual(map.value as? String, "2.0×")
        XCTAssertTrue((app.remoteDisplay.value as? String ?? "").contains("0 clicks"))
        exit.tap()
        XCTAssertTrue(map.waitForNonExistence(timeout: 5))
        // The button turns it on and off as well, and off, a tap is a click again.
        button.tap()
        app.element("magnifier-map").waitToExist()
        button.tap()
        XCTAssertTrue(app.element("magnifier-map").waitForNonExistence(timeout: 5))
        center.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clicks"))
    }

    /// Leaving for another app for longer than iOS lets an app linger does not end the session.
    @MainActor
    func testTheSessionStaysConnectedInTheBackground() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication.marionette(autoConnect: true, extra: ["-session.uprightKeyboard", "deckKeyboard"])
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.element("mac-key-a").waitToExist()
        Thread.sleep(forTimeInterval: 1)
        app.element("mac-key-a").tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “a”"))
        let other = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        other.activate()
        defer { other.terminate() }
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10))
        Thread.sleep(forTimeInterval: 45)
        XCTAssertEqual(app.state, .runningBackground, "the app was suspended")
        app.activate()
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        XCTAssertTrue((app.remoteDisplay.value as? String ?? "").contains(" 1 connections"), "it was connected again")
        app.element("mac-key-s").tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “as”"))
    }

    /// Multitasking on iPad notifies every visible app about another app's keyboard and may not
    /// notify when that app leaves; returning from another app that used the system keyboard, and
    /// rotating afterwards, must leave the stage unobstructed.
    @MainActor
    func testAnotherAppsSystemKeyboardDoesNotObstructTheStage() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("multi-app keyboard notifications: iPad only") }
        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication.marionette(autoConnect: true, extra: ["-input.defaultPanel", "deckKeyboard"])
        app.remoteDisplay.waitToExist()
        try app.turnToLandscape()

        let strip = app.buttons["expand-controls"].waitToExist()
        let initialStripMidY = strip.frame.midY
        XCTAssertFalse(app.element("deck-trackpad").exists)

        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        safari.activate()
        defer { safari.terminate() }
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 10))
        let address = safari.textFields["Address"].firstMatch
        let capsule = safari.buttons["TabBarItemTitle"].firstMatch
        let search = safari.searchFields.firstMatch
        if capsule.waitForExistence(timeout: 5) {
            capsule.tap()
        } else if address.waitForExistence(timeout: 3) {
            address.tap()
        } else if search.waitForExistence(timeout: 3) {
            search.tap()
        } else {
            safari.textFields.firstMatch.waitToExist(5).tap()
        }
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCTAssertTrue(
            safari.keyboards.firstMatch.waitForExistence(timeout: 8) || springboard.keyboards.firstMatch.waitForExistence(timeout: 2),
            "Safari should bring up the system keyboard"
        )

        app.activate()
        app.remoteDisplay.waitToExist()
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertFalse(app.element("deck-trackpad").exists, "another app's keyboard should not show the stage's trackpad surround")
        XCTAssertEqual(strip.frame.midY, initialStripMidY, accuracy: 8, "the control strip should stay centred")

        XCUIDevice.shared.orientation = .portrait
        app.element("mac-keyboard").waitToExist()
        try app.turnToLandscape()
        XCTAssertFalse(app.element("deck-trackpad").exists, "rotating back should not leave a phantom keyboard obstruction")
        XCTAssertEqual(strip.frame.midY, initialStripMidY, accuracy: 8, "the control strip should stay centred after rotating")
    }
}
