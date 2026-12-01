import XCTest
import UIKit

final class StyleBoundaryTests: XCTestCase {
    func testWorkflowFilterCornersSurviveDispatchAndRefresh() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-workflow-selection-style-preview", "-workflow-filter-corners-preview"]
        app.launch()
        let filters = app.buttons["workflow-filters"]
        var branchOnly = false, failureOnly = false
        XCTAssertTrue(filters.waitForExistence(timeout: 20))
        func assertWorkflowGroup() {
            for _ in 0..<4 {
                let cell = app.cells.containing(.any, identifier: "workflow-filter-summary").firstMatch
                if filters.isHittable && cell.frame.minY >= app.navigationBars.firstMatch.frame.maxY { break }
                app.swipeDown()
            }
            assertGroupCorners(app, identifier: "workflow-filter-summary", top: true, bottom: false)
            let firstRun = app.buttons["workflow-run-1"]
            XCTAssertTrue(firstRun.waitForExistence(timeout: 10))
            let filterCell = app.cells.containing(.any, identifier: "workflow-filter-summary").firstMatch
            let runCell = app.cells.containing(.any, identifier: "workflow-run-1").firstMatch
            let gap = runCell.frame.minY - filterCell.frame.maxY
            let roundingError = max(runCell.frame.minY.ulp, filterCell.frame.maxY.ulp) * 8
            XCTAssertGreaterThanOrEqual(gap, -roundingError)
            XCTAssertLessThanOrEqual(gap, 2, "Filters and runs must remain one continuous group")
            let lastID = failureOnly ? 2 : (branchOnly ? 3 : 4)
            let lastRun = app.buttons["workflow-run-\(lastID)"]
            XCTAssertTrue(lastRun.waitForExistence(timeout: 10))
            let freshness = app.descendants(matching: .any)["content-freshness"].firstMatch
            let lastRunCell = app.cells.containing(.any, identifier: "workflow-run-\(lastID)").firstMatch
            let lastCell = app.cells.containing(.any, identifier: "content-freshness").firstMatch
            let top = app.navigationBars.firstMatch.frame.maxY
            let bottom = (app.tabBars.allElementsBoundByIndex + app.toolbars.allElementsBoundByIndex)
                .filter { $0.exists && !$0.frame.isEmpty && $0.frame.minY > top }
                .map { $0.frame.minY }.min() ?? app.frame.maxY
            // Hittable can mean only the row's top is visible; both corner samples must be on screen.
            for _ in 0..<8 {
                if freshness.exists && lastRun.isHittable && lastRunCell.frame.minY >= top && lastCell.frame.maxY <= bottom { break }
                if lastRunCell.frame.minY < top { app.swipeDown() } else { app.swipeUp() }
            }
            XCTAssertTrue(freshness.waitForExistence(timeout: 10))
            XCTAssertGreaterThanOrEqual(lastRunCell.frame.minY, top)
            XCTAssertGreaterThanOrEqual(lastCell.frame.minY, top)
            XCTAssertLessThanOrEqual(lastCell.frame.maxY, bottom)
            XCTAssertLessThanOrEqual(abs(lastCell.frame.minY - lastRunCell.frame.maxY), 2, "The update status must continue the final run without an empty row")
            assertGroupCorners(app, identifier: "workflow-run-\(lastID)", top: false, bottom: false)
            assertGroupCorners(app, identifier: "content-freshness", top: false, bottom: true)
            for _ in 0..<4 {
                let cell = app.cells.containing(.any, identifier: "workflow-filter-summary").firstMatch
                if filters.isHittable && cell.frame.minY >= app.navigationBars.firstMatch.frame.maxY { break }
                app.swipeDown()
            }
        }
        assertWorkflowGroup()
        chooseWorkflowAction("运行工作流", in: app)
        let picker = app.buttons["workflow-dispatch-workflow"]
        XCTAssertTrue(picker.waitForExistence(timeout: 10)); picker.tap()
        app.buttons["Build IPA · .github/workflows/build.yml"].tap()
        app.buttons["workflow-dispatch-branch"].tap()
        app.buttons["main"].tap()
        let run = app.buttons["workflow-dispatch-confirm"]
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: run)], timeout: 10), .completed)
        run.tap()
        let start = app.buttons["启动"]
        XCTAssertTrue(start.waitForExistence(timeout: 5)); start.tap()
        let result = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "GitHub 已接受启动请求")).firstMatch
        reveal(result, in: app)
        XCTAssertTrue(result.waitForExistence(timeout: 15), app.debugDescription)
        app.buttons["关闭"].tap()
        branchOnly = true
        XCTAssertTrue(filters.waitForExistence(timeout: 10))
        let first = app.cells.containing(.any, identifier: "workflow-filter-summary").firstMatch
        XCTAssertTrue(first.staticTexts.matching(NSPredicate(format: "label CONTAINS 'main'")).firstMatch.exists, "The dispatched branch must stay in the compact filter summary")
        for cycle in 0..<3 {
            assertWorkflowGroup()
            keepScreenshot(app, name: "workflow-filter-dispatch-\(cycle)")
            failureOnly.toggle()
            chooseWorkflowFilter(failureOnly ? "仅看失败记录" : "全部状态", group: "状态", in: app)
            chooseWorkflowAction("刷新", in: app)
            assertWorkflowGroup()
        }
    }

    func testLocalMergePreviewUsesCurrentBranchAndDoesNotPush() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-local-git-style-preview", "-local-merge-style-preview"]
        app.launch()
        let entry = app.buttons["localgit.merge"]
        XCTAssertTrue(entry.waitForExistence(timeout: 40)); reveal(entry, in: app); entry.tap()
        let source = app.buttons["localgit.merge-source-source"]
        XCTAssertTrue(source.waitForExistence(timeout: 15)); source.tap()
        let preview = app.buttons["localgit.merge-preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 10)); preview.tap()
        XCTAssertTrue(app.staticTexts["source → target"].waitForExistence(timeout: 20))
        let changedFile = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "merge.txt")).firstMatch
        reveal(changedFile, in: app)
        XCTAssertTrue(changedFile.waitForExistence(timeout: 20), "The native merge preview must show the source change")
        keepScreenshot(app, name: "local-branch-merge-preview")
        XCTAssertFalse(app.buttons["推送本地提交"].exists, "Preview does not open the push flow")
    }

    func testRemoteMergeRequiresPreviewAndExplicitSquashConfirmation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-remote-branch-merge-preview"]
        app.launch()
        let source = app.buttons["remote-branch-source"]
        XCTAssertTrue(source.waitForExistence(timeout: 20)); source.press(forDuration: 1)
        let merge = app.buttons["合并到其他分支…"]
        XCTAssertTrue(merge.waitForExistence(timeout: 5)); merge.tap()
        let targetPicker = app.buttons["branch-merge-target"]
        XCTAssertTrue(targetPicker.waitForExistence(timeout: 10)); targetPicker.tap()
        let target = app.buttons["remote-branch-choice-target"]
        XCTAssertTrue(target.waitForExistence(timeout: 10)); target.tap()
        let title = app.textFields["branch-merge-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5)); title.tap(); dismissKeyboardIntroduction(app)
        title.typeText("合并测试来源")
        let preview = app.buttons["branch-merge-preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5)); preview.tap()
        let changedFile = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "demo.txt")).firstMatch
        reveal(changedFile, in: app)
        XCTAssertTrue(changedFile.waitForExistence(timeout: 15), "Read-only preview must include file changes before PR creation: " + app.debugDescription)
        keepScreenshot(app, name: "remote-branch-merge-preview")
        let create = app.buttons["branch-merge-open-pr"]
        reveal(create, in: app)
        XCTAssertTrue(create.waitForExistence(timeout: 5)); create.tap()
        let refresh = app.buttons["branch-merge-refresh"]
        XCTAssertTrue(refresh.waitForExistence(timeout: 10)); reveal(refresh, in: app); refresh.tap()
        let submit = app.buttons["branch-merge-confirm"]
        XCTAssertTrue(submit.waitForExistence(timeout: 15))
        keepScreenshot(app, name: "remote-branch-squash-confirm")
        app.buttons["取消"].tap()
        XCTAssertTrue(refresh.waitForExistence(timeout: 5)); refresh.tap()
        XCTAssertTrue(submit.waitForExistence(timeout: 15)); submit.tap()
        let result = app.staticTexts["branch-merge-result"]
        reveal(result, in: app)
        XCTAssertTrue(result.waitForExistence(timeout: 20), "The verified result must be visible: " + app.debugDescription)
        XCTAssertTrue(result.label.contains("已") && result.label.contains("合并"), result.label)
        keepScreenshot(app, name: "remote-branch-squash-result")
    }
    func testSharedGroupCornersSurviveRefreshAndBackNavigation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-soft-group-lifecycle-preview"]
        app.launch()
        for name in ["仓库", "本地 Git", "设置"] {
            app.buttons[name].tap()
            XCTAssertTrue(app.staticTexts["boundary-last"].waitForExistence(timeout: 10))
            for cycle in 0..<4 {
                assertGroupCorners(app, identifier: "boundary-first", top: true, bottom: false)
                assertGroupCorners(app, identifier: "boundary-last", top: false, bottom: true)
                assertGroupCorners(app, identifier: "boundary-single", top: true, bottom: true)
                keepScreenshot(app, name: "group-corners-\(name)-\(cycle)")
                app.buttons["刷新"].tap()
                app.buttons["boundary-first"].tap()
                XCTAssertTrue(app.staticTexts["详情内容"].waitForExistence(timeout: 5))
                app.navigationBars.buttons.element(boundBy: 0).tap()
                XCTAssertTrue(app.staticTexts["boundary-last"].waitForExistence(timeout: 5))
            }
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
    }

    private func assertGroupCorners(_ app: XCUIApplication, identifier: String, top: Bool, bottom: Bool) {
        let cell = app.descendants(matching: .cell).containing(.any, identifier: identifier).firstMatch
        XCTAssertTrue(cell.exists, identifier)
        var previous = CGRect.zero, stableSamples = 0
        let stable = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let value = cell.frame
            stableSamples = !value.isEmpty && value == previous ? stableSamples + 1 : 0
            previous = value
            return stableSamples >= 2
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [stable], timeout: 10), .completed,
                       "Group frame did not settle: " + identifier + " " + app.debugDescription)
        guard let image = app.screenshot().image.cgImage else { return XCTFail("Missing screenshot") }
        let frame = cell.frame
        let scale = CGFloat(image.width) / app.frame.width
        func pixel(_ x: CGFloat, _ y: CGFloat) -> [Int] {
            guard let crop = image.cropping(to: CGRect(x: x * scale, y: y * scale, width: 1, height: 1)) else { return [] }
            var bytes = [UInt8](repeating: 0, count: 4)
            bytes.withUnsafeMutableBytes { buffer in
                let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            return bytes.prefix(3).map(Int.init)
        }
        let background = pixel(2, frame.midY)
        // Locate the actual card edge; native cells can include the list inset in their AX frame.
        let left = (0..<80).first { pixel(CGFloat($0), frame.midY).allSatisfy { $0 > 250 } }
        let right = (0..<80).first { pixel(app.frame.width - 1 - CGFloat($0), frame.midY).allSatisfy { $0 > 250 } }
        guard let left, let right else { return XCTFail("No visible row fill: \(identifier), \(frame)") }
        let fill = pixel(CGFloat(left) + 3, frame.midY)
        // Three points is inside the new 10pt curve; sample nearer the true outside corner.
        for (y, rounded) in [(frame.minY + 1, top), (frame.maxY - 2, bottom)] {
            let expected = rounded ? background : fill
            for x in [CGFloat(left) + 1, app.frame.width - CGFloat(right) - 2] {
                let corner = pixel(x, y)
                XCTAssertEqual(corner.count, 3)
                XCTAssertLessThanOrEqual(zip(corner, expected).map { abs($0 - $1) }.max() ?? 255, 8,
                    "Incorrect group boundary after refresh/back: \(identifier), \(frame), rounded=\(rounded), corner=\(corner), expected=\(expected)")
            }
        }
    }

    func testWorkflowLastCardToLoadMoreUsesCompactGap() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-workflow-selection-style-preview", "-workflow-pagination-preview"]
        app.launch()
        let next = app.buttons["加载更多"]
        for _ in 0..<24 {
            if next.exists && next.isHittable { break }
            app.swipeUp()
        }
        waitReady(next, in: app)
        // Freeze one hierarchy: separate live queries can resolve recycled list-cell frames.
        let layout = try app.collectionViews.firstMatch.snapshot()
        var pending: [XCUIElementSnapshot] = [layout], rows: [XCUIElementSnapshot] = []
        while let snapshot = pending.popLast() {
            if snapshot.elementType == .cell { rows.append(snapshot) }
            pending.append(contentsOf: snapshot.children)
        }
        func contains(_ snapshot: XCUIElementSnapshot, _ identifier: String) -> Bool {
            snapshot.identifier == identifier || (snapshot.elementType == .button && snapshot.label == identifier)
                || snapshot.children.contains { contains($0, identifier) }
        }
        let lastRows = rows.filter { contains($0, "workflow-run-30") }
        let footerRows = rows.filter { contains($0, "加载更多") }
        XCTAssertEqual(lastRows.count, 1); XCTAssertEqual(footerRows.count, 1)
        let last = try XCTUnwrap(lastRows.first), footer = try XCTUnwrap(footerRows.first)
        XCTAssertTrue(layout.frame.intersects(last.frame), "Measure the visible last row, not an offscreen recycled cell")
        let geometry = XCTAttachment(string: "viewport=\(layout.frame)|last=\(last.frame)|footer=\(footer.frame)")
        geometry.name = "workflow-pagination-fixed-snapshot"; geometry.lifetime = .keepAlways
        add(geometry)
        keepScreenshot(app, name: "workflow-pagination-compact-gap")
        let gap = footer.frame.minY - last.frame.maxY
        // AX frame subtraction can put touching edges a few floating-point ULPs below zero.
        let roundingError = max(footer.frame.minY.ulp, last.frame.maxY.ulp) * 8
        XCTAssertGreaterThanOrEqual(gap, -roundingError)
        XCTAssertLessThanOrEqual(gap, 16)
    }
    func testUpstreamWatchLinkInputKeepsFormResponsiveAndBranchSelectionExplicit() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-user-connections-style-preview", "-upstream-watch-style-preview"]
        app.launch()
        let add = app.buttons["upstream-watch-add"]
        XCTAssertTrue(app.navigationBars["RepoPocket"].waitForExistence(timeout: 20)); reveal(add, in: app); add.tap()
        let field = app.textFields["upstream-watch-repository"]
        XCTAssertTrue(app.navigationBars["跟踪仓库"].waitForExistence(timeout: 10))
        XCTAssertTrue(field.waitForExistence(timeout: 10)); reveal(field, in: app); field.tap()
        field.typeText("https://github.com/fixture-upstream/origin")
        XCTAssertEqual(field.value as? String, "https://github.com/fixture-upstream/origin")
        let branch = app.buttons["upstream-watch-branch"]
        XCTAssertTrue(branch.isEnabled)
        XCTAssertFalse(app.buttons["upstream-watch-save"].isEnabled)
        branch.tap()
        XCTAssertTrue(app.buttons["develop"].waitForExistence(timeout: 10)); app.buttons["develop"].tap()
        XCTAssertTrue(app.buttons["upstream-watch-save"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["upstream-watch-save"].isEnabled)
        keepScreenshot(app, name: "upstream-watch-link-input-responsive")
        app.buttons["upstream-watch-close"].tap()
        XCTAssertTrue(add.waitForExistence(timeout: 10)); reveal(add, in: app); add.tap()
        XCTAssertTrue(app.navigationBars["跟踪仓库"].waitForExistence(timeout: 10))
        XCTAssertTrue(field.waitForExistence(timeout: 10)); reveal(field, in: app)
        XCTAssertTrue((field.value as? String ?? "").isEmpty || field.value as? String == field.placeholderValue)
        XCTAssertFalse(app.buttons["upstream-watch-save"].isEnabled)
        app.buttons["upstream-watch-close"].tap()
    }

    func testUpstreamPreviewResolvesForkParentAndStaysOnResult() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-user-connections-style-preview", "-upstream-sync-style-preview"]
        app.launch()
        let entry = app.buttons["repository-upstream-sync"]
        XCTAssertTrue(app.navigationBars["sample"].waitForExistence(timeout: 20)); reveal(entry, in: app); entry.tap()
        let field = app.textFields["upstream-source-repository"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        let preview = app.buttons["upstream-preview"]
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: preview)], timeout: 10), .completed)
        XCTAssertEqual(field.value as? String, "fixture-upstream/origin")
        XCTAssertTrue(app.buttons["upstream-source-branch"].label.contains("develop"))
        XCTAssertTrue(preview.isEnabled); preview.tap()
        let summary = app.staticTexts["upstream-preview-summary"]
        reveal(summary, in: app); XCTAssertTrue(summary.exists)
        XCTAssertTrue(app.navigationBars["上游同步"].exists)
        XCTAssertTrue(summary.label.contains("上游新增 1 个提交"))
        keepScreenshot(app, name: "upstream-preview-retains-result")
        app.navigationBars.buttons["sample"].tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
    }

    func testUpstreamPreviewFailureStaysOnFormWithError() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-user-connections-style-preview", "-upstream-sync-style-preview", "-upstream-preview-failure"]
        app.launch()
        let entry = app.buttons["repository-upstream-sync"]
        XCTAssertTrue(app.navigationBars["sample"].waitForExistence(timeout: 20)); reveal(entry, in: app); entry.tap()
        let preview = app.buttons["upstream-preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: preview)], timeout: 10), .completed)
        preview.tap()
        let error = app.staticTexts["upstream-preview-error"]
        reveal(error, in: app); XCTAssertTrue(error.exists)
        XCTAssertTrue(error.label.contains("403"))
        XCTAssertTrue(app.navigationBars["上游同步"].exists)
        XCTAssertTrue(preview.isEnabled)
        keepScreenshot(app, name: "upstream-preview-retains-error")
    }

    func testUpstreamPreviewDisclosureKeepsZeroSingleManyAndTruncatedRowsStable() {
        continueAfterFailure = false
        let app = XCUIApplication()
        for mode in ["empty", "single", "many", "truncated"] {
            app.launchArguments = ["-style-preview", "-user-connections-style-preview", "-upstream-sync-style-preview", "-upstream-preview-" + mode]
            app.launch()
            XCTAssertTrue(app.navigationBars["sample"].waitForExistence(timeout: 20))
            let entry = app.buttons["repository-upstream-sync"]
            reveal(entry, in: app); entry.tap()
            let preview = app.buttons["upstream-preview"]
            XCTAssertTrue(preview.waitForExistence(timeout: 10))
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: preview)], timeout: 10), .completed)
            preview.tap()
            let summary = app.staticTexts["upstream-preview-summary"]
            reveal(summary, in: app); XCTAssertTrue(summary.exists)
            let commits = app.buttons["upstream-commits-disclosure"]
            let files = app.buttons["upstream-files-disclosure"]
            XCTAssertFalse(app.staticTexts["Fixture upstream change 1"].exists)
            XCTAssertFalse(app.staticTexts["fixture-1.txt"].exists)
            if mode == "empty" {
                XCTAssertFalse(commits.exists); XCTAssertFalse(files.exists)
                XCTAssertTrue(app.staticTexts["没有需要合并的上游提交。"].exists)
            } else {
                let firstCommit = app.staticTexts["Fixture upstream change 1"]
                let firstFile = app.staticTexts["fixture-1.txt"]
                reveal(commits, in: app)
                XCTAssertTrue(commits.label.contains("提交记录（\(mode == "truncated" ? 30 : (mode == "many" ? 3 : 1))）"))
                XCTAssertEqual(commits.value as? String, "已折叠")
                for _ in 0..<3 {
                    commits.tap()
                    XCTAssertEqual(commits.value as? String, "已展开")
                    reveal(firstCommit, in: app); XCTAssertTrue(firstCommit.exists)
                    app.swipeDown()
                    reveal(commits, in: app); commits.tap()
                    XCTAssertEqual(commits.value as? String, "已折叠")
                    XCTAssertFalse(firstCommit.exists)
                }
                XCTAssertEqual(commits.value as? String, "已折叠")
                commits.tap()
                reveal(firstCommit, in: app); XCTAssertTrue(firstCommit.exists)
                keepScreenshot(app, name: "upstream-commits-expanded-" + mode)
                app.swipeDown()
                reveal(commits, in: app); commits.tap()
                reveal(files, in: app)
                XCTAssertTrue(files.label.contains("变更文件（\(mode == "truncated" ? 100 : (mode == "many" ? 3 : 1))）"))
                for _ in 0..<3 {
                    files.tap()
                    XCTAssertEqual(files.value as? String, "已展开")
                    reveal(firstFile, in: app); XCTAssertTrue(firstFile.exists)
                    app.swipeDown()
                    reveal(files, in: app); files.tap()
                    XCTAssertEqual(files.value as? String, "已折叠")
                    XCTAssertFalse(firstFile.exists)
                }
                XCTAssertEqual(files.value as? String, "已折叠")
                files.tap()
                reveal(firstFile, in: app); XCTAssertTrue(firstFile.exists)
                keepScreenshot(app, name: "upstream-files-expanded-" + mode)
                app.swipeDown()
                reveal(files, in: app); files.tap()
            }
            if mode == "truncated" {
                let warning = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '仅显示前 100 个'")).firstMatch
                reveal(warning, in: app); XCTAssertTrue(warning.exists)
            }
            keepScreenshot(app, name: "upstream-preview-collapsed-" + mode)
            if mode != "empty" {
                reveal(files, in: app); files.tap()
                XCTAssertEqual(files.value as? String, "已展开")
                app.swipeDown()
                reveal(commits, in: app); commits.tap()
                XCTAssertEqual(commits.value as? String, "已展开")
                app.swipeDown()
                reveal(preview, in: app); preview.tap()
                reveal(summary, in: app); XCTAssertTrue(summary.exists)
                reveal(commits, in: app); XCTAssertEqual(commits.value as? String, "已折叠")
                reveal(files, in: app); XCTAssertEqual(files.value as? String, "已折叠")
                XCTAssertFalse(app.staticTexts["Fixture upstream change 1"].exists)
                XCTAssertFalse(app.staticTexts["fixture-1.txt"].exists)
            }
        }
    }

    func testSettingsSocialAccountsAddEditDeleteAndPermissionRecovery() {
        continueAfterFailure = false
        let app = XCUIApplication()
        func openAccounts(_ flags: [String] = []) {
            app.launchArguments = ["-style-preview", "-user-connections-style-preview", "-social-account-settings-preview"] + flags
            app.launch()
            let entry = app.buttons["settings-social-accounts"]
            XCTAssertTrue(entry.waitForExistence(timeout: 20)); entry.tap()
            XCTAssertTrue(app.buttons["social-account-https://t.me/fixture_owner"].waitForExistence(timeout: 15))
        }
        func fill(_ text: String) {
            let field = app.textFields["social-account-url"]
            XCTAssertTrue(field.waitForExistence(timeout: 10))
            reveal(field, in: app); field.tap()
            if let value = field.value as? String, value.hasPrefix("https://") {
                field.press(forDuration: 1)
                let selectAll = app.descendants(matching: .any).matching(NSPredicate(format: "label IN {'Select All', '全选'}")).firstMatch
                XCTAssertTrue(selectAll.waitForExistence(timeout: 5)); selectAll.tap()
                field.typeText(XCUIKeyboardKey.delete.rawValue)
            }
            field.typeText(text + "\n")
            XCTAssertEqual(field.value as? String, text)
            let save = app.buttons["social-account-save"]
            reveal(save, in: app); save.tap()
        }
        openAccounts()
        let original = app.buttons["social-account-https://t.me/fixture_owner"]
        XCTAssertFalse(app.textFields["social-account-url"].exists, "Keep the main list compact until adding or editing")
        app.buttons["social-account-add"].tap()
        XCTAssertTrue(app.textFields["social-account-url"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.textFields["social-account-url"].placeholderValue, "社交账号或网站链接")
        fill("https://example.invalid/new")
        let added = app.buttons["social-account-https://example.invalid/new"]
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.textFields["social-account-url"])], timeout: 15), .completed)
        XCTAssertTrue(added.waitForExistence(timeout: 15)); XCTAssertTrue(original.exists)
        reveal(added, in: app); added.tap(); fill("https://example.invalid/edited")
        let edited = app.buttons["social-account-https://example.invalid/edited"]
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.textFields["social-account-url"])], timeout: 15), .completed)
        XCTAssertTrue(edited.waitForExistence(timeout: 15)); XCTAssertFalse(added.exists)
        reveal(edited, in: app); edited.press(forDuration: 1)
        let remove = app.buttons["social-account-context-delete"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        keepScreenshot(app, name: "social-accounts-long-press")
        remove.tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label == '删除' AND identifier != 'social-account-context-delete'")).firstMatch
        guard confirm.waitForExistence(timeout: 10) else {
            XCTFail("Show the native social-account deletion confirmation: " + app.debugDescription); return
        }
        let cancelDeletion = app.buttons.matching(NSPredicate(format: "label == '取消' AND identifier != 'social-account-cancel'")).firstMatch
        guard cancelDeletion.waitForExistence(timeout: 5) else {
            XCTFail("The deletion confirmation needs its own cancel button: " + app.debugDescription); return
        }
        cancelDeletion.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: confirm)], timeout: 5), .completed)
        XCTAssertTrue(edited.exists, "Cancelling must keep the selected social account")
        XCTAssertTrue(original.exists)
        XCTAssertFalse(app.textFields["social-account-url"].exists, "Long press must not open the editor")
        reveal(edited, in: app); edited.press(forDuration: 1)
        XCTAssertTrue(remove.waitForExistence(timeout: 5)); remove.tap()
        guard confirm.waitForExistence(timeout: 10) else {
            XCTFail("Show the deletion confirmation again after cancelling: " + app.debugDescription); return
        }
        confirm.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: edited)], timeout: 15), .completed)
        XCTAssertTrue(original.exists)
        keepScreenshot(app, name: "social-accounts-managed")
        app.terminate(); openAccounts(["-social-accounts-denied"])
        app.buttons["social-account-add"].tap()
        fill("https://example.invalid/denied")
        let error = app.staticTexts["social-account-error"]
        XCTAssertTrue(error.waitForExistence(timeout: 15))
        XCTAssertEqual(app.textFields["social-account-url"].value as? String, "https://example.invalid/denied")
        XCTAssertFalse(app.buttons["social-account-https://example.invalid/denied"].exists)
        let authorize = app.buttons["social-account-authorize-editor"]
        guard authorize.waitForExistence(timeout: 10) else {
            XCTFail("The editor must offer authorization after a permission error: " + app.debugDescription); return
        }
        for _ in 0..<6 {
            if authorize.isHittable { break }
            app.swipeUp()
        }
        guard authorize.isHittable else {
            XCTFail("The editor authorization link must be tappable: " + app.debugDescription); return
        }
        authorize.tap()
        let permission = app.switches["oauth-write-profile"]
        XCTAssertTrue(permission.waitForExistence(timeout: 10)); XCTAssertEqual(permission.value as? String, "1")
        keepScreenshot(app, name: "social-accounts-permission")
    }

    func testProfileContactsOpenWebFallbackAndRetryWithoutLosingProfile() {
        continueAfterFailure = false
        let app = XCUIApplication()
        func openAuthor(_ flags: [String] = []) {
            app.launchArguments = ["-style-preview", "-user-connections-style-preview", "-profile-contacts-preview", "-safari-presentation-diagnostics"] + flags
            app.launch()
            expandHomeIssues(in: app)
            let issue = app.buttons["home-issue-4"]
            XCTAssertTrue(issue.waitForExistence(timeout: 20)); issue.tap()
            let author = app.buttons["issue-author"]
            XCTAssertTrue(author.waitForExistence(timeout: 15)); author.tap()
            XCTAssertTrue(app.navigationBars["fixture-follower"].waitForExistence(timeout: 10))
        }
        func tapContact(_ element: XCUIElement) {
            guard element.waitForExistence(timeout: 15) else {
                XCTFail("The profile contact must remain available: " + app.debugDescription); return
            }
            for _ in 0..<12 {
                if element.isHittable { element.tap(); return }
                // Small, reversible drags cannot skip a row and keep scrolling away from it.
                let direction: CGFloat = !element.frame.isEmpty && element.frame.midY < app.frame.midY ? 1 : -1
                let origin = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
                origin.press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: 0, dy: direction * 130)))
            }
            XCTFail("The profile contact must be tappable: " + app.debugDescription)
        }
        openAuthor()
        let contact = app.buttons["profile-social-https://mastodon.example.invalid/@author"]
        XCTAssertTrue(contact.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["profile-website"].exists)
        XCTAssertTrue(app.buttons["profile-social-https://bsky.app/profile/author.example.invalid"].exists)
        XCTAssertTrue(app.buttons["profile-social-https://threads.net/fixture-author"].exists)
        XCTAssertFalse(app.buttons["profile-github"].exists, "The native author profile must not repeat an external GitHub profile entry")
        XCTAssertEqual(contact.value as? String, "https://mastodon.example.invalid/@author")
        keepScreenshot(app, name: "profile-public-contacts")
        tapContact(contact)
        guard let done = tapNativeSafariDone(app, failureNames: ("profile-browser-close-missing", "profile-browser-close-timing-and-ax"), beforeTap: {
            XCTAssertFalse(app.buttons["reading-link-close"].exists, "Use Safari's existing Done button without a second close bar")
        }) else { return }
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: done)
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND enabled == true AND hittable == true"), object: contact)
        guard XCTWaiter.wait(for: [closed, restored], timeout: 10) == .completed else {
            keepScreenshot(app, name: "profile-browser-close-missing")
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "profile-browser-close-timing-and-ax"; hierarchy.lifetime = .keepAlways; add(hierarchy)
            XCTFail("Closing the web page must dismiss its presentation: " + app.debugDescription); return
        }
        XCTAssertTrue(contact.waitForExistence(timeout: 10))
        let unsupported = app.buttons["profile-social-fixtureapp://author"]
        tapContact(unsupported)
        let alert = app.alerts["无法打开此链接"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.buttons["复制链接"].exists)
        alert.buttons["取消"].tap()
        app.terminate(); openAuthor(["-profile-contacts-error"])
        let retry = app.buttons["重试联系方式"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["user-follow-action"].exists)
        XCTAssertTrue(app.buttons["profile-website"].exists)
        reveal(retry, in: app); keepScreenshot(app, name: "profile-contacts-retry")
        retry.tap()
        XCTAssertTrue(contact.waitForExistence(timeout: 15))
        XCTAssertFalse(retry.exists)
    }

    func testWorkflowRunDetailsFoldWithoutHidingStatusBranchOrArtifacts() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-workflow-selection-style-preview"]; app.launch()
        let run = app.buttons["workflow-run-1"]
        XCTAssertTrue(run.waitForExistence(timeout: 20)); run.tap()
        let details = app.buttons["workflow-run-details"]
        let branch = app.descendants(matching: .any).matching(identifier: "workflow-run-branch").firstMatch
        let sha = app.staticTexts["workflow-run-sha"]
        XCTAssertTrue(details.waitForExistence(timeout: 10))
        XCTAssertEqual(details.value as? String, "已折叠")
        XCTAssertFalse(sha.exists)
        XCTAssertTrue(branch.exists)
        XCTAssertTrue(app.staticTexts["构建产物"].exists)
        keepScreenshot(app, name: "workflow-run-details-collapsed")
        XCTAssertFalse(app.buttons["workflow-run-summary"].exists)
        for _ in 0..<3 {
            details.tap()
            XCTAssertEqual(details.value as? String, "已展开")
            reveal(sha, in: app)
            XCTAssertTrue(sha.waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts["创建时间"].exists)
            XCTAssertTrue(branch.exists)
            reveal(details, in: app)
            details.tap()
            XCTAssertEqual(details.value as? String, "已折叠")
            XCTAssertFalse(sha.exists, "The hidden SHA row must not retain a detached rounded background")
            XCTAssertTrue(branch.exists)
            XCTAssertTrue(app.staticTexts["持续时间"].exists)
            XCTAssertTrue(app.staticTexts["构建产物"].exists)
        }
        keepScreenshot(app, name: "workflow-run-details-after-rapid-folding")
    }

    func testRepositoryMoreReusesDisclosureAndRemovesConditionalTailRows() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-user-connections-style-preview", "-upstream-sync-style-preview"]; app.launch()
        let more = app.buttons["更多"]
        func requireMore(_ checkpoint: String) -> Bool {
            guard more.exists else {
                keepScreenshot(app, name: "repository-more-missing-" + checkpoint)
                let hierarchy = XCTAttachment(string: app.debugDescription)
                hierarchy.name = "repository-more-missing-" + checkpoint + "-ax"
                hierarchy.lifetime = .keepAlways; add(hierarchy)
                XCTFail("Header must remain on the repository page: " + checkpoint)
                return false
            }
            return true
        }
        XCTAssertTrue(more.waitForExistence(timeout: 20))
        XCTAssertFalse(app.staticTexts["最近一次 Actions · 所有分支"].exists)
        XCTAssertFalse(app.buttons["全部运行"].exists)
        XCTAssertTrue(app.buttons["全部发行版"].exists, "Removing the Actions summary must not remove releases")
        let community = disclosureCard(app, headerID: "repository-more")
        XCTAssertTrue(community.exists)
        let entryRows = [app.buttons["议题"], app.buttons["拉取请求"],
                         app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Actions")).firstMatch, more]
        for row in entryRows {
            XCTAssertTrue(row.isHittable)
            XCTAssertTrue(community.frame.contains(row.frame), "All four entries belong to one clipped card")
        }
        for (first, next) in zip(entryRows, entryRows.dropFirst()) {
            XCTAssertGreaterThanOrEqual(next.frame.minY, first.frame.maxY)
            XCTAssertLessThanOrEqual(next.frame.minY - first.frame.maxY, 26, "Only the reference card's 12pt row padding and divider separate entries")
        }
        for title in ["议题", "拉取请求", "操作 · Actions", "更多"] {
            assertNeutralNavigationText(app, title: title)
        }
        keepScreenshot(app, name: "repository-overview-continuous-rows")
        let tools = app.buttons["repository-more-tools"], owner = app.buttons["repository-more-owner"]
        XCTAssertFalse(tools.exists); XCTAssertFalse(owner.exists)
        for cycle in 0..<3 {
            tapNativeDisclosureHeader(more, trailing: cycle.isMultiple(of: 2))
            guard requireMore("expanded-\(cycle)") else { return }
            XCTAssertEqual(more.value as? String, "已展开")
            XCTAssertTrue(tools.waitForExistence(timeout: 5)); XCTAssertTrue(owner.exists)
            assertDisclosureCard(app, headerID: "repository-more", childIDs: ["repository-more-tools", "repository-more-owner"])
            keepScreenshot(app, name: "repository-more-expanded-\(cycle)")
            tapNativeDisclosureHeader(more, trailing: !cycle.isMultiple(of: 2))
            guard requireMore("collapsed-\(cycle)") else { return }
            XCTAssertEqual(more.value as? String, "已折叠", "Absent children alone can also mean accidental navigation")
            XCTAssertFalse(app.navigationBars["统计与工具"].exists)
            XCTAssertFalse(app.navigationBars["fixture-owner"].exists)
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: tools)], timeout: 5), .completed)
            XCTAssertFalse(tools.exists); XCTAssertFalse(owner.exists)
            assertDisclosureCard(app, headerID: "repository-more", childIDs: [])
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Actions")).firstMatch.exists)
        }
        keepScreenshot(app, name: "repository-more-after-rapid-folding")
        tapNativeDisclosureHeader(more, trailing: true)
        XCTAssertTrue(tools.waitForExistence(timeout: 5))
        tools.tap()
        XCTAssertTrue(app.navigationBars["统计与工具"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["fixture-owner"].exists, "Tools must not also activate the owner link in the same cell")
        app.navigationBars["统计与工具"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        XCTAssertTrue(owner.exists); owner.tap()
        XCTAssertTrue(app.navigationBars["fixture-owner"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["统计与工具"].exists, "Owner must navigate independently, not through Tools")
        app.navigationBars["fixture-owner"].buttons.element(boundBy: 0).tap()
        guard requireMore("returned-from-owner") else { return }
        XCTAssertTrue(tools.exists); XCTAssertTrue(owner.exists)
        assertDisclosureCard(app, headerID: "repository-more", childIDs: ["repository-more-tools", "repository-more-owner"])
    }

    func testWorkflowFiltersAndSelectionKeepGroupedRows() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-workflow-selection-style-preview"]; app.launch()
        XCTAssertTrue(app.buttons["workflow-run-1"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["workflow-filters"].exists)
        keepScreenshot(app, name: "workflow-runs-normal")
        chooseWorkflowFilter("仅当前分支", in: app)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.buttons["workflow-run-4"])], timeout: 10), .completed)
        XCTAssertTrue(app.buttons["workflow-run-1"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["workflow-run-4"].exists)
        chooseWorkflowFilter("仅看失败记录", group: "状态", in: app)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.buttons["workflow-run-3"])], timeout: 10), .completed)
        XCTAssertTrue(app.buttons["workflow-run-2"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["workflow-run-3"].exists)
        chooseWorkflowAction("多选", in: app)
        app.buttons["workflow-run-1"].tap()
        XCTAssertEqual(app.buttons["workflow-run-1"].value as? String, "已选中")
        XCTAssertTrue(app.buttons["删除（1）"].isEnabled)
        keepScreenshot(app, name: "workflow-runs-selection")
        app.buttons["全选已加载"].tap()
        XCTAssertTrue(app.buttons["删除（2）"].isEnabled)
        chooseWorkflowAction("完成", in: app)
        XCTAssertFalse(app.buttons["删除（2）"].exists)
    }
    func testWorkflowBatchDeleteKeepsOtherRowsAndRetriesFailures() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-workflow-selection-style-preview"]; app.launch()
        XCTAssertTrue(app.buttons["workflow-run-1"].waitForExistence(timeout: 20))
        chooseWorkflowAction("多选", in: app)
        let first = app.buttons["workflow-run-1"], second = app.buttons["workflow-run-2"]
        for row in [first, second] {
            let selectable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND value == %@", "未选中"), object: row)
            XCTAssertEqual(XCTWaiter.wait(for: [selectable], timeout: 10), .completed)
            row.tap()
            XCTAssertEqual(row.value as? String, "已选中")
        }
        let running = app.buttons["workflow-run-3"]
        reveal(running, in: app)
        XCTAssertFalse(running.isEnabled, "An unfinished run cannot be selected for deletion")
        app.buttons["删除（2）"].tap()
        let confirm = app.buttons["永久删除 2 条运行"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'fixture-owner/sample' AND label CONTAINS '2'")).firstMatch.exists)
        app.buttons["取消"].tap()
        for row in [first, second] {
            XCTAssertEqual(row.value as? String, "已选中", "Cancelling must keep every selected run")
        }
        app.buttons["删除（2）"].tap(); confirm.tap()
        let result = app.staticTexts["workflow-selection-result"]
        reveal(result, in: app)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == '已删除 1 条，失败 1 条。'"), object: result)], timeout: 15), .completed)
        XCTAssertFalse(first.exists); XCTAssertTrue(second.exists)
        XCTAssertTrue(app.buttons["workflow-run-3"].exists)
        XCTAssertTrue(app.buttons["workflow-run-4"].exists)
        XCTAssertTrue(app.buttons["删除（1）"].isEnabled)
        keepScreenshot(app, name: "workflow-runs-partial-failure")
        app.buttons["删除（1）"].tap()
        let retry = app.buttons["永久删除 1 条运行"]
        XCTAssertTrue(retry.waitForExistence(timeout: 5)); retry.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: second)], timeout: 10), .completed)
        XCTAssertTrue(app.buttons["workflow-run-3"].exists)
        XCTAssertTrue(app.buttons["workflow-run-4"].exists)
    }
    func testRepositoryZIPCompletionIsNativeDismissibleAndReusable() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-download-completion-style-preview"]; app.launch()
        let completed = app.buttons["feedback-preview-download"]
        XCTAssertTrue(completed.waitForExistence(timeout: 20))
        let ring = app.descendants(matching: .any).matching(identifier: "feedback-preview-ring").firstMatch
        XCTAssertTrue(ring.exists)
        XCTAssertEqual(ring.value as? String, "已接收 35%")
        XCTAssertLessThanOrEqual(ring.frame.width, 26)
        app.buttons["feedback-preview-advance"].tap()
        XCTAssertEqual(ring.value as? String, "已接收 75%")
        let examples = [("feedback-preview-download", "下载完成"),
                        ("feedback-preview-copy", "仓库链接已复制"),
                        ("feedback-preview-upload", "附件上传成功"),
                        ("feedback-preview-download", "下载完成")]
        for (attempt, example) in examples.enumerated() {
            app.buttons[example.0].tap()
            let feedback = app.descendants(matching: .any).matching(identifier: "app-success-feedback").firstMatch
            XCTAssertTrue(feedback.waitForExistence(timeout: 5))
            XCTAssertEqual(feedback.label, example.1)
            XCTAssertFalse(app.alerts["下载完成"].exists)
            XCTAssertFalse(app.alerts["提示"].exists)
            if attempt == 0 {
                keepScreenshot(app, name: "repository-zip-completion")
                let through = app.buttons["feedback-through-button"]
                XCTAssertTrue(through.isHittable)
                through.tap()
                XCTAssertEqual(through.label, "点击计数：1")
            }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: feedback)], timeout: 10), .completed)
        }
        app.buttons["feedback-stale-button"].tap()
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "app-success-feedback").firstMatch.exists)
        XCTAssertFalse(app.staticTexts["不应显示的旧账号提示"].exists)
    }
    func testSuccessFeedbackDoesNotReplayAfterBackground() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-download-completion-style-preview", "-feedback-lifecycle-style-preview"]; app.launch()
        XCTAssertTrue(app.buttons["feedback-preview-download"].waitForExistence(timeout: 20))
        // Resolve a fresh AX query on every poll, including after each activation.
        func feedback() -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: "app-success-feedback").firstMatch
        }
        let initialEvidence = app.staticTexts["feedback-lifecycle-deactivation"].label.components(separatedBy: "|")
        guard initialEvidence.count == 2, let initialActivation = Int(initialEvidence[0]), initialEvidence[1] == "none" else {
            XCTFail("Missing initial activation observer"); return
        }
        var activationCount = initialActivation
        let examples = [("download", "下载完成"), ("copy", "仓库链接已复制"), ("upload", "附件上传成功")]
        for (operation, title) in examples {
            let trigger = app.buttons["feedback-preview-" + operation]
            trigger.tap()
            XCTAssertTrue(feedback().exists)
            XCTAssertEqual(feedback().label, title)
            guard let shownID = feedback().value as? String, UUID(uuidString: shownID) != nil else {
                XCTFail("A real displayed toast UUID is required"); return
            }
            keepScreenshot(app, name: "feedback-lifecycle-" + operation + "-before-background")
            // Do not let an already auto-dismissed toast make the lifecycle check pass.
            guard feedback().exists else { XCTFail("Toast must still be visible before Home: " + title); return }
            for activation in 0..<2 {
                XCUIDevice.shared.press(.home)
                let backgrounded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    app.state == .runningBackground || app.state == .runningBackgroundSuspended
                }, object: nil)
                XCTAssertEqual(XCTWaiter.wait(for: [backgrounded], timeout: 10), .completed)
                app.activate()
                XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
                XCTAssertFalse(feedback().exists, "Foreground must not replay " + title)
                let replayed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    feedback().exists
                }, object: nil)
                replayed.isInverted = true
                XCTAssertEqual(XCTWaiter.wait(for: [replayed], timeout: 3.5), .completed,
                               "Discarded success must stay absent across the full toast duration")
                XCTAssertFalse(feedback().exists)
                activationCount += 1
                let expectedActivation = activationCount
                let updated = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    app.staticTexts["feedback-lifecycle-deactivation"].label.hasPrefix(String(expectedActivation) + "|")
                }, object: nil)
                XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 5), .completed,
                               "Each real activation must publish a fresh sequence")
                let witness = app.staticTexts["feedback-lifecycle-deactivation"].label
                let fields = witness.components(separatedBy: "|")
                XCTAssertEqual(fields.first, String(expectedActivation))
                if activation == 0 {
                    guard fields.count == 4, let age = Double(fields[3]), age.isFinite else {
                        XCTFail("Missing real deactivation evidence: " + witness); return
                    }
                    XCTAssertEqual(fields[1], shownID)
                    XCTAssertEqual(fields[2], title)
                    XCTAssertGreaterThanOrEqual(age, 0)
                    XCTAssertLessThan(age, 2.9, "Toast must be alive at the actual scene deactivation")
                    print("FEEDBACK_DEACTIVATION " + witness)
                } else {
                    XCTAssertEqual(witness, String(expectedActivation) + "|none", "Evidence must be consumed, not reused on another activation")
                }
                print("FEEDBACK_ACTIVATION " + operation + " " + witness)
                keepScreenshot(app, name: "feedback-lifecycle-" + operation + "-after-foreground-" + String(activation))
            }
            app.buttons["feedback-preview-" + operation].tap()
            XCTAssertTrue(feedback().waitForExistence(timeout: 5), "A NEW operation must still show feedback")
            XCTAssertEqual(feedback().label, title)
            let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                !feedback().exists
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 10), .completed,
                           "New feedback must auto-dismiss without a tap")
            XCTAssertFalse(feedback().exists)
            keepScreenshot(app, name: "feedback-lifecycle-" + operation + "-new-auto-dismissed")
        }
    }

    func testLocalBranchCreationHasConfirmationAndRejectsInvalidName() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-local-git-style-preview"]; app.launch()
        let manage = app.buttons["localgit.branches"]
        XCTAssertTrue(manage.waitForExistence(timeout: 40)); tapReady(manage, in: app)
        let create = app.buttons["从当前 HEAD 新建并切换"]
        XCTAssertTrue(create.waitForExistence(timeout: 15)); tapReady(create, in: app)
        let alert = app.alerts["从当前 HEAD 新建并切换"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.buttons["新建并切换"].exists, "The empty-field alert must still show its confirmation button")
        alert.buttons["取消"].tap(); tapReady(create, in: app)
        let field = alert.textFields["新分支名称"]
        XCTAssertTrue(field.waitForExistence(timeout: 5)); field.tap(); dismissKeyboardIntroduction(app); field.typeText("bad..name")
        let confirm = alert.buttons["新建并切换"]
        XCTAssertTrue(confirm.isHittable); keepScreenshot(app, name: "local-branch-create-confirmation"); confirm.tap()
        let failure = app.staticTexts["分支名称无效。"]
        XCTAssertTrue(failure.waitForExistence(timeout: 15), "Invalid names must show the native validation error, not silently close")
        XCTAssertFalse(app.staticTexts["已创建并切换到本地分支：bad..name"].exists)
    }

    func testCompactLocalProjectKeepsMetadataAndImportsAccessible() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-local-git-style-preview"]; app.launch()
        XCTAssertTrue(app.buttons["localgit.branches"].waitForExistence(timeout: 40),
                      "Local project did not become ready: " + app.debugDescription)
        XCTAssertTrue(app.buttons["浏览与编辑项目文件"].exists)
        XCTAssertFalse(app.buttons["导入文件"].exists)
        XCTAssertFalse(app.buttons["导入文件夹"].exists)
        keepScreenshot(app, name: "local-project-compact")
        openProjectRootAddMenu(app)
        XCTAssertTrue(app.buttons["新建文件"].exists)
        XCTAssertTrue(app.buttons["新建文件夹"].exists)
        XCTAssertTrue(app.buttons["导入文件"].exists)
        XCTAssertTrue(app.buttons["导入文件夹"].exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5)).tap()
        openProjectActions(app)
        app.buttons["项目信息"].tap()
        XCTAssertTrue(app.navigationBars["项目信息"].waitForExistence(timeout: 5))
        keepScreenshot(app, name: "local-project-information")
        app.navigationBars["项目信息"].buttons["关闭"].tap()
        XCTAssertTrue(app.buttons["localgit.branches"].waitForExistence(timeout: 5))
    }

    private func openProjectActions(_ app: XCUIApplication) {
        let menu = app.buttons["localgit.project-actions"]
        XCTAssertTrue(menu.waitForExistence(timeout: 40))
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true AND hittable == true"), object: menu)], timeout: 15), .completed)
        menu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["项目信息"].waitForExistence(timeout: 5))
    }

    private func openProjectRootAddMenu(_ app: XCUIApplication) {
        openProjectActions(app)
        app.buttons["添加到根目录"].tap()
        XCTAssertTrue(app.buttons["新建文件"].waitForExistence(timeout: 5))
    }

    private func openProjectFiles(_ app: XCUIApplication) {
        let browse = app.buttons["浏览与编辑项目文件"]
        XCTAssertTrue(browse.waitForExistence(timeout: 40)); tapReady(browse, in: app)
        XCTAssertTrue(app.navigationBars["项目文件"].waitForExistence(timeout: 15))
    }

    func testProjectFilesUseLongPressDeletionAndKeepPreview() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-local-git-style-preview"]; app.launch()
        openProjectFiles(app)
        let file = app.buttons["local-project-file-示例.py"]
        XCTAssertTrue(file.waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["更多操作：示例.py"].exists)
        file.tap()
        XCTAssertTrue(app.textViews["代码正文"].waitForExistence(timeout: 15))
        app.buttons["关闭"].tap()
        XCTAssertTrue(file.waitForExistence(timeout: 10)); file.press(forDuration: 1)
        let remove = app.buttons["删除此文件"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5)); remove.tap()
        XCTAssertTrue(app.buttons["确认删除此文件"].waitForExistence(timeout: 15))
        let deletion = app.navigationBars["删除文件"]
        let close = deletion.buttons["关闭"]
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true AND hittable == true"), object: close)], timeout: 15), .completed)
        keepScreenshot(app, name: "local-project-files-long-press")
        close.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: deletion)], timeout: 10), .completed)
        XCTAssertTrue(file.waitForExistence(timeout: 10), "Cancelling must keep the project file")
        let folder = app.buttons["debs"]
        reveal(folder, in: app); folder.tap()
        XCTAssertTrue(app.navigationBars["debs"].waitForExistence(timeout: 10))
        let deb = app.buttons["local-project-file-debs/package-01.deb"]
        XCTAssertTrue(deb.waitForExistence(timeout: 10)); deb.tap()
        XCTAssertTrue(app.navigationBars["package-01.deb"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["不是可编辑的 UTF-8 文本，不会截断或转换保存。"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.textFields["Version"].exists, "Binary packages must not reopen the removed DEB editor")
        app.buttons["关闭"].tap()
        XCTAssertTrue(deb.waitForExistence(timeout: 10), "Closing an unsupported file must retain the original package")
    }
    func testMobileEditorCreatesSavesAndGuardsUnsavedChanges() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-local-git-style-preview"]; app.launch()
        openProjectFiles(app)
        keepScreenshot(app, name: "mobile-editor-create-menu")
        app.buttons["localgit.add"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["新建文件"].waitForExistence(timeout: 5)); app.buttons["新建文件"].tap()
        let name = "mobile-editor-" + String(UUID().uuidString.prefix(8)) + ".swift"
        let field = app.alerts.textFields["名称"]
        XCTAssertTrue(field.waitForExistence(timeout: 5)); field.tap(); dismissKeyboardIntroduction(app); field.typeText(name)
        app.alerts.buttons["创建"].tap()
        let file = app.buttons["local-project-file-" + name]
        XCTAssertTrue(file.waitForExistence(timeout: 15)); reveal(file, in: app); file.tap()
        let code = app.textViews["代码正文"]
        XCTAssertTrue(code.waitForExistence(timeout: 10)); app.buttons["编辑"].tap(); code.tap(); dismissKeyboardIntroduction(app)
        code.typeText("    let value = 1\n")
        let saved = code.value as? String
        XCTAssertEqual(saved, "    let value = 1\n    ")
        let undo = app.buttons["撤销"], redo = app.buttons["重做"]
        XCTAssertTrue(undo.isEnabled); undo.tap()
        XCTAssertNotEqual(code.value as? String, saved)
        XCTAssertTrue(redo.isEnabled); redo.tap()
        XCTAssertEqual(code.value as? String, saved)
        app.navigationBars[name].buttons["保存"].tap()
        XCTAssertTrue(code.waitForExistence(timeout: 10), "Saving must leave the editor open")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == false"), object: app.navigationBars[name].buttons["保存"])], timeout: 10), .completed)
        code.tap(); code.typeText("// unsaved")
        app.navigationBars[name].buttons["关闭"].tap()
        XCTAssertTrue(app.buttons["继续编辑"].waitForExistence(timeout: 5)); app.buttons["继续编辑"].tap()
        XCTAssertTrue(code.exists)
        app.navigationBars[name].buttons["关闭"].tap(); app.buttons["放弃修改"].tap()
        XCTAssertTrue(file.waitForExistence(timeout: 10)); file.tap()
        XCTAssertTrue(code.waitForExistence(timeout: 10)); XCTAssertEqual(code.value as? String, saved)
        keepScreenshot(app, name: "mobile-editor-saved-preview")
        app.buttons["关闭"].tap()
        XCTAssertTrue(file.waitForExistence(timeout: 10)); file.press(forDuration: 1)
        app.buttons["删除此文件"].tap()
        XCTAssertTrue(app.buttons["确认删除此文件"].waitForExistence(timeout: 10)); app.buttons["确认删除此文件"].tap()
    }

    func testLocalFileSheetStaysClosedAfterInteractiveDismissal() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-local-git-style-preview"]; app.launch()
        openProjectFiles(app)
        let file = app.buttons["local-project-file-示例.py"]
        XCTAssertTrue(file.waitForExistence(timeout: 10))
        for _ in 0..<3 {
            file.tap(withNumberOfTaps: 2, numberOfTouches: 1)
            let editor = app.navigationBars["示例.py"]
            XCTAssertTrue(app.textViews["代码正文"].waitForExistence(timeout: 10))
            editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: editor)], timeout: 10), .completed)
            let reappeared = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true"), object: editor)
            reappeared.isInverted = true
            XCTAssertEqual(XCTWaiter.wait(for: [reappeared], timeout: 1), .completed)
            XCTAssertTrue(file.isEnabled)
        }
        keepScreenshot(app, name: "local-file-sheet-dismissed")
    }
    func testReleaseAttachmentsUseNativeActionsAndInlineDownloadStates() {
        continueAfterFailure = false
        let app = XCUIApplication()
        addTeardownBlock { [weak self] in
            guard let self, (self.testRun?.failureCount ?? 0) > 0 else { return }
            self.keepScreenshot(app, name: "release-download-failure")
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "release-download-failure-ax"
            hierarchy.lifetime = .keepAlways; self.add(hierarchy)
        }
        app.launchArguments = ["-style-preview", "-release-download-style-preview", "-release-download-failure"]; app.launch()
        let file = app.buttons["release-asset-1"]
        XCTAssertTrue(file.waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["release-asset-3"].exists)
        XCTAssertFalse(app.buttons["下载并保存"].exists)
        let disclosure = app.buttons["发布说明"]
        let description = app.staticTexts["Download preview"]
        XCTAssertTrue(disclosure.waitForExistence(timeout: 5))
        XCTAssertFalse(description.exists)
        let card = app.otherElements["release-detail-card"]
        XCTAssertTrue(card.exists)
        let collapsedCardHeight = card.frame.height
        let collapsedAssetY = file.frame.minY
        for _ in 0..<3 {
            disclosure.tap()
            XCTAssertTrue(description.waitForExistence(timeout: 5))
            let opened = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                description.isHittable && file.frame.minY > collapsedAssetY + 10
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [opened], timeout: 10), .completed)
            disclosure.tap()
            let closed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                !description.exists && abs(file.frame.minY - collapsedAssetY) <= 1 &&
                    abs(card.frame.height - collapsedCardHeight) <= 1
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 10), .completed,
                           "Closing the notes must restore the attachment position without a blank gap")
            XCTAssertTrue(file.isHittable)
        }
        keepScreenshot(app, name: "release-compact-attachments")
        file.tap()
        XCTAssertTrue(app.buttons["下载并保存"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["复制下载链接"].exists)
        XCTAssertTrue(app.buttons["删除附件"].exists)
        // Dismiss the menu, then reopen by tapping its empty trailing area, not the filename.
        // A native menu deliberately makes the navigation bar non-hittable to AX.
        // Tap its background coordinate as a user would to dismiss the menu.
        app.navigationBars["发行版详情"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.buttons["下载并保存"])], timeout: 5), .completed)
        // Tap inside the card's trailing edge, including the former row-wrapper padding.
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.99,
            dy: (file.frame.midY - card.frame.minY) / card.frame.height)).tap()
        XCTAssertTrue(app.buttons["删除附件"].waitForExistence(timeout: 5)); app.buttons["删除附件"].tap()
        XCTAssertTrue(app.buttons["删除"].waitForExistence(timeout: 5)); app.buttons["取消"].tap()
        // Copy feedback is non-modal; delete cancellation must not lock the next presentation.
        file.tap(); app.buttons["复制下载链接"].tap()
        let copied = app.descendants(matching: .any).matching(NSPredicate(format: "label == '下载链接已复制'")).firstMatch
        XCTAssertTrue(copied.waitForExistence(timeout: 5))
        XCTAssertFalse(app.alerts["下载链接已复制"].exists)
        let third = app.buttons["release-asset-3"]
        third.tap(); app.buttons["删除附件"].tap()
        XCTAssertTrue(app.buttons["删除"].waitForExistence(timeout: 5)); app.buttons["删除"].tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: third)], timeout: 10), .completed)
        file.tap(); app.buttons["下载并保存"].tap()
        let retry = app.buttons["release-download-retry-1"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        let status = app.staticTexts["release-download-status-1"]
        XCTAssertTrue(status.label.contains("下载失败"))
        retry.tap()
        let ring = app.descendants(matching: .any)["release-download-ring-1"]
        XCTAssertTrue(ring.waitForExistence(timeout: 10))
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS '40%'"), object: ring)], timeout: 10), .completed)
        XCTAssertFalse(status.label.contains("%"), "Visible status uses real received/total bytes, not duplicate percentages")
        keepScreenshot(app, name: "release-inline-progress")
        app.buttons["取消下载"].tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == '下载已取消'"), object: status)], timeout: 5), .completed)
        retry.tap()
        let completion = app.descendants(matching: .any).matching(NSPredicate(format: "label == '下载完成'")).firstMatch
        XCTAssertTrue(completion.waitForExistence(timeout: 15))
        XCTAssertFalse(app.alerts["下载完成"].exists)
        XCTAssertFalse(status.exists, "Success must not leave a permanent saved-path row")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: completion)], timeout: 8), .completed)
    }
    func testSharedProfileFollowStateAndFailureHandling() {
        continueAfterFailure = false
        let app = XCUIApplication()
        func openAuthor(_ flags: [String] = []) {
            app.launchArguments = ["-style-preview", "-user-connections-style-preview"] + flags; app.launch()
            expandHomeIssues(in: app)
            let issue = app.buttons["home-issue-4"]
            XCTAssertTrue(issue.waitForExistence(timeout: 20)); issue.tap()
            let author = app.buttons["issue-author"]
            XCTAssertTrue(author.waitForExistence(timeout: 15)); author.tap()
            XCTAssertTrue(app.navigationBars["fixture-follower"].waitForExistence(timeout: 10))
        }
        openAuthor()
        let action = app.buttons["user-follow-action"]
        XCTAssertTrue(action.waitForExistence(timeout: 10)); XCTAssertEqual(action.label, "关注")
        action.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == '取消关注' AND enabled == true"), object: action)], timeout: 10), .completed)
        keepScreenshot(app, name: "profile-following-action")
        app.navigationBars.buttons["Issue #4"].tap()
        app.buttons["讨论评论"].tap()
        let commenter = app.buttons["discussion-author-71"]
        XCTAssertTrue(commenter.waitForExistence(timeout: 10)); commenter.tap()
        XCTAssertTrue(action.waitForExistence(timeout: 10)); XCTAssertEqual(action.label, "取消关注")
        action.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == '关注' AND enabled == true"), object: action)], timeout: 10), .completed)
        app.navigationBars.buttons["讨论"].tap()
        app.buttons["discussion-author-72"].tap()
        XCTAssertTrue(action.waitForExistence(timeout: 10)); XCTAssertEqual(action.label, "取消关注", "An existing relationship must load from the server")
        app.terminate(); openAuthor(["-follow-status-error"])
        XCTAssertTrue(app.staticTexts["user-follow-error"].waitForExistence(timeout: 10))
        XCTAssertFalse(action.exists, "Failed relationship reads must never guess an unfollowed state")
        keepScreenshot(app, name: "profile-follow-status-error")
        app.terminate(); openAuthor(["-follow-write-denied"])
        XCTAssertTrue(action.waitForExistence(timeout: 10)); action.tap()
        XCTAssertTrue(app.staticTexts["user-follow-error"].waitForExistence(timeout: 10))
        XCTAssertEqual(action.label, "关注", "Rejected writes must not change the relationship")
    }
    func testDirectRepositorySearchAndTypedUserNavigation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-user-connections-style-preview", "-search-style-preview"]; app.launch()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20)); field.tap(); field.typeText("https://github.com/fixture-owner/sample\n")
        let owner = app.buttons["repository-owner-link"]
        XCTAssertTrue(owner.waitForExistence(timeout: 20))
        assertNeutralNavigationText(app, title: "fixture-owner", leadingIconWidth: 0)
        owner.tap()
        XCTAssertTrue(app.navigationBars["fixture-owner"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["user-follow-action"].exists, "Self profiles have no follow action")
        keepScreenshot(app, name: "repository-owner-profile")
        app.terminate(); app.launch()
        XCTAssertTrue(field.waitForExistence(timeout: 10)); field.tap(); field.typeText("sample\n")
        let resultOwner = app.buttons["repository-owner-link"].firstMatch
        XCTAssertTrue(resultOwner.waitForExistence(timeout: 15)); resultOwner.tap()
        XCTAssertTrue(app.navigationBars["fixture-owner"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["关闭"].exists, "Card owner must open the profile sheet, not the repository")
        app.buttons["关闭"].tap()
        app.terminate(); app.launch()
        app.segmentedControls.buttons["用户"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 10)); field.tap(); field.typeText("fixture-follower\n")
        let person = app.buttons["search-user-fixture-follower"]
        XCTAssertTrue(person.waitForExistence(timeout: 15)); person.tap()
        XCTAssertTrue(app.navigationBars["fixture-follower"].waitForExistence(timeout: 10))
    }
    func testIssueAndCommentAuthorsOpenTheirProfiles() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-user-connections-style-preview"]; app.launch()
        expandHomeIssues(in: app)
        let issue = app.buttons["home-issue-4"]
        XCTAssertTrue(issue.waitForExistence(timeout: 20)); issue.tap()
        let author = app.buttons["issue-author"]
        XCTAssertTrue(author.waitForExistence(timeout: 15)); author.tap()
        XCTAssertTrue(app.navigationBars["fixture-follower"].waitForExistence(timeout: 10))
        app.navigationBars.buttons["Issue #4"].tap()
        XCTAssertTrue(app.staticTexts["Issue fixture body"].waitForExistence(timeout: 15))
        app.buttons["讨论评论"].tap()
        let commenter = app.buttons["discussion-author-72"]
        XCTAssertTrue(commenter.waitForExistence(timeout: 15)); commenter.tap()
        XCTAssertTrue(app.navigationBars["fixture-second"].waitForExistence(timeout: 10))
        app.terminate()
        app.launchArguments.append("-issue-deletion-repository-preview"); app.launch()
        let listAuthor = app.buttons["issue-list-author-4"]
        XCTAssertTrue(listAuthor.waitForExistence(timeout: 20)); listAuthor.tap()
        XCTAssertTrue(app.navigationBars["fixture-follower"].waitForExistence(timeout: 10))
        keepScreenshot(app, name: "profile-issue-list")
        app.navigationBars["fixture-follower"].buttons["关闭"].tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.navigationBars["fixture-follower"])], timeout: 10), .completed)
        app.buttons["repository-issue-4"].tap()
        XCTAssertTrue(app.navigationBars["Issue #4"].waitForExistence(timeout: 10))
        for (argument, identity, destination) in [
            ("-fork-author-preview", "fork-author-505", "fork-repository-505"),
            ("-event-author-preview", "event-author-1-0", "event-repository-1-0")
        ] {
            app.terminate()
            app.launchArguments = ["-style-preview", "-user-connections-style-preview", argument]; app.launch()
            let author = app.buttons[identity]
            XCTAssertTrue(author.waitForExistence(timeout: 20)); author.tap()
            XCTAssertTrue(app.navigationBars["fixture-follower"].waitForExistence(timeout: 10))
            keepScreenshot(app, name: argument == "-fork-author-preview" ? "profile-fork" : "profile-activity")
            app.navigationBars["fixture-follower"].buttons["关闭"].tap()
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.navigationBars["fixture-follower"])], timeout: 10), .completed)
            app.buttons[destination].firstMatch.tap()
            keepScreenshot(app, name: argument == "-fork-author-preview" ? "profile-fork-repository" : "profile-activity-repository")
            if argument == "-fork-author-preview" {
                XCTAssertTrue(app.buttons["浏览复刻仓库"].waitForExistence(timeout: 10))
            } else {
                XCTAssertTrue(app.buttons["repository-owner-link"].waitForExistence(timeout: 10))
            }
        }
    }
    func testIssueDeletionRequiresConfirmationOnHomeAndRepositoryList() {
        continueAfterFailure = false
        for (extra, identifier, empty) in [
            ("", "home-issue-4", "暂无相关议题"),
            ("-issue-deletion-repository-preview", "repository-issue-4", "当前页没有符合条件的 Issue。"),
            ("personal", "personal-issue-4", "没有符合条件的议题")
        ] {
            let app = XCUIApplication()
            app.launchArguments = ["-style-preview", "-user-connections-style-preview"] + (extra.hasPrefix("-") ? [extra] : [])
            app.launch()
            if !extra.hasPrefix("-") { expandHomeIssues(in: app) }
            if extra == "personal" {
                let all = app.buttons["home-personal-issues"]
                XCTAssertTrue(all.waitForExistence(timeout: 20)); all.tap()
            }
            let issue = app.buttons[identifier]
            XCTAssertTrue(issue.waitForExistence(timeout: 20))
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value == '可删除议题'"), object: issue)], timeout: 15), .completed)
            issue.press(forDuration: 1.2)
            let menu = app.buttons["删除议题"]
            XCTAssertTrue(menu.waitForExistence(timeout: 10)); menu.tap()
            XCTAssertTrue(app.buttons["永久删除议题"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'fixture-owner/sample #4'")).firstMatch.exists)
            keepScreenshot(app, name: "issue-delete-confirmation-" + identifier)
            app.buttons["取消"].tap()
            XCTAssertTrue(issue.exists, "Cancelling must leave the issue in the list")
            issue.press(forDuration: 1.2); app.buttons["删除议题"].tap()
            app.buttons["永久删除议题"].tap()
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false"), object: issue)], timeout: 15), .completed)
            // Confirm the server-backed fixture also stays deleted after refresh.
            if !extra.isEmpty {
                app.buttons["刷新"].tap()
                XCTAssertTrue(app.staticTexts[empty].waitForExistence(timeout: 15))
            } else { XCTAssertTrue(app.staticTexts[empty].waitForExistence(timeout: 15)) }
            app.terminate()
        }
    }
    func testHomeCollectionsAndPeopleUseSearchDestinations() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-user-connections-style-preview"]; app.launch()
        for (entry, title, empty) in [
            ("home-collection-owned", "我的仓库", "没有匹配仓库"),
            ("home-collection-starred", "已加星标", "没有匹配仓库"),
            ("account-connections-followers", "关注者", "没有匹配用户"),
            ("account-connections-following", "正在关注", "没有匹配用户")
        ] {
            let link = app.buttons[entry]
            XCTAssertTrue(link.waitForExistence(timeout: 20)); link.tap()
            if entry == "home-collection-starred" {
                let all = app.buttons["star-list-all"]
                XCTAssertTrue(all.waitForExistence(timeout: 15)); all.tap()
            }
            let search = app.buttons["list-search-button"]
            XCTAssertTrue(search.waitForExistence(timeout: 15)); search.tap()
            let field = app.textFields["list-search-field"]
            XCTAssertTrue(field.waitForExistence(timeout: 5)); field.tap(); field.typeText("no-such-person-or-repo")
            XCTAssertTrue(app.staticTexts[empty].waitForExistence(timeout: 10))
            search.tap()
            XCTAssertFalse(app.textFields["list-search-field"].exists)
            if title == "我的仓库" { keepScreenshot(app, name: "home-owned-destination") }
            if entry == "home-collection-starred" { app.navigationBars.buttons["已加星标"].tap() }
            app.navigationBars.buttons["RepoPocket"].tap()
        }
        keepScreenshot(app, name: "home-grouped-navigation")
    }
    func testIssueReplyCarriesRecipientQuoteAndConfirmedText() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-user-connections-style-preview"]; app.launch()
        expandHomeIssues(in: app)
        let issue = app.buttons["home-issue-4"]
        XCTAssertTrue(issue.waitForExistence(timeout: 20)); issue.tap()
        let comments = app.buttons["讨论评论"]
        XCTAssertTrue(comments.waitForExistence(timeout: 15))
        // Markdown finishes asynchronously and changes the rows below its height.
        // Wait for that content before computing the navigation button's tap point.
        XCTAssertTrue(app.staticTexts["Issue fixture body"].waitForExistence(timeout: 15))
        comments.tap()
        XCTAssertTrue(app.navigationBars["讨论"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["请增加英文支持"].waitForExistence(timeout: 15))
        let reply = app.buttons["reply-comment-71"]
        XCTAssertTrue(reply.waitForExistence(timeout: 15)); reply.tap()
        XCTAssertTrue(app.staticTexts["reply-recipient"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["reply-recipient"].label, "回复 @fixture-follower")
        XCTAssertTrue(app.staticTexts["请增加英文支持"].exists)
        XCTAssertFalse(app.buttons["发送"].isEnabled)
        let editor = app.textViews["Markdown 正文"]
        editor.tap(); editor.typeText("confirmed reply")
        keepScreenshot(app, name: "issue-quoted-reply")
        app.buttons["发送"].tap(); app.buttons["确认发送"].tap()
        XCTAssertTrue(app.navigationBars["讨论"].waitForExistence(timeout: 20)); app.swipeUp()
        let delivered = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'confirmed reply'")).firstMatch
        XCTAssertTrue(delivered.waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["reply-comment-73"].exists)
    }
    func testCommentPhotoLibraryCancellationPreservesQuotedDraft() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-user-connections-style-preview", "-comment-photos-writable-preview"]
        app.launch()
        expandHomeIssues(in: app)
        let issue = app.buttons["home-issue-4"]
        XCTAssertTrue(issue.waitForExistence(timeout: 20)); issue.tap()
        XCTAssertTrue(app.staticTexts["Issue fixture body"].waitForExistence(timeout: 15))
        app.buttons["讨论评论"].tap()
        let reply = app.buttons["reply-comment-71"]
        XCTAssertTrue(reply.waitForExistence(timeout: 15)); reply.tap()
        let editor = app.textViews["Markdown 正文"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10)); editor.tap(); editor.typeText("preserved photo draft")
        let choose = app.buttons["comment-choose-photos"]
        let form = app.tables.firstMatch.exists ? app.tables.firstMatch : app.collectionViews.firstMatch
        reveal(choose, in: app, scroll: form)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: choose)], timeout: 15), .completed)
        choose.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == false"), object: choose)], timeout: 15), .completed)
        let cancelButtons = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "取消", "Cancel"))
        let cancelReady = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            cancelButtons.allElementsBoundByIndex.contains { $0.isHittable }
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [cancelReady], timeout: 15), .completed, app.debugDescription)
        guard let nativeCancel = cancelButtons.allElementsBoundByIndex.first(where: { $0.isHittable }) else {
            XCTFail(app.debugDescription); return
        }
        keepScreenshot(app, name: "comment-system-photo-library")
        nativeCancel.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertEqual(editor.value as? String, "preserved photo draft")
        let recipient = app.staticTexts["reply-recipient"]
        for _ in 0..<5 { if recipient.exists && recipient.isHittable { break }; app.swipeDown() }
        XCTAssertTrue(recipient.waitForExistence(timeout: 10))
        XCTAssertEqual(recipient.label, "回复 @fixture-follower")
        XCTAssertTrue(app.buttons["发送"].isEnabled)
    }
    func testActivityCalendarSelectsDayAndShowsEvents() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-user-connections-style-preview"]; app.launch()
        let followers = app.buttons["account-connections-followers"]
        XCTAssertTrue(followers.waitForExistence(timeout: 20)); followers.tap()
        let person = app.buttons["connection-person-fixture-follower"]
        XCTAssertTrue(person.waitForExistence(timeout: 15)); person.tap()
        let chart = app.buttons["活动图表"]
        XCTAssertTrue(chart.waitForExistence(timeout: 15)); chart.tap()
        XCTAssertTrue(app.staticTexts["已加载 90 条公开活动"].waitForExistence(timeout: 20))
        let formatter = DateFormatter(); formatter.timeZone = TimeZone(identifier: "Asia/Shanghai"); formatter.dateFormat = "yyyy-MM-dd"
        let cell = app.buttons["activity-day-" + formatter.string(from: Date())]
        XCTAssertTrue(cell.waitForExistence(timeout: 10)); cell.tap()
        keepScreenshot(app, name: "activity-daily-calendar")
        app.swipeUp()
        XCTAssertTrue(app.staticTexts.matching(identifier: "推送了提交").firstMatch.waitForExistence(timeout: 10))
    }
    func testCurrentAccountConnectionsOpenPeopleAndProfiles() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-user-connections-style-preview"]
        app.launch()
        let followers = app.buttons["account-connections-followers"]
        XCTAssertTrue(followers.waitForExistence(timeout: 20))
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS '2'"), object: followers)], timeout: 15), .completed)
        keepScreenshot(app, name: "account-connections-home")
        followers.tap()
        let follower = app.buttons["connection-person-fixture-follower"]
        XCTAssertTrue(follower.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["connection-person-fixture-second"].exists)
        keepScreenshot(app, name: "account-followers-list")
        follower.tap()
        XCTAssertTrue(app.staticTexts["关注列表测试用户"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.navigationBars["fixture-follower"].exists)
        app.navigationBars.buttons["关注者"].tap()
        XCTAssertTrue(follower.waitForExistence(timeout: 5))
        app.navigationBars.buttons["RepoPocket"].tap()
        let following = app.buttons["account-connections-following"]
        XCTAssertTrue(following.waitForExistence(timeout: 5)); following.tap()
        let person = app.buttons["connection-person-fixture-following"]
        XCTAssertTrue(person.waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["connection-person-fixture-follower"].exists)
        person.tap()
        XCTAssertTrue(app.staticTexts["关注列表测试用户"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.navigationBars["fixture-following"].exists)
        keepScreenshot(app, name: "account-following-user-profile")
    }
    func testAccountTokenAdditionWorksWithoutSwitching() {
        exerciseAccountAddition(switchFirst: false)
    }
    func testAccountTokenAdditionStillWorksAfterSwitching() {
        exerciseAccountAddition(switchFirst: true)
    }
    private func exerciseAccountAddition(switchFirst: Bool) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-account-session-style-preview"]
        app.launch()
        XCTAssertTrue(app.staticTexts["fixture-active-account"].waitForExistence(timeout: 20))
        app.buttons["打开账号管理"].tap()
        XCTAssertTrue(app.buttons["完成"].waitForExistence(timeout: 10))
        if switchFirst {
            app.buttons["切换"].tap()
            XCTAssertFalse(app.buttons["移除本机账号"].exists)
        }
        app.buttons["添加 / 更新 GitHub 账号"].tap()
        let token = app.secureTextFields["粘贴你自己的 Token"]
        XCTAssertTrue(token.waitForExistence(timeout: 5))
        token.tap(); token.typeText("fixture-charlie")
        app.buttons["验证并安全保存"].tap()
        let feedback = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == %@ AND label == %@", "app-success-feedback", "GitHub 授权成功")).firstMatch
        XCTAssertTrue(feedback.waitForExistence(timeout: 10))
        let active = app.staticTexts["fixture-active-account"]
        let completed = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == '303' AND hittable == true"), object: active)], timeout: 20) == .completed
        if !completed {
            keepScreenshot(app, name: switchFirst ? "account-switch-failure" : "account-control-failure")
        }
        XCTAssertTrue(completed,
                      "The current account session must verify and save the new account: " + app.debugDescription)
        if switchFirst { keepScreenshot(app, name: "account-session-after-switch") }
        app.buttons["打开账号管理"].tap()
        let details = app.staticTexts["授权成功，账号 @fixture-charlie 已保存。"]
        if !details.isHittable { app.swipeUp() }
        XCTAssertTrue(details.waitForExistence(timeout: 10))
    }
    func testLocalChangeDeletionUsesGuardedConfirmationAndCanCancel() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-local-git-style-preview"]
        app.launch()
        let folder = app.buttons["localgit.folder.debs"]
        XCTAssertTrue(folder.waitForExistence(timeout: 40)); folder.tap()
        let file = app.staticTexts["package-01.deb"]
        XCTAssertTrue(file.waitForExistence(timeout: 10)); file.press(forDuration: 1)
        app.buttons["删除文件"].tap()
        XCTAssertTrue(app.buttons["确认删除此文件"].waitForExistence(timeout: 15))
        keepScreenshot(app, name: "local-delete-confirmation")
        app.buttons["关闭"].tap()
        XCTAssertTrue(file.waitForExistence(timeout: 10), "Cancelling confirmation must retain the selected file")
    }
    func testLocalPhotoLibraryCancelsAtRootAndNestedDirectory() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-local-git-style-preview"]
        app.launch()
        openProjectRootAddMenu(app)
        XCTAssertTrue(app.buttons["导入照片"].waitForExistence(timeout: 5))
        app.buttons["导入照片"].tap()
        cancelSystemPhotoLibrary(app)
        XCTAssertTrue(app.buttons["localgit.project-actions"].waitForExistence(timeout: 10))
        openProjectFiles(app)
        for name in ["目标", "子目录"] {
            let matches = app.buttons.matching(identifier: name)
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in matches.allElementsBoundByIndex.contains { $0.isHittable } }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
            matches.allElementsBoundByIndex.first(where: { $0.isHittable })!.tap()
        }
        let destination = app.staticTexts["添加目标：目标/子目录"]
        XCTAssertTrue(destination.waitForExistence(timeout: 10))
        let add = app.buttons["localgit.add"]
        add.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["导入照片"].waitForExistence(timeout: 5))
        app.buttons["导入照片"].tap()
        cancelSystemPhotoLibrary(app)
        XCTAssertTrue(destination.waitForExistence(timeout: 10))
        XCTAssertEqual(add.label, "添加到目标/子目录")
        keepScreenshot(app, name: "local-photo-import-destination")
    }

    private func cancelSystemPhotoLibrary(_ app: XCUIApplication) {
        let cancel = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "取消", "Cancel")).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 15), app.debugDescription)
        cancel.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: cancel)], timeout: 10), .completed)
    }

    func testLocalImportDestinationClosesAtNestedFolder() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-local-git-style-preview"]
        app.launch()
        openProjectFiles(app)
        for name in ["目标", "子目录"] {
            let matches = app.buttons.matching(identifier: name)
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in matches.allElementsBoundByIndex.contains { $0.isHittable } }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
            matches.allElementsBoundByIndex.first(where: { $0.isHittable })!.tap()
        }
        let destination = app.staticTexts["添加目标：目标/子目录"]
        XCTAssertTrue(destination.waitForExistence(timeout: 10))
        let add = app.buttons["localgit.add"]
        XCTAssertEqual(add.label, "添加到目标/子目录")
        add.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["导入文件"].waitForExistence(timeout: 5)); app.buttons["导入文件"].tap()
        let cancel = app.buttons["取消导入"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 30), "Open the actual Files browser for the visible nested directory")
        cancel.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: cancel)], timeout: 10), .completed)
        XCTAssertTrue(app.navigationBars["子目录"].waitForExistence(timeout: 10))
        XCTAssertTrue(destination.exists, "Cancelling import must keep the visible nested destination")
        XCTAssertEqual(add.label, "添加到目标/子目录")
        keepScreenshot(app, name: "local-import-destination")
    }
    func testLocalDEBHasNoPackageEditingAction() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-local-git-style-preview"]
        app.launch()
        let folder = app.buttons["localgit.folder.debs"]
        XCTAssertTrue(folder.waitForExistence(timeout: 40)); tapReady(folder, in: app)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "已展开"), object: folder)], timeout: 10), .completed, app.debugDescription)
        let files = app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", "package-01.deb", "package-01.deb、"))
        let file = files.firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(files.count, 1, "Target the file button, not its selection checkbox")
        waitReady(file, in: app)
        XCTAssertFalse(app.buttons["更多操作：package-01.deb"].exists)
        file.press(forDuration: 1)
        XCTAssertTrue(app.buttons["删除文件"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["编辑包信息"].exists)
        keepScreenshot(app, name: "local-deb-ordinary-file")
    }

    func testLocalWholeFolderImportsAllChildrenAndSelectsThem() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-local-git-style-preview", "-folder-import-style-preview"]
        app.launch()
        openProjectRootAddMenu(app)
        let add = app.buttons["导入文件夹"]
        XCTAssertTrue(add.waitForExistence(timeout: 40)); add.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 30))
        XCTAssertTrue(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: search)], timeout: 15) == .completed)
        let candidates = app.collectionViews.cells.containing(.staticText, identifier: "debs")
        // Files may restore the previous browser location instead of honoring
        // directoryURL. Navigate the real picker from either observed location.
        let fixtureParent = app.collectionViews.cells.containing(.staticText, identifier: "导入测试")
        let browserReady = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            (fixtureParent.allElementsBoundByIndex + candidates.allElementsBoundByIndex).contains { $0.isHittable }
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [browserReady], timeout: 30), .completed)
        if let parent = fixtureParent.allElementsBoundByIndex.first(where: { $0.isHittable }) { parent.tap() }
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in candidates.allElementsBoundByIndex.contains { $0.isHittable } }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed)
        guard let source = candidates.allElementsBoundByIndex.first(where: { $0.isHittable }) else { XCTFail("Missing actual Files folder cell"); return }
        source.tap()
        XCTAssertTrue(app.staticTexts["插件甲.deb"].waitForExistence(timeout: 15), "Enter the selected folder before choosing Open")
        let open = app.buttons["Open"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 10)); open.tap()
        let importAll = app.buttons["导入全部，更新同名文件"]
        XCTAssertTrue(importAll.waitForExistence(timeout: 15)); importAll.tap()
        XCTAssertTrue(app.staticTexts["已选 3"].waitForExistence(timeout: 30), "One folder selection must select all three imported files, including the nested DEB")
        let folder = app.buttons["localgit.folder.debs"]
        reveal(folder, in: app); folder.tap()
        let nested = app.buttons["localgit.folder.debs/nested"]
        XCTAssertTrue(nested.waitForExistence(timeout: 5)); nested.tap()
        XCTAssertTrue(app.staticTexts["插件乙.deb"].waitForExistence(timeout: 5), "Folder import must preserve the nested directory and its DEB")
        keepScreenshot(app, name: "local-whole-folder-import")
    }

    func testLocalFolderChangesAndSelectAll() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-local-git-style-preview"]
        app.launch()
        let folder = app.buttons["localgit.folder.debs"]
        XCTAssertTrue(folder.waitForExistence(timeout: 40), "Changes must show the containing folder")
        XCTAssertFalse(app.staticTexts["package-01.deb"].exists, "Collapsed folders must not flatten their files")
        tapReady(app.buttons["全选"], in: app)
        XCTAssertTrue(app.staticTexts["已选 45"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["全选"].exists, "Bulk selection must use one toggling button")
        tapReady(app.buttons["取消全选"], in: app)
        XCTAssertTrue(app.staticTexts["已选 0"].waitForExistence(timeout: 5))
        tapReady(folder, in: app)
        XCTAssertTrue(app.staticTexts["package-01.deb"].waitForExistence(timeout: 5))
        tapReady(app.buttons["debs 全选"], in: app)
        XCTAssertTrue(app.staticTexts["已选 44"].waitForExistence(timeout: 5))
        keepScreenshot(app, name: "local-folder-selection")
    }

    func testLocalGitHasFileAndFolderImport() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-local-git-style-preview"]
        app.launch()
        openProjectRootAddMenu(app)
        XCTAssertTrue(app.buttons["导入文件"].waitForExistence(timeout: 40))
        XCTAssertTrue(app.buttons["导入文件夹"].exists)
        app.buttons["导入文件"].tap()
        XCTAssertTrue(app.buttons["取消导入"].waitForExistence(timeout: 10))
        // The app-owned Cancel appears before the remote Files service finishes
        // loading. Require the system browser itself, not just the sheet shell.
        let filesSearch = app.searchFields.firstMatch
        XCTAssertTrue(filesSearch.waitForExistence(timeout: 30), "The system Files browser must finish loading")
        XCTAssertTrue(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: filesSearch)], timeout: 15) == .completed)
        keepScreenshot(app, name: "local-import-picker")
        app.buttons["取消导入"].tap()
        openProjectRootAddMenu(app)
        XCTAssertTrue(app.buttons["导入文件夹"].exists)
    }

    func testLongCommitPatchStartsAtLeadingEdge() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-patch-style-preview", "-long-patch-style-preview"]
        app.launch()
        app.buttons["打开提交差异"].tap()
        XCTAssertTrue(app.staticTexts["仅显示本次提交的变化"].waitForExistence(timeout: 10))
        var report = sourceReport(app)
        XCTAssertEqual(Int(report["offset"] ?? "-999"), 0, "A long patch must open at the start of each line")
        setSwitch(app, label: "显示空白（· 空格 / ⇥ Tab）", enabled: false)
        report = sourceReport(app)
        XCTAssertEqual(Int(report["offset"] ?? "-999"), 0, "Reformatting whitespace must retain the leading origin")
        keepScreenshot(app, name: "long-patch-leading")
    }

    func testRecordedCommitPatchStartsAtLeadingEdgeAfterReopening() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-patch-style-preview", "-recorded-patch-style-preview"]
        app.launch()
        app.buttons["打开提交差异"].tap()
        XCTAssertTrue(app.staticTexts["仅显示本次提交的变化"].waitForExistence(timeout: 10))
        let parsedLine = app.scrollViews.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "NSLayoutConstraint.activate")).firstMatch
        XCTAssertTrue(parsedLine.waitForExistence(timeout: 20), "Wait for parsed patch rows, not only the synchronous heading")
        var report = sourceReport(app)
        XCTAssertEqual(report["offset"], "0")
        app.scrollViews.firstMatch.swipeLeft()
        report = sourceReport(app)
        XCTAssertGreaterThan(Int(report["offset"] ?? "0") ?? 0, 0)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["打开提交差异"].tap()
        XCTAssertTrue(app.staticTexts["仅显示本次提交的变化"].waitForExistence(timeout: 10))
        XCTAssertTrue(parsedLine.waitForExistence(timeout: 20))
        report = sourceReport(app)
        XCTAssertEqual(report["offset"], "0", "Reopening a real commit file must start from its leading edge")
        keepScreenshot(app, name: "recorded-patch-leading")
    }

    func testWorkflowStepOpensActualOutputInline() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-workflow-log-style-preview"]
        app.launch()
        let step = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Test build output")).firstMatch
        XCTAssertTrue(step.waitForExistence(timeout: 10))
        step.tap()
        let text = app.textViews["代码正文"]
        XCTAssertTrue(text.waitForExistence(timeout: 10))
        XCTAssertTrue((text.value as? String ?? "").contains("中文构建失败详情"))
        XCTAssertFalse(app.staticTexts["完整输出见任务日志"].exists)
        let full = app.buttons["workflow-step-full-log-63"]
        let task = app.buttons["workflow-job-log"]
        reveal(task, in: app)
        let fullRow = app.cells.containing(.button, identifier: "workflow-step-full-log-63").firstMatch
        let taskRow = app.cells.containing(.button, identifier: "workflow-job-log").firstMatch
        XCTAssertTrue(fullRow.exists && taskRow.exists)
        XCTAssertLessThanOrEqual(abs(taskRow.frame.minY - fullRow.frame.maxY), 1,
                                 "No detached card gap between related log actions")
        keepScreenshot(app, name: "workflow-step-output")
        full.tap()
        XCTAssertTrue(app.textViews["代码正文"].waitForExistence(timeout: 10))
        XCTAssertTrue((app.textViews["代码正文"].value as? String ?? "").contains("完整步骤输出已在 App 内显示"))
    }
    func testPatchHighlightAndRawHorizontalScrolling() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-patch-style-preview"]
        app.launch()
        app.buttons["打开提交差异"].tap()
        for mode in ["highlight", "raw"] {
            let line = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "AFTER_TAIL")).firstMatch
            XCTAssertTrue(line.waitForExistence(timeout: 10))
            var report = sourceReport(app)
            XCTAssertGreaterThan(Int(report["width"] ?? "0") ?? 0, Int(report["viewport"] ?? "0") ?? 0)
            XCTAssertEqual(Int(report["offset"] ?? "-999"), 0)
            keepScreenshot(app, name: "patch-" + mode + "-left")
            for _ in 0..<8 {
                let offset = Int(report["offset"] ?? "0") ?? 0
                let remaining = (Int(report["width"] ?? "0") ?? 0) - (Int(report["viewport"] ?? "0") ?? 0) - offset
                if remaining <= 10 { break }
                let y = line.frame.midY / app.frame.height
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: y)).press(forDuration: 0.05,
                    thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: y)))
                report = sourceReport(app)
            }
            XCTAssertGreaterThan(Int(report["offset"] ?? "0") ?? 0, 0)
            XCTAssertLessThanOrEqual((Int(report["width"] ?? "0") ?? 0) - (Int(report["viewport"] ?? "0") ?? 0) - (Int(report["offset"] ?? "0") ?? 0), 10)
            keepScreenshot(app, name: "patch-" + mode + "-right")
            if mode == "highlight" { setSwitch(app, label: "原始 patch", enabled: true) }
        }
    }

    func testRemoteFileEditorConfirmationDoesNotRestoreKeyboard() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-user-connections-style-preview", "-remote-file-editor-preview"]
        app.launch()
        let edit = app.buttons["编辑"]
        XCTAssertTrue(edit.waitForExistence(timeout: 20)); edit.tap()
        let editor = app.navigationBars["编辑 editor.py"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        let surfaces = app.textViews.matching(identifier: "代码正文")
        XCTAssertTrue(surfaces.firstMatch.waitForExistence(timeout: 10))
        // The reading surface can remain behind the presented editor.
        let code = surfaces.element(boundBy: surfaces.count - 1)
        XCTAssertTrue(code.isHittable)
        let original = code.value as? String ?? ""
        XCTAssertTrue(original.hasSuffix("END_MARKER"))
        XCTAssertEqual(original.components(separatedBy: "\n").count, 80)
        for _ in 0..<6 { code.swipeUp() }
        let viewport = code.frame.intersection(app.frame)
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: viewport.maxX - 24, dy: viewport.maxY - 24)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "Setup must focus the shipping code editor")
        code.typeText("x" + XCUIKeyboardKey.delete.rawValue + "_EDIT")
        let draft = code.value as? String ?? ""
        XCTAssertEqual(draft, original + "_EDIT", "Setup must edit and delete at the actual document end")
        let message = app.textFields["提交说明"]
        XCTAssertTrue(message.exists)
        var commitMessage = message.value as? String ?? ""
        var restoredFocus: [String] = []
        for focus in ["source", "commit-message"] {
            if focus == "commit-message" {
                message.tap(); message.typeText(" fixture")
                commitMessage = message.value as? String ?? ""
                XCTAssertTrue(commitMessage.contains("fixture"), "Setup must edit the commit message")
            }
            XCTAssertTrue(app.keyboards.firstMatch.exists, "Setup must begin confirmation with \(focus) focused")
            editor.buttons["提交"].tap()
            let confirm = app.buttons["确认提交"]
            XCTAssertTrue(confirm.waitForExistence(timeout: 5), "The real FileView confirmation must open: " + app.debugDescription)
            keepScreenshot(app, name: "remote-file-editor-confirmation-" + focus)
            let cancel = app.buttons.matching(NSPredicate(format: "label == '取消' OR label == 'Cancel'"))
                .allElementsBoundByIndex.last(where: { $0.isHittable })
            guard let cancel else { XCTFail("Missing confirmation cancel: " + app.debugDescription); return }
            cancel.tap()
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: confirm)], timeout: 5), .completed)
            XCTAssertTrue(editor.exists, "Cancelling confirmation must keep the editor sheet")
            XCTAssertEqual(code.value as? String, draft, "Cancelling must preserve the edited body")
            XCTAssertEqual(message.value as? String, commitMessage, "Cancelling must preserve the commit message")
            let hidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.keyboards.firstMatch)
            if XCTWaiter.wait(for: [hidden], timeout: 3) != .completed { restoredFocus.append(focus) }
            else {
                let reappeared = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true"), object: app.keyboards.firstMatch)
                reappeared.isInverted = true
                if XCTWaiter.wait(for: [reappeared], timeout: 1) != .completed { restoredFocus.append(focus) }
            }
        }
        keepScreenshot(app, name: "remote-file-editor-cancelled")
        XCTAssertTrue(restoredFocus.isEmpty, "Cancelling confirmation must not reopen the keyboard; restored focus: \(restoredFocus)")
    }

    func testRepositorySearchFindsNestedFoldersAndFilesOnSelectedBranch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-user-connections-style-preview", "-repository-file-search-preview", "-appearance.mode", "light"]; app.launch()
        let summary = app.cells.containing(.any, identifier: "repository-code-summary").firstMatch
        let firstFile = app.cells.containing(.any, identifier: "repository-entry-Sources").firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 15))
        XCTAssertTrue(firstFile.waitForExistence(timeout: 15))
        XCTAssertLessThanOrEqual(abs(firstFile.frame.minY - summary.frame.maxY), 1,
                                 "Repository summary and code rows must form one continuous group")
        keepScreenshot(app, name: "repository-code-compact-root")
        assertPathCommit(app, path: "Sources", oid: String(repeating: "b", count: 40))
        let sources = app.buttons["repository-entry-Sources"]
        XCTAssertTrue(sources.isHittable); sources.tap()
        XCTAssertTrue(app.navigationBars["Sources"].waitForExistence(timeout: 10))
        let nestedFolder = app.buttons["repository-entry-Sources/Feature"]
        XCTAssertTrue(nestedFolder.waitForExistence(timeout: 10))
        assertPathCommit(app, path: "Sources/Feature", oid: String(repeating: "c", count: 40))
        XCTAssertTrue(nestedFolder.isHittable); nestedFolder.tap()
        XCTAssertTrue(app.navigationBars["Feature"].waitForExistence(timeout: 10))
        assertPathCommit(app, path: "Sources/Feature/editor.py", oid: String(repeating: "d", count: 40))
        keepScreenshot(app, name: "repository-code-compact-nested")
        let directoryFile = app.buttons["editor.py"]
        XCTAssertTrue(directoryFile.waitForExistence(timeout: 10))
        XCTAssertTrue(directoryFile.isHittable); directoryFile.tap()
        XCTAssertTrue(app.textViews["代码正文"].waitForExistence(timeout: 15))
        XCTAssertTrue((app.textViews["代码正文"].value as? String)?.contains("END_MARKER") == true)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Feature"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Sources"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["代码"].waitForExistence(timeout: 10))
        let searchButton = app.buttons["搜索文件和文件夹"]
        XCTAssertTrue(searchButton.waitForExistence(timeout: 15)); searchButton.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10)); search.tap(); dismissKeyboardIntroduction(app); search.typeText("Feature")
        let folder = app.buttons["repository-search-entry-Sources/Feature"]
        let file = app.buttons["repository-search-entry-Sources/Feature/editor.py"]
        XCTAssertTrue(folder.waitForExistence(timeout: 15)); XCTAssertTrue(file.exists)
        XCTAssertTrue(app.staticTexts["当前分支：feature/search"].exists)
        keepScreenshot(app, name: "repository-file-folder-search")
        folder.tap()
        XCTAssertTrue(app.navigationBars["Feature"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["editor.py"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(file.waitForExistence(timeout: 10)); XCTAssertTrue(file.isHittable); file.tap()
        XCTAssertTrue(app.textViews["代码正文"].waitForExistence(timeout: 15))
        XCTAssertTrue((app.textViews["代码正文"].value as? String)?.contains("END_MARKER") == true)
        XCTAssertTrue(app.buttons["搜索当前文件"].exists)
        keepScreenshot(app, name: "repository-search-opened-code")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["搜索代码"].waitForExistence(timeout: 10))
        XCTAssertEqual(search.value as? String, "Feature", "Returning from a file must preserve the branch search")
        XCTAssertTrue(folder.isHittable); folder.tap()
        XCTAssertTrue(app.navigationBars["Feature"].waitForExistence(timeout: 10))
        keepScreenshot(app, name: "repository-search-navigation-restored")
        app.terminate()
        app.launchArguments = ["-style-preview", "-user-connections-style-preview", "-repository-file-search-preview", "-appearance.mode", "dark"]
        app.launch()
        let darkTime = app.buttons["path-commit-Sources"]
        XCTAssertTrue(darkTime.waitForExistence(timeout: 15))
        XCTAssertTrue(darkTime.isHittable)
        keepScreenshot(app, name: "repository-time-dark")
    }

    private func assertPathCommit(_ app: XCUIApplication, path: String, oid: String) {
        let parent = (path as NSString).deletingLastPathComponent
        let parentTitle = parent.isEmpty ? "代码" : (parent as NSString).lastPathComponent
        XCTAssertTrue(app.navigationBars[parentTitle].waitForExistence(timeout: 10))
        let time = app.buttons["path-commit-" + path]
        XCTAssertTrue(time.waitForExistence(timeout: 15), "Missing actual path metadata for \(path)")
        keepScreenshot(app, name: "repository-time-" + path.replacingOccurrences(of: "/", with: "-"))
        XCTAssertTrue(time.isHittable, "The compact time link must remain independently tappable")
        time.tap()
        XCTAssertTrue(app.navigationBars["提交详情"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Fixture latest " + path].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts[oid].exists, "Must open this path's latest commit, not the branch HEAD")
        keepScreenshot(app, name: "repository-path-commit-" + path.replacingOccurrences(of: "/", with: "-"))
        let back = app.navigationBars["提交详情"].buttons[parentTitle]
        XCTAssertTrue(back.exists, "Tapping time must push only the commit, not first open \(path)")
        back.tap()
        XCTAssertTrue(app.navigationBars[parentTitle].waitForExistence(timeout: 10), "Return to the original directory")
        XCTAssertTrue(time.waitForExistence(timeout: 10))
        XCTAssertTrue(time.isHittable)
        keepScreenshot(app, name: "repository-path-commit-return-" + path.replacingOccurrences(of: "/", with: "-"))
    }

    func testReadOnlySourceOffersNativeCurrentFileSearch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-source-style-preview"]; app.launch()
        let code = app.textViews["代码正文"]
        XCTAssertTrue(code.waitForExistence(timeout: 10))
        guard let original = code.value as? String else { XCTFail("Missing the original read-only document"); return }
        app.buttons["搜索当前文件"].tap()
        dismissKeyboardIntroduction(app)
        keepScreenshot(app, name: "source-native-find-start")
        let search = app.textFields["查找"]
        XCTAssertTrue(search.waitForExistence(timeout: 5), "The UIKit find field must be visible inside the phone viewport")
        XCTAssertTrue(app.buttons["关闭查找"].waitForExistence(timeout: 5))
        XCTAssertTrue(search.isHittable); search.tap(); search.typeText("TAIL_MARKER")
        XCTAssertTrue(app.frame.contains(search.frame))
        XCTAssertFalse(app.textFields["替换为"].exists)
        XCTAssertFalse(app.buttons["替换"].exists)
        XCTAssertFalse(app.buttons["替换全部"].exists)
        app.buttons["下一处"].tap()
        let match = (original as NSString).range(of: "TAIL_MARKER")
        XCTAssertNotEqual(match.location, NSNotFound)
        let report = sourceReport(app)
        XCTAssertEqual(report["selection"], "\(match.location):\(match.length)", "Find must navigate the real code selection")
        XCTAssertEqual(code.value as? String, original, "Read-only search must not mutate the document")
        keepScreenshot(app, name: "source-native-file-search")
        app.buttons["关闭查找"].tap()
        XCTAssertFalse(search.exists)
        XCTAssertEqual(code.value as? String, original)
    }

    func testSourcePreviewAndEditorHorizontalScrolling() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-source-style-preview"]
        app.launch()
        for (mode, editable) in [("preview", "0"), ("editor", "1")] {
            let code = app.textViews["代码正文"]
            XCTAssertTrue(code.waitForExistence(timeout: 10))
            XCTAssertFalse(app.buttons["自动换行"].exists)
            XCTAssertFalse(app.buttons["取消换行"].exists)
            let original = code.value as? String
            var report = sourceReport(app)
            XCTAssertEqual(report["editable"], editable)
            XCTAssertGreaterThan(Int(report["width"] ?? "0") ?? 0, Int(report["viewport"] ?? "0") ?? 0)
            XCTAssertEqual(report["tail"], "0")
            XCTAssertEqual(report["fragments"], "3", "Each hard line must remain one visual line")
            XCTAssertEqual(report["hardLines"], "3")
            let gutterX = report["gutterX"], gutterWidth = report["gutterWidth"]
            keepScreenshot(app, name: "source-" + mode + "-left")
            for _ in 0..<8 {
                if report["tail"] == "1" { break }
                let viewport = app.scrollViews["代码横向滚动"].frame
                app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: viewport.maxX - 20, dy: viewport.minY + 50))
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: viewport.minX + 20, dy: viewport.minY + 50)))
                report = sourceReport(app)
            }
            XCTAssertEqual(report["tail"], "1", "A real horizontal gesture must bring the tail glyph into view")
            assertTailIsRendered(app, report: report)
            XCTAssertGreaterThan(Int(report["offset"] ?? "0") ?? 0, 0)
            XCTAssertEqual(report["fragments"], "3")
            XCTAssertEqual(report["gutterX"], gutterX)
            XCTAssertEqual(report["gutterWidth"], gutterWidth)
            XCTAssertEqual(code.value as? String, original, "Scrolling must preserve hard newlines and content")
            keepScreenshot(app, name: "source-" + mode + "-right")
            for _ in 0..<8 {
                if (Int(report["offset"] ?? "0") ?? 0) <= 0 { break }
                let viewport = app.scrollViews["代码横向滚动"].frame
                app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: viewport.minX + 20, dy: viewport.minY + 50))
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: viewport.maxX - 20, dy: viewport.minY + 50)))
                report = sourceReport(app)
            }
            XCTAssertLessThanOrEqual(Int(report["offset"] ?? "999") ?? 999, 0)
            XCTAssertEqual(report["gutterX"], gutterX)
            if mode == "preview" { app.buttons["切换到编辑"].tap() }
        }
    }

    private func dismissKeyboardIntroduction(_ app: XCUIApplication) {
        let button = app.buttons["Continue"]
        if button.waitForExistence(timeout: 3) {
            // The keyboard's onboarding window can invalidate an element-targeted tap.
            let frame = button.frame
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: button)], timeout: 5), .completed)
        }
    }

    private func setSwitch(_ app: XCUIApplication, label: String, enabled: Bool) {
        let control = app.switches[label]
        let expected = enabled ? "1" : "0"
        if control.value as? String != expected {
            waitReady(control, in: app)
            // SwiftUI exposes both the row and a separate native switch.
            // Prefer the native control inside this row over a relative edge tap.
            let frame = control.frame
            let native = app.switches.allElementsBoundByIndex.first {
                guard $0.identifier.isEmpty, $0.label.isEmpty else { return false }
                let candidate = $0.frame
                return frame.contains(CGPoint(x: candidate.midX, y: candidate.midY))
            }
            (native ?? control).tap()
        }
        XCTAssertTrue(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", expected), object: control)], timeout: 5) == .completed, "The actual switch must change state")
    }

    private func sourceReport(_ app: XCUIApplication) -> [String: String] {
        let report = app.staticTexts["source-layout-report"]
        XCTAssertTrue(report.waitForExistence(timeout: 10))
        let previous = report.label
        app.buttons["检查代码布局"].tap()
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in report.label != previous }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed)
        return Dictionary(uniqueKeysWithValues: report.label.split(separator: "|").compactMap { field in
            let pair = field.split(separator: "=", maxSplits: 1)
            return pair.count == 2 ? (String(pair[0]), String(pair[1])) : nil
        })
    }

    private func assertTailIsRendered(_ app: XCUIApplication, report: [String: String]) {
        guard let image = app.screenshot().image.cgImage else { XCTFail("Missing screen image"); return }
        let scale = CGFloat(image.width) / app.frame.width
        func value(_ key: String) -> CGFloat { CGFloat(Int(report[key] ?? "0") ?? 0) }
        let region = CGRect(x: value("tailX") * scale, y: value("tailY") * scale,
                            width: value("tailWidth") * scale, height: value("tailHeight") * scale).integral
        guard let crop = image.cropping(to: region), crop.width > 0, crop.height > 0 else { XCTFail("Tail is outside the actual screenshot"); return }
        var pixels = [UInt8](repeating: 255, count: crop.width * crop.height * 4)
        pixels.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: crop.width, height: crop.height,
                bitsPerComponent: 8, bytesPerRow: crop.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(crop, in: CGRect(x: 0, y: 0, width: CGFloat(crop.width), height: CGFloat(crop.height)))
        }
        let ink = stride(from: 0, to: pixels.count, by: 4).filter { pixels[$0] < 220 || pixels[$0 + 1] < 220 || pixels[$0 + 2] < 220 }.count
        XCTAssertGreaterThan(ink, 20, "The tail must be drawn on screen, not only have a visible TextKit rectangle")
    }

    func testLocalHistoryCommitDetailAndFolding() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-local-git-style-preview"]
        app.launch()
        XCTAssertTrue(app.staticTexts["没有可比较的远端分支"].waitForExistence(timeout: 15))

        let disclosure = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "本地提交历史")).firstMatch
        reveal(disclosure, in: app)
        XCTAssertEqual(disclosure.value as? String, "已折叠")
        keepScreenshot(app, name: "local-history-collapsed")
        disclosure.tap()
        XCTAssertEqual(disclosure.value as? String, "已展开")
        let latest = app.staticTexts["新增 Python 输出"]
        reveal(latest, in: app)
        keepScreenshot(app, name: "local-history-expanded")
        latest.tap()

        // Require decoded native values, not only a pushed navigation title.
        let file = app.staticTexts["示例.py"]
        XCTAssertTrue(file.waitForExistence(timeout: 15), "Native commit JSON must decode into the shipping Swift model")
        let message = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "新增 Python 输出")).firstMatch
        XCTAssertTrue(message.exists)
        XCTAssertEqual(message.label, "新增 Python 输出", "Git's trailing newline must not create an empty line in the message row")
        let messageRow = app.collectionViews.cells.containing(.staticText, identifier: message.label).firstMatch
        XCTAssertTrue(messageRow.exists)
        XCTAssertLessThan(abs(message.frame.midY - messageRow.frame.midY), 3, "The commit message must remain vertically centered in its row")
        XCTAssertTrue(app.staticTexts["+1  −1"].exists)
        XCTAssertFalse(app.buttons["重试"].exists)
        keepScreenshot(app, name: "local-commit-detail")
        file.tap()
        XCTAssertTrue(app.staticTexts["仅显示本次提交的变化"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["print(\"before\")"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["print(\"after\")"].exists)
        keepScreenshot(app, name: "local-commit-patch")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let collapse = app.buttons["收起提交记录"]
        reveal(collapse, in: app)
        collapse.tap()
        XCTAssertFalse(latest.exists)
        reveal(disclosure, in: app)
        XCTAssertEqual(disclosure.value as? String, "已折叠")
        for _ in 0..<3 {
            disclosure.tap()
            XCTAssertTrue(latest.waitForExistence(timeout: 5))
            XCTAssertEqual(disclosure.value as? String, "已展开")
            disclosure.tap()
            XCTAssertFalse(latest.exists, "Collapsed history must leave no detached commit rows")
            XCTAssertFalse(collapse.exists)
            XCTAssertEqual(disclosure.value as? String, "已折叠")
        }
        keepScreenshot(app, name: "local-history-after-folding")
    }

    private func tapReady(_ element: XCUIElement, in app: XCUIApplication) {
        waitReady(element, in: app)
        element.tap()
    }
    private func waitReady(_ element: XCUIElement, in app: XCUIApplication) {
        reveal(element, in: app)
        var previous = CGRect.zero, stableSamples = 0
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let frame = element.frame
            stableSamples = element.isEnabled && element.isHittable && !frame.isEmpty && frame == previous ? stableSamples + 1 : 0
            previous = frame
            return stableSamples >= 2
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed)
    }
    private func reveal(_ element: XCUIElement, in app: XCUIApplication, scroll: XCUIElement? = nil) {
        for _ in 0..<8 {
            if element.exists && element.isHittable { return }
            if let scroll {
                // A form extends beneath the software keyboard. Its default swipe
                // starts on the keyboard, so drag within the visible form area.
                let viewport = scroll.frame.intersection(app.frame)
                let keyboard = app.keyboards.firstMatch
                // Keyboard.frame omits the predictive-input accessory on iOS 17.
                let bottom = keyboard.exists ? min(viewport.maxY, keyboard.frame.minY - 100) : viewport.maxY
                let origin = app.coordinate(withNormalizedOffset: .zero)
                let start = origin.withOffset(CGVector(dx: viewport.midX, dy: bottom - 24))
                let end = origin.withOffset(CGVector(dx: viewport.midX, dy: viewport.minY + 60))
                start.press(forDuration: 0.05, thenDragTo: end)
            } else { app.swipeUp() }
        }
        XCTAssertTrue(element.waitForExistence(timeout: 10))
        XCTAssertTrue(element.isHittable)
    }

    private func keepScreenshot(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testReadmeOpensFormattedWithoutManualReload() {
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-readme-style-preview"]
        app.launch()
        // Fixed HTML exercises the production WebKit renderer, not a network recovery.
        // No reload, refresh or other interaction is allowed before these assertions.
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["readme-document-ready"].waitForExistence(timeout: 30))
        XCTAssertTrue(web.staticTexts["自述文件格式预览"].waitForExistence(timeout: 10))
        XCTAssertTrue(web.images["累计下载次数"].waitForExistence(timeout: 30))
        XCTAssertTrue(web.images["最新版本"].waitForExistence(timeout: 10))
        XCTAssertTrue(web.staticTexts["GitHub 排版结果"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["排版暂不可用，已显示原文。"].exists)
        XCTAssertFalse(app.buttons["重新加载排版"].exists)
        keepScreenshot(app, name: "readme-first-open-formatted")
    }

    func testReadmeBadgesAndInAppLink() {
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-readme-style-preview"]
        app.launch()
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.waitForExistence(timeout: 15))
        // WebKit can expose its accessibility tree before navigation finishes.
        // A tap during that interval is ignored despite the link already existing.
        XCTAssertTrue(app.staticTexts["readme-document-ready"].waitForExistence(timeout: 30))
        XCTAssertTrue(web.images["累计下载次数"].waitForExistence(timeout: 30))
        XCTAssertTrue(web.images["最新版本"].waitForExistence(timeout: 10))
        XCTAssertLessThan(web.frame.height, 750, "Short README must not grow to the viewport/inline height cap")
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "readme-badges"; attachment.lifetime = .keepAlways; add(attachment)
        let link = web.links["在 App 内打开仓库"]
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND hittable == true"), object: link)], timeout: 10), .completed)
        link.tap()
        XCTAssertTrue(app.staticTexts["readme-link-opened"].waitForExistence(timeout: 15))
    }
    func testNativeSwipeBoundaries() {
        let app = XCUIApplication()
        app.launchArguments = ["-style-preview", "-swipe-style-preview"]
        app.launch()
        for id in ["first", "middle", "last"] {
            let row = app.buttons["row-" + id]
            XCTAssertTrue(row.waitForExistence(timeout: 10))
            row.swipeLeft()
            XCTAssertTrue(app.buttons["删除"].firstMatch.waitForExistence(timeout: 5))
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "swipe-" + id
            attachment.lifetime = .keepAlways
            add(attachment)
            row.swipeRight()
        }
    }
}
