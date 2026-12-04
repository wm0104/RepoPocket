import XCTest

final class UploadEditorTests: XCTestCase {
    func testPhotoLibraryOpensAndCancellationKeepsUploadQueue() {
        let app = launch()
        assertTarget(app, "debs/upload-editor-fixture.deb")
        let photos = app.buttons["选择照片"]
        reveal(photos, in: app); photos.tap()
        let cancel = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "取消", "Cancel")).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 15), app.debugDescription)
        screenshot(app, "upload-system-photo-library")
        cancel.tap()
        XCTAssertTrue(photos.waitForExistence(timeout: 10))
        assertTarget(app, "debs/upload-editor-fixture.deb")
        assertReadOnly(app)
    }

    func testDebRemainsOrdinaryUploadWithoutEditor() {
        let app = launch()
        assertTarget(app, "debs/upload-editor-fixture.deb")
        let menu = app.buttons["文件操作：upload-editor-fixture.deb"]
        reveal(menu, in: app, coordinateTap: true)
        menu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["更改位置"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["移除此待处理项"].exists)
        XCTAssertFalse(app.buttons["编辑包信息"].exists)
        app.tap()
        reveal(app.buttons["upload-preview"], in: app); app.buttons["upload-preview"].tap()
        XCTAssertTrue(app.navigationBars["确认原子提交"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["新增：debs/upload-editor-fixture.deb"].exists)
        app.buttons["取消"].tap()
        assertReadOnly(app)
    }




    func testExistingFilenameRequiresExplicitReplacement() {
        let app = launch(collision: true)
        let replace = app.buttons["确认替换同名文件…"]
        reveal(replace, in: app)
        XCTAssertTrue(replace.waitForExistence(timeout: 15), app.debugDescription)
        replace.tap()
        let confirm = app.buttons["确认替换"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        assertTarget(app, "debs/upload-editor-fixture.deb")
        reveal(app.buttons["upload-preview"], in: app); app.buttons["upload-preview"].tap()
        XCTAssertTrue(app.navigationBars["确认原子提交"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["替换：debs/upload-editor-fixture.deb"].exists)
        XCTAssertTrue(app.staticTexts["原 SHA：cccccccccccccccccccccccccccccccccccccccc"].exists)
        screenshot(app, "upload-explicit-replacement")
        app.buttons["取消"].tap()
        assertReadOnly(app)
    }



    func testMultipleFilesInheritFolderAndOneCanMoveIndependently() {
        let app = launch()
        assertTarget(app, "debs/upload-editor-fixture.deb")
        let inbox = app.buttons["待上传文件"]
        reveal(inbox, in: app); inbox.tap()
        let first = app.staticTexts["upload-fixture-one.txt"]
        XCTAssertTrue(first.waitForExistence(timeout: 10)); first.tap()
        app.staticTexts["upload-fixture-two.txt"].tap()
        app.buttons["选择 2 个文件"].tap()
        let firstTarget = app.staticTexts["upload-target-upload-fixture-one.txt"]
        reveal(firstTarget, in: app)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "debs/upload-fixture-one.txt"), object: firstTarget)], timeout: 15), .completed)
        let secondTarget = app.staticTexts["upload-target-upload-fixture-two.txt"]
        reveal(secondTarget, in: app)
        XCTAssertEqual(secondTarget.label, "debs/upload-fixture-two.txt")
        chooseFileAction("更改位置", file: "upload-fixture-one.txt", in: app)
        let parent = app.buttons["上级目录"]
        XCTAssertTrue(parent.waitForExistence(timeout: 10)); parent.tap()
        app.buttons["上传到此文件夹"].tap()
        reveal(firstTarget, in: app)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "upload-fixture-one.txt"), object: firstTarget)], timeout: 10), .completed)
        XCTAssertEqual(secondTarget.label, "debs/upload-fixture-two.txt")
        screenshot(app, "upload-multiple-independent-targets")
        assertReadOnly(app)
    }

    func testChangingBranchInvalidatesPreviouslyBoundTarget() {
        let app = launch()
        assertTarget(app, "debs/upload-editor-fixture.deb")
        let branch = app.buttons["upload-branch"]
        reveal(branch, in: app); branch.tap()
        let input = app.textFields["留空使用默认分支"]
        reveal(input, in: app); input.tap()
        let keyboardIntroduction = app.buttons["Continue"]
        if keyboardIntroduction.waitForExistence(timeout: 2) { keyboardIntroduction.tap() }
        input.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + "main\n")
        let target = app.staticTexts["upload-target-upload-editor-fixture.deb"]
        reveal(target, in: app)
        XCTAssertEqual(target.label, "请选择上传目录")
        reveal(app.buttons["upload-preview"], in: app); app.buttons["upload-preview"].tap()
        XCTAssertTrue(app.navigationBars["确认原子提交"].waitForExistence(timeout: 5))
        let reason = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "请先选择目标")).firstMatch
        XCTAssertTrue(reason.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["确认提交以上全部项目"].isEnabled)
        XCTAssertTrue(app.buttons["检查并重试"].exists)
        app.buttons["取消"].tap()
        assertReadOnly(app)
    }

    func testCancelledPickerIgnoresDelayedTargetResponse() {
        let app = launch(gated: true)
        assertTarget(app, "debs/upload-editor-fixture.deb")
        let branch = app.buttons["upload-branch"]
        reveal(branch, in: app); branch.tap()
        let input = app.textFields["留空使用默认分支"]
        reveal(input, in: app); input.tap()
        let keyboardIntroduction = app.buttons["Continue"]
        if keyboardIntroduction.waitForExistence(timeout: 2) { keyboardIntroduction.tap() }
        input.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + "main\n")
        let directory = app.buttons["upload-directory"]
        reveal(directory, in: app); directory.tap()
        let choose = app.buttons["上传到此文件夹"]
        XCTAssertTrue(choose.waitForExistence(timeout: 10)); choose.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == false"), object: choose)], timeout: 10), .completed)
        app.buttons["取消"].tap()
        let audit = app.staticTexts["upload-fixture-audit"]
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "pending=1"), object: audit)], timeout: 10), .completed)
        app.buttons["upload-fixture-resume"].tap()
        let preview = app.buttons["upload-preview"]
        reveal(preview, in: app)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: preview)], timeout: 10), .completed)
        let target = app.staticTexts["upload-target-upload-editor-fixture.deb"]
        reveal(target, in: app)
        XCTAssertEqual(target.label, "请选择上传目录", "A dismissed picker must not apply its late HEAD/tree response")
        reveal(directory, in: app)
        XCTAssertTrue(directory.label.contains("请选择"))
        assertReadOnly(app)
    }

    private func launch(collision: Bool = false, gated: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-upload-editor-style-preview"]
        if collision { app.launchArguments.append("-upload-editor-collision") }
        if gated { app.launchArguments.append("-upload-picker-gated") }
        app.launch()
        XCTAssertTrue(app.buttons["upload-directory"].waitForExistence(timeout: 20), app.debugDescription)
        return app
    }
    private func assertTarget(_ app: XCUIApplication, _ path: String) {
        let target = app.staticTexts["upload-target-upload-editor-fixture.deb"]
        reveal(target, in: app)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", path), object: target)], timeout: 15), .completed, app.debugDescription)
    }


    private func chooseFileAction(_ title: String, file: String, in app: XCUIApplication) {
        let menu = app.buttons["文件操作：" + file]
        // The Menu's AX wrapper reports non-hittable; test its visible touch target and real menu result.
        reveal(menu, in: app, coordinateTap: true)
        menu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let action = app.buttons[title]
        XCTAssertTrue(action.waitForExistence(timeout: 5), "File menu must actually open: " + app.debugDescription)
        XCTAssertTrue(action.isHittable, app.debugDescription)
        action.tap()
    }
    private func assertReadOnly(_ app: XCUIApplication) {
        app.buttons["upload-fixture-check"].tap()
        let audit = app.staticTexts["upload-fixture-audit"]
        let clean = NSPredicate { _, _ in audit.label.hasPrefix("writes=0; rejected=0; reads=") && !audit.label.contains("reads=0;") && audit.label.hasSuffix("pending=0") }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: clean, object: nil)], timeout: 5), .completed, app.debugDescription)
    }
    private func reveal(_ element: XCUIElement, in app: XCUIApplication, coordinateTap: Bool = false) {
        for attempt in 0..<20 {
            let scroll = app.collectionViews.firstMatch.exists ? app.collectionViews.firstMatch : app.tables.firstMatch
            let frame = scroll.frame.intersection(app.frame)
            let top = max(frame.minY, app.navigationBars.firstMatch.frame.maxY) + 12
            let keyboard = app.keyboards.firstMatch
            let bottom = keyboard.exists ? min(frame.maxY, keyboard.frame.minY - 20) : frame.maxY
            let viewport = CGRect(x: frame.minX, y: top, width: frame.width, height: max(60, bottom - top))
            if element.exists && (element.isHittable || coordinateTap) && viewport.contains(element.frame) { return }
            let up = element.exists ? element.frame.midY > viewport.midY : attempt < 10
            let origin = app.coordinate(withNormalizedOffset: .zero)
            let high = origin.withOffset(CGVector(dx: viewport.maxX - 12, dy: viewport.minY + 10))
            let low = origin.withOffset(CGVector(dx: viewport.maxX - 12, dy: viewport.maxY - 10))
            (up ? low : high).press(forDuration: 0.05, thenDragTo: up ? high : low)
        }
        XCTFail("Could not reveal the complete interaction target: " + app.debugDescription)
    }
    private func screenshot(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }
}
