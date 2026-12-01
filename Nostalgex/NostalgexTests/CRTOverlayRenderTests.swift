import XCTest
import SwiftUI
@testable import Nostalgex

/// Retro mode's overlay (`CRTOverlayView`) is scanlines, a vignette and flicker. These render its first
/// frame once and read the pixels: the scanlines are a dark line every third row at the scanline
/// opacity, the vignette darkens the corners and edges and leaves the middle alone. They guard the
/// effects that stay. They would not catch the white tracking line coming back: it used to start hidden
/// and appear 6 to 15 seconds after the overlay did, so a render of the first frame never showed it.
@MainActor
final class CRTOverlayRenderTests: XCTestCase {

    private let width = 600
    private let height = 338

    /// Red channel, 0...1, of every pixel, row by row, of the overlay drawn over white.
    private func render() throws -> [[Double]] {
        let view = CRTOverlayView()
            .frame(width: CGFloat(width), height: CGFloat(height))
            .background(Color.white)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.uiImage, "the overlay did not render")
        let cg = try XCTUnwrap(image.cgImage)
        XCTAssertEqual(cg.width, width)
        XCTAssertEqual(cg.height, height)
        var raw = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(
            data: &raw, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        return (0..<height).map { y in (0..<width).map { x in Double(raw[(y * width + x) * 4]) / 255 } }
    }

    func testScanlinesStillDrawEveryThirdRow() throws {
        let pixels = try render()
        // A column well inside the picture, where the vignette adds nothing.
        let x = width / 2
        let column = (60..<(height - 60)).map { pixels[$0][x] }
        let darkest = try XCTUnwrap(column.min())
        let lightest = try XCTUnwrap(column.max())
        XCTAssertGreaterThan(lightest - darkest, 0.08, "scanlines darken some rows and leave the rows between them")
        // The dip is about the scanline opacity: black at RetroLook.scanlineOpacity over white, a 1.5 pt
        // line on a pixel grid, so a pixel row it covers three quarters of goes 0.75 of the way there.
        XCTAssertGreaterThan(darkest, 1 - RetroLook.scanlineOpacity - 0.04)
        XCTAssertLessThan(darkest, 1 - RetroLook.scanlineOpacity * 0.5)
        // Every third row is dark: the same pattern repeats with a period of three rows.
        let dark = column.enumerated().filter { $0.element < 0.95 }.map(\.offset)
        XCTAssertGreaterThan(dark.count, column.count / 4, "a dark row about every third row")
        for pair in zip(dark, dark.dropFirst()) {
            XCTAssertLessThanOrEqual(pair.1 - pair.0, 3, "no gap longer than the scanline spacing between dark rows")
        }
    }

    func testTheVignetteStillDarkensTheCornersAndLeavesTheMiddle() throws {
        let pixels = try render()
        let middle = pixels[height / 2][width / 2]
        let corner = pixels[2][2]
        XCTAssertGreaterThan(middle, 0.78, "the middle of the picture is only scanlined")
        XCTAssertLessThan(corner, 0.3, "the corner is dark")
        let edgeMid = pixels[height / 2][2]
        XCTAssertLessThan(edgeMid, middle - 0.2, "the side edge is darker than the middle")
        let topMid = pixels[2][width / 2]
        XCTAssertLessThan(topMid, middle - 0.2, "the top edge is darker than the middle")
    }

    /// Over black, the first frame adds no light inside the edge: no band, no bright line (the edge itself is
    /// checked by `testOverBlackNothingIsLitAtTheScreenEdge`). A guard on what the overlay draws at rest, not on a line that appears later.
    func testTheFirstFrameAddsNoLightInsideTheEdge() throws {
        let view = CRTOverlayView()
            .frame(width: CGFloat(width), height: CGFloat(height))
            .background(Color.black)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        let cg = try XCTUnwrap(renderer.uiImage?.cgImage)
        var raw = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(
            data: &raw, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        // No light at all inside the edge.
        var brightest: UInt8 = 0
        for y in 8..<(height - 8) {
            for x in 8..<(width - 8) { brightest = max(brightest, raw[(y * width + x) * 4]) }
        }
        XCTAssertEqual(brightest, 0, "over black the overlay adds no light inside the edge")
    }

    /// #341: over black, nothing the overlay draws is lighter than black anywhere, the screen's outermost pixels
    /// included, at 1080p and at 4K. A white 2 pt "edge glow" stroke at 4% drew a faint light line round the screen
    /// edge, which an OLED shows in a dark scene and can burn in.
    func testOverBlackNothingIsLitAtTheScreenEdge() throws {
        for scale in [1.0, 2.0] {
            let w = 1920, h = 1080
            let view = CRTOverlayView()
                .frame(width: CGFloat(w), height: CGFloat(h))
                .background(Color.black)
            let renderer = ImageRenderer(content: view)
            renderer.scale = scale
            let cg = try XCTUnwrap(renderer.uiImage?.cgImage)
            let pw = cg.width, ph = cg.height
            var raw = [UInt8](repeating: 0, count: pw * ph * 4)
            let context = try XCTUnwrap(CGContext(
                data: &raw, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: pw * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(cg, in: CGRect(x: 0, y: 0, width: pw, height: ph))
            var brightest: UInt8 = 0
            var at = (0, 0)
            for y in 0..<ph {
                for x in 0..<pw {
                    let i = (y * pw + x) * 4
                    let v = max(raw[i], raw[i + 1], raw[i + 2])
                    if v > brightest { brightest = v; at = (x, y) }
                }
            }
            // The gradients are dithered, so a stray pixel can read 1 or 2 out of 255; that is noise, not a line.
            // The stroke lit every outer pixel to 11.
            XCTAssertLessThanOrEqual(brightest, 2, "\(pw)x\(ph): the overlay lit pixel \(at) to \(brightest)/255 over black")
            func mean(_ points: [(Int, Int)]) -> Double {
                Double(points.reduce(0) { sum, p in
                    let i = (p.1 * pw + p.0) * 4
                    return sum + Int(max(raw[i], raw[i + 1], raw[i + 2]))
                }) / Double(points.count)
            }
            let top = (0..<pw).map { ($0, 0) }, bottom = (0..<pw).map { ($0, ph - 1) }
            let left = (0..<ph).map { (0, $0) }, right = (0..<ph).map { (pw - 1, $0) }
            for (name, edge) in [("top", top), ("bottom", bottom), ("left", left), ("right", right)] {
                XCTAssertLessThan(mean(edge), 0.5, "\(pw)x\(ph): the \(name) edge averages \(mean(edge))/255 over black")
            }
        }
    }
}
