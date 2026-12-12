import CoreGraphics
import JBotPerception
import Testing

struct DecodingTests {
    @Test func `a landscape image sits centred in the square input`() {
        let letterbox = Letterbox(contentWidth: 640, contentHeight: 480, side: 640)
        #expect(letterbox.content == CGRect(x: 0, y: 80, width: 640, height: 480))
        let whole = letterbox.imageBox(x1: 0, y1: 80, x2: 640, y2: 560)
        #expect(whole == CGRect(x: 0, y: 0, width: 1, height: 1))
        let quarter = letterbox.imageBox(x1: 160, y1: 200, x2: 320, y2: 320)
        #expect(quarter == CGRect(x: 0.25, y: 0.25, width: 0.25, height: 0.25))
    }

    @Test func `a portrait image sits centred, rounded like Ultralytics`() {
        let letterbox = Letterbox(contentWidth: 479, contentHeight: 640, side: 640)
        // (640 - 479) / 2 = 80.5; Ultralytics rounds 80.4 to 80.
        #expect(letterbox.content == CGRect(x: 80, y: 0, width: 479, height: 640))
    }

    @Test func `boxes reaching into the padding are clamped to the image`() {
        let letterbox = Letterbox(contentWidth: 640, contentHeight: 480, side: 640)
        let box = letterbox.imageBox(x1: -10, y1: 0, x2: 320, y2: 320)
        #expect(box == CGRect(x: 0, y: 0, width: 0.5, height: 0.5))
        #expect(letterbox.imageBox(x1: 0, y1: 0, x2: 640, y2: 60).height == 0)
    }

    @Test func `rows stop at the first one under the threshold`() {
        let letterbox = Letterbox(contentWidth: 640, contentHeight: 640, side: 640)
        let rows: [Float] = [
            0, 0, 320, 320, 0.9, 5,
            320, 320, 640, 640, 0.5, 0,
            0, 0, 640, 640, 0.3, 2,
            0, 0, 640, 640, 0.8, 2,
        ]
        let objects = YOLOOutput.objects(rows: rows, threshold: 0.4, letterbox: letterbox, classNames: [0: "person"])
        #expect(objects.map(\.label) == ["5", "person"])
        #expect(objects.map(\.classID) == [5, 0])
        #expect(objects[1].box == CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5))
        #expect(objects[0].confidence == 0.9)
    }

    @Test func `empty boxes are skipped`() {
        let letterbox = Letterbox(contentWidth: 640, contentHeight: 480, side: 640)
        let rows: [Float] = [0, 0, 640, 40, 0.9, 1, 0, 80, 640, 560, 0.8, 1]
        let objects = YOLOOutput.objects(rows: rows, threshold: 0.4, letterbox: letterbox, classNames: [:])
        #expect(objects.count == 1)
    }

    @Test func `class names come from the Python dict in the metadata`() {
        let names = YOLOOutput.classNames(fromPythonDict: #"{0: 'person', 1: "bicycle", 12: 'stop sign', 13: 'it\'s'}"#)
        #expect(names == [0: "person", 1: "bicycle", 12: "stop sign", 13: "it's"])
        #expect(YOLOOutput.classNames(fromPythonDict: "").isEmpty)
    }
}
