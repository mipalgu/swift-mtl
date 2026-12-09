//
//  MTLExpressionResultIndentationTests.swift
//  MTL
//
//  Copyright (c) 2026 Rene Hexel. All rights reserved.
//

import ECore
import EMFBase
import Testing

@testable import MTL

/// Tests that pin the text an expression result adds to the output.
///
/// A result that spans several lines gives every non-empty line after its first the
/// leading spaces and tabs of the line that the result starts on. These tests fix the
/// exact output for the shapes of results and current lines that this rule meets.
@Suite("MTL Expression Result Indentation")
struct MTLExpressionResultIndentationTests {

    // MARK: - Writing a Result Directly

    /// A result written after some text, and the complete output it leads to.
    struct Case: Sendable, CustomTestStringConvertible {
        /// What the case shows.
        let name: String

        /// The text in the output before the result is written.
        let before: String

        /// The text of the expression result.
        let result: String

        /// The complete output after the result is written.
        let expected: String

        /// The name of the case in the test report.
        var testDescription: String { name }
    }

    /// The cases of a result written straight into the output.
    static let cases: [Case] = [
        Case(name: "a result without a line break", before: "{\n    x = ", result: "abc",
             expected: "{\n    x = abc"),
        Case(name: "a current line without indentation", before: "head\nx = ", result: "a\nb",
             expected: "head\nx = a\nb"),
        Case(name: "an indentation of spaces", before: "{\n    ", result: "a\nb\nc",
             expected: "{\n    a\n    b\n    c"),
        Case(name: "an indentation of tabs", before: "{\n\t\t", result: "a\nb",
             expected: "{\n\t\ta\n\t\tb"),
        Case(name: "an indentation of spaces and tabs", before: "{\n \t  \t", result: "a\nb",
             expected: "{\n \t  \ta\n \t  \tb"),
        Case(name: "the first line of the output", before: "  ", result: "a\nb",
             expected: "  a\n  b"),
        Case(name: "an empty output", before: "", result: "a\nb", expected: "a\nb"),
        Case(name: "an output that ends in a line break", before: "  x\n", result: "a\nb",
             expected: "  x\na\nb"),
        Case(name: "text after the indentation", before: "{\n    int x = ", result: "a\nb",
             expected: "{\n    int x = a\n    b"),
        Case(name: "empty lines inside the result", before: "  ", result: "a\n\nb\n\n\nc",
             expected: "  a\n\n  b\n\n\n  c"),
        Case(name: "white space lines inside the result", before: "  ", result: "a\n \nb",
             expected: "  a\n   \n  b"),
        Case(name: "a result that ends in a line break", before: "  ", result: "a\nb\n",
             expected: "  a\n  b\n"),
        Case(name: "a result that starts with a line break", before: "  x", result: "\na",
             expected: "  x\n  a"),
        Case(name: "a result of line breaks only", before: "  x", result: "\n\n",
             expected: "  x\n\n"),
        Case(name: "carriage return and line feed pairs in the result", before: "  ",
             result: "a\r\nb", expected: "  a\r\nb"),
        Case(name: "pairs and single line feeds in the result", before: "  ",
             result: "a\r\nb\nc", expected: "  a\r\nb\n  c"),
        Case(name: "a pair before the current line", before: "x\r\n  ", result: "a\nb",
             expected: "x\r\n  a\nb"),
        Case(name: "a pair after the indentation", before: "x\n  y\r\n", result: "a\nb",
             expected: "x\n  y\r\na\n  b"),
        Case(name: "a lone carriage return before the current line", before: "x\r  ",
             result: "a\nb", expected: "x\r  a\nb"),
        Case(name: "a no-break space is not indentation", before: "{\n\u{A0}  ", result: "a\nb",
             expected: "{\n\u{A0}  a\nb"),
        Case(name: "a space with a combining mark is not indentation", before: "{\n \u{301} ",
             result: "a\nb", expected: "{\n \u{301} a\nb"),
        Case(name: "a long output before the current line",
             before: String(repeating: "line\n", count: 1_000) + "\t ", result: "a\nb",
             expected: String(repeating: "line\n", count: 1_000) + "\t a\n\t b"),
    ]

    @Test("A result is written with the indentation of its line", arguments: cases)
    @MainActor
    func directResult(_ testCase: Case) async {
        let context = Self.context()
        await context.write(testCase.before, indent: false)
        await context.writeExpressionResult(testCase.result)
        #expect(await context.getGeneratedText() == testCase.expected)
    }

    @Test("The text of a collection result is indented as a whole")
    @MainActor
    func collectionResult() async {
        let context = Self.context()
        await context.write("{\n  ", indent: false)
        await context.writeExpressionResult(EcoreValueArray(["a\n", "b\n", "c"]))
        #expect(await context.getGeneratedText() == "{\n  a\n  b\n  c")
    }

    @Test("Results written one after another each use the line they start on")
    @MainActor
    func consecutiveResults() async {
        let context = Self.context()
        await context.write("  ", indent: false)
        await context.writeExpressionResult("a\nb")
        await context.writeExpressionResult("\n\tc\nd")
        await context.write("\n", indent: false)
        await context.writeExpressionResult("e\nf")
        #expect(await context.getGeneratedText() == "  a\n  b\n  \tc\n  d\ne\nf")
    }

    @Test("A result inside a captured output uses the captured line")
    @MainActor
    func capturedResult() async throws {
        let context = Self.context()
        await context.write("    outer ", indent: false)
        let captured = try await context.captureOutput {
            await context.write(" \t", indent: false)
            await context.writeExpressionResult("a\nb")
        }
        #expect(captured == " \ta\n \tb")
        #expect(await context.getGeneratedText() == "    outer ")
    }

    // MARK: - Results in Templates

    @Test("A result inside a file block uses the line of the file")
    @MainActor
    func fileBlock() async throws {
        let files = try await MTLTestSupport.run("""
            [module m('u')/]
            [template block()]
            first
            second
            [/template]
            [template main()]
            outside {
            [file ('out.txt', false)]
            class A {
                [block()/]
            }
            [/file]
            }
            [/template]
            """)
        #expect(files["out.txt"] == "class A {\n    first\n    second\n}\n")
        #expect(files[MTLTestSupport.standardOutput] == "outside {\n}\n")
    }

    @Test("Results of nested template calls add up their indentation")
    @MainActor
    func nestedTemplateCalls() async throws {
        let output = try await MTLTestSupport.output("""
            [module m('u')/]
            [template inner()]
            one
            two
            [/template]
            [template outer()]
            begin
            \t[inner()/]
            end
            [/template]
            [template main()]
            {
                [outer()/]
            }
            [/template]
            """)
        #expect(output == "{\n    begin\n    \tone\n    \ttwo\n    end\n}\n")
    }

    @Test("A result inside a protected area uses the line in the area")
    @MainActor
    func protectedArea() async throws {
        let files = try await MTLTestSupport.run("""
            [module m('u')/]
            [template block()]
            first
            second
            [/template]
            [template main()]
            [file ('out.txt', false)]
            {
                [protected ('body')]
                  [block()/]
                [/protected]
            }
            [/file]
            [/template]
            """)
        #expect(
            files["out.txt"]
                == "{\nSTART PROTECTED REGION body\n      first\n      second\nEND PROTECTED REGION body\n}\n")
    }

    @Test("Results inside a loop with a separator use the line each element starts on")
    @MainActor
    func loopWithSeparator() async throws {
        let output = try await MTLTestSupport.output("""
            [module m('u')/]
            [template item(x : String)]
            [x/] {
            }
            [/template]
            [template main(xs : Sequence(String))]
            class C {
                [for (x : String | xs) separator('\\n')][item(x)/][/for]
            }
            [/template]
            """, arguments: [EcoreValueArray(["a", "b", "c"])])
        #expect(output == "class C {\n    a {\n    }\n\nb {\n}\n\nc {\n}\n\n}\n")
    }

    @Test("A result after an emit block on an earlier line uses its own line")
    @MainActor
    func emitOnEarlierLine() async throws {
        let output = try await MTLTestSupport.output("""
            [module m('u')/]
            [template block()]
            first
            second
            [/template]
            [template main()]
            [collect ('names', Sequence{'x', 'y'})/]
            [emit ('names')]
            import [item/];
            [/emit]
            {
                [block()/]
            }
            [/template]
            """)
        #expect(output == "import x;\nimport y;\n{\n    first\n    second\n}\n")
    }

    @Test("A result after an emit block on the same line uses the emitted line")
    @MainActor
    func emitOnSameLine() async throws {
        let output = try await MTLTestSupport.output("""
            [module m('u')/]
            [template block()]
            first
            second
            [/template]
            [template main()]
            [collect ('names', Sequence{'x', 'y'})/]
            {
              [emit ('names') separator('\\n')]  [item/][/emit] [block()/]
            }
            [/template]
            """)
        #expect(output == "{\n    x\n    y first\n    second\n}\n")
    }

    @Test("An emitted carriage return joins the line feed after its emit block")
    @MainActor
    func emitEndingInCarriageReturn() async throws {
        let output = try await MTLTestSupport.output("""
            [module m('u')/]
            [template block()]
            first
            second
            [/template]
            [template main()]
            [collect ('names', 'x\\r')/]
            [emit ('names')][item/][/emit]
              [block()/]
            [/template]
            """)
        #expect(output == "x\r\n  first\nsecond\n")
    }

    @Test("Results inside an emit block use the line in the block")
    @MainActor
    func resultInsideEmit() async throws {
        let output = try await MTLTestSupport.output("""
            [module m('u')/]
            [template block(x : String)]
            [x/] {
            }
            [/template]
            [template main()]
            [collect ('names', Sequence{'x', 'y'})/]
            {
                [emit ('names')]
                  [block(item)/]
                [/emit]
            }
            [/template]
            """)
        #expect(output == "{\n      x {\n      }\n      y {\n      }\n}\n")
    }

    // MARK: - The Line a Writer Ends In

    @Test(
        "A writer reports the text after its last line feed",
        arguments: [
            ("", ""), ("abc", "abc"), ("\nabc", "abc"), ("x\nab", "ab"), ("x\n", ""),
            ("x\r\nab", "x\r\nab"), ("a\nx\r\nb", "x\r\nb"), ("a\n\n", ""), ("a\r", "a\r"),
        ] as [(String, String)])
    func writerCurrentLine(content: String, line: String) async {
        let writer = MTLWriter()
        await writer.write(content, indent: false)
        #expect(await writer.currentLine() == line)
    }

    // MARK: - Helpers

    /// Creates an execution context for an empty module.
    ///
    /// - Returns: A context that writes to the main output.
    @MainActor
    static func context() -> MTLExecutionContext {
        let module = MTLModule(
            name: "m", metamodels: [:], extends: nil, imports: [], templates: [:], queries: [:],
            macros: [:], encoding: "UTF-8")
        return MTLExecutionContext(
            module: module, generationStrategy: MTLInMemoryStrategy(), options: .standard)
    }
}
