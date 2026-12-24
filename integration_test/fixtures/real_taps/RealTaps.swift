// Sends real system touches to the running app.
// integration_test/web_page_ios_check_test.dart asks for them through files;
// .github/workflows/web-page-on-iphone.yml builds this in a throwaway project, it is never part of the app.
import XCTest

final class RealTaps: XCTestCase {
    @MainActor func at(_ x: Double, _ y: Double) -> XCUICoordinate {
        let app = XCUIApplication(bundleIdentifier: "com.esd.sis")
        return app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    @MainActor func testRealTaps() throws {
        continueAfterFailure = false
        let dir = try XCTUnwrap(ProcessInfo.processInfo.environment["SHOTS_DIR"])
        let app = XCUIApplication(bundleIdentifier: "com.esd.sis")
        // activate(), not launch(): launch() would restart the app without its test.
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 60))
        FileManager.default.createFile(atPath: dir + "/tapper.ready", contents: Data())

        // As many as web_page_ios_check_test.dart asks for.
        for n in 1...7 {
            let doPath = dir + "/touch-\(n).do"
            let deadline = Date().addingTimeInterval(240)
            while !FileManager.default.fileExists(atPath: doPath) {
                if Date() > deadline {
                    XCTFail("no touch-\(n).do")
                    return
                }
                Thread.sleep(forTimeInterval: 0.2)
            }

            let text = try String(contentsOfFile: doPath, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = text.split(separator: " ")
            let values = parts.compactMap { Double($0) }
            guard values.count == parts.count, values.count == 2 || values.count == 4 else {
                XCTFail("bad touch-\(n).do: \(text)")
                return
            }

            if values.count == 2 {
                at(values[0], values[1]).tap()
            } else {
                at(values[0], values[1]).press(forDuration: 0.05, thenDragTo: at(values[2], values[3]))
            }

            print("REAL-TAP \(n): \(text)")
            FileManager.default.createFile(atPath: dir + "/touch-\(n).done", contents: Data())
        }
    }
}
