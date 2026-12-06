import CoreGraphics
import CoreImage
import Foundation

/// How a frame's shoulder points were found. Points found one way aren't compared with points found
/// another: a calibration whose shoulders were found differently is judged from the head alone.
public enum ShoulderSource: String, Codable {
    /// From the person's outline (`PersonOutline`), with the camera in front of you.
    case outline
    /// From body pose on the picture at half size (`HalfPicture`), with the camera to one side.
    case halfSizePose
}

/// Vision's body pose often finds nobody when the person fills much of the picture, as at a desk: from
/// the side it found a body in about half the frames, and in all of them with the picture at half size.
/// So from the side it looks at the picture shrunk to half size at the top of a grey canvas of the same
/// size.
public enum HalfPicture {
    public static let scale = 0.5

    /// `image` at half size, at the top of a grey canvas of the same size, centred across.
    public static func canvas(_ image: CIImage) -> CIImage {
        let e = image.extent, s = CGFloat(scale)
        let grey = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: e)
        return image.transformed(by: CGAffineTransform(translationX: e.minX + e.width * (1 - s) / 2, y: e.minY + e.height * (1 - s))
            .scaledBy(x: s, y: s).translatedBy(x: -e.minX, y: -e.minY))
            .composited(over: grey)
    }

    /// Where a point found on the canvas (Vision's 0...1 coordinates, y up) is in the picture.
    public static func picture(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - (1 - scale) / 2) / scale, y: (p.y - (1 - scale)) / scale)
    }
}

/// The person's outline, from Vision's person segmentation: `width` x `height` values from 0 (not the
/// person) to 255 (the person), row by row from the top.
public struct PersonOutline {
    public let width: Int
    public let height: Int
    public let values: [UInt8]

    public init(width: Int, height: Int, values: [UInt8]) {
        self.width = width
        self.height = height
        self.values = values
    }

    /// How far out from the face's centre the shoulders are measured, in face widths.
    public static let shoulderOffset = 1.0

    private func value(_ column: Int, _ row: Int) -> Double { Double(values[row * width + column]) }

    /// Shoulder points next to `face` (Vision's 0...1 picture coordinates, y up). On each side, the point
    /// where the outline's top edge crosses a line one face width out from the face's centre: nil if that
    /// line starts inside the outline at the face's height (hair, a raised hand) or never meets it.
    /// Left is the person's left, the picture's right, as in Vision's body pose.
    public func shoulders(face: CGRect) -> (left: CGPoint?, right: CGPoint?) {
        func edge(_ side: Double) -> CGPoint? {
            let x = Double(face.midX) + side * Self.shoulderOffset * Double(face.width)
            let column = Int(x * Double(width)), start = Int((1 - Double(face.midY)) * Double(height))
            guard (0..<width).contains(column), (0..<height - 1).contains(start), value(column, start) < 128 else { return nil }
            for row in (start + 1)..<height where value(column, row) >= 128 {
                // Where the value crosses the middle, between the centres of this row and the one above.
                let above = value(column, row - 1), here = value(column, row)
                let fromTop = Double(row) - 0.5 + (128 - above) / (here - above)
                return CGPoint(x: x, y: 1 - fromTop / Double(height))
            }
            return nil
        }
        return (edge(1), edge(-1))
    }
}
