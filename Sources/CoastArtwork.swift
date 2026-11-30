import Foundation
import CoreGraphics

struct BrowserTint {
    let light: UInt32
    let dark: UInt32

    static let chrome = Self(light: 0xE4EDE8, dark: 0x142431)
    static let input = Self(light: 0xFBFCF6, dark: 0x223544)
    static let ink = Self(light: 0x163F42, dark: 0xF5F0DF)
    static let edge = Self(light: 0xA3B8AE, dark: 0x506775)
    static let selectedTab = Self(light: 0xF9FCF6, dark: 0x304A55)

    func color(isDark: Bool) -> CGColor { CoastArtwork.color(isDark ? dark : light) }
}

// The same static scene is drawn in points by AppKit and SwiftUI. Coordinates start at the top left.
enum CoastArtwork {
    private static let daySky = skyGradient(0xD4E5E0, 0xF4F0DF, 0xF8DEB8)
    private static let nightSky = skyGradient(0x101C30, 0x21394B, 0x406266)

    static func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }

    private static func skyGradient(_ top: UInt32, _ middle: UInt32, _ bottom: UInt32) -> CGGradient {
        CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                   colors: [color(top), color(middle), color(bottom)] as CFArray,
                   locations: [0, 0.58, 1])!
    }

    static func draw(in context: CGContext, size: CGSize, dark: Bool) {
        let w = size.width, h = size.height
        guard w > 0, h > 0 else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: CGRect(origin: .zero, size: size))
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: w * x, y: h * y) }
        context.drawLinearGradient(dark ? nightSky : daySky, start: point(0.15, 0), end: point(0.45, 1),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])

        let center = point(0.81, 0.69)
        let radius = min(h * 0.088, w * 0.080)
        let sun: UInt32 = dark ? 0xFFE3B6 : 0xF3B077
        for scale in [1.26, 1.14, 1.0] as [CGFloat] {
            let r = radius * scale
            context.setFillColor(color(sun, alpha: scale == 1 ? 1 : 0.10))
            context.fillEllipse(in: CGRect(x: center.x-r, y: center.y-r, width: 2*r, height: 2*r))
        }
        if dark {
            context.setFillColor(color(0xDFEBD7, alpha: 0.63))
            for (x, y, r) in [(0.09,0.18,0.9),(0.17,0.32,0.65),(0.32,0.12,0.85),(0.58,0.21,0.6),
                              (0.71,0.10,1.1),(0.76,0.15,0.65),(0.89,0.31,0.75),(0.95,0.12,0.7)] as [(CGFloat,CGFloat,CGFloat)] {
                context.fillEllipse(in: CGRect(x: w*x-r, y: h*y-r, width: 2*r, height: 2*r))
            }
        }

        func ridge(_ vertices: [CGPoint], _ tint: UInt32) {
            context.beginPath()
            context.addLines(between: vertices)
            context.addLine(to: point(1, 1))
            context.addLine(to: point(0, 1))
            context.closePath()
            context.setFillColor(color(tint))
            context.fillPath()
        }
        ridge([point(0,0.72),point(0.055,0.705),point(0.10,0.72),point(0.18,0.702),
               point(0.26,0.74),point(0.35,0.755),point(0.44,0.738),point(0.50,0.755),
               point(0.58,0.742),point(0.67,0.70),point(0.73,0.71),point(0.83,0.665),
               point(0.89,0.688),point(0.96,0.648),point(1,0.656)], dark ? 0x536F79 : 0xB1CBC0)
        ridge([point(0,0.753),point(0.07,0.74),point(0.15,0.778),point(0.23,0.777),
               point(0.34,0.797),point(0.48,0.798),point(0.58,0.779),point(0.69,0.767),
               point(0.77,0.735),point(0.85,0.744),point(0.91,0.718),point(1,0.70)], dark ? 0x365562 : 0x7FADA2)

        let shore = CGMutablePath()
        shore.move(to: point(0,0.808))
        shore.addCurve(to: point(0.47,0.842), control1: point(0.16,0.785), control2: point(0.29,0.859))
        shore.addCurve(to: point(1,0.767), control1: point(0.69,0.84), control2: point(0.86,0.75))
        context.addPath(shore)
        context.addLine(to: point(1, 1))
        context.addLine(to: point(0, 1))
        context.closePath()
        context.setFillColor(color(dark ? 0x193C49 : 0x427E75))
        context.fillPath()
        context.setLineWidth(1)
        for band in 0..<12 {
            let y = CGFloat(band) * 0.019
            context.beginPath()
            context.move(to: point(0,0.814 + y * 1.19))
            context.addCurve(to: point(0.47,0.848 + y * 0.87), control1: point(0.16,0.786 + y), control2: point(0.29,0.865 + y))
            context.addCurve(to: point(1,0.773 + y * 1.14), control1: point(0.69,0.845 + y), control2: point(0.86,0.757 + y))
            context.setStrokeColor(color(dark ? 0x95CDC0 : 0xD0E6C9, alpha: band == 0 ? 0.8 : 0.26))
            context.strokePath()
        }
    }
}

#if canImport(UIKit)
import SwiftUI

extension BrowserTint {
    static let accent = Self(light: 0x0F5E52, dark: 0x6ED1BF)

    var swiftUIColor: Color {
        Color(uiColor: UIColor { traits in UIColor(cgColor: color(isDark: traits.userInterfaceStyle == .dark)) })
    }
}
#endif
