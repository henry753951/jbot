import Foundation

/// Decodes the output of the end-to-end YOLO26 Core ML export (see
/// `inference/AGENTS.md`, "Core ML export for the phone"): rows of
/// `[x1, y1, x2, y2, confidence, class_id]` with corners in model-input pixels,
/// sorted by confidence, highest first. Boxes are already decoded and need no
/// NMS.
public enum YOLOOutput {
    public static let rowLength = 6

    /// The rows at or above `threshold`, as boxes in the upright image.
    /// `rows` holds `rowLength` floats per row.
    public static func objects(
        rows: some Collection<Float>,
        threshold: Float,
        letterbox: Letterbox,
        classNames: [Int: String],
    ) -> [DetectedObject] {
        var objects: [DetectedObject] = []
        var row = rows.startIndex
        while rows.distance(from: row, to: rows.endIndex) >= rowLength {
            let values = rows[row ..< rows.index(row, offsetBy: rowLength)].map(\.self)
            row = rows.index(row, offsetBy: rowLength)
            // Sorted by confidence: everything after the first low row is fill.
            guard values[4] >= threshold else { break }
            let box = letterbox.imageBox(x1: values[0], y1: values[1], x2: values[2], y2: values[3])
            guard box.width > 0, box.height > 0 else { continue }
            let classID = Int(values[5].rounded())
            objects.append(DetectedObject(
                box: box,
                classID: classID,
                label: classNames[classID] ?? String(classID),
                confidence: values[4],
            ))
        }
        return objects
    }

    /// Class names from the export's `names` metadata, a Python dict literal
    /// such as `{0: 'person', 1: 'bicycle'}`.
    public static func classNames(fromPythonDict literal: String) -> [Int: String] {
        let entry = /(\d+)\s*:\s*(?:'((?:[^'\\]|\\.)*)'|"((?:[^"\\]|\\.)*)")/
        var names: [Int: String] = [:]
        for match in literal.matches(of: entry) {
            guard let id = Int(match.output.1) else { continue }
            let name = match.output.2 ?? match.output.3 ?? ""
            names[id] = String(name).replacingOccurrences(of: "\\'", with: "'")
                .replacingOccurrences(of: "\\\"", with: "\"")
        }
        return names
    }
}
