//
//  MTLStatement.swift
//  MTL
//
//  Created by Rene Hexel on 27/12/2025.
//  Copyright (c) 2025 Rene Hexel. All rights reserved.
//
import ECore
import EMFBase
import Foundation

// MARK: - MTL Statement Protocol

/// Protocol for all MTL statements that can be executed within templates.
///
/// MTL statements form the building blocks of template bodies, defining both
/// text generation operations and control flow constructs. Statements execute
/// within an MTL execution context, which provides access to variables, models,
/// indentation state, and text writers.
///
/// ## Overview
///
/// MTL supports several categories of statements:
/// - **Text generation**: Output literal text or expression results
/// - **Control flow**: Loops, conditionals, and variable bindings
/// - **File operations**: Create and manage output files
/// - **Advanced features**: Protected areas, macros, and traceability
///
/// ## Concurrency
///
/// Statement execution is coordinated through the `@MainActor` to ensure
/// thread-safe access to shared execution context and writer state.
public protocol MTLStatement: Sendable, Equatable, Hashable {

    /// Where the statement was written, if it was parsed from source text.
    ///
    /// The origin never takes part in equality or hashing.
    var origin: SourceOrigin { get }

    /// Indicates whether this statement spans multiple lines.
    ///
    /// Multi-line statements typically include control flow constructs
    /// (for, if, let) that introduce indentation and newlines. Single-line
    /// statements (text, expression) generate inline content.
    var multiLines: Bool { get }

    /// Executes the statement within the specified execution context.
    ///
    /// Statement execution may involve:
    /// - Writing text to the current writer
    /// - Evaluating expressions
    /// - Managing indentation levels
    /// - Creating or closing files
    /// - Manipulating variable scopes
    ///
    /// - Parameter context: The execution context providing access to variables,
    ///   models, writers, and other execution state
    /// - Throws: `MTLExecutionError` if execution fails due to undefined variables,
    ///   type errors, file I/O issues, or other runtime problems
    @MainActor
    func execute(in context: MTLExecutionContext) async throws
}

extension MTLStatement {
    /// An origin without a range, for statements that were not parsed from source text.
    public var origin: SourceOrigin { SourceOrigin() }
}

// MARK: - Text and Expression Statements

/// A statement that outputs literal text to the current writer.
///
/// Text statements form the foundation of MTL template output, representing
/// the literal text portions of templates that are copied directly to the
/// generated output.
///
/// ## Example Usage
///
/// ```swift
/// let text = MTLTextStatement(value: "public class ")
/// ```
public struct MTLTextStatement: MTLStatement {
    /// Where the construct was written, if it was parsed from source text.
    public let origin: SourceOrigin

    /// The literal text to output.
    public let value: String

    /// Whether this statement spans multiple lines.
    public let multiLines: Bool

    /// Whether a newline should be added after this text.
    public let newLineNeeded: Bool

    /// Whether the text starts with the line break that ends the line of a block's closing tag.
    ///
    /// The enclosing ``MTLBlock`` does not duplicate such a line break: it is dropped when the
    /// block that closes on that line wrote text ending in a line break. A block written on one
    /// line, such as `[if (c)][call()/][/if]`, then adds no blank line after a call whose output
    /// already ends a line, just as an expression tag on a line of its own adds none. The line
    /// break is also dropped when the block starts its line and writes nothing, so that such a
    /// line produces no output, as for an expression tag with no result.
    public let followsClosingTagLine: Bool

    /// Creates a new text statement.
    ///
    /// - Parameters:
    ///   - value: The literal text to output
    ///   - multiLines: Whether this text spans multiple lines (default: false)
    ///   - newLineNeeded: Whether to add a newline after the text (default: false)
    ///   - origin: Where the construct was written, if known (default: none).
    public init(
        value: String, multiLines: Bool = false, newLineNeeded: Bool = false,
        origin: SourceOrigin = .init()
    ) {
        self.init(
            value: value, multiLines: multiLines, newLineNeeded: newLineNeeded,
            followsClosingTagLine: false, origin: origin)
    }

    /// Creates a new text statement that may follow the line of a block's closing tag.
    ///
    /// - Parameters:
    ///   - value: The literal text to output
    ///   - multiLines: Whether this text spans multiple lines (default: false)
    ///   - newLineNeeded: Whether to add a newline after the text (default: false)
    ///   - followsClosingTagLine: Whether the text starts with the line break that ends the
    ///     line of a block's closing tag
    ///   - origin: Where the construct was written, if known (default: none).
    public init(
        value: String, multiLines: Bool = false, newLineNeeded: Bool = false,
        followsClosingTagLine: Bool,
        origin: SourceOrigin = .init()
    ) {
        self.origin = origin
        self.value = value
        self.multiLines = multiLines
        self.newLineNeeded = newLineNeeded
        self.followsClosingTagLine = followsClosingTagLine
    }

    @MainActor
    public func execute(in context: MTLExecutionContext) async throws {
        if context.takeLineBreakAbsorption(), let first = value.first, first.isNewline {
            await context.write(String(value.dropFirst()))
        } else {
            await context.write(value)
        }
        if newLineNeeded {
            await context.writeLine()
        }
    }
}

/// A statement that evaluates an expression and outputs the result.
///
/// Expression statements allow dynamic content to be inserted into templates
/// by evaluating AQL expressions and converting their results to strings.
///
/// ## Example Usage
///
/// ```swift
/// let nameExpr = MTLExpression(AQLNavigationExpression(
///     source: AQLVariableExpression(name: "model"),
///     property: "name"
/// ))
/// let exprStmt = MTLExpressionStatement(expression: nameExpr)
/// ```
public struct MTLExpressionStatement: MTLStatement {
    /// Where the construct was written, if it was parsed from source text.
    public let origin: SourceOrigin

    /// The expression to evaluate and output.
    public let expression: MTLExpression

    /// Whether this statement spans multiple lines.
    public let multiLines: Bool

    /// Whether a newline should be added after the expression result.
    public let newLineNeeded: Bool

    /// Whether the tag is directly followed by a line break in the template text.
    ///
    /// When it is, that line break is not duplicated if the result already ends a line, and it is
    /// dropped if the result is empty and the tag starts a line, so that an invocation on a line
    /// of its own neither adds blank lines nor forces authors to omit trailing line breaks.
    public let followedByLineBreak: Bool

    /// Creates a new expression statement.
    ///
    /// - Parameters:
    ///   - expression: The expression to evaluate
    ///   - multiLines: Whether this expression spans multiple lines (default: false)
    ///   - newLineNeeded: Whether to add a newline after the result (default: false)
    ///   - followedByLineBreak: Whether a line break in the template text follows the tag
    ///   - origin: Where the construct was written, if known (default: none).
    ///     directly (default: false)
    public init(
        expression: MTLExpression, multiLines: Bool = false, newLineNeeded: Bool = false,
        followedByLineBreak: Bool = false,
        origin: SourceOrigin = .init()
    ) {
        self.origin = origin
        self.expression = expression
        self.multiLines = multiLines
        self.newLineNeeded = newLineNeeded
        self.followedByLineBreak = followedByLineBreak
    }

    @MainActor
    public func execute(in context: MTLExecutionContext) async throws {
        let result = try await expression.evaluate(in: context)
        var producedText = ""
        if let result = result {
            producedText = context.renderedText(of: result)
            await context.writeExpressionResult(result)
        }
        if followedByLineBreak {
            let endsLine = producedText.last?.isNewline == true
            var absorbs = endsLine
            if producedText.isEmpty, !(await context.isMidLine) { absorbs = true }
            context.absorbNextLineBreak(absorbs)
        }
        if newLineNeeded {
            await context.writeLine()
        }
    }
}

/// A statement that outputs a newline with optional indentation.
///
/// Newline statements allow explicit control over line breaks and indentation
/// in generated text.
public struct MTLNewLineStatement: MTLStatement {
    /// Where the construct was written, if it was parsed from source text.
    public let origin: SourceOrigin

    /// Whether to apply indentation after the newline.
    public let indentationNeeded: Bool

    /// Whether this statement spans multiple lines.
    public let multiLines: Bool

    /// Whether an additional newline is needed.
    public let newLineNeeded: Bool

    /// Creates a new newline statement.
    ///
    /// - Parameters:
    ///   - indentationNeeded: Whether to indent after the newline (default: true)
    ///   - multiLines: Whether this statement is multi-line (default: false)
    ///   - newLineNeeded: Whether an additional newline is needed (default: false)
    ///   - origin: Where the construct was written, if known (default: none).
    public init(
        indentationNeeded: Bool = true, multiLines: Bool = false, newLineNeeded: Bool = false,
        origin: SourceOrigin = .init()
    ) {
        self.origin = origin
        self.indentationNeeded = indentationNeeded
        self.multiLines = multiLines
        self.newLineNeeded = newLineNeeded
    }

    @MainActor
    public func execute(in context: MTLExecutionContext) async throws {
        await context.writeLine(indent: indentationNeeded)
        if newLineNeeded {
            await context.writeLine()
        }
    }
}

/// A statement representing a comment that produces no output.
///
/// Comments in MTL templates are preserved in the AST for documentation
/// and debugging purposes but do not generate any text in the output.
public struct MTLComment: MTLStatement {
    /// Where the construct was written, if it was parsed from source text.
    public let origin: SourceOrigin

    /// The comment text.
    public let value: String

    /// Whether this comment spans multiple lines.
    public let multiLines: Bool

    /// Creates a new comment statement.
    ///
    /// - Parameters:
    ///   - value: The comment text
    ///   - multiLines: Whether this comment spans multiple lines (default: true)
    ///   - origin: Where the construct was written, if known (default: none).
    public init(value: String, multiLines: Bool = true, origin: SourceOrigin = .init()) {
        self.origin = origin
        self.value = value
        self.multiLines = multiLines
    }

    @MainActor
    public func execute(in context: MTLExecutionContext) async throws {
        // Comments produce no output
    }
}

// MARK: - For Statement

/// File operations mode enumeration.
public enum MTLOpenMode: String, Sendable, Codable, Equatable, Hashable {
    /// Overwrite the file if it exists, create if it doesn't.
    case overwrite
    /// Append to the file if it exists, create if it doesn't.
    case append
    /// Create the file only if it doesn't exist; an existing file is left untouched without error.
    case create
}

/// A for loop statement for iterating over collections.
///
/// For statements provide iteration capabilities in MTL templates, allowing
/// generation of repeated content with optional separators.
///
/// ## Example Usage
///
/// ```swift
/// let itemVar = MTLVariable(name: "item", type: "Element")
/// let collectionExpr = MTLExpression(AQLVariableExpression(name: "items"))
/// let binding = MTLBinding(variable: itemVar, initExpression: collectionExpr)
/// let separator = MTLExpression(AQLLiteralExpression(value: ", "))
///
/// let forStmt = MTLForStatement(
///     binding: binding,
///     separator: separator,
///     body: MTLBlock(statements: [
///         MTLExpressionStatement(expression: MTLExpression(AQLVariableExpression(name: "item")))
///     ])
/// )
/// ```
public struct MTLForStatement: MTLStatement {
    /// Where the construct was written, if it was parsed from source text.
    public let origin: SourceOrigin

    /// The variable binding for the loop.
    public let binding: MTLBinding

    /// Optional expression to evaluate and output between iterations.
    public let separator: MTLExpression?

    /// Optional expression whose text is output before the first iteration.
    ///
    /// The text is only output if the collection has at least one element.
    public let before: MTLExpression?

    /// Optional expression whose text is output after the last iteration.
    ///
    /// The text is only output if the collection has at least one element.
    public let after: MTLExpression?

    /// The block of statements to execute for each iteration.
    public let body: MTLBlock

    /// Whether this statement spans multiple lines.
    public let multiLines: Bool

    /// Creates a new for statement.
    ///
    /// - Parameters:
    ///   - binding: The loop variable binding
    ///   - separator: Optional separator expression (default: nil)
    ///   - before: Optional text output before the first iteration (default: nil)
    ///   - after: Optional text output after the last iteration (default: nil)
    ///   - body: The loop body
    ///   - multiLines: Whether this is multi-line (default: true)
    ///   - origin: Where the construct was written, if known (default: none).
    public init(
        binding: MTLBinding, separator: MTLExpression? = nil,
        before: MTLExpression? = nil, after: MTLExpression? = nil,
        body: MTLBlock, multiLines: Bool = true,
        origin: SourceOrigin = .init()
    ) {
        self.origin = origin
        self.binding = binding
        self.separator = separator
        self.before = before
        self.after = after
        self.body = body
        self.multiLines = multiLines
    }

    @MainActor
    public func execute(in context: MTLExecutionContext) async throws {
        // Evaluate collection expression
        let collection = try await binding.initExpression.evaluate(in: context)

        // Handle different collection types
        let items: [any EcoreValue]
        if let valueArray = collection as? EcoreValueArray {
            // Unwrap EcoreValueArray to get the underlying values
            items = valueArray.values
        } else if let array = collection as? [any EcoreValue] {
            items = array
        } else if let singleItem = collection {
            items = [singleItem]
        } else {
            items = []
        }

        if items.isEmpty { try context.checkType(of: nil, against: binding.variable.type) }
        if !items.isEmpty, let before = before,
           let beforeValue = try await before.evaluate(in: context) {
            await context.write("\(beforeValue)")
        }

        // Execute body for each item
        for (index, item) in items.enumerated() {
            try await context.checkpoint()

            try context.checkType(of: item, against: binding.variable.type)

            // Push scope and bind loop variable and the one-based counter
            context.pushScope()
            context.setVariable(MTLSyntax.iterationCounterVariable, value: index + 1)
            context.setVariable(binding.variable.name, value: item)

            // Execute body
            do {
                try await body.execute(in: context)
            } catch {
                context.popScope()
                throw error
            }

            // Pop scope
            context.popScope()

            // Write separator (if not last item)
            if index < items.count - 1, let sep = separator {
                let sepValue = try await sep.evaluate(in: context)
                if let sepValue = sepValue {
                    await context.write("\(sepValue)")
                }
            }
        }

        if !items.isEmpty, let after = after,
           let afterValue = try await after.evaluate(in: context) {
            await context.write("\(afterValue)")
        }
    }
}

// MARK: - If Statement

/// A conditional statement for branching logic.
///
/// If statements provide conditional execution in MTL templates, supporting
/// if/elseif/else chains for complex branching logic.
public struct MTLIfStatement: MTLStatement {
    /// Where the construct was written, if it was parsed from source text.
    public let origin: SourceOrigin

    /// The condition expression.
    public let condition: MTLExpression

    /// The block to execute if the condition is true.
    public let thenBlock: MTLBlock

    /// Optional elseif conditions and blocks.
    public let elseIfBlocks: [(MTLExpression, MTLBlock)]

    /// Optional else block.
    public let elseBlock: MTLBlock?

    /// Whether this statement spans multiple lines.
    public let multiLines: Bool

    /// Creates a new if statement.
    ///
    /// - Parameters:
    ///   - condition: The condition expression
    ///   - thenBlock: The then block
    ///   - elseIfBlocks: Optional elseif conditions and blocks (default: empty)
    ///   - elseBlock: Optional else block (default: nil)
    ///   - multiLines: Whether this is multi-line (default: true)
    ///   - origin: Where the construct was written, if known (default: none).
    public init(
        condition: MTLExpression,
        thenBlock: MTLBlock,
        elseIfBlocks: [(MTLExpression, MTLBlock)] = [],
        elseBlock: MTLBlock? = nil,
        multiLines: Bool = true,
        origin: SourceOrigin = .init()
    ) {
        self.origin = origin
        self.condition = condition
        self.thenBlock = thenBlock
        self.elseIfBlocks = elseIfBlocks
        self.elseBlock = elseBlock
        self.multiLines = multiLines
    }

    @MainActor
    public func execute(in context: MTLExecutionContext) async throws {
        // Evaluate main condition
        let condResult = try await condition.evaluate(in: context)
        if let boolResult = condResult as? Bool, boolResult {
            try await thenBlock.execute(in: context)
            return
        }

        // Try elseif conditions
        for (elseIfCond, elseIfBlock) in elseIfBlocks {
            let elseIfResult = try await elseIfCond.evaluate(in: context)
            if let boolResult = elseIfResult as? Bool, boolResult {
                try await elseIfBlock.execute(in: context)
                return
            }
        }

        // Execute else block if present
        if let elseBlock = elseBlock {
            try await elseBlock.execute(in: context)
        }
    }

    // MARK: - Equatable

    public static func == (lhs: MTLIfStatement, rhs: MTLIfStatement) -> Bool {
        guard lhs.condition == rhs.condition else { return false }
        guard lhs.thenBlock == rhs.thenBlock else { return false }
        guard lhs.elseBlock == rhs.elseBlock else { return false }
        guard lhs.multiLines == rhs.multiLines else { return false }
        guard lhs.elseIfBlocks.count == rhs.elseIfBlocks.count else { return false }

        for (lhsElseIf, rhsElseIf) in zip(lhs.elseIfBlocks, rhs.elseIfBlocks) {
            if lhsElseIf.0 != rhsElseIf.0 || lhsElseIf.1 != rhsElseIf.1 {
                return false
            }
        }

        return true
    }

    // MARK: - Hashable

    public func hash(into hasher: inout Hasher) {
        hasher.combine(condition)
        hasher.combine(thenBlock)
        hasher.combine(elseBlock)
        hasher.combine(multiLines)
        for elseIf in elseIfBlocks {
            hasher.combine(elseIf.0)
            hasher.combine(elseIf.1)
        }
    }
}

// MARK: - Let Statement

/// A let statement for variable binding in a nested scope.
///
/// Let statements create temporary variables within a nested scope, allowing
/// computed values to be reused within template sections.
public struct MTLLetStatement: MTLStatement {
    /// Where the construct was written, if it was parsed from source text.
    public let origin: SourceOrigin

    /// The variable bindings.
    public let variables: [MTLBinding]

    /// The block to execute with the bound variables.
    public let body: MTLBlock

    /// Whether this statement spans multiple lines.
    public let multiLines: Bool

    /// Creates a new let statement.
    ///
    /// - Parameters:
    ///   - variables: The variable bindings
    ///   - body: The block to execute
    ///   - multiLines: Whether this is multi-line (default: true)
    ///   - origin: Where the construct was written, if known (default: none).
    public init(variables: [MTLBinding], body: MTLBlock, multiLines: Bool = true, origin: SourceOrigin = .init()) {
        self.origin = origin
        self.variables = variables
        self.body = body
        self.multiLines = multiLines
    }

    /// Binds the variables in a new scope and executes the body.
    ///
    /// The variables are bound in order, so that later initialisers can refer
    /// to earlier variables. If the ``MTLOptions/checksLetTypes`` of the
    /// context's ``MTLExecutionContext/options`` is set, a variable that
    /// declares a type only accepts a value that conforms to it, as a template
    /// parameter does; `null` conforms to every type. A variable of a
    /// collection type holds its value as a template parameter does. Otherwise
    /// every value is bound as it is.
    ///
    /// What happens to a value that does not conform depends on the
    /// ``MTLOptions/letTypeMismatches`` of the context's options: with
    /// ``MTLLetTypeMismatches/error`` it is a type error, and with
    /// ``MTLLetTypeMismatches/skip`` the remaining bindings and the body are
    /// skipped and a warning is recorded in ``MTLExecutionContext/warnings``.
    ///
    /// - Parameter context: The execution context.
    /// - Throws: ``MTLExecutionError/typeError(_:)`` if declared types are
    ///   checked, a value does not conform to the declared type of its variable
    ///   and mismatches are errors, or any error from evaluating the
    ///   initialisers or executing the body.
    @MainActor
    public func execute(in context: MTLExecutionContext) async throws {
        // Push scope
        context.pushScope()
        defer { context.popScope() }

        // Evaluate, check, and bind variables
        for binding in variables {
            let value = try await binding.initExpression.evaluate(in: context)
            let variable = binding.variable
            let options = context.options
            guard options.checksLetTypes else {
                context.setVariable(variable.name, value: value)
                continue
            }
            let collectionParameters = options.collectionParameters
            if try MTLTypeMatcher.distance(
                of: value, to: variable.type, collectionParameters: collectionParameters, bindings: context.typeBindings
            ) == nil, let value {
                let mismatch = "Variable '\(variable.name)' of type \(variable.type) cannot hold a value of type "
                    + MTLTypeMatcher.typeName(of: value)
                switch options.letTypeMismatches {
                case .error:
                    throw MTLExecutionError.typeError(mismatch)
                case .skip:
                    context.warn(.letTypeMismatch, mismatch + ", so the let block is skipped", at: origin)
                    return
                }
            }
            context.setVariable(
                variable.name,
                value: try MTLTypeMatcher.boundValue(
                    of: value, to: variable.type, collectionParameters: collectionParameters, bindings: context.typeBindings))
        }

        // Execute body
        try await body.execute(in: context)
    }
}

// MARK: - File Statement

/// A file statement for directing output to a file.
///
/// File statements create and manage output files, allowing templates to
/// generate multiple files from a single execution.
public struct MTLFileStatement: MTLStatement {
    /// Where the construct was written, if it was parsed from source text.
    public let origin: SourceOrigin

    /// Expression that computes the file path.
    public let url: MTLExpression

    /// The file open mode.
    ///
    /// Used when ``modeExpression`` is `nil`.
    public let mode: MTLOpenMode

    /// An expression that selects the mode at generation time.
    ///
    /// Set when the mode in the `file` header is not a literal. It must
    /// evaluate to a Boolean (`false` overwrites, `true` appends) or to one of
    /// the strings `'overwrite'`, `'append'`, or `'create'`.
    public let modeExpression: MTLExpression?

    /// Optional charset expression.
    public let charset: MTLExpression?

    /// The per-file options.
    public let options: MTLFileOptions

    /// The block to execute (output goes to the file).
    public let body: MTLBlock

    /// Whether this statement spans multiple lines.
    public let multiLines: Bool

    /// Creates a new file statement.
    ///
    /// - Parameters:
    ///   - url: The file path expression
    ///   - mode: The file open mode (default: .overwrite)
    ///   - modeExpression: An expression that overrides `mode` at generation time (default: nil)
    ///   - charset: Optional charset expression (default: nil)
    ///   - options: The per-file options (default: none)
    ///   - body: The file content block
    ///   - multiLines: Whether this is multi-line (default: true)
    ///   - origin: Where the construct was written, if known (default: none).
    public init(
        url: MTLExpression,
        mode: MTLOpenMode = .overwrite,
        modeExpression: MTLExpression? = nil,
        charset: MTLExpression? = nil,
        options: MTLFileOptions = MTLFileOptions(),
        body: MTLBlock,
        multiLines: Bool = true,
        origin: SourceOrigin = .init()
    ) {
        self.origin = origin
        self.url = url
        self.mode = mode
        self.modeExpression = modeExpression
        self.charset = charset
        self.options = options
        self.body = body
        self.multiLines = multiLines
    }

    /// Writes the file block's body to its file.
    ///
    /// In `create` mode an existing file is left untouched: the body is not
    /// evaluated at all, so it produces no output and has no side effects such
    /// as `[collect]`, and no error is raised.
    ///
    /// - Parameter context: The execution context.
    /// - Throws: An error if the URL, mode or charset is invalid, the charset
    ///   cannot represent the generated text, or the file cannot be written.
    @MainActor
    public func execute(in context: MTLExecutionContext) async throws {
        // Evaluate URL
        let urlResult = try await url.evaluate(in: context)
        guard let urlString = urlResult as? String else {
            throw MTLExecutionError.typeError("File URL must evaluate to a string")
        }

        // Evaluate the mode if it is computed
        var effectiveMode = mode
        if let modeExpression = modeExpression {
            let modeResult = try await modeExpression.evaluate(in: context)
            guard let computed = MTLOpenMode(value: modeResult) else {
                throw MTLExecutionError.typeError(
                    "File mode must be a Boolean or one of 'overwrite', 'append', 'create'")
            }
            effectiveMode = computed
        }

        // An existing file is never replaced in create mode
        if effectiveMode == .create, await context.fileExists(urlString) { return }

        // Evaluate charset if present
        let charsetString: String
        if let charset = charset {
            let charsetResult = try await charset.evaluate(in: context)
            charsetString = (charsetResult as? String) ?? context.defaultCharset
        } else {
            charsetString = context.defaultCharset
        }

        // Open file
        try await context.openFile(
            url: urlString, mode: effectiveMode, charset: charsetString, options: options)

        // Execute body
        try await body.execute(in: context)

        // Close file
        try await context.closeFile()
    }
}

// MARK: - Advanced Statements (Placeholders)

/// A protected area statement for preserving user code across generations.
public struct MTLProtectedArea: MTLStatement {
    /// Where the construct was written, if it was parsed from source text.
    public let origin: SourceOrigin

    /// Expression that computes the protected area ID.
    public let id: MTLExpression

    /// Optional start tag prefix expression.
    public let startTagPrefix: MTLExpression?

    /// Optional end tag prefix expression.
    public let endTagPrefix: MTLExpression?

    /// The block to execute (contains default content).
    public let body: MTLBlock

    /// Whether this statement spans multiple lines.
    public let multiLines: Bool

    public init(
        id: MTLExpression,
        startTagPrefix: MTLExpression? = nil,
        endTagPrefix: MTLExpression? = nil,
        body: MTLBlock,
        multiLines: Bool = true,
        origin: SourceOrigin = .init()
    ) {
        self.origin = origin
        self.id = id
        self.startTagPrefix = startTagPrefix
        self.endTagPrefix = endTagPrefix
        self.body = body
        self.multiLines = multiLines
    }

    @MainActor
    public func execute(in context: MTLExecutionContext) async throws {
        // Evaluate protected area ID
        let idResult = try await id.evaluate(in: context)
        guard let idString = idResult as? String else {
            throw MTLExecutionError.typeError("Protected area ID must evaluate to a string")
        }

        // Evaluate tag prefixes if present
        let startPrefix: String
        if let startTagPrefixExpr = startTagPrefix {
            let startPrefixResult = try await startTagPrefixExpr.evaluate(in: context)
            startPrefix = (startPrefixResult as? String) ?? ""
        } else {
            startPrefix = ""
        }

        let endPrefix: String
        if let endTagPrefixExpr = endTagPrefix {
            let endPrefixResult = try await endTagPrefixExpr.evaluate(in: context)
            endPrefix = (endPrefixResult as? String) ?? ""
        } else {
            endPrefix = ""
        }

        // Generate protection markers
        let startMarker = "\(startPrefix)START PROTECTED REGION \(idString)"
        let endMarker = "\(endPrefix)END PROTECTED REGION \(idString)"

        // Write start marker
        await context.writeLine(startMarker)

        // Check for preserved content
        if let preservedContent = await context.getProtectedAreaContent(idString) {
            // Write preserved content, keeping the end marker on a line of its own
            await context.write(context.markVerbatim(preservedContent), indent: false)
            if !preservedContent.isEmpty {
                await context.writeLine()
            }
        } else {
            // Execute body for default content
            try await body.execute(in: context)
        }

        // Write end marker
        await context.writeLine(endMarker)
    }
}

/// A trace statement for recording traceability links.
public struct MTLTrace: MTLStatement {
    /// Where the construct was written, if it was parsed from source text.
    public let origin: SourceOrigin

    /// Expression that identifies the source element.
    public let sourceExpression: MTLExpression

    /// The block to execute.
    public let body: MTLBlock

    /// Whether this statement spans multiple lines.
    public let multiLines: Bool

    public init(
        sourceExpression: MTLExpression, body: MTLBlock, multiLines: Bool = true,
        origin: SourceOrigin = .init()
    ) {
        self.origin = origin
        self.sourceExpression = sourceExpression
        self.body = body
        self.multiLines = multiLines
    }

    @MainActor
    public func execute(in context: MTLExecutionContext) async throws {
        // Evaluate source expression to get model element
        let sourceResult = try await sourceExpression.evaluate(in: context)

        // Record trace link if source is an EObject
        if let sourceObject = sourceResult as? any EObject {
            // TODO: Track current file/position for accurate target location
            // For now, record with a placeholder target
            context.addTraceLink(source: sourceObject, target: "generated-output")
        }

        // Execute body
        try await body.execute(in: context)
    }
}

/// A macro invocation statement.
public struct MTLMacroInvocation: MTLStatement {
    /// Where the construct was written, if it was parsed from source text.
    public let origin: SourceOrigin

    /// The name of the macro to invoke.
    public let macroName: String

    /// The argument expressions.
    public let arguments: [MTLExpression]

    /// Optional body content to pass to the macro.
    public let bodyContent: MTLBlock?

    /// Whether this statement spans multiple lines.
    public let multiLines: Bool

    public init(
        macroName: String,
        arguments: [MTLExpression] = [],
        bodyContent: MTLBlock? = nil,
        multiLines: Bool = true,
        origin: SourceOrigin = .init()
    ) {
        self.origin = origin
        self.macroName = macroName
        self.arguments = arguments
        self.bodyContent = bodyContent
        self.multiLines = multiLines
    }

    @MainActor
    public func execute(in context: MTLExecutionContext) async throws {
        // Evaluate the arguments in the scope of the invocation
        var argumentValues: [(any EcoreValue)?] = []
        for argumentExpr in arguments {
            argumentValues.append(try await argumentExpr.evaluate(in: context))
        }
        argumentValues = await context.resolvedArguments(argumentValues)

        // Look up the macro in this module, the modules it extends, and its imports
        guard let (macro, owner) = try context.macro(named: macroName, for: argumentValues) else {
            throw MTLExecutionError.macroNotFound(
                "Macro '\(macroName)' not found in module '\(context.module.name)'")
        }

        // Generate the body text, also in the scope of the invocation
        var bodyText: String?
        if let body = bodyContent {
            bodyText = try await context.captureOutput { try await body.execute(in: context) }
        }

        try await context.expandMacro(
            macro,
            owner: owner,
            arguments: argumentValues,
            bodyText: bodyText,
            capture: false
        )
    }
}
