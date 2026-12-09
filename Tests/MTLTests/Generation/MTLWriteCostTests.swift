//
//  MTLWriteCostTests.swift
//  MTL
//
//  Copyright (c) 2026 Rene Hexel. All rights reserved.
//

import ECore
import EMFBase
import Foundation
import Testing

@testable import MTL

/// Tests that writing a result costs work in proportion to the result, not to the output so far.
///
/// The tests that always run bound the amount of generated text that the execution context
/// reads while it writes (``MTLExecutionContext/outputScanLength``), which does not depend
/// on the speed of the machine, for templates whose multi-line results are written while no
/// emit block is pending, and for putting emit blocks in place when a file is complete.
/// While an emit block is pending in the output, the cost of writing a multi-line result
/// grows with the output written so far. Timing measurements run only when the
/// environment variable ``timingVariable`` is set.
@Suite("MTL Write Cost")
struct MTLWriteCostTests {

    /// The environment variable that enables the timing measurements.
    static let timingVariable = "MTL_WRITE_COST_TIMING"

    /// The number of elements of the loop in the tests that always run.
    static let elementCount = 400

    /// The element counts of the timing measurements, each double the one before.
    static let timingCounts = [1_000, 2_000, 4_000, 8_000]

    /// A loop whose body calls a template that returns a name and a line break.
    static let loopSource = """
        [module m('u')/]
        [template item(x : String)]
        [x/]
        [/template]
        [template main(xs : Sequence(String))]
        [for (x : String | xs)][item(x)/][/for]
        [/template]
        """

    /// A loop whose body writes the result of the template after an indented prefix.
    static let indentedLoopSource = """
        [module m('u')/]
        [template item(x : String)]
        [x/]
        [/template]
        [template main(xs : Sequence(String))]
        [for (x : String | xs)]
            - [item(x)/]
        [/for]
        [/template]
        """

    /// The same loop, inside a file that starts with an emit block.
    static let loopAfterEmitSource = """
        [module m('u')/]
        [template item(x : String)]
            [x/]
        [/template]
        [template main(xs : Sequence(String))]
        [file ('out.txt', false)]
        [collect ('names', 'first')/]
        [emit ('names')]
        // [item/]
        [/emit]
        {
            [for (x : String | xs)][item(x)/][/for]
        }
        [/file]
        [/template]
        """

    /// A file with an emit block for every element.
    static let emitsSource = """
        [module m('u')/]
        [template main(xs : Sequence(String))]
        [file ('out.txt', false)]
        [for (x : String | xs)]
        [collect (x, x)/]
        [x/]:
          [emit (x)]
          - [item/]
          [/emit]
        [/for]
        [/file]
        [/template]
        """

    @Test(
        "A loop of multi-line results reads no more than the size of its output",
        arguments: [
            (MTLWriteCostTests.loopSource, "name0\nname1\n"),
            (MTLWriteCostTests.indentedLoopSource, "    - name0\n    - name1\n"),
        ])
    @MainActor
    func loopOfResults(source: String, start: String) async throws {
        let run = try await Self.run(source, count: Self.elementCount)
        #expect(run.output.hasPrefix(start))
        #expect(run.scanned <= run.output.utf8.count)
    }

    @Test("Putting many emit blocks in place reads the output a bounded number of times")
    @MainActor
    func manyEmits() async throws {
        let run = try await Self.run(Self.emitsSource, count: Self.elementCount)
        #expect(run.output.hasPrefix("name0:\n  - name0\nname1:\n  - name1\n"))
        #expect(run.scanned <= 3 * run.output.utf8.count)
    }

    @Test(
        "Line feeds added by appending text are counted as in the joined text",
        arguments: [
            ("", ""), ("", "a\nb\n"), ("x\n", "\n"), ("x\r", "\ny\n"), ("x\r", "\r\n"),
            ("x\r", "y\n"), ("x\r\n", "\n"), ("\r", "\n\n"), ("x", "\u{301}\n"),
            ("\n", "\u{301}\n"), ("x\r", ""), ("", "\r\n\n\r\n"),
        ] as [(String, String)])
    func lineFeedsOfAppendedText(output: String, text: String) {
        let lineFeed: Character = "\n"
        let before = output.filter { $0 == lineFeed }.count
        let after = (output + text).filter { $0 == lineFeed }.count
        #expect(MTLExecutionContext.lineFeeds(in: text, appendedTo: output) == after - before)
        #expect(MTLExecutionContext.lineFeeds(in: Substring(text), appendedTo: output) == after - before)
    }

    @Test(
        "Timing of a loop of multi-line results",
        .enabled(if: ProcessInfo.processInfo.environment[MTLWriteCostTests.timingVariable] != nil))
    @MainActor
    func timing() async throws {
        for (name, source) in [
            ("loop", Self.loopSource), ("indented loop", Self.indentedLoopSource),
            ("loop after emit", Self.loopAfterEmitSource), ("emits", Self.emitsSource),
        ] {
            var points: [(count: Double, seconds: Double)] = []
            for count in Self.timingCounts {
                let clock = ContinuousClock()
                let start = clock.now
                let run = try await Self.run(source, count: count)
                let elapsed = clock.now - start
                let seconds =
                    Double(elapsed.components.seconds)
                    + Double(elapsed.components.attoseconds) / 1e18
                points.append((Double(count), seconds))
                print(
                    "\(name): \(count) elements, \(run.output.utf8.count) bytes, "
                        + "digest \(Self.digest(of: run.output)), "
                        + "\(run.scanned) scanned, \(seconds) s")
            }
            print("\(name): fitted exponent \(Self.exponent(of: points))")
        }
    }

    // MARK: - Helpers

    /// Runs the main template of a module over a sequence of names.
    ///
    /// - Parameters:
    ///   - source: The module source; its main template takes one sequence of strings.
    ///   - count: The number of names.
    /// - Returns: The generated file, or the main output if there is none, and the amount
    ///   of generated text that the context read while writing.
    @MainActor
    static func run(_ source: String, count: Int) async throws -> (output: String, scanned: Int) {
        let module = try await MTLTestSupport.parse(source)
        let strategy = MTLInMemoryStrategy()
        let context = MTLExecutionContext(
            module: module, generationStrategy: strategy, options: .standard)
        let template = try #require(module.templates["main"])
        let names = EcoreValueArray((0..<count).map { "name\($0)" as any EcoreValue })
        _ = try await context.runTemplate(template, owner: module, arguments: [names], capture: false)
        try await context.finalize()
        let files = await strategy.getGeneratedFiles()
        let output = files["out.txt"] ?? files[MTLTestSupport.standardOutput] ?? ""
        return (output, context.outputScanLength)
    }

    /// A digest of a text, so that outputs of different runs can be compared.
    ///
    /// - Parameter text: The text.
    /// - Returns: The 64-bit FNV-1a hash of the UTF-8 code units of the text, in hexadecimal.
    static func digest(of text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x0100_0000_01b3
        }
        return String(hash, radix: 16)
    }

    /// The exponent of a power law fitted to measurements by least squares on a log scale.
    ///
    /// - Parameter points: The sizes and the times measured for them.
    /// - Returns: The slope of the logarithm of the time over the logarithm of the size.
    static func exponent(of points: [(count: Double, seconds: Double)]) -> Double {
        let xs = points.map { log($0.count) }
        let ys = points.map { log($0.seconds) }
        let meanX = xs.reduce(0, +) / Double(xs.count)
        let meanY = ys.reduce(0, +) / Double(ys.count)
        let covariance = zip(xs, ys).map { ($0 - meanX) * ($1 - meanY) }.reduce(0, +)
        let variance = xs.map { ($0 - meanX) * ($0 - meanX) }.reduce(0, +)
        return covariance / variance
    }
}
