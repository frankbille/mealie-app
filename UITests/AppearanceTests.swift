import XCTest

@MainActor
final class AppearanceTests: UITestCase {
    func testThemeSwitchesInsideSettings() {
        launch(["-noPermission", "-resetCooking"])
        app.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        let dark = app.buttons["Dark"]
        scrollTo(dark)
        dark.tap(); sleep(1)
        XCTAssertLessThan(sheetBrightness(), 0.35, "settings did not turn dark"); snap("1-dark")
        app.buttons["Light"].tap(); sleep(1)
        XCTAssertGreaterThan(sheetBrightness(), 0.75, "settings did not turn light"); snap("2-light")
        app.buttons["System"].tap()
    }

    /// Average luminance of the sheet's own content, 0 black to 1 white.
    private func sheetBrightness() -> Double {
        let image = XCUIScreen.main.screenshot().image
        let frame = app.collectionViews.allElementsBoundByIndex.last!.frame
        let scale = CGFloat(image.cgImage!.width) / image.size.width
        let area = frame.applying(CGAffineTransform(scaleX: scale, y: scale))
        var pixel: [UInt8] = [0]
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.interpolationQuality = .medium
        context.draw(image.cgImage!.cropping(to: area)!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Double(pixel[0]) / 255
    }
}
