import CoreGraphics

/// Labels for a display picker. Displays that share a name are told apart by where they sit.
public enum DisplayNames {
    public static func labels(for displays: [(name: String, frame: CGRect)]) -> [String] {
        displays.map { display in
            let twins = displays.filter { $0.name == display.name }
            guard twins.count > 1 else { return display.name }
            let byX = Set(twins.map(\.frame.midX)).sorted()
            let byY = Set(twins.map(\.frame.midY)).sorted()
            if byX.count == twins.count {
                return "\(display.name) (\(position(byX.firstIndex(of: display.frame.midX)!, of: byX.count, first: "left", last: "right")))"
            }
            if byY.count == twins.count {
                // AppKit's y grows upwards, so the smallest y is the lowest display.
                return "\(display.name) (\(position(byY.firstIndex(of: display.frame.midY)!, of: byY.count, first: "bottom", last: "top")))"
            }
            let index = displays.firstIndex { $0.name == display.name && $0.frame == display.frame }! + 1
            return "\(display.name) (\(index))"
        }
    }

    private static func position(_ index: Int, of count: Int, first: String, last: String) -> String {
        if index == 0 { return first }
        if index == count - 1 { return last }
        return count == 3 ? "middle" : "\(index + 1) from \(first)"
    }
}
