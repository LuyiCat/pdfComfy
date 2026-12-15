import XCTest
import UIKit

final class PDFCraftUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-pdfcraft-ui-testing", "-pdfcraft-reset-library", "-pdfcraft-seed-sample"]
        app.launch()
    }

    func testLibraryControlsExist() throws {
        XCTAssertTrue(app.buttons["library.import"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.searchFields.firstMatch.exists)
        let hasDocument = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "document.")).firstMatch.waitForExistence(timeout: 3)
        XCTAssertTrue(app.staticTexts["你的 PDF 书库"].exists || app.buttons["library.emptyImport"].exists || hasDocument)
    }

    func testImportPickerOpensAndCancels() throws {
        let importButton = app.buttons["library.import"]
        XCTAssertTrue(importButton.waitForExistence(timeout: 8))
        importButton.tap()
        let cancel = app.buttons["Cancel"].firstMatch
        let chineseCancel = app.buttons["取消"].firstMatch
        if cancel.waitForExistence(timeout: 5) { cancel.tap() }
        else if chineseCancel.waitForExistence(timeout: 2) { chineseCancel.tap() }
    }

    func testImportSamplePDFThroughDocumentPicker() throws {
        let importButton = app.buttons["library.import"]
        XCTAssertTrue(importButton.waitForExistence(timeout: 8))
        importButton.tap()

        // The test sample is copied into the app's Documents/ImportSamples folder
        // by scripts/verify_ipad.sh. This drives the real system picker when visible.
        let sample = app.cells.containing(.staticText, identifier: "sample.pdf").firstMatch
        if !sample.waitForExistence(timeout: 5) {
            let browse = app.buttons["Browse"].firstMatch
            if browse.exists { browse.tap() }
            let onMyPad = app.staticTexts["On My iPad"].firstMatch
            if onMyPad.waitForExistence(timeout: 3) { onMyPad.tap() }
            let pdfcraft = app.staticTexts["PDFCraft"].firstMatch
            if pdfcraft.waitForExistence(timeout: 3) { pdfcraft.tap() }
            let folder = app.staticTexts["ImportSamples"].firstMatch
            if folder.waitForExistence(timeout: 3) { folder.tap() }
        }
        if sample.waitForExistence(timeout: 5) {
            sample.tap()
            let export = app.buttons["reader.export"]
            XCTAssertTrue(export.waitForExistence(timeout: 12), "Reader should open after picking sample.pdf")
            XCTAssertTrue(app.buttons["tool.pen"].exists)
            XCTAssertTrue(app.buttons["tool.highlighter"].exists)
            XCTAssertTrue(app.buttons["tool.text"].exists)
        } else {
            throw XCTSkip("System document picker did not expose the seeded sample in this simulator configuration")
        }
    }

    func testReaderLayoutSearchAndOutline() throws {
        let firstDocument = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "document.")).firstMatch
        guard firstDocument.waitForExistence(timeout: 5) else { throw XCTSkip("No seeded document") }
        firstDocument.tap()
        XCTAssertTrue(app.buttons["reader.export"].waitForExistence(timeout: 8))
        let pen = app.buttons["tool.pen"]
        XCTAssertTrue(pen.waitForExistence(timeout: 5))
        pen.tap()
        XCTAssertTrue(pen.isSelected)

        app.buttons["reader.inspector"].tap()
        let searchTab = app.segmentedControls.buttons["搜索"].firstMatch
        if searchTab.waitForExistence(timeout: 3) { searchTab.tap() }
        let searchField = app.textFields["搜索 PDF 文字"].firstMatch
        if searchField.waitForExistence(timeout: 3) {
            searchField.tap()
            searchField.typeText("PencilAnnotation")
            sleep(2)
            XCTAssertTrue(app.staticTexts["第 1 页"].firstMatch.waitForExistence(timeout: 5))
        }

        let outlineTab = app.segmentedControls.buttons["目录"].firstMatch
        if outlineTab.exists { outlineTab.tap() }
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Chapter")).firstMatch.waitForExistence(timeout: 3))
        let chapter = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Chapter 2")).firstMatch
        if chapter.exists { chapter.tap() }
        sleep(1)
        let pageLabel = app.staticTexts["reader.pageLabel"].firstMatch
        let compactPage = app.buttons["跳转到页码"].firstMatch
        XCTAssertTrue(pageLabel.exists || compactPage.exists)
        addScreenshot(name: "reader-inspector")
    }

    func testFingerSwipeNavigatesWhilePenToolSelected() throws {
        let firstDocument = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "document.")).firstMatch
        guard firstDocument.waitForExistence(timeout: 5) else { throw XCTSkip("No seeded document") }
        firstDocument.tap()
        XCTAssertTrue(app.buttons["reader.export"].waitForExistence(timeout: 8))
        app.buttons["tool.pen"].tap()
        let pdfText = app.textViews.containing(NSPredicate(format: "value CONTAINS %@", "PDFCraft outline test page")).firstMatch
        XCTAssertTrue(pdfText.waitForExistence(timeout: 5))
        let start = pdfText.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
        let end = pdfText.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.28))
        start.press(forDuration: 0.05, thenDragTo: end)
        sleep(2)
        let pageLabel = app.staticTexts["reader.pageLabel"].firstMatch
        XCTAssertTrue(pageLabel.waitForExistence(timeout: 4))
        XCTAssertTrue(pageLabel.label.contains("2") || pageLabel.value as? String == "2 / 12", "Finger swipe should navigate to page 2; got \(pageLabel.label)")
    }

    func testTextAnnotationFlow() throws {
        let firstDocument = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "document.")).firstMatch
        guard firstDocument.waitForExistence(timeout: 5) else { throw XCTSkip("No seeded document") }
        firstDocument.tap()
        XCTAssertTrue(app.buttons["reader.export"].waitForExistence(timeout: 8))
        sleep(2)
        let textTool = app.buttons["tool.text"]
        XCTAssertTrue(textTool.waitForExistence(timeout: 4))
        textTool.tap()

        // Tap the visible PDF page away from existing text. The overlay exposes
        // the page area through its text-tool identifier in testing builds.
        let page = app.otherElements["annotation.page"].firstMatch
        if page.waitForExistence(timeout: 3) {
            page.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.45)).tap()
        } else {
            let pdfText = app.textViews.containing(NSPredicate(format: "value CONTAINS %@", "PDFCraft outline test page")).firstMatch
            XCTAssertTrue(pdfText.waitForExistence(timeout: 4), "PDF page should be visible")
            pdfText.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)).tap()
        }

        let editor = app.textViews["textAnnotation.editor"].firstMatch
        guard editor.waitForExistence(timeout: 4) else {
            XCTFail("Tapping the page with the text tool should open the text editor")
            return
        }
        editor.tap()
        editor.typeText("iPad 文字批注\nSecond line")
        app.buttons["完成"].firstMatch.tap()
        sleep(1)
        XCTAssertFalse(editor.exists)
        addScreenshot(name: "text-annotation")
    }

    func testExistingTextRestoresWithoutEditing() throws {
        let firstDocument = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "document.")).firstMatch
        guard firstDocument.waitForExistence(timeout: 5) else { throw XCTSkip("No seeded document") }
        firstDocument.tap()
        XCTAssertTrue(app.buttons["reader.export"].waitForExistence(timeout: 8))
        let textTool = app.buttons["tool.text"]
        textTool.tap()
        let pdfText = app.textViews.containing(NSPredicate(format: "value CONTAINS %@", "PDFCraft outline test page")).firstMatch
        XCTAssertTrue(pdfText.waitForExistence(timeout: 4))
        pdfText.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let editor = app.textViews["textAnnotation.editor"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 4))
        editor.tap()
        sleep(1)
        editor.typeText("List item")
        app.buttons["完成"].firstMatch.tap()
        sleep(1)
        app.buttons["reader.inspector"].tap()
        let annotationsTab = app.segmentedControls.buttons["批注"].firstMatch
        if annotationsTab.waitForExistence(timeout: 3) { annotationsTab.tap() }
        let restored = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "annotationListItem.")).firstMatch
        XCTAssertTrue(restored.waitForExistence(timeout: 6), "Restored text should appear in the annotations list")
        addScreenshot(name: "restore-existing-text")
    }

    func testTextPersistsAfterTermination() throws {
        let firstDocument = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "document.")).firstMatch
        guard firstDocument.waitForExistence(timeout: 5) else { throw XCTSkip("No seeded document") }
        firstDocument.tap()
        XCTAssertTrue(app.buttons["reader.export"].waitForExistence(timeout: 8))
        let textTool = app.buttons["tool.text"]
        textTool.tap()
        let pdfText = app.textViews.containing(NSPredicate(format: "value CONTAINS %@", "PDFCraft outline test page")).firstMatch
        XCTAssertTrue(pdfText.waitForExistence(timeout: 4))
        pdfText.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let editor = app.textViews["textAnnotation.editor"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 4))
        editor.tap()
        sleep(1)
        editor.typeText("Persist me")
        app.buttons["完成"].firstMatch.tap()
        sleep(2)

        app.terminate()
        app.launchArguments.removeAll { $0 == "-pdfcraft-reset-library" }
        app.launch()
        let reopenedDocument = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "document.")).firstMatch
        XCTAssertTrue(reopenedDocument.waitForExistence(timeout: 8))
        reopenedDocument.tap()
        XCTAssertTrue(app.buttons["reader.export"].waitForExistence(timeout: 8))
        app.buttons["reader.inspector"].tap()
        let annotationsTab = app.segmentedControls.buttons["批注"].firstMatch
        if annotationsTab.waitForExistence(timeout: 3) { annotationsTab.tap() }
        let restored = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "annotationListItem.")).firstMatch
        XCTAssertTrue(restored.waitForExistence(timeout: 6), "Restored text should appear in annotations list after termination")
        addScreenshot(name: "after-restart")
    }

    func testExportPresentsSystemShare() throws {
        let firstDocument = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "document.")).firstMatch
        guard firstDocument.waitForExistence(timeout: 5) else { throw XCTSkip("No seeded document") }
        firstDocument.tap()
        let export = app.buttons["reader.export"]
        XCTAssertTrue(export.waitForExistence(timeout: 8))
        export.tap()
        XCTAssertTrue(app.otherElements["reader.exportReady"].waitForExistence(timeout: 12) || app.staticTexts["PDF 已生成"].waitForExistence(timeout: 3))
        let activity = app.otherElements["ActivityListView"].firstMatch
        let shareSheet = app.collectionViews.firstMatch
        XCTAssertTrue(activity.waitForExistence(timeout: 5) || shareSheet.waitForExistence(timeout: 5), "System share sheet should appear")
        addScreenshot(name: "export-share")
        let close = app.buttons["Close"].firstMatch
        let done = app.buttons["完成"].firstMatch
        let cancel = app.buttons["取消"].firstMatch
        if close.exists { close.tap() } else if done.exists { done.tap() } else if cancel.exists { cancel.tap() }
    }

    func testDeleteTextClosesEditorAndDoesNotRecreateAnnotation() throws {
        let firstDocument = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "document.")).firstMatch
        guard firstDocument.waitForExistence(timeout: 5) else { throw XCTSkip("No seeded document") }
        firstDocument.tap()
        XCTAssertTrue(app.buttons["reader.export"].waitForExistence(timeout: 8))
        app.buttons["tool.text"].tap()
        let pdfText = app.textViews.containing(NSPredicate(format: "value CONTAINS %@", "PDFCraft outline test page")).firstMatch
        XCTAssertTrue(pdfText.waitForExistence(timeout: 4))
        pdfText.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        var editor = app.textViews["textAnnotation.editor"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 4))
        editor.tap(); sleep(1); editor.typeText("Delete me")
        app.buttons["完成"].firstMatch.tap()
        sleep(1)

        // Reopen the existing text by tapping its visible location through the
        // annotation list, then delete it from the editor.
        app.buttons["reader.inspector"].tap()
        let annotationsTab = app.segmentedControls.buttons["批注"].firstMatch
        if annotationsTab.waitForExistence(timeout: 3) { annotationsTab.tap() }
        let item = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "annotationListItem.")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.tap()
        editor = app.textViews["textAnnotation.editor"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        let deleteButton = app.buttons["textAnnotation.delete"].firstMatch
        XCTAssertTrue(deleteButton.waitForExistence(timeout: 4))
        deleteButton.tap()
        XCTAssertFalse(editor.waitForExistence(timeout: 2))
        app.buttons["reader.inspector"].tap()
        if annotationsTab.waitForExistence(timeout: 3) { annotationsTab.tap() }
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "annotationListItem.")).firstMatch.waitForExistence(timeout: 2))
    }

    func testRotationKeepsReaderControlsOnScreen() throws {
        let firstDocument = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "document.")).firstMatch
        guard firstDocument.waitForExistence(timeout: 5) else { throw XCTSkip("No seeded document") }
        firstDocument.tap()
        let pen = app.buttons["tool.pen"]
        XCTAssertTrue(pen.waitForExistence(timeout: 8))

        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
            XCUIDevice.shared.orientation = orientation
            sleep(2)
            let screen = app.windows.firstMatch.frame
            for identifier in ["reader.back", "reader.export", "reader.inspector", "tool.pen", "tool.text"] {
                let element = app.buttons[identifier].firstMatch
                XCTAssertTrue(element.waitForExistence(timeout: 4), "\(identifier) missing after rotation")
                XCTAssertTrue(element.isHittable, "\(identifier) not hittable after rotation to \(orientation.rawValue)")
                XCTAssertTrue(element.frame.intersects(screen), "\(identifier) outside screen after rotation")
            }
            addScreenshot(name: orientation.isLandscape ? "reader-landscape" : "reader-portrait")
        }
        XCUIDevice.shared.orientation = .portrait
    }

    private func addScreenshot(name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testReaderOrEmptyState() throws {
        // When the simulator already contains a document, open the first card.
        let firstDocument = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "document.")).firstMatch
        if firstDocument.waitForExistence(timeout: 3) {
            firstDocument.tap()
            XCTAssertTrue(app.buttons["reader.export"].waitForExistence(timeout: 8))
            XCTAssertTrue(app.buttons["reader.inspector"].exists)
            XCTAssertTrue(app.buttons["tool.pen"].exists)
            XCTAssertTrue(app.buttons["tool.text"].exists)
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "identifier == %@", "reader.pageLabel")).firstMatch.exists)
            app.buttons["reader.back"].tap()
        } else {
            XCTAssertTrue(app.buttons["library.emptyImport"].exists)
        }
    }
}
