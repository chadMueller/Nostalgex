import XCTest
import SwiftUI
@testable import Nostalgex

/// #375: full screen retro with a 4:3 picture and a 16:9 one, at 1920 x 1080. A test card stands in for the video
/// (an AVPlayerLayer draws nothing in a render): drawn at the picture's shape, filled into its frame and scaled 3%,
/// as the player layer is (`PlayerContainerView`). The frame and the CRT overlay are the app's own
/// (`RetroFullScreenPicture`). With NOSTALGEX_SHOTS_DIR set it writes retro-fullscreen-4x3.png and -16x9.png.
@MainActor
final class RetroFullScreenShotTests: XCTestCase {

    private struct TestCard: View {
        let aspect: CGFloat
        var body: some View {
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.55)))
                let step = size.height / 8
                var grid = Path()
                var x: CGFloat = 0
                while x <= size.width { grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: size.height)); x += step }
                var y: CGFloat = 0
                while y <= size.height { grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y)); y += step }
                context.stroke(grid, with: .color(.white), lineWidth: 2)
                let d = size.height * 0.8
                context.stroke(Path(ellipseIn: CGRect(x: (size.width - d) / 2, y: (size.height - d) / 2, width: d, height: d)),
                               with: .color(.yellow), lineWidth: 6)
                context.stroke(Path(CGRect(origin: .zero, size: size).insetBy(dx: 4, dy: 4)), with: .color(.red), lineWidth: 8)
            }
            .aspectRatio(aspect, contentMode: .fill)
        }
    }

    private func render(_ size: CGSize, name: String) throws -> UIImage {
        let view = RetroFullScreenPicture(presentationSize: size, retroMode: true) {
            TestCard(aspect: size.width / size.height)
                .scaleEffect(RetroPicture.overscanScale)
        }
        .frame(width: 1920, height: 1080)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.uiImage)
        if let dir = ProcessInfo.processInfo.environment["NOSTALGEX_SHOTS_DIR"], let png = image.pngData() {
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("retro-fullscreen-\(name).png"))
        }
        return image
    }

    private func pixel(_ image: UIImage, _ x: Int, _ y: Int) throws -> (Int, Int, Int) {
        let cg = try XCTUnwrap(image.cgImage)
        let data = try XCTUnwrap(cg.dataProvider?.data as Data?)
        let i = y * cg.bytesPerRow + x * (cg.bitsPerPixel / 8)
        return (Int(data[i]), Int(data[i + 1]), Int(data[i + 2]))
    }

    func testA4By3PictureSitsBetweenBlackBarsAndA16By9OneFillsTheScreen() throws {
        let narrow = try render(CGSize(width: 640, height: 480), name: "4x3")
        // Bars: pure black at the sides. The picture: grey in its middle.
        for x in [10, 120, 230, 1690, 1800, 1910] {
            let p = try pixel(narrow, x, 540)
            XCTAssertEqual(p.0 + p.1 + p.2, 0, "column \(x) is a bar")
        }
        XCTAssertGreaterThan(try pixel(narrow, 960, 400).0, 60)

        let wide = try render(CGSize(width: 1920, height: 1080), name: "16x9")
        XCTAssertGreaterThan(try pixel(wide, 120, 400).0, 30, "16:9 fills the screen: no bar")
    }
}
