import StoreKitTest
import XCTest

/// Walks through the app with the simulated cameras, and keeps a screenshot of every screen.
@MainActor
final class ScreensTest: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
        app.launchEnvironment["SIMULATED_CAMERAS"] = "1"
        // Xcode 27 logs a line for every element it looks at, and the app waits while Xcode takes them.
        app.launchEnvironment["OS_ACTIVITY_DT_MODE"] = "NO"
        // As if these brands had been added.
        app.launchArguments = ["-brands", "x30,d5300,gx8"]
        // The test before this one may have run on the same simulator.
        app.launchEnvironment["TEST_RUN"] = UUID().uuidString
        app.resetAuthorizationStatus(for: .photos)
    }

    override func tearDown() async throws {
        if (testRun?.totalFailureCount ?? 0) > 0 { shot("99-failed") }
    }

    /// A busy computer can miss the first one, or take it for a tap, which opens the photo.
    private func longPress(_ item: XCUIElement, until button: XCUIElement) {
        for _ in 0..<3 where !button.exists {
            item.press(forDuration: 1.5)
            if !button.waitForExistence(timeout: 5), !item.exists { app.navigationBars.buttons.firstMatch.tap() }
        }
        XCTAssert(button.exists)
    }

    /// The simulator can also lose a tap on what a menu offers, which leaves the menu open.
    private func choose(_ name: String) {
        let button = app.buttons[name]
        XCTAssert(button.exists, "\(name) isn't in the menu")
        for _ in 0..<3 where button.exists {
            button.tap()
            _ = button.waitForNonExistence(timeout: 5)
        }
        XCTAssertFalse(button.exists, "\(name) stays open")
    }

    /// A busy simulator can lose the tap that opens the menu.
    private func chooseLayerOption(_ name: String) {
        for _ in 0..<3 where !app.buttons[name].exists {
            app.buttons["Layer options"].tap()
            _ = app.buttons[name].waitForExistence(timeout: 10)
        }
        choose(name)
    }

    private func shot(_ name: String, settles: Bool = true) {
        // Lets animations and thumbnails settle.
        if settles { Thread.sleep(forTimeInterval: 1.5) }
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    /// Just below the editor's top buttons, where it's black until a wide photo with a bright sky is zoomed in.
    /// The photo's frame can't tell, since it's the same at any zoom.
    private func brightnessAbovePhoto() -> Double {
        brightness(at: CGPoint(x: app.frame.midX, y: app.buttons["Cancel"].firstMatch.frame.maxY + 30))
    }

    /// The large title is part of the page. Scrolling brings a small one to the left of the bar.
    private func checkTitle(_ name: String, scrolls: Bool) {
        let title = app.scrollViews.staticTexts[name].firstMatch
        // iOS gives the empty middle of the bar the title's name too, on a single point.
        func small() -> XCUIElement? { app.navigationBars[name].staticTexts.matching(identifier: name).allElementsBoundByIndex.first { $0.frame.width > 5 } }
        XCTAssert(title.waitForExistence(timeout: 10))
        XCTAssertLessThan(title.frame.minX, 30)
        XCTAssertGreaterThan(title.frame.height, 30)
        XCTAssertGreaterThanOrEqual(title.frame.minY, app.navigationBars[name].frame.maxY - 10)
        XCTAssertNil(small())
        shot("97-title-\(name)")
        guard scrolls else { return }
        app.swipeUp()
        wait(for: [expectation(for: NSPredicate { _, _ in small() != nil }, evaluatedWith: nil)], timeout: 10)
        XCTAssertLessThan(small()?.frame.minX ?? 1000, 40)
        shot("98-title-\(name)-scrolled")
    }

    /// The tick of a chosen photo is orange.
    private func checkTick(on photo: XCUIElement) {
        let screen = app.screenshot().image
        let scale = CGFloat(screen.cgImage!.width) / app.frame.width
        // Beside the check mark, inside the circle.
        let spot = screen.cgImage!.cropping(to: CGRect(x: (photo.frame.maxX - 24) * scale, y: (photo.frame.maxY - 22) * scale, width: 2, height: 2))!
        var pixel: [UInt8] = [0, 0, 0, 0]
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(spot, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssert(pixel[0] > 200 && (100...190).contains(pixel[1]) && pixel[2] < 110, "The tick is \(pixel)")
    }

    private func brightness(at place: CGPoint) -> Double {
        let screen = app.screenshot().image
        let scale = CGFloat(screen.cgImage!.width) / app.frame.width
        let spot = screen.cgImage!.cropping(to: CGRect(x: place.x * scale, y: place.y * scale, width: 4, height: 4))!
        var pixel: UInt8 = 0
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
        context.draw(spot, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Double(pixel) / 255
    }

    private func photo(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    }

    /// The editor shows its tools before the photo is open, and ignores taps until then.
    private func waitUntilEnabled(_ button: XCUIElement) {
        wait(for: [expectation(for: NSPredicate(format: "exists == true AND isEnabled == true"), evaluatedWith: button)], timeout: 60)
    }

    private func save(_ choice: String) {
        app.buttons["Save"].tap()
        // A tap is lost while the menu still opens.
        XCTAssert(app.buttons[choice].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        choose(choice)
        // The simulator draws photos about 20 times slower than the Mac it runs on, and large ones take a minute.
        XCTAssert(app.buttons["Cancel"].waitForNonExistence(timeout: 180))
    }

    private func allowPhotos() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["Allow Full Access"].firstMatch
        // iOS 27 lists the button twice. A new simulator always asks, but a busy one can take a while to show it.
        XCTAssert(allow.waitForExistence(timeout: 120))
        // It can also lose the tap, which leaves the question open.
        for _ in 0..<4 where allow.exists {
            allow.tap()
            _ = allow.waitForNonExistence(timeout: 10)
        }
        XCTAssertFalse(allow.exists)
    }

    func testX30DownloadAndLibrary() {
        app.launch()
        XCTAssert(app.buttons["Connect to Fujifilm"].waitForExistence(timeout: 20))
        shot("01-cameras")
        app.buttons["Fujifilm options"].tap()
        app.buttons["How to connect"].tap()
        shot("02-help")
        app.buttons["Done"].firstMatch.tap()

        app.buttons["Connect to Fujifilm"].tap()
        XCTAssert(photo("DSCF2350").waitForExistence(timeout: 30))
        shot("03-gallery")

        photo("DSCF2350").tap()
        XCTAssert(app.buttons["Download"].waitForExistence(timeout: 10))
        shot("04-viewer")
        app.buttons["Photo details"].tap()
        XCTAssert(app.staticTexts["Shutter speed"].waitForExistence(timeout: 20))
        shot("28-camera-details")
        app.swipeUp()
        shot("29-more-details")
        closeDetails()
        app.navigationBars.buttons.firstMatch.tap()

        app.buttons["Select"].tap()
        // A long press shows the photo larger, and its button selects it.
        for _ in 0..<3 {
            photo("DSCF2349").press(forDuration: 1.5)
            if app.buttons["Select photo"].waitForExistence(timeout: 10) { break }
            // A busy computer can turn it into a tap, which selects the photo.
            if app.navigationBars["1 selected"].exists { photo("DSCF2349").tap() }
        }
        XCTAssert(app.buttons["Select photo"].exists)
        shot("16-long-press")
        app.buttons["Select photo"].tap()
        XCTAssert(app.navigationBars["1 selected"].waitForExistence(timeout: 10))
        for name in ["DSCF2348", "DSCF2347"] { photo(name).tap() }
        shot("05-selected")
        app.buttons["Download"].tap()
        allowPhotos()
        let saved = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '3 photos saved'")).firstMatch
        XCTAssert(saved.waitForExistence(timeout: 30))
        shot("06-saved")

        app.navigationBars.buttons.firstMatch.tap()
        app.tabBars.buttons["Library"].tap()
        let photos = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo,'"))
        XCTAssert(photos.firstMatch.waitForExistence(timeout: 15))
        XCTAssertEqual(photos.count, 3)

        app.buttons["Filter and group"].tap()
        app.buttons["Camera"].tap()
        XCTAssert(app.staticTexts["Fujifilm X30"].waitForExistence(timeout: 20))
        shot("20-by-camera")
        photos.firstMatch.tap()
        XCTAssert(app.buttons["Delete"].waitForExistence(timeout: 20))
        app.scrollViews["Photo"].firstMatch.swipeUp()
        XCTAssert(app.staticTexts["Shutter speed"].waitForExistence(timeout: 10))
        shot("21-photo-details")
        app.swipeDown(velocity: .fast)
        XCTAssert(app.staticTexts["Shutter speed"].waitForNonExistence(timeout: 10))
        shot("22-library-viewer")
        app.navigationBars.buttons.firstMatch.tap()

        XCTAssert(app.buttons["New album"].waitForExistence(timeout: 10))
        app.buttons["New album"].tap()
        app.textFields["Name"].typeText("Mountains")
        shot("66-new-album")
        app.buttons["Create"].tap()
        XCTAssert(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Mountains'")).firstMatch.waitForExistence(timeout: 10))
        app.buttons["Select"].tap()
        photos.element(boundBy: 0).tap()
        // While selecting, a long press shows the photo larger, as with a camera.
        longPress(photos.element(boundBy: 1), until: app.buttons["Select photo"])
        shot("61-library-long-press-selecting")
        app.buttons["Select photo"].tap()
        XCTAssert(app.navigationBars["2 selected"].waitForExistence(timeout: 10))
        shot("07-library-selecting")
        // A chosen one has no menu, since holding it is for dragging.
        photos.element(boundBy: 1).tap()
        XCTAssert(app.navigationBars["1 selected"].waitForExistence(timeout: 10))
        photos.element(boundBy: 1).tap()
        XCTAssert(app.navigationBars["2 selected"].waitForExistence(timeout: 10))
        app.buttons["Add to album"].tap()
        XCTAssert(app.navigationBars["Add to album"].waitForExistence(timeout: 10))
        shot("50-album-picker")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Mountains'")).allElementsBoundByIndex.last { $0.isHittable }?.tap()
        let album = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Mountains' AND label CONTAINS '2 photos'")).firstMatch
        XCTAssert(album.waitForExistence(timeout: 10))
        shot("08-library")
        album.tap()
        XCTAssert(app.navigationBars["Mountains"].waitForExistence(timeout: 10))
        shot("09-album")
        app.buttons["Album options"].tap()
        XCTAssert(app.buttons["Delete album"].waitForExistence(timeout: 10))
        shot("62-album-options")
        app.buttons["Rename album"].tap()
        app.textFields["Name"].typeText(" 2")
        app.buttons["Save"].tap()
        XCTAssert(app.navigationBars["Mountains 2"].waitForExistence(timeout: 15))
        longPress(photos.firstMatch, until: app.buttons["Remove from album"])
        shot("63-photo-options")
        app.buttons["Remove from album"].tap()
        wait(for: [expectation(for: NSPredicate(format: "count == 1"), evaluatedWith: photos)], timeout: 20)
        app.navigationBars.buttons.firstMatch.tap()
        let renamed = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Mountains 2'")).firstMatch
        XCTAssert(renamed.waitForExistence(timeout: 10))
        longPress(renamed, until: app.buttons["Delete album"])
        shot("64-album-long-press")
        app.buttons["Delete album"].tap()
        // Only iOS asks, not the app too.
        let sure = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Delete"]
        XCTAssert(sure.waitForExistence(timeout: 30))
        shot("65-delete-album")
        XCTAssertEqual(app.alerts.count, 0)
        sure.tap()
        XCTAssert(renamed.waitForNonExistence(timeout: 20))
        let before = photos.count

        // iOS asks before anything is deleted, and the next photo takes its place.
        photos.firstMatch.tap()
        XCTAssert(app.buttons["Delete"].waitForExistence(timeout: 10))
        app.buttons["Delete"].tap()
        XCTAssert(sure.waitForExistence(timeout: 30))
        sure.tap()
        XCTAssert(sure.waitForNonExistence(timeout: 30))
        shot("47-after-deleting")
        app.navigationBars.buttons.firstMatch.tap()
        let one = expectation(for: NSPredicate(format: "count == \(before - 1)"), evaluatedWith: photos)
        wait(for: [one], timeout: 20)
    }

    /// A photo swiped away before it was there once stayed black, without a loader.
    func testSwipingDuringADownload() {
        app.launch()
        XCTAssert(app.buttons["Connect to Fujifilm"].waitForExistence(timeout: 20))
        app.buttons["Connect to Fujifilm"].tap()
        XCTAssert(photo("DSCF2350").waitForExistence(timeout: 30))
        photo("DSCF2350").tap()
        XCTAssert(app.buttons["Download"].waitForExistence(timeout: 10))
        app.buttons["Download"].tap()
        allowPhotos()
        for _ in 0..<3 { app.swipeLeft(velocity: .fast) }
        for _ in 0..<2 { app.swipeRight(velocity: .fast) }
        let loader = app.activityIndicators.firstMatch
        for number in 1...4 {
            XCTAssert(loader.waitForNonExistence(timeout: 30))
            // This stands where a photo is missing.
            XCTAssertFalse(app.buttons["Try again"].exists)
            shot("125-after-swiping-\(number)")
            if number.isMultiple(of: 2) { app.swipeRight(velocity: .fast) } else { app.swipeLeft(velocity: .fast) }
        }
    }

    func testVideo() {
        app.launch()
        XCTAssert(app.buttons["Connect to Fujifilm"].waitForExistence(timeout: 20))
        app.buttons["Connect to Fujifilm"].tap()
        XCTAssert(photo("DSCF2345").waitForExistence(timeout: 30))
        XCTAssert(photo("DSCF2345").label.hasSuffix("video"))
        photo("DSCF2345").tap()
        XCTAssert(app.buttons["Download to play"].waitForExistence(timeout: 20))
        shot("17-video")
        app.buttons["Download to play"].tap()
        allowPhotos()
        // It starts by itself once it is saved.
        XCTAssert(app.buttons["Done"].firstMatch.waitForExistence(timeout: 60))
        shot("23-playing-from-camera")
        app.buttons["Done"].firstMatch.tap()
        XCTAssert(app.buttons["Play"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssert(app.buttons["Select"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        app.tabBars.buttons["Library"].tap()
        let video = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Video,'")).firstMatch
        XCTAssert(video.waitForExistence(timeout: 15))
        shot("18-library-video")
        video.tap()
        XCTAssert(app.buttons["Play video"].waitForExistence(timeout: 20))
        app.buttons["Play video"].tap()
        XCTAssert(app.buttons["Done"].firstMatch.waitForExistence(timeout: 10))
        shot("19-playing")
    }

    func testGetAllNew() {
        app.launch()
        let get = app.buttons["Get all new"]
        let saved = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'saved'")).firstMatch

        app.buttons["Connect to Fujifilm"].tap()
        XCTAssert(get.waitForExistence(timeout: 30))
        shot("24-get-all-new")
        get.tap()
        XCTAssert(app.buttons["The latest day"].waitForExistence(timeout: 10))
        shot("25-which-photos")
        app.buttons["The latest day"].firstMatch.tap()
        allowPhotos()
        XCTAssert(saved.waitForExistence(timeout: 180))
        shot("26-all-saved")
        // A message can be dragged away.
        saved.swipeDown()
        XCTAssert(saved.waitForNonExistence(timeout: 10))
        // Only what was taken after this counts as new, also after connecting again.
        app.navigationBars.buttons.firstMatch.tap()
        // Going back keeps the camera connected.
        XCTAssert(app.buttons["Open Fujifilm gallery"].waitForExistence(timeout: 10))
        shot("45-still-connected")
        app.buttons["Open Fujifilm gallery"].tap()
        XCTAssert(photo("DSCF2350").waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Fujifilm options"].tap()
        app.buttons["Disconnect"].tap()
        XCTAssert(app.buttons["Connect to Fujifilm"].waitForExistence(timeout: 10))
        app.buttons["Connect to Fujifilm"].tap()
        XCTAssert(photo("DSCF2350").waitForExistence(timeout: 30))
        XCTAssertFalse(get.waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()

        // With this on, connecting is enough.
        app.terminate()
        app.launchArguments += ["-getsNew", "YES"]
        app.launch()
        app.buttons["Connect to Fujifilm"].tap()
        XCTAssert(app.staticTexts["Nothing new on the camera"].waitForExistence(timeout: 40))
        app.navigationBars.buttons.firstMatch.tap()
        app.terminate()
        app.launchArguments.removeLast(2)
        app.launchEnvironment["SLOW_HANDLE"] = "1"
        app.launch()

        // The simulated RAW-only photo may be refused by Photos, which must not stop the rest.
        // The whole card is more than one page of photos, and has no dates.
        app.buttons["Connect to Panasonic"].tap()
        XCTAssert(get.waitForExistence(timeout: 30))
        get.tap()
        XCTAssert(app.buttons["The newest 20"].waitForExistence(timeout: 10))
        app.buttons["Everything on the card"].firstMatch.tap()
        let all = app.staticTexts.matching(NSPredicate(format: "label MATCHES '(59 items saved|58 items saved, 1 left).*'")).firstMatch
        XCTAssert(all.waitForExistence(timeout: 180))
        shot("27-whole-card")
        app.navigationBars.buttons.firstMatch.tap()
        app.tabBars.buttons["Library"].tap()
        checkTitle("Library", scrolls: true)
        // A long list has a handle to drag.
        app.swipeUp()
        let handle = app.descendants(matching: .any)["Scroll handle"].firstMatch
        XCTAssert(handle.waitForExistence(timeout: 10))
        let start = app.coordinate(withNormalizedOffset: .zero)
        let middle = CGVector(dx: handle.frame.maxX - 8, dy: handle.frame.midY)
        start.withOffset(middle).press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: middle.dx, dy: 640)), withVelocity: .slow, thenHoldForDuration: 1)
        shot("108-scroll-handle")
        XCTAssertGreaterThan(handle.frame.midY, 560)
        XCTAssertFalse((handle.value as? String ?? "%").contains("%"), "The handle says \(handle.value ?? "nothing")")
        let down = CGVector(dx: handle.frame.maxX - 8, dy: handle.frame.midY)
        start.withOffset(down).press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: down.dx, dy: 90)), withVelocity: .slow, thenHoldForDuration: 1)
        XCTAssert(app.scrollViews.staticTexts["Library"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertGreaterThan(app.scrollViews.staticTexts["Library"].firstMatch.frame.minY, 60)
        // A pinch leaves what is above the photos alone.
        let albums = app.buttons["New album"].frame
        let photo = photos.firstMatch.frame.width
        photos.element(boundBy: 4).pinch(withScale: 0.6, velocity: -0.5)
        wait(for: [expectation(for: NSPredicate { _, _ in self.photos.firstMatch.frame.width < photo - 10 }, evaluatedWith: nil)], timeout: 10)
        XCTAssertEqual(app.buttons["New album"].frame, albums)
        photos.element(boundBy: 4).pinch(withScale: 1.7, velocity: 0.5)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(app.buttons["New album"].frame, albums)
    }

    func testRawCameras() {
        app.launch()
        for (camera, first) in [("Nikon", "DSC_0776"), ("Panasonic", "DO0058")] {
            let connect = app.buttons["Connect to \(camera)"]
            XCTAssert(connect.waitForExistence(timeout: 20))
            connect.tap()
            if camera == "Panasonic" {
                XCTAssert(app.staticTexts["Check your camera"].waitForExistence(timeout: 20))
                shot("15-check-camera")
            }
            XCTAssert(photo(first).waitForExistence(timeout: 30))
            app.buttons["Select"].tap()
            photo(first).tap()
            XCTAssert(app.buttons["Format, JPEG"].waitForExistence(timeout: 5))
            shot("10-\(camera)")
            app.buttons["Format, JPEG"].tap()
            shot("11-\(camera)-format")
            app.buttons["JPEG"].firstMatch.tap()
            app.navigationBars.buttons.firstMatch.tap()
        }
    }

    /// Two Nikons connect the same way, and the photos say which is which.
    /// The camera hangs up twice, and every photo still arrives.
    func testLostConnection() {
        app.launchEnvironment["SIMULATED_CAMERAS"] = "flaky"
        app.launch()
        app.buttons["Connect to Nikon"].tap()
        XCTAssert(app.buttons["Select"].waitForExistence(timeout: 30))
        app.buttons["Select"].tap()
        app.buttons["Select all"].firstMatch.tap()
        app.buttons["Download"].tap()
        allowPhotos()
        let saved = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '7 items saved'")).firstMatch
        XCTAssert(saved.waitForExistence(timeout: 180))
        shot("46-after-reconnecting")
    }

    /// The message after a download leads to the photo, or to the Library when there are several.
    func testShowDownloads() {
        app.launch()
        app.buttons["Connect to Fujifilm"].tap()
        XCTAssert(photo("DSCF2350").waitForExistence(timeout: 30))
        app.buttons["Select"].tap()
        photo("DSCF2350").tap()
        app.buttons["Download"].tap()
        allowPhotos()
        // On the X30 this message stays, because the copies are smaller.
        XCTAssert(app.buttons["Show"].waitForExistence(timeout: 60))
        shot("110-show-download")
        app.buttons["Show"].tap()
        XCTAssert(app.buttons["Delete"].waitForExistence(timeout: 20))
        shot("111-shown-photo")

        // The camera is still connected.
        app.navigationBars.buttons.firstMatch.tap()
        app.tabBars.buttons["Cameras"].tap()
        XCTAssert(photo("DSCF2349").waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["Show"].exists)
        app.buttons["Select"].tap()
        for name in ["DSCF2349", "DSCF2348"] { photo(name).tap() }
        app.buttons["Download"].tap()
        XCTAssert(app.buttons["Show"].waitForExistence(timeout: 60))
        app.buttons["Show"].tap()
        let photos = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo,'"))
        XCTAssert(photos.element(boundBy: 2).waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["Delete"].exists)
        XCTAssert(app.tabBars.buttons["Library"].isSelected)
        shot("112-shown-library")
    }

    func testCamerasOfABrand() {
        for (kind, model, first) in [("1", "D5300", "DSC_0776"), ("v3", "1 V3", "DSC_0279")] {
            app.launchEnvironment["SIMULATED_CAMERAS"] = kind
            app.launch()
            XCTAssert(app.buttons["Connect to Nikon"].waitForExistence(timeout: 20))
            app.buttons["Connect to Nikon"].tap()
            XCTAssert(app.navigationBars["Nikon \(model)"].waitForExistence(timeout: 30))
            app.buttons["Select"].tap()
            photo(first).tap()
            app.buttons["Download"].tap()
            if kind == "1" { allowPhotos() }
            let saved = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '1 photo saved'")).firstMatch
            XCTAssert(saved.waitForExistence(timeout: 180))
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssert(photo("\(model), 1 photo").waitForExistence(timeout: 20))
        }
        XCTAssert(photo("D5300, 1 photo").exists)
        shot("30-brands")
        photo("1 V3, 1 photo").tap()
        let photos = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo,'"))
        XCTAssert(photos.firstMatch.waitForExistence(timeout: 15))
        XCTAssertEqual(photos.count, 1)
        shot("31-one-camera")
    }

    /// All of it without opening the Library until the end, since that was once the only one to notice.
    func testEmptyingACamera() {
        app.launchEnvironment["NOTICE_SECONDS"] = "120"
        app.launch()
        XCTAssert(app.buttons["Connect to Fujifilm"].waitForExistence(timeout: 20))
        app.buttons["Connect to Fujifilm"].tap()
        XCTAssert(photo("DSCF2350").waitForExistence(timeout: 30))
        app.buttons["Select"].tap()
        for name in ["DSCF2350", "DSCF2349", "DSCF2348"] { photo(name).tap() }
        app.buttons["Download"].tap()
        allowPhotos()
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '3 photos saved'")).firstMatch.waitForExistence(timeout: 60))
        app.navigationBars.buttons.firstMatch.tap()

        // Some of them: the page stays and shows the rest.
        XCTAssert(photo("X30, 3 photos").waitForExistence(timeout: 20))
        photo("X30, 3 photos").tap()
        wait(for: [expectation(for: NSPredicate(format: "count == 3"), evaluatedWith: photos)], timeout: 20)
        let sure = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Delete"]
        func deleteChosen() {
            app.buttons["Delete"].tap()
            XCTAssert(sure.waitForExistence(timeout: 30))
            sure.tap()
            XCTAssert(sure.waitForNonExistence(timeout: 30))
        }
        app.buttons["Select"].tap()
        photos.element(boundBy: 0).tap()
        deleteChosen()
        wait(for: [expectation(for: NSPredicate(format: "count == 2"), evaluatedWith: photos)], timeout: 20)
        shot("120-camera-with-two-left")

        // All of them: back to Cameras, where the camera is gone.
        app.buttons["Select"].tap()
        app.buttons["All"].tap()
        XCTAssert(app.navigationBars["2 selected"].waitForExistence(timeout: 10))
        deleteChosen()
        XCTAssert(app.buttons["Connect to Fujifilm"].waitForExistence(timeout: 20) || app.buttons["Open Fujifilm gallery"].exists)
        XCTAssert(photo("X30, ").waitForNonExistence(timeout: 20))
        shot("121-camera-emptied")

        // Removing the last one leads there too, and can be undone.
        app.buttons["Open Fujifilm gallery"].tap()
        XCTAssert(photo("DSCF2347").waitForExistence(timeout: 30))
        app.buttons["Select"].tap()
        for name in ["DSCF2347", "DSCF2346"] { photo(name).tap() }
        app.buttons["Download"].tap()
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '2 photos saved'")).firstMatch.waitForExistence(timeout: 60))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssert(photo("X30, 2 photos").waitForExistence(timeout: 20))
        photo("X30, 2 photos").tap()
        longPress(photos.firstMatch, until: app.buttons["Remove from Sunpier"])
        app.buttons["Remove from Sunpier"].tap()
        // The message can be swiped away, down and not to a side, also by its empty part next to Undo.
        XCTAssert(app.buttons["Undo"].waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 1)
        let empty = app.buttons["Undo"].coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: -40, dy: 0))
        empty.press(forDuration: 0.05, thenDragTo: empty.withOffset(CGVector(dx: -200, dy: 0)))
        XCTAssertFalse(app.buttons["Undo"].waitForNonExistence(timeout: 1))
        empty.press(forDuration: 0.05, thenDragTo: empty.withOffset(CGVector(dx: 0, dy: 80)))
        XCTAssert(app.buttons["Undo"].waitForNonExistence(timeout: 10))
        wait(for: [expectation(for: NSPredicate(format: "count == 1"), evaluatedWith: photos)], timeout: 20)
        longPress(photos.firstMatch, until: app.buttons["Remove from Sunpier"])
        app.buttons["Remove from Sunpier"].tap()
        XCTAssert(app.buttons["Open Fujifilm gallery"].waitForExistence(timeout: 20))
        XCTAssert(app.buttons["Undo"].waitForExistence(timeout: 5))
        shot("122-undo-on-cameras", settles: false)
        app.buttons["Undo"].tap()
        XCTAssert(photo("X30, 1 photo").waitForExistence(timeout: 20))

        // The last one deleted while it's open.
        photo("X30, 1 photo").tap()
        photos.firstMatch.tap()
        XCTAssert(app.buttons["Delete"].waitForExistence(timeout: 20))
        deleteChosen()
        XCTAssert(app.buttons["Open Fujifilm gallery"].waitForExistence(timeout: 20))
        XCTAssert(photo("X30, ").waitForNonExistence(timeout: 20))
        shot("123-last-one-deleted")
        app.tabBars.buttons["Library"].tap()
        XCTAssert(app.staticTexts["No photos"].waitForExistence(timeout: 20))
        shot("124-emptied-library")
    }

    func testAddingBrands() {
        app.launchArguments = []
        app.launch()
        XCTAssert(app.buttons["Add Nikon"].waitForExistence(timeout: 20))
        shot("32-no-brands")
        // A brand that comes later leads to the full list, as does the button below.
        for name in ["Canon, soon", "All brands and models"] {
            app.buttons[name].tap()
            XCTAssert(app.navigationBars["Add"].waitForExistence(timeout: 10))
            app.navigationBars["Add"].buttons.firstMatch.tap()
            XCTAssert(app.navigationBars["Add"].waitForNonExistence(timeout: 10))
        }
        app.buttons["Add Nikon"].tap()
        for moment in 1...3 { shot("32-to-cameras-\(moment)", settles: false) }
        XCTAssert(app.buttons["Connect to Nikon"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Connect to Fujifilm"].exists)
        app.buttons["Add"].tap()
        XCTAssert(app.buttons["Add Panasonic"].waitForExistence(timeout: 10))
        shot("33-add")
        app.buttons["Add Panasonic"].tap()
        XCTAssert(app.buttons["Connect to Panasonic"].waitForExistence(timeout: 10))
        app.buttons["Nikon options"].tap()
        app.buttons["Remove Nikon"].tap()
        XCTAssert(app.buttons["Connect to Nikon"].waitForNonExistence(timeout: 10))
        // It stays that way.
        app.terminate()
        app.launch()
        XCTAssert(app.buttons["Connect to Panasonic"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["Connect to Nikon"].exists)
        app.buttons["Add"].tap()
        app.buttons["Import from an SD card or Files"].tap()
        // The file picker of iOS.
        XCTAssert(app.buttons["Cancel"].firstMatch.waitForExistence(timeout: 30))
        shot("34-import")
    }

    /// The simulator comes with a few photos of its own.
    func testIPhonePhotos() {
        app.launchArguments = []
        app.launch()
        XCTAssert(app.buttons["Add photos from this iPhone"].waitForExistence(timeout: 20))
        shot("80-start")
        app.tabBars.buttons["Library"].tap()
        allowPhotos()
        XCTAssert(app.buttons["Add iPhone photos"].waitForExistence(timeout: 20))
        shot("81-empty-library")
        // One photo opens right away, ready to edit.
        addFromIPhone([0])
        XCTAssert(app.buttons["Edit"].waitForExistence(timeout: 30))
        shot("83-iphone-photo")
        app.buttons["Photo details"].tap()
        // The camera comes after the exposure, further down than what shows at first.
        XCTAssert(app.staticTexts["Exposure"].waitForExistence(timeout: 15))
        shot("84-iphone-details-half")
        // A row can read as one text, with its name and value together.
        let camera = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'iPhone X' OR value CONTAINS 'iPhone X'")).firstMatch
        for _ in 0..<4 where !camera.exists || !camera.isHittable { app.swipeUp() }
        let found = camera.waitForExistence(timeout: 5)
        shot("84-iphone-details")
        closeDetails()
        XCTAssert(app.buttons["Edit"].waitForExistence(timeout: 10))
        app.buttons["Edit"].tap()
        // Not Golden, which testEditingMany can have saved on this photo before. Then nothing would change.
        waitUntilEnabled(app.buttons["Look Cool"])
        app.buttons["Look Cool"].tap()
        save("Save to this photo")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssert(photos.matching(NSPredicate(format: "label CONTAINS ', edited'")).firstMatch.waitForExistence(timeout: 30))
        XCTAssertEqual(photos.count, 1)
        // Of several, the newest one opens.
        addFromIPhone([1, 2])
        XCTAssert(app.buttons["Edit"].waitForExistence(timeout: 30))
        shot("85-added")
        app.navigationBars.buttons.firstMatch.tap()
        wait(for: [expectation(for: NSPredicate(format: "count == 3"), evaluatedWith: photos)], timeout: 20)
        shot("86-iphone-library")
        let remove = app.buttons["Remove from Sunpier"]
        longPress(photos.firstMatch, until: remove)
        shot("87-remove")
        choose("Remove from Sunpier")
        wait(for: [expectation(for: NSPredicate(format: "count == 2"), evaluatedWith: photos)], timeout: 20)
        app.tabBars.buttons["Cameras"].tap()
        // The photo that was removed was the iPhone's, and the others are from a Nikon.
        XCTAssert(app.staticTexts["D800E"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.staticTexts["In your Library"].exists)
        shot("88-iphone-on-home")
        // From here, the photo opens in the Library too, and closing it leads there.
        app.buttons["Add"].tap()
        let fromIPhone = app.buttons["Add photos from this iPhone"]
        XCTAssert(fromIPhone.waitForExistence(timeout: 10))
        addFromIPhone([3], with: fromIPhone)
        XCTAssert(app.buttons["Edit"].waitForExistence(timeout: 30))
        shot("89-added-from-cameras")
        app.navigationBars.buttons.firstMatch.tap()
        wait(for: [expectation(for: NSPredicate(format: "count == 3"), evaluatedWith: photos)], timeout: 20)
        XCTAssert(app.tabBars.buttons["Library"].isSelected)
        XCTAssert(found, "The details of an iPhone photo name its camera")
    }

    /// The album in Photos was called "All downloads" until 1.1.
    func testAlbumName() {
        app.launchArguments = []
        app.launchEnvironment["OLD_ALBUM"] = "1"
        app.launch()
        app.tabBars.buttons["Library"].tap()
        allowPhotos()
        XCTAssert(app.buttons["Add iPhone photos"].waitForExistence(timeout: 20))
        addFromIPhone([4])
        XCTAssert(app.buttons["Edit"].waitForExistence(timeout: 30))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssert(app.staticTexts["In Photos: All downloads"].waitForExistence(timeout: 20))

        // The update: the same photos, under the new name.
        app.launchEnvironment["OLD_ALBUM"] = nil
        app.launch()
        app.tabBars.buttons["Library"].tap()
        XCTAssert(app.staticTexts["In Photos: Sunpier"].waitForExistence(timeout: 30))
        XCTAssertEqual(photos.count, 1)

        // An own album with the same name is a different one, also after starting again.
        app.buttons["New album"].firstMatch.tap()
        XCTAssert(app.textFields.firstMatch.waitForExistence(timeout: 10))
        app.textFields.firstMatch.typeText("Sunpier")
        shot("130-name-album")
        app.buttons["Create"].tap()
        let own = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sunpier'")).firstMatch
        XCTAssert(own.waitForExistence(timeout: 20))
        app.launch()
        app.tabBars.buttons["Library"].tap()
        XCTAssert(own.waitForExistence(timeout: 30))
        XCTAssertEqual(photos.count, 1)
        shot("126-own-album-with-that-name")
    }

    /// The details come up with the finger and push the photo up, which keeps its size.
    func testPullingUpDetails() {
        app.launch()
        app.tabBars.buttons["Library"].tap()
        allowPhotos()
        XCTAssert(app.buttons["Add iPhone photos"].waitForExistence(timeout: 20))
        addFromIPhone([0])
        XCTAssert(app.buttons["Edit"].waitForExistence(timeout: 30))
        func pull(from start: Double, to end: Double) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: start))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: end)), withVelocity: .slow, thenHoldForDuration: 0.4)
            Thread.sleep(forTimeInterval: 1.5)
        }
        // Too little falls back, and more stays open.
        pull(from: 0.75, to: 0.7)
        XCTAssertFalse(details.exists)
        pull(from: 0.8, to: 0.4)
        XCTAssert(details.exists)
        XCTAssertEqual(details.frame.minY / app.frame.height, 0.46, accuracy: 0.03)
        shot("108-details-wide")
        pull(from: 0.55, to: 0.65)
        XCTAssertEqual(details.frame.minY / app.frame.height, 0.46, accuracy: 0.03)
        app.swipeUp()
        shot("109-details-further")
        closeDetails()
        shot("110-details-closed")
        // The button does the same, also after a finger closed them.
        let button = app.buttons["Photo details"]
        for _ in 0..<2 {
            button.tap()
            XCTAssert(details.waitForExistence(timeout: 10))
            Thread.sleep(forTimeInterval: 1)
            XCTAssertEqual(details.frame.minY / app.frame.height, 0.46, accuracy: 0.03)
            button.tap()
            XCTAssert(details.waitForNonExistence(timeout: 10))
        }
        // While zoomed in, a finger only moves the photo.
        app.scrollViews["Photo"].firstMatch.doubleTap()
        Thread.sleep(forTimeInterval: 1)
        app.swipeUp()
        app.swipeUp()
        XCTAssertFalse(details.exists)
        app.scrollViews["Photo"].firstMatch.doubleTap()

        // A tall photo goes under the title.
        app.buttons["Edit"].tap()
        waitUntilEnabled(app.buttons["Look Golden"])
        app.buttons["Crop"].tap()
        XCTAssert(app.images["Part to keep"].waitForExistence(timeout: 90))
        app.buttons["9:16"].tap()
        save("Save to this photo")
        XCTAssert(app.buttons["Edit"].waitForExistence(timeout: 30))
        shot("111-tall")
        pull(from: 0.8, to: 0.4)
        XCTAssert(details.exists)
        shot("112-details-tall")
        closeDetails()
        // Swiping down still closes the photo.
        app.scrollViews["Photo"].firstMatch.swipeDown()
        XCTAssert(button.waitForNonExistence(timeout: 10))
    }

    private var details: XCUIElement { app.descendants(matching: .any)["Details"].firstMatch }

    /// The first swipe can go back to where they start, and the next one closes them.
    private func closeDetails() {
        for _ in 0..<5 where details.exists {
            app.swipeDown(velocity: .fast)
            _ = details.waitForNonExistence(timeout: 3)
        }
        XCTAssertFalse(details.exists)
    }

    func testFreeCrop() {
        app.launch()
        app.tabBars.buttons["Library"].tap()
        allowPhotos()
        XCTAssert(app.buttons["Add iPhone photos"].waitForExistence(timeout: 20))
        addFromIPhone([0])
        XCTAssert(app.buttons["Edit"].waitForExistence(timeout: 30))
        app.buttons["Edit"].tap()
        waitUntilEnabled(app.buttons["Look Golden"])
        app.buttons["Crop"].tap()
        let part = app.images["Part to keep"]
        XCTAssert(part.waitForExistence(timeout: 90))
        let original = part.frame
        // With a fixed shape, the edges stay.
        drag(part, from: CGVector(dx: 0.99, dy: 0.5), to: CGVector(dx: 0.6, dy: 0.5))
        XCTAssertEqual(part.frame.width / part.frame.height, original.width / original.height, accuracy: 0.02)
        let whole = part.value as? String

        app.buttons["Free"].tap()
        XCTAssert(app.buttons["Free"].isSelected)
        drag(part, from: CGVector(dx: 0.99, dy: 0.5), to: CGVector(dx: 0.5, dy: 0.5))
        shot("60-free-crop-ratio", settles: false)
        Thread.sleep(forTimeInterval: 1)
        shot("61-free-crop")
        let narrow = part.frame.width / part.frame.height
        XCTAssertEqual(narrow, original.width / original.height / 2, accuracy: 0.12)
        XCTAssertNotEqual(part.value as? String, whole)
        // A corner changes both sides.
        drag(part, from: CGVector(dx: 0.02, dy: 0.01), to: CGVector(dx: 0.3, dy: 0.5))
        Thread.sleep(forTimeInterval: 1)
        shot("62-free-crop-corner")
        XCTAssertNotEqual(part.frame.width / part.frame.height, narrow, accuracy: 0.05)
        XCTAssert(app.buttons["Free"].isSelected)

        // It is still free after saving, and "Original" shows the whole photo again.
        save("Save to this photo")
        XCTAssert(app.buttons["Edit"].waitForExistence(timeout: 30))
        shot("63-free-crop-saved")
        app.buttons["Edit"].tap()
        waitUntilEnabled(app.buttons["Look Golden"])
        app.buttons["Crop"].tap()
        XCTAssert(part.waitForExistence(timeout: 90))
        XCTAssert(app.buttons["Free"].isSelected)
        app.buttons["Original"].tap()
        XCTAssertFalse(app.buttons["Free"].isSelected)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(part.value as? String, whole)
    }

    private func drag(_ item: XCUIElement, from start: CGVector, to end: CGVector) {
        // Both places first, since the item changes while it's dragged.
        let (frame, screen) = (item.frame, app.coordinate(withNormalizedOffset: .zero))
        func place(_ share: CGVector) -> XCUICoordinate {
            screen.withOffset(CGVector(dx: frame.minX + frame.width * share.dx, dy: frame.minY + frame.height * share.dy))
        }
        place(start).press(forDuration: 0.05, thenDragTo: place(end), withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    /// Buys with Apple's pretend App Store. Nobody pays anything.
    func testPro() throws {
        let store = try SKTestSession(configurationFileNamed: "Pro")
        store.resetToDefaultState()
        store.clearTransactions()
        store.disableDialogs = true
        app.launchEnvironment["PRO"] = "1"
        app.launch()
        app.tabBars.buttons["Library"].tap()
        allowPhotos()
        XCTAssert(app.buttons["Add iPhone photos"].waitForExistence(timeout: 20))
        addFromIPhone([0, 1])
        XCTAssert(app.buttons["Edit"].waitForExistence(timeout: 60))
        app.navigationBars.buttons.firstMatch.tap()
        wait(for: [expectation(for: NSPredicate(format: "count == 2"), evaluatedWith: photos)], timeout: 20)

        // Several photos need Pro, one doesn't.
        app.buttons["Select"].tap()
        photos.element(boundBy: 0).tap()
        XCTAssert(app.buttons["Edit"].exists)
        photos.element(boundBy: 1).tap()
        // VoiceOver says what the hook shows.
        let hooked = app.buttons["Edit, Needs Pro"]
        XCTAssert(hooked.waitForExistence(timeout: 10))
        shot("110-pro-hook-on-edit")
        // The hook stands on a dark circle at the corner of the icon.
        let edit = hooked.frame
        XCTAssertLessThan(brightness(at: CGPoint(x: edit.midX + 11, y: edit.midY - 13)), 0.6)
        hooked.tap()
        let buy = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Get Pro'")).firstMatch
        let price = app.descendants(matching: .any)["Pro price"].firstMatch
        // The list of looks behind it has a Close button too.
        var closeSheet: XCUIElement { app.buttons.matching(identifier: "Close Pro").firstMatch }
        XCTAssert(price.waitForExistence(timeout: 30))
        XCTAssert(price.label.contains(".99"), price.label)
        shot("110-pro-many")
        XCTAssertGreaterThanOrEqual(closeSheet.frame.width, 44)
        closeSheet.tap()
        XCTAssert(buy.waitForNonExistence(timeout: 10))
        photos.element(boundBy: 1).tap()
        app.buttons["Edit"].tap()
        waitUntilEnabled(app.buttons["Look Golden"])

        // A film look opens the sheet and leaves the photo alone.
        app.buttons["All looks"].tap()
        let harbor = app.buttons["Harbor"]
        XCTAssert(app.buttons["Favorite Golden"].waitForExistence(timeout: 10))
        scroll(to: harbor)
        XCTAssertEqual(harbor.value as? String, "Needs Pro")
        shot("111-pro-looks")
        harbor.tap()
        XCTAssert(price.waitForExistence(timeout: 30))
        shot("112-pro-sheet")
        // Another look changes only the colors of the sample.
        app.buttons["Try Postcard"].tap()
        shot("112-pro-other-look")
        app.buttons["Restore purchases"].tap()
        let nothing = app.staticTexts["This Apple Account hasn't bought Pro."]
        // From iOS 27 on, the pretend App Store may ask for a real Apple Account here. Closing that is no error.
        // The home screen doesn't list the box, so XCTest closes it once a tap meets it.
        var askedToSignIn = false
        let monitor = addUIInterruptionMonitor(withDescription: "Apple Account") { box in
            let cancel = box.buttons["Cancel"].firstMatch
            guard cancel.exists else { return false }
            cancel.tap()
            askedToSignIn = true
            return true
        }
        let deadline = Date(timeIntervalSinceNow: 90)
        while !nothing.exists, !askedToSignIn, Date() < deadline {
            app.staticTexts["Sunpier Pro"].firstMatch.tap()
            _ = nothing.waitForExistence(timeout: 5)
        }
        removeUIInterruptionMonitor(monitor)
        if !nothing.exists, !askedToSignIn {
            shot("112-pro-restore-stuck")
            print(XCUIApplication(bundleIdentifier: "com.apple.springboard").debugDescription)
            print(app.debugDescription)
        }
        XCTAssert(nothing.exists || askedToSignIn, "Restoring gave no answer")
        XCTAssert(app.buttons["Restore purchases"].wait(for: \.isEnabled, toEqual: true, timeout: 30))
        shot("112-pro-nothing-to-restore")
        closeSheet.tap()
        XCTAssert(buy.waitForNonExistence(timeout: 10))
        XCTAssertFalse(harbor.isSelected)

        // Once bought, the look that was tapped is on the photo.
        harbor.tap()
        waitUntilEnabled(buy)
        buy.tap()
        XCTAssert(app.buttons["Look Harbor"].waitForExistence(timeout: 30))
        XCTAssert(app.buttons["Look Harbor"].isSelected)
        shot("113-pro-bought")

        // It's still there the next time.
        app.terminate()
        app.launch()
        app.tabBars.buttons["Library"].tap()
        XCTAssert(app.buttons["Select"].waitForExistence(timeout: 30))
        app.buttons["Select"].tap()
        photos.element(boundBy: 0).tap()
        photos.element(boundBy: 1).tap()
        app.buttons["Edit"].tap()
        XCTAssert(app.buttons["Photo 1 of 2"].waitForExistence(timeout: 30))
        XCTAssertFalse(buy.exists)

        // Settings says how it was bought.
        app.terminate()
        app.launch()
        XCTAssert(app.buttons["Settings"].waitForExistence(timeout: 30))
        app.buttons["Settings"].tap()
        XCTAssert(app.staticTexts["Paid once, yours forever"].waitForExistence(timeout: 30))
        let refund = app.buttons["Refund this test purchase"]
        XCTAssert(refund.waitForExistence(timeout: 30))
        shot("114-pro-in-settings")
        refund.tap()
        Thread.sleep(forTimeInterval: 5)
        shot("115-pro-refund")

        // A refund locks Pro again.
        app.terminate()
        app.launch()
        XCTAssert(app.buttons["Settings"].waitForExistence(timeout: 30))
        app.buttons["Settings"].tap()
        XCTAssert(refund.waitForExistence(timeout: 30))
        for bought in store.allTransactions() { try store.refundTransaction(identifier: bought.identifier) }
        XCTAssert(app.buttons["Get Pro"].waitForExistence(timeout: 30))
        shot("116-pro-refunded")
    }

    /// The version without Pro never mentions it, even where the App Store could sell it.
    func testLite() {
        app.launchEnvironment["LITE"] = "1"
        app.launchEnvironment["PRO"] = "1"
        app.launch()
        app.tabBars.buttons["Library"].tap()
        allowPhotos()
        XCTAssert(app.buttons["Add iPhone photos"].waitForExistence(timeout: 20))
        addFromIPhone([0, 1])
        XCTAssert(app.buttons["Edit"].waitForExistence(timeout: 60))
        app.navigationBars.buttons.firstMatch.tap()
        wait(for: [expectation(for: NSPredicate(format: "count == 2"), evaluatedWith: photos)], timeout: 20)

        app.buttons["Select"].tap()
        photos.element(boundBy: 0).tap()
        photos.element(boundBy: 1).tap()
        XCTAssert(app.buttons["Edit"].wait(for: \.isEnabled, toEqual: false, timeout: 10))
        shot("117-lite-two-photos")
        photos.element(boundBy: 1).tap()
        waitUntilEnabled(app.buttons["Edit"])
        app.buttons["Edit"].tap()
        waitUntilEnabled(app.buttons["Look Golden"])
        app.buttons["All looks"].tap()
        XCTAssert(app.buttons["Favorite Golden"].waitForExistence(timeout: 10))
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("Harbor")
        XCTAssert(app.buttons["Favorite Golden"].waitForNonExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Harbor"].exists)
        shot("118-lite-looks")

        app.terminate()
        app.launch()
        XCTAssert(app.buttons["Settings"].waitForExistence(timeout: 30))
        app.buttons["Settings"].tap()
        XCTAssert(app.buttons["Orange icon"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Get Pro"].exists)
        let version = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sunpier Lite '")).firstMatch
        for _ in 0..<5 where !version.exists || !version.isHittable { app.swipeUp() }
        XCTAssert(version.exists)
        shot("119-lite-settings")
    }

    func testLooks() {
        app.launch()
        app.tabBars.buttons["Library"].tap()
        allowPhotos()
        XCTAssert(app.buttons["Add iPhone photos"].waitForExistence(timeout: 20))
        addFromIPhone([0])
        XCTAssert(app.buttons["Edit"].waitForExistence(timeout: 30))
        app.buttons["Edit"].tap()
        waitUntilEnabled(app.buttons["Look Golden"])
        longPress(app.buttons["Look Vivid"], until: app.buttons["Remove from favorites"])
        choose("Remove from favorites")
        // A busy simulator can take the hold for a tap first. Then Vivid is in use, and rightly stays in the row.
        if !app.buttons["Look Vivid"].waitForNonExistence(timeout: 10) { XCTAssert(app.buttons["Look Vivid"].isSelected) }
        // Hold and drag, as on the Home Screen.
        let golden = app.buttons["Look Golden"]
        // With Vivid still in the row, Soft is past the edge of the screen.
        let target = app.buttons[app.buttons["Look Vivid"].exists ? "Look Cool" : "Look Soft"]
        for _ in 0..<3 where golden.frame.minX < app.buttons["Look Cool"].frame.minX {
            golden.press(forDuration: 1, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 1)
            Thread.sleep(forTimeInterval: 2)
            // A busy simulator can miss the drag, and the menu that holding opens would be in the way of the next try.
            if app.buttons["Remove from favorites"].exists {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
                _ = app.buttons["Remove from favorites"].waitForNonExistence(timeout: 10)
            }
        }
        shot("54-look-moved")
        XCTAssertGreaterThan(golden.frame.minX, app.buttons["Look Cool"].frame.minX)

        app.buttons["All looks"].tap()
        XCTAssert(app.buttons["Favorite Golden"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Favorite Vivid"].exists)
        shot("53-looks")

        // A look that isn't a favorite still shows in the row while it's in use.
        // It's below the edge of the half open list, and doesn't exist until the list gets there.
        scroll(to: app.buttons["Vivid"])
        XCTAssert(app.buttons["Vivid"].waitForExistence(timeout: 10))
        // On iOS 27 the swipe makes the half open list grow, and a tap is lost until it has.
        for _ in 0..<3 where app.buttons["Vivid"].exists {
            Thread.sleep(forTimeInterval: 1)
            app.buttons["Vivid"].tap()
            _ = app.buttons["Vivid"].waitForNonExistence(timeout: 10)
        }
        _ = app.buttons["Look Vivid"].waitForExistence(timeout: 10)
        XCTAssert(app.buttons["Look Vivid"].exists)
        XCTAssert(app.buttons["Look Vivid"].isSelected)
        shot("55-looks-row")
        XCTAssertGreaterThan(app.buttons["Look Golden"].frame.minX, app.buttons["Look Cool"].frame.minX)

        app.buttons["All looks"].tap()
        XCTAssert(app.buttons["Favorite Golden"].waitForExistence(timeout: 10))
        let make = app.buttons["Save my edit as a look"]
        scroll(to: make)
        make.tap()
        let naming = app.navigationBars["Name this look"]
        let name = app.textFields["Name"]
        XCTAssert(name.waitForExistence(timeout: 10))
        XCTAssert(app.keyboards.firstMatch.waitForExistence(timeout: 20))
        name.typeText("Mine")
        shot("58-name-a-look")
        naming.buttons["Save"].tap()
        XCTAssert(naming.waitForNonExistence(timeout: 10))
        // The keyboard can scroll the list back up, and buttons further down don't exist yet.
        for _ in 0..<4 where !app.buttons["Mine"].waitForExistence(timeout: 5) { app.swipeUp(velocity: .slow) }
        XCTAssert(app.buttons["Mine"].exists)
        shot("56-my-looks")
        app.searchFields.firstMatch.tap()
        app.searchFields.firstMatch.typeText("noi")
        XCTAssert(app.buttons["Noir"].waitForExistence(timeout: 10))
        XCTAssert(app.buttons["Cool"].waitForNonExistence(timeout: 10))
        shot("57-look-search")
        app.buttons["Noir"].tap()
        XCTAssert(app.buttons["Look Noir"].waitForExistence(timeout: 10))
        XCTAssert(app.buttons["Look Noir"].isSelected)
        // One tried before stays in the row, so the two can be compared.
        XCTAssert(app.buttons["Look Vivid"].exists)
        XCTAssert(app.buttons["Look Mine"].waitForExistence(timeout: 10))
    }

    /// Texts that stay English, or get cut off, only show in a picture.
    func testSpanish() {
        app.launchArguments = ["-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        app.launch()
        XCTAssert(app.buttons["Ajustes"].waitForExistence(timeout: 20))
        shot("95-es-start")
        app.buttons["Ajustes"].tap()
        XCTAssert(app.navigationBars["Ajustes"].waitForExistence(timeout: 10))
        shot("96-es-settings")
        let promise = app.staticTexts["Tus fotos se quedan en tu iPhone"]
        for _ in 0..<4 where !promise.exists { app.swipeUp() }
        XCTAssert(promise.exists)
        app.buttons["Listo"].firstMatch.tap()
        app.tabBars.buttons["Biblioteca"].tap()
        allowPhotos()
        let add = app.buttons["Añadir fotos del iPhone"]
        XCTAssert(add.waitForExistence(timeout: 20))
        addFromIPhone([0], with: add)
        XCTAssert(app.buttons["Editar"].waitForExistence(timeout: 30))
        app.buttons["Detalles de la foto"].tap()
        XCTAssert(app.staticTexts["Exposición"].waitForExistence(timeout: 15))
        shot("97-es-details")
        for _ in 0..<4 where app.navigationBars["Detalles"].exists { app.swipeDown(velocity: .fast) }
        app.buttons["Editar"].tap()
        waitUntilEnabled(app.buttons["Filtro Dorado"])
        // It used to hide behind a second menu.
        XCTAssert(app.buttons["Guardar"].isHittable)
        shot("98-es-editor")
        app.buttons["Ajustar"].tap()
        shot("99-es-adjust")
        app.buttons["Lente"].tap()
        shot("99-es-lens")
    }

    func testCurvesAndPasting() {
        app.launchArguments = []
        app.launch()
        app.tabBars.buttons["Library"].tap()
        allowPhotos()
        XCTAssert(app.buttons["Add iPhone photos"].waitForExistence(timeout: 20))
        addFromIPhone([0, 1, 2])
        // The newest one opens.
        XCTAssert(app.buttons["Edit"].waitForExistence(timeout: 30))
        app.navigationBars.buttons.firstMatch.tap()
        wait(for: [expectation(for: NSPredicate(format: "count == 3"), evaluatedWith: photos)], timeout: 20)
        photos.firstMatch.tap()
        XCTAssert(app.buttons["Edit"].waitForExistence(timeout: 30))
        app.buttons["Edit"].tap()
        waitUntilEnabled(app.buttons["Look Golden"])
        XCTAssertFalse(app.buttons["Undo"].isEnabled)

        app.buttons["Adjust"].tap()
        app.buttons["Curves"].tap()
        let curve = app.descendants(matching: .any)["Light curve"].firstMatch
        XCTAssert(curve.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        // The curve doesn't cover the photo's middle.
        let shown = app.images["Edited photo"].frame
        let spot = CGPoint(x: shown.midX, y: min(shown.midY, curve.frame.minY - 20))
        let before = brightness(at: spot)
        // The histogram is there with every tool, and shows the photo as it looks now.
        app.buttons["More"].tap()
        app.buttons["Histogram"].tap()
        let histogram = app.descendants(matching: .any)["Histogram"].firstMatch
        XCTAssert(histogram.waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 2)
        shot("89-histogram")
        // Pulls the middle of the line far down.
        curve.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: curve.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.85)))
        XCTAssertEqual(curve.value as? String, "3 points")
        Thread.sleep(forTimeInterval: 5)
        shot("90-curve")
        XCTAssertLessThan(brightness(at: spot), before)
        let behind = app.buttons["Histogram behind the curve"]
        XCTAssertFalse(behind.isSelected)
        behind.tap()
        XCTAssert(behind.isSelected)
        Thread.sleep(forTimeInterval: 2)
        shot("90-curve-and-both-histograms")
        behind.tap()
        XCTAssertFalse(behind.isSelected)
        app.buttons["Blue"].tap()
        let blue = app.descendants(matching: .any)["Blue curve"].firstMatch
        blue.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.7))
            .press(forDuration: 0.1, thenDragTo: blue.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)))
        XCTAssertEqual(blue.value as? String, "3 points")
        Thread.sleep(forTimeInterval: 2)
        shot("91-blue-curve")
        // Growing is one movement: the box, its lines and its points together.
        let small = blue.frame.width
        app.buttons["Make the curve larger"].tap()
        for part in 1...3 { shot("91-curve-grows-\(part)") }
        Thread.sleep(forTimeInterval: 1)
        XCTAssertGreaterThan(blue.frame.width, small * 1.4)
        // A point is where the finger is, at this size too.
        blue.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.3))
            .press(forDuration: 0.1, thenDragTo: blue.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.45)))
        XCTAssertEqual(blue.value as? String, "4 points")
        shot("91-large-curve")
        app.buttons["Undo"].tap()
        app.buttons["Make the curve smaller"].tap()
        XCTAssertEqual(blue.value as? String, "3 points")

        // One step back takes the blue curve away, and one forward brings it back.
        app.buttons["Undo"].tap()
        XCTAssertEqual(blue.value as? String, "2 points")
        app.buttons["Redo"].tap()
        XCTAssertEqual(blue.value as? String, "3 points")
        // The point added at the large size is the last step to bring back.
        app.buttons["Redo"].tap()
        XCTAssertEqual(blue.value as? String, "4 points")
        XCTAssertFalse(app.buttons["Redo"].isEnabled)
        app.buttons["Undo"].tap()
        XCTAssertEqual(blue.value as? String, "3 points")
        app.buttons["Exposure"].tap()
        XCTAssert(blue.waitForNonExistence(timeout: 10))
        app.buttons["More"].tap()
        app.buttons["Copy edit"].tap()
        save("Save to this photo")
        app.navigationBars.buttons.firstMatch.tap()

        let edited = photos.matching(NSPredicate(format: "label CONTAINS ', edited'"))
        XCTAssert(edited.firstMatch.waitForExistence(timeout: 30))
        XCTAssertEqual(edited.count, 1)
        app.buttons["Select"].tap()
        app.buttons["All"].tap()
        app.buttons["More"].tap()
        shot("92-paste")
        app.buttons["Paste edit"].tap()
        wait(for: [expectation(for: NSPredicate(format: "count == 3"), evaluatedWith: edited)], timeout: 180)
        Thread.sleep(forTimeInterval: 3)
        shot("93-pasted")
    }

    private func openFilters() {
        app.buttons["Filter and group"].tap()
        app.buttons["More filters"].tap()
        XCTAssert(app.navigationBars["Filters"].waitForExistence(timeout: 10))
    }

    /// Scrolls the filters until it shows. This also starts on sliders, which must not move then.
    private func bring(_ element: XCUIElement) -> XCUIElement {
        for _ in 0..<5 where !element.exists || !element.isHittable {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9))
            start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65)))
        }
        return element
    }

    /// One edit for several photos, with Auto, and the filters that find them again.
    func testEditingMany() {
        app.launchArguments = []
        app.launch()
        app.tabBars.buttons["Library"].tap()
        allowPhotos()
        XCTAssert(app.buttons["Add iPhone photos"].waitForExistence(timeout: 20))
        addFromIPhone([0, 1, 2])
        XCTAssert(app.buttons["Edit"].waitForExistence(timeout: 30))
        app.navigationBars.buttons.firstMatch.tap()
        wait(for: [expectation(for: NSPredicate(format: "count == 3"), evaluatedWith: photos)], timeout: 20)
        app.buttons["Select"].tap()
        XCTAssertFalse(app.buttons["Edit"].isEnabled)
        photos.element(boundBy: 0).tap()
        photos.element(boundBy: 1).tap()
        app.buttons["Edit"].tap()
        waitUntilEnabled(app.buttons["Look Golden"])
        let (first, second) = (app.buttons["Photo 1 of 2"], app.buttons["Photo 2 of 2"])
        XCTAssert(first.isSelected)
        XCTAssertFalse(app.buttons["Save"].isEnabled)
        app.buttons["Look Golden"].tap()
        app.buttons["Adjust"].tap()
        app.buttons["Auto"].tap()
        let hasAuto = NSPredicate(format: "value == 'On'")
        wait(for: [expectation(for: hasAuto, evaluatedWith: app.buttons["Auto"])], timeout: 30)
        XCTAssert(app.sliders["Auto"].exists)
        Thread.sleep(forTimeInterval: 3)
        shot("100-edit-many")
        // A swipe leads to the next photo, which has the edit too.
        let picture = app.images["Edited photo"]
        // A simulator that is still busy drawing can miss a swipe altogether.
        for _ in 0..<3 where !second.isSelected {
            picture.swipeLeft()
            _ = second.wait(for: \.isSelected, toEqual: true, timeout: 10)
        }
        XCTAssert(second.isSelected)
        waitUntilEnabled(app.buttons["Save"])
        wait(for: [expectation(for: hasAuto, evaluatedWith: app.buttons["Auto"])], timeout: 10)
        Thread.sleep(forTimeInterval: 3)
        shot("101-second-photo")
        // The small pictures show this photo now.
        app.buttons["Looks"].tap()
        waitUntilEnabled(app.buttons["Look Golden"])
        shot("101-second-looks")
        app.buttons["Lens"].tap()
        XCTAssert(app.buttons["Add an effect"].waitForExistence(timeout: 10))
        shot("101-second-lens")
        app.buttons["Adjust"].tap()
        XCTAssert(app.buttons["Auto"].waitForExistence(timeout: 10))
        app.buttons["Undo"].tap()
        wait(for: [expectation(for: NSPredicate(format: "value == 'Off'"), evaluatedWith: app.buttons["Auto"])], timeout: 10)
        app.buttons["Redo"].tap()
        wait(for: [expectation(for: hasAuto, evaluatedWith: app.buttons["Auto"])], timeout: 10)

        // Without the tick, a change stays on this photo.
        let all = app.buttons["Change all 2 photos"]
        XCTAssert(all.isSelected)
        all.tap()
        app.buttons["Effects"].tap()
        let haze = app.sliders["Haze"]
        XCTAssert(haze.waitForExistence(timeout: 10))
        let without = haze.normalizedSliderPosition
        // A busy simulator can let go of the slider early.
        for _ in 0..<3 where haze.normalizedSliderPosition <= without + 0.1 {
            haze.adjust(toNormalizedSliderPosition: 0.9)
            Thread.sleep(forTimeInterval: 1)
        }
        let hasHaze = NSPredicate { _, _ in haze.normalizedSliderPosition > without + 0.1 }
        wait(for: [expectation(for: hasHaze, evaluatedWith: nil)], timeout: 10)
        shot("105-only-this-photo")
        first.tap()
        wait(for: [expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: first)], timeout: 30)
        waitUntilEnabled(app.buttons["Save"])
        XCTAssertEqual(haze.normalizedSliderPosition, without, accuracy: 0.02)
        app.buttons["Save"].tap()

        let edited = photos.matching(NSPredicate(format: "label CONTAINS ', edited'"))
        wait(for: [expectation(for: NSPredicate(format: "count == 2"), evaluatedWith: edited)], timeout: 180)
        Thread.sleep(forTimeInterval: 3)
        shot("102-edited-many")

        // Opened again, each still has its own edit.
        app.buttons["Select"].tap()
        photos.element(boundBy: 0).tap()
        photos.element(boundBy: 1).tap()
        app.buttons["Edit"].tap()
        waitUntilEnabled(app.buttons["Look Golden"])
        XCTAssert(app.buttons["Look Golden"].isSelected)
        XCTAssertFalse(app.buttons["Save"].isEnabled)
        app.buttons["Effects"].tap()
        XCTAssertEqual(haze.normalizedSliderPosition, without, accuracy: 0.02)
        for _ in 0..<3 where !second.isSelected {
            picture.swipeLeft()
            _ = second.wait(for: \.isSelected, toEqual: true, timeout: 10)
        }
        wait(for: [expectation(for: hasHaze, evaluatedWith: nil)], timeout: 30)
        shot("106-own-edits")
        // The Library behind has one too.
        app.buttons["Cancel"].firstMatch.tap()
        // The photos are still chosen, for something else.
        XCTAssert(app.buttons["Effects"].waitForNonExistence(timeout: 10))
        XCTAssert(app.navigationBars["2 selected"].exists)
        app.buttons["Cancel"].tap()

        app.buttons["Filter and group"].tap()
        shot("103-filters")
        app.buttons["More filters"].tap()
        bring(app.buttons["Golden"]).tap()
        app.buttons["Done"].tap()
        wait(for: [expectation(for: NSPredicate(format: "count == 2"), evaluatedWith: photos)], timeout: 20)
        shot("104-filter-by-look")
        openFilters()
        app.buttons["Videos"].tap()
        app.buttons["Done"].tap()
        XCTAssert(app.staticTexts["No photos"].waitForExistence(timeout: 15))
        app.buttons["Remove filter: Videos"].tap()
        wait(for: [expectation(for: NSPredicate(format: "count == 2"), evaluatedWith: photos)], timeout: 20)
        app.buttons["Remove filter: Golden"].tap()
        wait(for: [expectation(for: NSPredicate(format: "count == 3"), evaluatedWith: photos)], timeout: 20)
    }

    /// A LUT from Files or another app, and one that isn't a LUT.
    func testOpeningLuts() throws {
        app.launch()
        XCTAssert(app.tabBars.buttons["Library"].waitForExistence(timeout: 20))
        let folder = FileManager.default.temporaryDirectory
        let corners = [0, 1].flatMap { b in [0, 1].flatMap { g in [0, 1].map { r in "\(r) \(g) \(b)" } } }
        let good = folder.appending(path: "Harbor.cube"), bad = folder.appending(path: "Broken.cube")
        try (["LUT_3D_SIZE 2"] + corners).joined(separator: "\n").write(to: good, atomically: true, encoding: .utf8)
        try "LUT_3D_SIZE 2\n0 0 0".write(to: bad, atomically: true, encoding: .utf8)
        app.open(good)
        XCTAssert(app.alerts["Looks"].waitForExistence(timeout: 30))
        XCTAssert(app.alerts.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Looks added: 1'")).firstMatch.exists)
        shot("113-lut-from-files")
        // With the message still open, the next one joins it.
        app.open(bad)
        XCTAssert(app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Broken.cube'")).firstMatch.waitForExistence(timeout: 30))
        shot("114-lut-broken")
        app.alerts.buttons["OK"].tap()
        XCTAssert(app.alerts["Looks"].waitForNonExistence(timeout: 10))
    }

    /// From the Share menu of Apple Photos. The photo opens here, without a second copy of it.
    func testSharedFromPhotos() {
        app.launchArguments = []
        app.launch()
        app.tabBars.buttons["Library"].tap()
        allowPhotos()
        XCTAssert(app.buttons["Add iPhone photos"].waitForExistence(timeout: 20))
        app.tabBars.buttons["Cameras"].tap()

        let apple = XCUIApplication(bundleIdentifier: "com.apple.mobileslideshow")
        // It's often open already, and starting it over can take longer than Xcode waits.
        apple.activate()
        let next = apple.buttons["Continue"]
        if next.waitForExistence(timeout: 15) { next.tap() }
        // The iPhone's own photos, not those that an earlier test downloaded.
        // With the comma, since on iOS 27 the icon of the Library tab is a "Photo on a rectangle".
        let theirs = apple.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo,' AND NOT label CONTAINS ', 202'"))
        if !theirs.firstMatch.waitForExistence(timeout: 60) { print(apple.debugDescription) }
        let noNews = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons.matching(NSPredicate(format: "label BEGINSWITH 'Don'")).firstMatch
        if noNews.waitForExistence(timeout: 5) { noNews.tap() }
        // Below the bar at the top, where a tap would leave Photos.
        var inView: XCUIElement? { theirs.allElementsBoundByIndex.first { $0.frame.minY > 110 && $0.frame.maxY < 600 } }
        for _ in 0..<3 where inView == nil { apple.swipeDown(velocity: .slow) }
        shot("110-apple-photos")
        let share = apple.buttons["Share"].firstMatch
        for _ in 0..<4 where !share.exists {
            inView?.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            _ = share.waitForExistence(timeout: 15)
        }
        if !share.exists { print(apple.debugDescription) }
        share.tap()
        Thread.sleep(forTimeInterval: 8)
        shot("111-share-menu")
        let ours = apple.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Sunpier'")).firstMatch
        if !ours.waitForExistence(timeout: 20) { print(apple.debugDescription) }
        XCTAssert(ours.exists, "Photos doesn't list Sunpier")
        // The list can still be moving, or a question about notifications can lie over it.
        for _ in 0..<3 where app.state != .runningForeground {
            if ours.exists { ours.tap() }
            _ = app.wait(for: .runningForeground, timeout: 25)
        }
        XCTAssertEqual(app.state, .runningForeground)
        // One photo opens in the editor, and closing that leaves it open in the Library.
        XCTAssert(app.buttons["Look Cool"].waitForExistence(timeout: 90))
        waitUntilEnabled(app.buttons["Look Cool"])
        shot("112-shared-photo")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssert(app.buttons["Edit"].waitForExistence(timeout: 30))
        // Only photos that were on the iPhone before can be removed without deleting them.
        app.buttons["Remove or delete"].tap()
        XCTAssert(app.buttons["Remove from Sunpier"].waitForExistence(timeout: 10))
    }

    /// In Apple's own picker.
    private func addFromIPhone(_ places: [Int], with button: XCUIElement? = nil) {
        (button ?? app.buttons["Add iPhone photos"]).tap()
        let choices = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo,' OR label BEGINSWITH 'Foto,'"))
        if !choices.firstMatch.waitForExistence(timeout: 60) { print(app.debugDescription) }
        // Apple's picker slides in, and a photo that still moves can't be tapped by its name.
        Thread.sleep(forTimeInterval: 3)
        // By identifier, since the Cameras tab behind the picker has a button with the label "Add".
        let done = app.buttons.matching(NSPredicate(format: "identifier == 'Add'")).firstMatch
        for (chosen, place) in places.enumerated() {
            // The picker counts below the photos, as in "2 Photos". A second tap would undo the first, so only a tap that surely got lost is repeated.
            let same = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS 'oto'", "\(chosen) ")).firstMatch
            for _ in 0..<3 {
                choices.element(boundBy: place).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                Thread.sleep(forTimeInterval: 1)
                guard chosen == 0 ? done.exists && !done.isEnabled : same.exists else { break }
            }
        }
        shot("82-picker-\(places.count)")
        if !done.waitForExistence(timeout: 10) { print(app.debugDescription) }
        done.tap()
    }

    /// Leaves the first photo of the Library open.
    private func openDownloadedPhoto(inSpanish: Bool = false) {
        func name(_ english: String, _ spanish: String) -> String { inSpanish ? spanish : english }
        app.launch()
        // Only in RAW on the simulated Nikon, so the JPEG has to come out of it.
        app.buttons[name("Connect to Nikon", "Conectar con Nikon")].tap()
        XCTAssert(photo("DSC_0774").waitForExistence(timeout: 30))
        photo("DSC_0774").tap()
        let download = app.buttons[name("Download", "Descargar")]
        XCTAssert(download.waitForExistence(timeout: 20))
        shot("35-jpeg-from-raw")
        download.tap()
        allowPhotos()
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", name("1 photo saved", "Guardado: 1 foto"))).firstMatch.waitForExistence(timeout: 180))
        // A busy simulator can lose the tap.
        let select = app.buttons[name("Select", "Seleccionar")]
        for _ in 0..<3 where !select.exists {
            app.navigationBars.buttons.firstMatch.tap()
            _ = select.waitForExistence(timeout: 20)
        }
        XCTAssert(select.exists)
        app.navigationBars.buttons.firstMatch.tap()
        app.tabBars.buttons[name("Library", "Biblioteca")].tap()
        XCTAssert(photos.firstMatch.waitForExistence(timeout: 20))
        photos.firstMatch.tap()
    }

    private var photos: XCUIElementQuery { app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo,' OR label BEGINSWITH 'Foto,'")) }

    func testLensEffects() {
        openDownloadedPhoto()
        app.buttons["Photo details"].tap()
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label IN {'Exposure', 'Camera and lens'}")).firstMatch.waitForExistence(timeout: 20))
        shot("67-library-details")
        closeDetails()
        app.buttons["Edit"].tap()
        waitUntilEnabled(app.buttons["Look Mono"])
        let picture = app.descendants(matching: .any)["Edited photo"].firstMatch
        app.buttons["Lens"].tap()
        let light = app.descendants(matching: .any)["Light"].firstMatch
        XCTAssertFalse(light.exists)
        // The best known effects are ready to tap, and holding one takes it away.
        XCTAssert(app.buttons["Favorite Sun rays"].waitForExistence(timeout: 45))
        // The pictures of all effects, drawn one after the other.
        Thread.sleep(forTimeInterval: 15)
        shot("78-lens-favorites")
        for _ in 0..<3 where !app.buttons["Remove from favorites"].exists {
            // A simulated press can come through as a tap, which adds the effect.
            if !app.buttons["Favorite Flare"].exists { app.buttons["Undo"].tap() }
            XCTAssert(app.buttons["Favorite Flare"].waitForExistence(timeout: 10))
            app.buttons["Favorite Flare"].press(forDuration: 1.5)
            _ = app.buttons["Remove from favorites"].waitForExistence(timeout: 5)
        }
        XCTAssert(app.buttons["Remove from favorites"].exists)
        choose("Remove from favorites")
        XCTAssert(app.buttons["Favorite Flare"].waitForNonExistence(timeout: 10))
        app.buttons["Add an effect"].tap()
        XCTAssert(app.navigationBars["Add an effect"].waitForExistence(timeout: 10))
        shot("68-lens-effects")
        app.searchFields.firstMatch.tap()
        app.searchFields.firstMatch.typeText("rai")
        XCTAssert(app.buttons["Add Rain"].waitForExistence(timeout: 10))
        XCTAssert(app.buttons["Add Snow"].waitForNonExistence(timeout: 10))
        shot("68-lens-search")
        // Leaves the search, which hides the Close button.
        app.searchFields.firstMatch.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3) + "\n")
        Thread.sleep(forTimeInterval: 2)
        // The search field's own button, on the right, is named Close too, and only leaves the search.
        if app.buttons["Close"].firstMatch.frame.midX > app.frame.midX {
            app.buttons["Close"].firstMatch.tap()
            // The sheet shrinks to half the screen.
            Thread.sleep(forTimeInterval: 2)
        }
        for name in ["Cancel", "close"] where !app.buttons["Close"].firstMatch.isHittable && app.buttons[name].firstMatch.isHittable { app.buttons[name].firstMatch.tap() }
        app.buttons["Close"].firstMatch.tap()
        XCTAssert(app.navigationBars["Add an effect"].waitForNonExistence(timeout: 10))
        app.buttons["Favorite Sun rays"].tap()
        XCTAssert(app.buttons["Sun rays layer"].waitForExistence(timeout: 10))
        app.sliders.firstMatch.adjust(toNormalizedSliderPosition: 0.9)
        addLens("Flare")
        app.sliders.firstMatch.adjust(toNormalizedSliderPosition: 0.8)
        XCTAssert(light.waitForExistence(timeout: 10))
        let place = light.frame
        // The simulator takes seconds to draw these.
        Thread.sleep(forTimeInterval: 8)
        shot("69-lens")
        // A simulator that is still busy drawing can miss a drag altogether.
        for _ in 0..<3 where abs(light.frame.midX - place.midX) < 1 { light.press(forDuration: 0.05, thenDragTo: picture) }
        XCTAssertLessThan(light.frame.midX, place.midX - 10)
        XCTAssertGreaterThan(light.frame.midY, place.midY + 10)
        // A finger away from the light moves it too, by as much.
        let before = light.frame
        drag(picture, from: CGVector(dx: 0.1, dy: 0.8), to: CGVector(dx: 0.3, dy: 0.8))
        XCTAssertEqual(light.frame.midX - before.midX, picture.frame.width * 0.2, accuracy: 25)
        XCTAssertEqual(light.frame.midY, before.midY, accuracy: 10)
        drag(picture, from: CGVector(dx: 0.3, dy: 0.8), to: CGVector(dx: 0.1, dy: 0.8))
        Thread.sleep(forTimeInterval: 8)
        shot("70-light-moved")
        app.buttons["Color"].tap()
        app.buttons["Orange"].tap()
        XCTAssert(app.buttons["Orange"].isSelected)
        Thread.sleep(forTimeInterval: 5)
        shot("71-lens-color")
        // The lights show on the whole photo while cropping.
        app.buttons["Crop"].tap()
        XCTAssert(app.images["Part to keep"].waitForExistence(timeout: 60))
        shot("79-lens-while-cropping")
        app.buttons["Lens"].tap()
        XCTAssert(light.waitForExistence(timeout: 60))
        addLens("Window light")
        XCTAssertEqual(app.sliders.firstMatch.label, "Strength")
        picture.rotate(0.6, withVelocity: 1)
        // Twisting shows the angle, which is no longer where it started.
        XCTAssert(app.buttons["Set Turn back"].waitForExistence(timeout: 10))
        XCTAssertNotEqual(app.sliders.firstMatch.normalizedSliderPosition, 0.5, accuracy: 0.02)
        Thread.sleep(forTimeInterval: 5)
        shot("76-window-light-turned")
        picture.pinch(withScale: 2, velocity: 1)
        XCTAssert(app.buttons["Set Size back"].waitForExistence(timeout: 10))
        XCTAssertGreaterThan(app.sliders.firstMatch.normalizedSliderPosition, 0.55)
        Thread.sleep(forTimeInterval: 5)
        shot("77-window-light-larger")
        chooseLayerOption("Delete layer")
        // Swirl has a place too, first in the middle.
        addLens("Swirl")
        XCTAssert(light.waitForExistence(timeout: 10))
        let swirlStart = light.frame
        drag(picture, from: CGVector(dx: 0.4, dy: 0.8), to: CGVector(dx: 0.2, dy: 0.8))
        XCTAssertEqual(light.frame.midX - swirlStart.midX, picture.frame.width * -0.2, accuracy: 25)
        Thread.sleep(forTimeInterval: 5)
        shot("77-swirl-moved")
        for _ in 0..<3 where !app.buttons["Duplicate"].exists {
            app.buttons["Swirl layer"].press(forDuration: 1.5)
            _ = app.buttons["Duplicate"].waitForExistence(timeout: 5)
        }
        shot("77-swirl-held")
        app.buttons["Hide"].tap()
        XCTAssert(app.buttons["Duplicate"].waitForNonExistence(timeout: 10))
        chooseLayerOption("Show")
        XCTAssert(light.waitForExistence(timeout: 10))
        // A tap on the chosen effect lets go of it, and the next one takes it back.
        let swirl = app.buttons["Swirl layer"]
        swirl.tap()
        XCTAssert(light.waitForNonExistence(timeout: 10))
        XCTAssertFalse(swirl.isSelected)
        shot("77-no-effect-chosen")
        Thread.sleep(forTimeInterval: 1)
        swirl.tap()
        XCTAssert(light.waitForExistence(timeout: 10))
        XCTAssert(swirl.isSelected)
        // A double tap hides it and shows it again, whether it was chosen or not.
        let isHidden = { (hidden: Bool) in NSPredicate(format: hidden ? "value == 'Hidden'" : "value != 'Hidden'") }
        Thread.sleep(forTimeInterval: 1)
        swirl.doubleTap()
        wait(for: [expectation(for: isHidden(true), evaluatedWith: swirl)], timeout: 10)
        Thread.sleep(forTimeInterval: 1)
        swirl.tap()
        wait(for: [expectation(for: NSPredicate(format: "isSelected == false"), evaluatedWith: swirl)], timeout: 10)
        Thread.sleep(forTimeInterval: 1)
        swirl.doubleTap()
        wait(for: [expectation(for: isHidden(false), evaluatedWith: swirl)], timeout: 10)
        XCTAssert(swirl.isSelected)
        chooseLayerOption("Delete layer")
        addLens("Soft edges")
        XCTAssert(light.waitForExistence(timeout: 10))
        drag(picture, from: CGVector(dx: 0.4, dy: 0.8), to: CGVector(dx: 0.2, dy: 0.8))
        Thread.sleep(forTimeInterval: 5)
        shot("77-soft-edges-moved")
        app.buttons["Size"].tap()
        let size = app.sliders["Size"]
        XCTAssert(size.waitForExistence(timeout: 10))
        size.adjust(toNormalizedSliderPosition: 0)
        Thread.sleep(forTimeInterval: 3)
        shot("77b-soft-edges-small")
        chooseLayerOption("Delete layer")
        addLens("Bokeh")
        XCTAssertFalse(light.exists)
        chooseLayerOption("Hide")
        XCTAssertEqual(app.buttons["Bokeh layer"].value as? String, "Hidden")
        chooseLayerOption("Delete layer")
        XCTAssertFalse(app.buttons["Bokeh layer"].waitForExistence(timeout: 2))
        save("Save as a copy")
        // The new copy shows, not the photo it was made from.
        let center = CGPoint(x: app.frame.midX, y: app.frame.midY + 20)
        let saved = Date.now
        while brightness(at: center) < 0.6, Date.now.timeIntervalSince(saved) < 60 { Thread.sleep(forTimeInterval: 1) }
        shot("75-copy-after-saving")
        if brightness(at: center) < 0.6 { print(app.debugDescription) }
        XCTAssertGreaterThan(brightness(at: center), 0.6)
        app.navigationBars.buttons.firstMatch.tap()
        // The copy keeps its light, so it can be moved again.
        let copy = photos.matching(NSPredicate(format: "label CONTAINS ', edited'")).firstMatch
        XCTAssert(copy.waitForExistence(timeout: 30))
        shot("73-lens-in-library")
        copy.tap()
        shot("72-lens-saved")
        // The light was dragged to the middle, over dark hills. A large photo can take a while to show.
        let middle = CGPoint(x: app.frame.midX, y: app.frame.midY + 20)
        let start = Date.now
        while brightness(at: middle) < 0.6, Date.now.timeIntervalSince(start) < 60 { Thread.sleep(forTimeInterval: 1) }
        print("time: the saved photo showed after \(Date.now.timeIntervalSince(start)) s")
        shot("74-lens-saved-later")
        XCTAssertGreaterThan(brightness(at: middle), 0.6)
        app.buttons["Edit"].tap()
        waitUntilEnabled(app.buttons["Look Mono"])
        app.buttons["Lens"].tap()
        XCTAssert(light.waitForExistence(timeout: 10))
    }

    private func addLens(_ name: String) {
        app.buttons["Add an effect"].tap()
        let tile = app.buttons["Add \(name)"]
        XCTAssert(app.navigationBars["Add an effect"].waitForExistence(timeout: 10))
        scroll(to: tile)
        tile.tap()
        XCTAssert(app.buttons["\(name) layer"].waitForExistence(timeout: 10))
    }

    /// Tiles further down only exist once they are near the screen.
    private func scroll(to tile: XCUIElement) {
        for _ in 0..<10 where !tile.exists || tile.frame.maxY > app.frame.maxY - 40 { app.swipeUp(velocity: .slow) }
    }

    /// Isn't part of the usual run: how long saving takes, since the Photos service once kept some copies waiting (issue 2).
    func testSavingManyCopies() {
        app.launchArguments = []
        app.launch()
        app.tabBars.buttons["Library"].tap()
        allowPhotos()
        XCTAssert(app.buttons["Add iPhone photos"].waitForExistence(timeout: 20))
        addFromIPhone([0])
        var times: [Double] = []
        for round in 1...15 {
            XCTAssert(app.buttons["Edit"].waitForExistence(timeout: 30))
            app.buttons["Edit"].tap()
            waitUntilEnabled(app.buttons["Look Golden"])
            app.buttons[round.isMultiple(of: 2) ? "Look Golden" : "Look Vivid"].tap()
            waitUntilEnabled(app.buttons["Save"])
            app.buttons["Save"].tap()
            let choice = app.buttons["Save as a copy"]
            XCTAssert(choice.waitForExistence(timeout: 10))
            Thread.sleep(forTimeInterval: 1)
            var start = Date.now
            choice.tap()
            // A lost tap leaves the menu open, which looks like a save that never ends.
            if !choice.waitForNonExistence(timeout: 5) {
                start = Date.now
                choice.tap()
            }
            XCTAssert(app.buttons["Cancel"].waitForNonExistence(timeout: 180), "Copy \(round) never ended, after \(times)")
            times.append(Date.now.timeIntervalSince(start).rounded())
        }
        // The log leaves out what a test prints.
        let list = XCTAttachment(string: "Seconds for each copy: \(times)")
        list.name = "saving-times"
        list.lifetime = .keepAlways
        add(list)
        // One that waits stands out from the others, however slow the computer is.
        let usual = times.sorted()[times.count / 2]
        XCTAssertLessThan(times.max()!, usual * 3 + 5, "\(times)")
    }

    /// Isn't part of the usual run: the pictures of the README, with the simulator's own photos in the cameras.
    func testReadme() { takeStorePictures() }

    func testReadmeInSpanish() {
        app.launchArguments += ["-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        takeStorePictures(inSpanish: true)
    }

    private func takeStorePictures(inSpanish: Bool = false) {
        func name(_ english: String, _ spanish: String) -> String { inSpanish ? spanish : english }
        openDownloadedPhoto(inSpanish: inSpanish)
        app.buttons[name("Edit", "Editar")].tap()
        waitUntilEnabled(app.buttons[name("Look Mono", "Filtro Mono")])
        Thread.sleep(forTimeInterval: 10)
        shot("readme-looks")
        app.buttons[name("Lens", "Lente")].tap()
        XCTAssert(app.buttons[name("Favorite Flare", "Favorito: Destello")].waitForExistence(timeout: 45))
        app.buttons[name("Favorite Flare", "Favorito: Destello")].tap()
        XCTAssert(app.buttons[name("Flare layer", "Capa: Destello")].waitForExistence(timeout: 10))
        app.sliders.firstMatch.adjust(toNormalizedSliderPosition: 0.8)
        Thread.sleep(forTimeInterval: 15)
        shot("readme-lens")
        app.buttons[name("Undo", "Deshacer")].tap()
        app.buttons[name("Undo", "Deshacer")].tap()
        app.buttons[name("Frame", "Marco")].tap()
        app.buttons[name("White", "Blanco")].tap()
        app.buttons["4:5"].tap()
        let caption = app.switches[name("Camera and settings", "Cámara y ajustes")]
        waitUntilEnabled(caption)
        caption.switches.firstMatch.tap()
        Thread.sleep(forTimeInterval: 10)
        shot("readme-frame")
        app.buttons[name("Cancel", "Cancelar")].firstMatch.tap()
        for discard in ["Discard changes", "Discard", "Descartar cambios"] where app.buttons[discard].waitForExistence(timeout: 3) { app.buttons[discard].tap() }
        app.terminate()
        app.launch()
        app.buttons[name("Connect to Fujifilm", "Conectar con Fujifilm")].tap()
        XCTAssert(photo("DSCF2350").waitForExistence(timeout: 30))
        Thread.sleep(forTimeInterval: 8)
        shot("readme-gallery")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssert(app.staticTexts[name("Connected to Fujifilm X30", "Conectada: Fujifilm X30")].waitForExistence(timeout: 15))
        shot("readme-cameras")
    }

    /// Pictures of every screen on an iPhone Duo. By hand, with "iPhone Duo" as the phone.
    func testReadmeDuo() throws {
        var windows = ""
        /// run.sh gives the app the size of the open display and takes the pictures. Afterwards the phone is closed again, where taps work.
        func ask(_ size: String, _ name: String) {
            try? "\(size) \(name)".write(toFile: "/tmp/duo-ask", atomically: true, encoding: .utf8)
            let end = Date.now.addingTimeInterval(200)
            while Date.now < end, (try? String(contentsOfFile: "/tmp/duo-done", encoding: .utf8))?.contains(name) != true { Thread.sleep(forTimeInterval: 0.5) }
            windows += "\(name) \(size): \(app.windows.firstMatch.frame)\n"
            try? windows.write(toFile: "/tmp/duo-windows", atomically: true, encoding: .utf8)
        }
        func both(_ name: String) {
            ask("669x951", "duo-\(name)-tall")
            ask("951x669", "duo-\(name)-wide")
            shot("duo-\(name)-xcode")
            ask("closed", "duo-\(name)-closed")
            app.activate()
        }
        app.launch()
        XCTAssert(app.buttons["Connect to Nikon"].waitForExistence(timeout: 30))
        shot("duo-0-closed")
        both("1-cameras")
        app.buttons["Connect to Nikon"].firstMatch.tap()
        XCTAssert(photo("DSC_0774").waitForExistence(timeout: 30))
        both("2-gallery")
        photo("DSC_0774").tap()
        let download = app.buttons["Download"]
        XCTAssert(download.waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 5)
        both("3-gallery-photo")
        download.tap()
        allowPhotos()
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '1 photo saved'")).firstMatch.waitForExistence(timeout: 180))
        shot("duo-3-saved")
        app.terminate()
        app.launch()
        XCTAssert(app.buttons["Library"].firstMatch.waitForExistence(timeout: 30))
        app.buttons["Library"].firstMatch.tap()
        XCTAssert(photos.firstMatch.waitForExistence(timeout: 20))
        both("4-library")
        photos.firstMatch.tap()
        XCTAssert(app.buttons["Edit"].waitForExistence(timeout: 20))
        both("5-photo")
        app.buttons["Edit"].tap()
        for tool in ["Looks", "Adjust", "Lens"] {
            XCTAssert(app.buttons[tool].firstMatch.waitForExistence(timeout: 20))
            app.buttons[tool].firstMatch.tap()
            Thread.sleep(forTimeInterval: tool == "Looks" || tool == "Lens" ? 12 : 2)
            both("6-\(tool)")
        }
        print(app.debugDescription)
    }

    /// Measures, and isn't part of the usual run: from the tap to the first picture on screen, next to one of Apple's apps.
    func testLaunchTime() {
        app.launchArguments = []
        let options = XCTMeasureOptions()
        options.iterationCount = 8
        measure(metrics: [XCTApplicationLaunchMetric()], options: options) { app.launch() }
        func seconds(_ app: XCUIApplication, until item: XCUIElement) -> String {
            let times = (0..<6).map { _ -> Double in
                app.terminate()
                let start = Date.now
                app.launch()
                XCTAssert(item.waitForExistence(timeout: 60))
                return Date.now.timeIntervalSince(start)
            }
            return times.map { $0.formatted(.number.precision(.fractionLength(2))) }.joined(separator: " ")
        }
        let contacts = XCUIApplication(bundleIdentifier: "com.apple.MobileAddressBook")
        let text = "Sunpier \(seconds(app, until: app.tabBars.buttons["Library"]))\nContacts \(seconds(contacts, until: contacts.navigationBars.firstMatch))"
        let note = XCTAttachment(string: text)
        note.name = "launch"
        note.lifetime = .keepAlways
        add(note)
    }

    func testEditAndShare() {
        openDownloadedPhoto()

        app.buttons["Edit"].tap()
        waitUntilEnabled(app.buttons["Look Mono"])
        let mono = app.buttons["Look Mono"]
        // A busy computer can miss a swipe.
        for _ in 0..<5 where !app.frame.contains(mono.frame) {
            let row = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 0, dy: mono.frame.midY))
            row.withOffset(CGVector(dx: 300, dy: 0)).press(forDuration: 0.05, thenDragTo: row.withOffset(CGVector(dx: 60, dy: 0)))
        }
        mono.tap()
        XCTAssert(app.buttons["Look Mono"].isSelected)
        shot("36-looks")
        app.buttons["Adjust"].tap()
        app.sliders.firstMatch.adjust(toNormalizedSliderPosition: 0.7)
        shot("37-adjust")
        // A double tap on the button or the slider turns it off, and another one brings it back.
        let position = app.sliders.firstMatch.normalizedSliderPosition
        app.buttons["Exposure"].doubleTap()
        XCTAssert(app.buttons["Turn Exposure on"].waitForExistence(timeout: 10))
        shot("66-exposure-off")
        app.sliders.firstMatch.doubleTap()
        XCTAssert(app.buttons["Set Exposure back"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.sliders.firstMatch.normalizedSliderPosition, position, accuracy: 0.03)
        app.sliders.firstMatch.doubleTap()
        XCTAssert(app.buttons["Turn Exposure on"].waitForExistence(timeout: 10))
        app.buttons["Turn Exposure on"].tap()
        XCTAssertEqual(app.sliders.firstMatch.normalizedSliderPosition, position, accuracy: 0.03)
        let picture = app.descendants(matching: .any)["Edited photo"].firstMatch
        XCTAssertLessThan(brightnessAbovePhoto(), 0.2)
        picture.pinch(withScale: 2.5, velocity: 2)
        shot("57-zoomed")
        XCTAssertGreaterThan(brightnessAbovePhoto(), 0.5)
        picture.swipeLeft()
        shot("67-zoomed-and-moved")
        picture.doubleTap()
        // The shape behind the chosen tool can be dragged to another one, past the ones between.
        app.buttons["Looks"].press(forDuration: 0.05, thenDragTo: app.buttons["Frame"], withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssert(app.buttons["Frame"].isSelected && !app.buttons["Looks"].isSelected)
        app.buttons["Frame"].press(forDuration: 0.05, thenDragTo: app.buttons["Effects"], withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssert(app.buttons["Effects"].isSelected)
        app.sliders.firstMatch.adjust(toNormalizedSliderPosition: 0.9)
        app.buttons["Light leak"].tap()
        app.sliders.firstMatch.adjust(toNormalizedSliderPosition: 0.6)
        app.buttons["Light leak"].swipeLeft()
        app.buttons["Vignette"].tap()
        app.sliders.firstMatch.adjust(toNormalizedSliderPosition: 0.1)
        shot("44-effects")
        app.buttons["Crop"].tap()
        XCTAssert(app.images["Part to keep"].waitForExistence(timeout: 90))
        app.buttons["Square"].tap()
        app.buttons["Vertical"].tap()
        app.sliders.firstMatch.adjust(toNormalizedSliderPosition: 0.9)
        shot("58-tilt-guides", settles: false)
        shot("38-crop")
        app.images["Part to keep"].pinch(withScale: 1.6, velocity: 1)
        shot("59-crop-guides", settles: false)
        app.images["Part to keep"].swipeRight()
        shot("68-crop-moved")
        save("Save as a copy")
        app.navigationBars.buttons.firstMatch.tap()
        let both = expectation(for: NSPredicate(format: "count == 2"), evaluatedWith: photos)
        wait(for: [both], timeout: 30)
        shot("39-copy")

        // A copy keeps its settings, so they can be changed again.
        let copy = photos.matching(NSPredicate(format: "label CONTAINS ', edited'")).firstMatch
        XCTAssert(copy.waitForExistence(timeout: 15))
        copy.tap()
        app.buttons["Edit"].tap()
        waitUntilEnabled(app.buttons["Look Golden"])
        XCTAssert(app.buttons["Look Mono"].isSelected)
        shot("60-copy-edited-again")
        app.buttons["Look Golden"].tap()
        save("Save to this photo")
        app.buttons["Edit"].tap()
        waitUntilEnabled(app.buttons["Look Golden"])
        XCTAssert(app.buttons["Look Golden"].isSelected)
        app.buttons["Cancel"].tap()
        XCTAssert(app.buttons["Photo details"].waitForExistence(timeout: 20))
        app.navigationBars.buttons.firstMatch.tap()

        // Changing the photo itself. iOS doesn't ask, since the app added the photo.
        let untouched = photos.matching(NSPredicate(format: "NOT label CONTAINS ', edited'")).firstMatch
        XCTAssert(untouched.waitForExistence(timeout: 15))
        untouched.tap()
        app.buttons["Edit"].tap()
        waitUntilEnabled(app.buttons["Look Golden"])
        app.buttons["Look Golden"].tap()
        app.buttons["Frame"].tap()
        app.buttons["Black"].tap()
        // The editor turns gray around a black frame, so its edge shows.
        Thread.sleep(forTimeInterval: 2)
        shot("52-black-frame")
        XCTAssertEqual(brightnessAbovePhoto(), 0.2, accuracy: 0.08)
        app.buttons["White"].tap()
        app.buttons["4:5"].tap()
        let caption = app.switches["Camera and settings"]
        waitUntilEnabled(caption)
        caption.switches.firstMatch.tap()
        shot("51-frame")
        waitUntilEnabled(app.buttons["Save"].firstMatch)
        save("Save to this photo")
        shot("40-changed")

        app.buttons["Share"].tap()
        XCTAssert(app.images["Preview"].waitForExistence(timeout: 20))
        // The photo was wide, and the frame that was just saved made it tall.
        XCTAssertGreaterThan(app.images["Preview"].frame.height, app.images["Preview"].frame.width)
        app.buttons["Size, Full"].tap()
        let small = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Small'")).firstMatch
        XCTAssert(small.waitForExistence(timeout: 10))
        shot("52-share-sizes")
        small.tap()
        XCTAssert(app.buttons["Size, Small"].waitForExistence(timeout: 10))
        shot("41-share")
        app.buttons["Share now"].tap()
        XCTAssert(app.otherElements["ActivityListView"].waitForExistence(timeout: 60))
        shot("42-share-sheet")
        app.swipeDown(velocity: .fast)
        for _ in 0..<3 where !app.buttons["Photo details"].isHittable {
            if app.buttons["Close"].firstMatch.waitForExistence(timeout: 5) { app.buttons["Close"].firstMatch.tap() }
        }

        // The editor also opens from Share.
        app.buttons["Share"].tap()
        XCTAssert(app.images["Preview"].waitForExistence(timeout: 20))
        app.buttons["More"].tap()
        app.buttons["Edit first"].tap()
        waitUntilEnabled(app.buttons["Look Golden"])
        app.buttons["Cancel"].tap()
        XCTAssert(app.buttons["Photo details"].waitForExistence(timeout: 20))

        // The open photo has the same choices as a long press in the grid.
        app.buttons["Photo options"].tap()
        XCTAssert(app.buttons["Add to album"].waitForExistence(timeout: 10))
        XCTAssert(app.buttons["Add post"].exists && app.buttons["Write a note"].exists)
        shot("52-photo-options")
        app.buttons["Add to album"].tap()
        XCTAssert(app.navigationBars["Add to album"].waitForExistence(timeout: 10))
        app.buttons["Close"].firstMatch.tap()
        XCTAssert(app.navigationBars["Add to album"].waitForNonExistence(timeout: 10))

        // A post with its link, and a note.
        app.buttons["Photo details"].tap()
        XCTAssert(details.waitForExistence(timeout: 10))
        for _ in 0..<4 where !app.buttons["Write a note"].isHittable { app.swipeUp() }
        app.buttons["Add post"].tap()
        XCTAssert(app.buttons["Instagram"].waitForExistence(timeout: 10))
        shot("53-add-post")
        app.textFields["Link, if you have it"].tap()
        app.textFields["Link, if you have it"].typeText("https://www.instagram.com/p/Example/?igsh=abc")
        XCTAssert(app.buttons["Instagram"].isSelected)
        shot("54-post-link")
        app.buttons["Save post"].tap()
        XCTAssert(app.descendants(matching: .any)["Open on Instagram"].firstMatch.waitForExistence(timeout: 10))
        // Another site gives the post its name.
        app.buttons["Add post"].tap()
        XCTAssert(app.buttons["Instagram"].waitForExistence(timeout: 10))
        app.textFields["Link, if you have it"].tap()
        app.textFields["Link, if you have it"].typeText("https://www.behance.net/gallery/1")
        XCTAssert(app.textFields["Name of the post's place"].waitForExistence(timeout: 10))
        shot("107-other-site")
        app.buttons["Save post"].tap()
        XCTAssert(app.descendants(matching: .any)["Open on Behance"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["Write a note"].tap()
        let note = app.textViews["Note"]
        XCTAssert(note.waitForExistence(timeout: 10))
        note.tap()
        note.typeText("The sun goes down slowly,\nas if it knew\nthat I am still looking.")
        shot("55-note")
        app.buttons["Done"].firstMatch.tap()
        XCTAssert(app.buttons["Edit note"].waitForExistence(timeout: 10))
        shot("56-posts-and-note")
        app.terminate()
        app.launch()
        app.tabBars.buttons["Library"].tap()
        XCTAssert(photos.firstMatch.waitForExistence(timeout: 20))
        XCTAssertEqual(photos.count, 2)
        app.buttons["Filter and group"].tap()
        app.buttons["Not posted"].tap()
        let one = expectation(for: NSPredicate(format: "count == 1"), evaluatedWith: photos)
        wait(for: [one], timeout: 15)
        shot("43-not-posted")
        app.buttons["Filter and group"].tap()
        shot("49-filters")
        app.buttons["With a note"].tap()
        wait(for: [expectation(for: NSPredicate(format: "count == 1"), evaluatedWith: photos)], timeout: 15)
        app.buttons["Filter and group"].tap()
        app.buttons["Edited"].tap()
        let edited = expectation(for: NSPredicate(format: "count == 2"), evaluatedWith: photos)
        wait(for: [edited], timeout: 15)
        app.buttons["Filter and group"].tap()
        app.buttons["Not edited"].tap()
        XCTAssert(app.staticTexts["No photos"].waitForExistence(timeout: 15))

        // A copy also goes back to the photo as the camera made it.
        app.buttons["Filter and group"].tap()
        app.buttons["All photos"].tap()
        XCTAssert(copy.waitForExistence(timeout: 15))
        photos.matching(NSPredicate(format: "NOT label CONTAINS ', posted'")).firstMatch.tap()
        app.buttons["Edit"].tap()
        waitUntilEnabled(app.buttons["Look Golden"])
        app.buttons["More"].tap()
        app.buttons["Go back to the original"].tap()
        XCTAssert(app.buttons["Photo details"].waitForExistence(timeout: 60))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssert(untouched.waitForExistence(timeout: 15))
    }

    /// Dragging, pinching and the other small touches of the grids.
    func testGalleryTouches() {
        app.launch()
        app.buttons["Connect to Fujifilm"].tap()
        XCTAssert(photo("DSCF2350").waitForExistence(timeout: 30))

        // A pinch puts more photos in a row, and spreading the fingers fewer.
        let usual = photo("DSCF2350").frame.width
        photo("DSCF2346").pinch(withScale: 0.5, velocity: -1)
        wait(for: [expectation(for: NSPredicate { _, _ in self.photo("DSCF2350").frame.width < usual - 10 }, evaluatedWith: nil)], timeout: 10)
        shot("90-more-per-row")
        // In the middle of the list, the photo under the fingers stays there.
        app.swipeUp()
        Thread.sleep(forTimeInterval: 1)
        let middle = app.frame.midY
        let held = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'DSCF'")).allElementsBoundByIndex.first { $0.frame.minY < middle && $0.frame.maxY > middle }
        if let name = held?.label {
            app.scrollViews.firstMatch.pinch(withScale: 1.6, velocity: 1)
            Thread.sleep(forTimeInterval: 1)
            shot("109-pinched-in-the-middle")
            XCTAssert(abs(app.buttons[name].firstMatch.frame.midY - middle) < 260, "\(name) moved to \(app.buttons[name].firstMatch.frame)")
        }
        app.swipeDown(velocity: .fast)
        app.swipeDown(velocity: .fast)
        photo("DSCF2346").pinch(withScale: 3, velocity: 2)
        wait(for: [expectation(for: NSPredicate { _, _ in self.photo("DSCF2350").frame.width > usual + 10 }, evaluatedWith: nil)], timeout: 10)
        shot("91-fewer-per-row")
        app.buttons["Filter"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photos per row'")).firstMatch.tap()
        app.buttons["3"].tap()
        wait(for: [expectation(for: NSPredicate { _, _ in abs(self.photo("DSCF2350").frame.width - usual) < 2 }, evaluatedWith: nil)], timeout: 10)

        // Dragging chooses all on the way. Starting on a chosen one lets go of them.
        app.buttons["Select"].tap()
        photo("DSCF2350").press(forDuration: 0.05, thenDragTo: photo("DSCF2348"))
        XCTAssert(app.navigationBars["3 selected"].waitForExistence(timeout: 10))
        shot("92-drag-select")
        checkTick(on: photo("DSCF2349"))
        photo("DSCF2349").press(forDuration: 0.05, thenDragTo: photo("DSCF2348"))
        XCTAssert(app.navigationBars["1 selected"].waitForExistence(timeout: 10))
        photo("DSCF2349").press(forDuration: 0.05, thenDragTo: photo("DSCF2348"))
        XCTAssert(app.navigationBars["3 selected"].waitForExistence(timeout: 10))
        app.buttons["Download"].tap()
        allowPhotos()
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '3 photos saved'")).firstMatch.waitForExistence(timeout: 60))
        app.navigationBars.buttons.firstMatch.tap()
        app.tabBars.buttons["Library"].tap()
        XCTAssert(photos.firstMatch.waitForExistence(timeout: 20))

        // Swiping down closes an open photo.
        photos.firstMatch.tap()
        XCTAssert(app.buttons["Delete"].waitForExistence(timeout: 20))
        app.scrollViews["Photo"].firstMatch.swipeDown()
        XCTAssert(app.buttons["Delete"].waitForNonExistence(timeout: 10))

        // The three differ in ISO, compensation and focal length, so some go and some stay.
        let all = photos.count
        func knob(_ name: String) -> XCUIElement { app.descendants(matching: .any)[name].firstMatch }
        func count(_ format: String) {
            wait(for: [expectation(for: NSPredicate(format: "count \(format)"), evaluatedWith: photos)], timeout: 20)
        }
        func closeFilters(removing ends: String...) {
            app.buttons["Done"].tap()
            for end in ends {
                app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Remove filter' AND label CONTAINS %@", end)).firstMatch.tap()
            }
            count("== \(all)")
        }
        openFilters()
        shot("111-filters")
        for (name, end) in [("ISO", "ISO"), ("Exposure compensation", "EV"), ("Focal length", "mm")] {
            bring(knob("\(name), highest")).press(forDuration: 0.1, thenDragTo: knob("\(name), lowest"))
            count("> 0 AND count < \(all)")
            shot("112-filter-by-\(end)")
            closeFilters(removing: end)
            openFilters()
        }
        // Only one was taken with flash. Scrolling there moved no slider.
        bring(app.buttons["With flash"]).tap()
        count("== 1")
        shot("112-filter-by-flash")
        closeFilters(removing: "With flash")
        // Several at once. None is square.
        openFilters()
        app.buttons["Wide"].tap()
        app.buttons["3:2"].tap()
        app.buttons["4:3"].tap()
        app.buttons["Photos"].tap()
        shot("112-filter-by-shape")
        app.buttons["Reset"].tap()
        count("== \(all)")
        app.buttons["1:1"].tap()
        XCTAssert(app.staticTexts["No photos"].waitForExistence(timeout: 20))
        closeFilters(removing: "1:1")
        openFilters()
        let years = app.buttons.matching(NSPredicate(format: "label MATCHES '20[0-9]{2}'"))
        bring(years.firstMatch).tap()
        shot("113-filter-by-date")
        closeFilters(removing: "20")

        // Tapping the open tab goes back to its start.
        app.tabBars.buttons["Library"].tap()
        XCTAssert(app.buttons["New album"].waitForExistence(timeout: 10))
        checkTitle("Library", scrolls: false)
        app.tabBars.buttons["Cameras"].tap()
        checkTitle("Cameras", scrolls: false)

        // The menu of the app's icon.
        XCUIDevice.shared.press(.home)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let icon = springboard.icons["Sunpier"].firstMatch
        XCTAssert(icon.waitForExistence(timeout: 20))
        icon.press(forDuration: 1.5)
        let library = springboard.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Library'")).firstMatch
        if !library.waitForExistence(timeout: 10) { print(springboard.debugDescription) }
        shot("95-icon-menu")
        library.tap()
        XCTAssert(app.buttons["New album"].waitForExistence(timeout: 20))
    }

    private var springboard: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }

    /// A button of iOS itself.
    private func tapOutside(_ name: String) {
        let button = springboard.buttons[name].firstMatch
        if !button.waitForExistence(timeout: 60) { print(springboard.debugDescription) }
        button.tap()
    }

    /// The whole screen, also outside the app.
    private func screen(_ name: String) {
        Thread.sleep(forTimeInterval: 3)
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    /// Puts our widget on the Home Screen. The small one comes first in the gallery.
    private func addWidget(small: Bool) {
        XCTAssert(springboard.icons["Sunpier"].firstMatch.waitForExistence(timeout: 60), "widget step 1")
        // An empty place, just above the dock.
        let empty = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
        empty.press(forDuration: 2)
        // A busy simulator can lose the press.
        if !springboard.buttons["Edit"].firstMatch.waitForExistence(timeout: 15) { empty.press(forDuration: 2) }
        // iOS can take minutes to notice the widget of an app that was just installed.
        let nothing = springboard.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'No Results'")).firstMatch
        for attempt in 0..<6 {
            if attempt > 0 {
                springboard.buttons["Close"].firstMatch.tap()
                Thread.sleep(forTimeInterval: 25)
            }
            if springboard.buttons["Edit"].firstMatch.exists { tapOutside("Edit") }
            tapOutside("Add Widget")
            let search = springboard.searchFields.firstMatch
            XCTAssert(search.waitForExistence(timeout: 60), "widget step 2")
            search.tap()
            search.typeText("Sunpier")
            if !nothing.waitForExistence(timeout: 6) { break }
        }
        screen("100-widget-search")
        XCTAssertFalse(nothing.exists, "iOS doesn't list the widget")
        let found = springboard.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Sunpier' AND elementType != %d", XCUIElement.ElementType.icon.rawValue))
        found.allElementsBoundByIndex.last { $0.isHittable }?.tap()
        Thread.sleep(forTimeInterval: 2)
        if !small {
            springboard.swipeLeft()
            Thread.sleep(forTimeInterval: 2)
        }
        screen(small ? "109-small-gallery" : "101-widget-gallery")
        springboard.buttons.matching(NSPredicate(format: "label CONTAINS 'Add Widget'")).firstMatch.tap()
        XCUIDevice.shared.press(.home)
    }

    /// The real widget on the Home Screen, with photos and without.
    func testWidgets() {
        app.launch()
        app.buttons["Connect to Fujifilm"].tap()
        XCTAssert(photo("DSCF2350").waitForExistence(timeout: 30))
        app.buttons["Select"].tap()
        for name in ["DSCF2350", "DSCF2349", "DSCF2348"] { photo(name).tap() }
        app.buttons["Download"].tap()
        allowPhotos()
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '3 photos saved'")).firstMatch.waitForExistence(timeout: 60))
        app.navigationBars.buttons.firstMatch.tap()
        app.tabBars.buttons["Library"].tap()
        XCTAssert(photos.firstMatch.waitForExistence(timeout: 20))
        // An open photo makes way for the one that the widget opens.
        photos.element(boundBy: 2).tap()
        XCTAssert(app.buttons["Delete"].waitForExistence(timeout: 20))
        // The small copies for the widget.
        Thread.sleep(forTimeInterval: 10)
        let before = colorOfOpenPhoto()

        XCUIDevice.shared.press(.home)
        addWidget(small: false)
        screen("102-widget")

        let last = springboard.descendants(matching: .any).matching(NSPredicate(format: "label == 'Photo'")).firstMatch
        XCTAssert(last.waitForExistence(timeout: 60), "widget step 3")
        last.tap()
        XCTAssert(app.wait(for: .runningForeground, timeout: 60), "widget step 4")
        XCTAssert(app.buttons["Delete"].waitForExistence(timeout: 60), "widget step 5")
        shot("103-photo-from-widget")
        // The three photos share a date and have other colors.
        let change = zip(colorOfOpenPhoto(), before).map { abs(Int($0) - Int($1)) }.max() ?? 0
        XCTAssertGreaterThan(change, 20, "the widget opened the same photo")

        XCUIDevice.shared.press(.home)
        let connect = springboard.descendants(matching: .any).matching(NSPredicate(format: "label == 'Connect'")).firstMatch
        XCTAssert(connect.waitForExistence(timeout: 60), "widget step 6")
        connect.tap()
        XCTAssert(app.wait(for: .runningForeground, timeout: 60), "widget step 7")
        XCTAssert(photo("DSCF2350").waitForExistence(timeout: 30), "widget step 8")
        shot("104-camera-from-widget")

        // Set to another camera, it no longer follows the last one.
        XCUIDevice.shared.press(.home)
        XCTAssert(connect.waitForExistence(timeout: 60), "widget step 9")
        connect.press(forDuration: 1.5)
        tapOutside("Edit Widget")
        // A busy simulator can lose the tap.
        if !springboard.buttons["Edit Widget"].firstMatch.waitForNonExistence(timeout: 10) { tapOutside("Edit Widget") }
        let choice = springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Last used' OR value CONTAINS 'Last used'")).firstMatch
        if !choice.waitForExistence(timeout: 30) { print(springboard.debugDescription) }
        screen("105-edit-widget")
        choice.tap()
        let nikon = springboard.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Nikon'")).firstMatch
        if !nikon.waitForExistence(timeout: 30) { print(springboard.debugDescription) }
        screen("106-widget-cameras")
        nikon.tap()
        Thread.sleep(forTimeInterval: 5)
        screen("106b-widget-picked")
        // A tap next to the settings closes them.
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        XCTAssert(springboard.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Nikon'")).firstMatch.waitForExistence(timeout: 60), "widget step 10")
        screen("107-widget-nikon")
        connect.tap()
        XCTAssert(app.wait(for: .runningForeground, timeout: 60), "widget step 11")
        XCTAssert(photo("DSC_0776").waitForExistence(timeout: 30), "widget step 12")
        shot("108-nikon-from-widget")
    }

    /// The small widget, and the button in Control Center.
    func testSmallWidgetAndControl() {
        app.launch()
        app.buttons["Connect to Fujifilm"].tap()
        XCTAssert(photo("DSCF2350").waitForExistence(timeout: 30))
        photo("DSCF2350").tap()
        app.buttons["Download"].tap()
        allowPhotos()
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'saved'")).firstMatch.waitForExistence(timeout: 60))
        Thread.sleep(forTimeInterval: 10)
        XCUIDevice.shared.press(.home)
        addWidget(small: true)
        screen("110-small-widget")
        let widget = springboard.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Connect to Fujifilm'")).firstMatch
        XCTAssert(widget.waitForExistence(timeout: 60), "small widget")
        app.terminate()
        widget.tap()
        XCTAssert(app.wait(for: .runningForeground, timeout: 60), "small widget opens the app")
        XCTAssert(photo("DSCF2350").waitForExistence(timeout: 30), "small widget opens the camera")

        app.terminate()
        let corner = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.005))
        corner.press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.6)))
        screen("111-control-center")
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.93)).press(forDuration: 2)
        screen("112-control-center-editing")
        springboard.buttons.matching(NSPredicate(format: "label CONTAINS 'Add a Control'")).firstMatch.tap()
        let search = springboard.searchFields.firstMatch
        XCTAssert(search.waitForExistence(timeout: 60), "control gallery")
        search.tap()
        search.typeText("Sunpier")
        screen("113-control-search")
        let controls = springboard.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Connect'"))
        controls.allElementsBoundByIndex.last { $0.isHittable }?.tap()
        screen("114-control")
        // An empty place ends the editing.
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()
        screen("115-control-ready")
        controls.allElementsBoundByIndex.last { $0.isHittable }?.tap()
        XCTAssert(app.wait(for: .runningForeground, timeout: 60), "the control opens the app")
        XCTAssert(photo("DSCF2350").waitForExistence(timeout: 30), "the control opens the camera")
    }

    /// The mean color in the middle of the screen: red, green and blue.
    private func colorOfOpenPhoto() -> [UInt8] {
        guard let screen = XCUIScreen.main.screenshot().image.cgImage else { return [] }
        let (width, height) = (CGFloat(screen.width), CGFloat(screen.height))
        guard let middle = screen.cropping(to: CGRect(x: width * 0.1, y: height * 0.52, width: width * 0.8, height: height * 0.1)) else { return [] }
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.interpolationQuality = .medium
        context?.draw(middle, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Array(pixel.prefix(3))
    }

    func testDroppingOnAlbums() {
        app.launch()
        app.buttons["Connect to Fujifilm"].tap()
        XCTAssert(photo("DSCF2350").waitForExistence(timeout: 30))
        app.buttons["Select"].tap()
        for name in ["DSCF2350", "DSCF2349", "DSCF2348"] { photo(name).tap() }
        app.buttons["Download"].tap()
        allowPhotos()
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '3 photos saved'")).firstMatch.waitForExistence(timeout: 60))
        app.navigationBars.buttons.firstMatch.tap()
        app.tabBars.buttons["Library"].tap()
        XCTAssert(photos.firstMatch.waitForExistence(timeout: 20))

        app.buttons["New album"].tap()
        app.textFields["Name"].typeText("Trip")
        app.buttons["Create"].tap()
        func album(_ count: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Trip' AND label CONTAINS %@", count)).firstMatch
        }
        XCTAssert(album("0 photos").waitForExistence(timeout: 10))
        // Onto the album itself, once the new one has settled. A busy simulator can lose a drag.
        Thread.sleep(forTimeInterval: 3)
        for hold in [0.7, 1, 1.5] where album("0 photos").exists {
            photos.element(boundBy: 0).press(forDuration: hold, thenDragTo: album("0 photos"), withVelocity: .slow, thenHoldForDuration: 1.5)
            guard !album("1 photo").waitForExistence(timeout: 10) else { break }
            // The press opened the menu, and the way to the album got lost.
            if app.buttons["Add to album"].exists { app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.95)).tap() }
            _ = app.buttons["Add to album"].waitForNonExistence(timeout: 5)
        }
        XCTAssert(album("1 photo").exists)
        shot("93-dropped-on-album", settles: false)
        album("1 photo").press(forDuration: 1.5)
        _ = app.buttons["Delete album"].waitForExistence(timeout: 10)
        // iOS once showed the menu of the dropped photo here.
        XCTAssertFalse(app.buttons["Write a note"].exists)
        XCTAssert(app.buttons["Delete album"].exists)
        shot("96-album-menu")
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.95)).tap()
        XCTAssert(app.buttons["Delete album"].waitForNonExistence(timeout: 10))
        // The albums only come up at the bottom where there are none on top.
        let shelf = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 147, dy: 690))
        photos.element(boundBy: 1).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 1, thenDragTo: shelf, withVelocity: .slow, thenHoldForDuration: 1)
        XCTAssert(album("1 photo").exists)
        // A press that didn't move opens the menu.
        if app.buttons["Add to album"].exists { app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.95)).tap() }
        _ = app.buttons["Add to album"].waitForNonExistence(timeout: 5)
        app.tabBars.buttons["Cameras"].tap()
        XCTAssert(photo("X30, 3 photos").waitForExistence(timeout: 20))
        photo("X30, 3 photos").tap()
        wait(for: [expectation(for: NSPredicate(format: "count == 3"), evaluatedWith: photos)], timeout: 20)
        // The chosen ones together.
        app.buttons["Select"].tap()
        photos.element(boundBy: 1).press(forDuration: 0.05, thenDragTo: photos.element(boundBy: 2))
        XCTAssert(app.navigationBars["2 selected"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        checkTick(on: photos.element(boundBy: 1))
        let added = app.staticTexts["2 photos added to Trip"]
        // Let go outside of the albums, they leave again and nothing is added.
        photos.element(boundBy: 1).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 1, thenDragTo: app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)),
            withVelocity: .slow, thenHoldForDuration: 1.5
        )
        XCTAssert(app.descendants(matching: .any)["Drop on New album"].firstMatch.waitForNonExistence(timeout: 2))
        XCTAssertFalse(added.exists)
        shot("99-let-go-outside", settles: false)
        for hold in [0.7, 1, 1.5] where !added.exists {
            photos.element(boundBy: 1).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: hold, thenDragTo: shelf, withVelocity: .slow, thenHoldForDuration: 2)
            guard !added.waitForExistence(timeout: 5) else { break }
        }
        app.navigationBars.buttons.firstMatch.tap()
        app.tabBars.buttons["Library"].tap()
        XCTAssert(album("3 photos").waitForExistence(timeout: 15))

        // Removing can be taken back.
        album("3 photos").tap()
        XCTAssert(app.navigationBars["Trip"].waitForExistence(timeout: 10))
        longPress(photos.firstMatch, until: app.buttons["Remove from album"])
        app.buttons["Remove from album"].tap()
        XCTAssert(app.buttons["Undo"].waitForExistence(timeout: 10))
        shot("94-undo", settles: false)
        app.buttons["Undo"].tap()
        wait(for: [expectation(for: NSPredicate(format: "count == 3"), evaluatedWith: photos)], timeout: 20)

        // Onto "New album", which asks for a name first.
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssert(app.buttons["New album"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 2)
        let name = app.textFields["Name"]
        for hold in [0.7, 1, 1.5] where !name.exists {
            photos.element(boundBy: 0).press(forDuration: hold, thenDragTo: app.buttons["New album"], withVelocity: .slow, thenHoldForDuration: 1.5)
            guard !name.waitForExistence(timeout: 10) else { break }
            if app.buttons["Add to album"].exists { app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.95)).tap() }
            _ = app.buttons["Add to album"].waitForNonExistence(timeout: 5)
        }
        name.typeText("Coast")
        shot("97-dropped-on-new-album")
        app.buttons["Create"].tap()
        let coast = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Coast' AND label CONTAINS '1 photo'")).firstMatch
        XCTAssert(coast.waitForExistence(timeout: 20))
        shot("98-new-album-with-photo")
    }

    func testAppIcon() {
        app.launch()
        XCTAssert(app.buttons["Settings"].waitForExistence(timeout: 20))
        app.buttons["Settings"].tap()
        XCTAssert(app.buttons["Orange icon"].waitForExistence(timeout: 10))
        XCTAssert(app.buttons["Orange icon"].isSelected)
        let support = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Contact support'")).firstMatch
        for _ in 0..<5 where !support.exists { app.swipeUp(velocity: .slow) }
        XCTAssert(support.label.contains("help@sunpier.app"))
        shot("13-settings-help")
        for _ in 0..<5 where !app.buttons["Orange icon"].isHittable { app.swipeDown(velocity: .slow) }
        for name in ["Light icon", "Dark icon", "Ocean icon"] {
            app.buttons[name].tap()
            // iOS confirms every icon change with its own message.
            let confirm = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["OK"]
            // The simulator sometimes misses the first change.
            if !confirm.waitForExistence(timeout: 30) { app.buttons[name].tap() }
            XCTAssert(confirm.waitForExistence(timeout: 60))
            confirm.tap()
            // A tap on the next icon is lost while the message closes.
            XCTAssert(confirm.waitForNonExistence(timeout: 30))
            let selected = expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: app.buttons[name])
            wait(for: [selected], timeout: 10)
        }
        shot("14-app-icon")
        // The version hides something.
        let version = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sunpier '")).firstMatch
        for _ in 0..<5 where !version.exists || !version.isHittable { app.swipeUp() }
        for _ in 0..<7 { version.tap() }
        XCTAssert(version.label.contains("Rainbow"))
        shot("15-secret")
    }

    func testUnreachableCamera() {
        app.launchEnvironment["SIMULATED_CAMERAS"] = nil
        app.launch()
        XCTAssert(app.buttons["Connect to Fujifilm"].waitForExistence(timeout: 20))
        app.buttons["Connect to Fujifilm"].tap()
        shot("12-connecting")
        XCTAssert(app.buttons["Try again"].waitForExistence(timeout: 90))
        shot("13-not-connected")
    }
}
