import XCTest
@testable import TunerCore

final class TemperamentTests: XCTestCase {
    func expect(_ id: String, _ expected: [Double], accuracy: Double = 0.02) {
        let t = Temperament.builtIn(id: id)!
        for i in 0..<12 {
            XCTAssertEqual(t.offsets[i], expected[i], accuracy: accuracy, "\(t.name) \(Temperament.noteNames[i])")
        }
    }

    /// Published cents-from-equal values (C = 0).
    func testKnownTemperaments() {
        expect("werckmeister3", [0, -9.78, -7.82, -5.87, -9.78, -1.96, -11.73, -3.91, -7.82, -11.73, -3.91, -7.82])
        expect("kirnberger3", [0, -9.78, -6.84, -5.87, -13.69, -1.96, -9.78, -3.42, -7.82, -10.26, -3.91, -11.73])
        expect("kirnberger2", [0, -9.78, 3.91, -5.87, -13.69, -1.96, -9.78, 1.96, -7.82, -4.89, -3.91, -11.73])
        expect("vallotti", [0, -5.87, -3.91, -1.96, -7.82, 1.96, -7.82, -1.96, -3.91, -5.87, 0, -9.78])
        expect("meantone4", [0, -23.95, -6.84, 10.26, -13.69, 3.42, -20.53, -3.42, -27.37, -10.26, 6.84, -17.11])
        expect("pythagorean", [0, 13.69, 3.91, -5.87, 7.82, -1.96, 11.73, 1.96, 15.64, 5.87, -3.91, 9.78])
        expect("just", [0, 11.73, 3.91, 15.64, -13.69, -1.96, -9.78, 1.96, 13.69, -15.64, 17.6, -11.73])
        XCTAssertTrue(Temperament.equal.isEqual)
    }

    func testAppliedToCurveKeepsA4AndTransposes() {
        let w3 = Temperament.builtIn(id: "werckmeister3")!
        let base = TuningCurve.typical()
        var B = [Double](repeating: 0, count: 89)
        for k in PianoKeys.range { B[k] = Inharmonicity.typical(k) }
        let c = TuningCurve.compute(a4: 440, inharmonicity: B, style: .balanced, temperament: w3)
        XCTAssertEqual(c.targetF1(49), 440, accuracy: 1e-9)
        // C5 (key 52): Werckmeister C is +11.73 relative to its A.
        XCTAssertEqual(c.cents[52] - base.cents[52], 11.73, accuracy: 0.02)
        // In the key of G, every offset moves up a fifth: D takes C's place.
        let g = w3.offsets(root: 7)
        XCTAssertEqual(g[2] - g[9], w3.offsets[0] - w3.offsets[7], accuracy: 1e-9)
        XCTAssertEqual(g[9], 0)
    }
}
