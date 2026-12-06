import CoreGraphics
import Foundation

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
