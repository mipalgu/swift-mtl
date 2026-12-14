//
//  MTLGenerator.swift
//  MTL
//
//  Created by Rene Hexel on 27/12/2025.
//  Copyright (c) 2025 Rene Hexel. All rights reserved.
//

import AQL
import ECore
import EMFBase
import Foundation
import OrderedCollections

// MARK: - MTL Generator

/// Main execution engine for MTL model-to-text transformations.
///
/// The MTL generator orchestrates the execution of MTL templates, managing the
/// execution context, template invocation, query evaluation, and generation
/// statistics. It coordinates all aspects of text generation from model inputs.
///
/// ## Overview
///
/// The generator provides:
/// - **Template execution**: Invoke templates with parameter binding
/// - **Query evaluation**: Execute side-effect-free queries
/// - **Macro expansion**: Expand macro invocations (Advanced feature)
/// - **Statistics tracking**: Monitor execution performance and outcomes
/// - **Debugging support**: Optional detailed execution logging
/// - **Module support**: Handle module inheritance and imports (Advanced feature)
///
/// ## Basic Usage
///
/// ```swift
/// // Create module with templates
/// let module = MTLModule(
///     name: "MyGenerator",
///     metamodels: [:],
///     templates: [
///         "main": MTLTemplate(
///             name: "main",
///             parameters: [MTLVariable(name: "model", type: "Model")],
///             body: ...,
///             isMain: true
///         )
///     ]
/// )
///
/// // Create generator
/// let strategy = MTLInMemoryStrategy()
/// let generator = MTLGenerator(module: module, generationStrategy: strategy, options: .standard)
///
/// // Register models
/// var models: [String: Resource] = [:]
/// models["IN"] = inputModel
///
/// // Generate
/// try await generator.generate(
///     mainTemplate: "main",
///     arguments: [modelRoot],
///     models: models
/// )
///
/// // Check results
/// print(generator.statistics.summary())
/// ```
///
/// ## Template Execution
///
/// Templates are executed with parameter binding:
/// ```swift
/// // Template with parameters
/// let template = MTLTemplate(
///     name: "generateClass",
///     parameters: [
///         MTLVariable(name: "class", type: "Class"),
///         MTLVariable(name: "package", type: "String")
///     ],
///     body: ...
/// )
///
/// // Execute with arguments
/// try await generator.executeTemplate(
///     template,
///     arguments: [classElement, "com.example"]
/// )
/// ```
///
/// ## Statistics
///
/// The generator tracks detailed statistics:
/// - Execution time
/// - Success/failure status
/// - Templates executed
/// - Files generated
/// - Lines generated
/// - Protected areas preserved
/// - Last error (if any)
///
/// ```swift
/// print("Execution time: \(generator.statistics.executionTime)s")
/// print("Templates executed: \(generator.statistics.templatesExecuted)")
/// print("Files generated: \(generator.statistics.filesGenerated)")
/// ```
///
/// - Note: This class is `@MainActor` isolated to ensure thread-safe access
///   to execution state and model resources.
@MainActor
public final class MTLGenerator {

    // MARK: - Properties

    /// The MTL module being executed.
    public let module: MTLModule

    /// The execution context managing generation state.
    private var executionContext: MTLExecutionContext

    /// The packages used to resolve type names during generation.
    ///
    /// Assign AQL type bindings before generating text to distinguish classifiers
    /// with the same name in different packages. The bindings also apply to
    /// expressions and query helpers. The default is `nil` for simple-name matching.
    public var typeBindings: AQLTypeBindings? {
        get { executionContext.typeBindings }
        set { executionContext.typeBindings = newValue }
    }

    /// Statistics about the current/last generation run.
    public private(set) var statistics: MTLGenerationStatistics

    /// Whether debug mode is enabled.
    ///
    /// In debug mode, the generator logs detailed information about
    /// template execution, variable bindings, and decisions.
    private var debug: Bool = false

    /// How templates read structural features that have not been set.
    ///
    /// With [`UnsetFeatureReads.defaults`](https://mipalgu.github.io/swift-ecore/documentation/ecore/unsetfeaturereads/defaults/), the default, an unset attribute reads as its
    /// declared or data type default and an unset many-valued feature as an empty collection,
    /// as in the Eclipse Modeling Framework. With [`UnsetFeatureReads.undefined`](https://mipalgu.github.io/swift-ecore/documentation/ecore/unsetfeaturereads/undefined/) an unset
    /// feature reads as `nil`, which `[expression/]` prints as nothing. This is the
    /// ``MTLOptions/unsetFeatureReads`` of ``options``.
    public let unsetFeatureReads: UnsetFeatureReads

    /// The behaviours that the generator follows.
    ///
    /// See ``MTLOptions`` for the behaviours and their defaults. A generator created without
    /// options follows ``MTLOptions/legacy``.
    public let options: MTLOptions

    // MARK: - Initialisation

    /// Creates a new MTL generator for the specified module with the given options.
    ///
    /// - Parameters:
    ///   - module: The MTL module to execute.
    ///   - generationStrategy: The output strategy for generated text.
    ///   - options: The behaviours that the generator follows. Pass ``MTLOptions/standard``
    ///     for the documented behaviour or ``MTLOptions/legacy`` for that of version 0.6.
    ///   - serviceProviders: AQL service providers made available to the templates
    ///     (default: none). Later providers take precedence over earlier ones; the
    ///     templates, queries and macros of the module always take precedence over
    ///     services of the same name.
    ///   - globals: Global variables visible to every template, query and macro
    ///     (default: none). See ``setGlobalVariable(_:value:)`` for the precedence rules.
    public init(
        module: MTLModule,
        generationStrategy: any MTLGenerationStrategy,
        options: MTLOptions,
        serviceProviders: [any AQLServiceProvider] = [],
        globals: [String: (any EcoreValue)?] = [:]
    ) {
        self.module = module
        self.options = options
        self.unsetFeatureReads = options.unsetFeatureReads
        self.executionContext = MTLExecutionContext(
            module: module,
            generationStrategy: generationStrategy,
            options: options,
            serviceProviders: serviceProviders
        )
        self.statistics = MTLGenerationStatistics()
        for (name, value) in globals {
            executionContext.setGlobalVariable(name, value: value)
        }
    }

    /// Creates a new MTL generator for the specified module with the behaviour of version 0.6.
    ///
    /// The generator follows ``MTLOptions/legacy``, with the given way of reading unset features.
    ///
    /// - Parameters:
    ///   - module: The MTL module to execute
    ///   - generationStrategy: The output strategy for generated text
    ///   - serviceProviders: AQL service providers made available to the templates
    ///     (default: none). Later providers take precedence over earlier ones; the
    ///     templates, queries and macros of the module always take precedence over
    ///     services of the same name.
    ///   - globals: Global variables visible to every template, query and macro
    ///     (default: none). See ``setGlobalVariable(_:value:)`` for the precedence rules.
    ///   - unsetFeatureReads: How templates read structural features that have not been set
    ///     (default: [`UnsetFeatureReads.defaults`](https://mipalgu.github.io/swift-ecore/documentation/ecore/unsetfeaturereads/defaults/)). See ``unsetFeatureReads``.
    @available(
        *, deprecated,
        message: "Use init(module:generationStrategy:options:serviceProviders:globals:); pass options: .legacy to keep the behaviour of version 0.6"
    )
    public convenience init(
        module: MTLModule,
        generationStrategy: any MTLGenerationStrategy,
        serviceProviders: [any AQLServiceProvider] = [],
        globals: [String: (any EcoreValue)?] = [:],
        unsetFeatureReads: UnsetFeatureReads = .defaults
    ) {
        var options = MTLOptions.legacy
        options.unsetFeatureReads = unsetFeatureReads
        self.init(
            module: module, generationStrategy: generationStrategy, options: options,
            serviceProviders: serviceProviders, globals: globals)
    }

    // MARK: - Global Variables

    /// Sets a global variable that every template, query and macro can read.
    ///
    /// The variable is read as `[name/]` or inside any expression, like any other variable.
    /// Call this before ``generate(mainTemplate:arguments:models:)``; setting a name again
    /// replaces its value.
    ///
    /// ## Precedence
    ///
    /// A global variable shadows nothing: a template parameter or a `let` variable of the same
    /// name hides the global inside its own scope, and the global is visible again outside it.
    /// Templates, queries and macros of the module are invoked with parentheses and are
    /// therefore never hidden by, and never hide, a global variable of the same name.
    ///
    /// - Parameters:
    ///   - name: The variable name.
    ///   - value: The value, or `nil` for a null value.
    public func setGlobalVariable(_ name: String, value: (any EcoreValue)?) {
        executionContext.setGlobalVariable(name, value: value)
    }

    // MARK: - Services

    /// Registers a provider of AQL services for use in the templates.
    ///
    /// Call this before ``generate(mainTemplate:arguments:models:)``. The services can be
    /// called as `receiver.name(args)`, `receiver->name(args)` and `name(args)`. Templates,
    /// queries and macros of the module take precedence over services of the same name and
    /// arity, services take precedence over the AQL standard library, and later registrations
    /// over earlier ones.
    ///
    /// - Parameter provider: The provider whose services become available.
    public func register(_ provider: some AQLServiceProvider) {
        executionContext.register(provider)
    }

    // MARK: - Models

    /// Registers an input model under an alias.
    ///
    /// ``generate(mainTemplate:arguments:models:)`` registers the models it is given in the same
    /// way. Register models directly to run the queries of the module through
    /// ``MTLQueryHelpers/helpers(for:generator:)`` without generating any text: the queries can
    /// then follow references to the objects of the model and use whole-model services such as
    /// `allInstances()` and `eContainer()`.
    ///
    /// - Parameters:
    ///   - alias: The alias of the model, such as `IN`.
    ///   - resource: The resource that holds the model.
    public func registerModel(_ alias: String, resource: Resource) async {
        await executionContext.registerModel(alias, resource: resource)
    }

    // MARK: - Debug Control

    /// Enables or disables debug mode.
    ///
    /// When enabled, the generator and execution context will log detailed
    /// information about execution progress.
    ///
    /// - Parameter enabled: Whether to enable debug mode (default: true)
    public func enableDebugging(_ enabled: Bool = true) {
        debug = enabled
        executionContext.debug = enabled
    }

    // MARK: - Generation

    /// Executes the specified main template with the given arguments.
    ///
    /// This is the primary entry point for MTL generation. It:
    /// 1. Resets statistics
    /// 2. Registers input models
    /// 3. Finds the specified main template
    /// 4. Executes the template with arguments
    /// 5. Finalizes the context
    /// 6. Records statistics
    ///
    /// - Parameters:
    ///   - mainTemplate: The name of the main template to execute
    ///   - arguments: The arguments to pass to the template
    ///   - models: The input models keyed by alias (e.g., "IN", "LIB")
    ///
    /// - Throws: `MTLExecutionError` if generation fails
    ///
    /// ## Example
    ///
    /// ```swift
    /// var models: [String: Resource] = [:]
    /// models["IN"] = inputModel
    ///
    /// try await generator.generate(
    ///     mainTemplate: "main",
    ///     arguments: [modelRoot],
    ///     models: models
    /// )
    /// ```
    public func generate(
        mainTemplate: String,
        arguments: [(any EcoreValue)?],
        models: [String: Resource]
    ) async throws {
        try await generate(
            mainTemplate: mainTemplate, arguments: arguments, models: models, progress: nil)
    }

    /// Executes the specified main template and reports progress.
    ///
    /// This works like ``generate(mainTemplate:arguments:models:)``. In addition, the handler
    /// is called on the main actor each time a template starts or finishes and each time a file
    /// is opened or finished, and once more when the run ends.
    ///
    /// With ``MTLOptions/cachesContainers`` set in ``options``, the container of each model
    /// object is looked up only once while the run lasts for `eContainer()`, `ancestors()` and
    /// the sibling services, so the models must not change during the run except through
    /// services that declare [`AQLService.modifiesModels`](https://mipalgu.github.io/swift-aql/documentation/aql/aqlservice/modifiesmodels/).
    ///
    /// The run checks for cancellation at the start of every block and every loop iteration, and
    /// gives other work on the main actor the chance to proceed after every ten milliseconds
    /// of work, so a task that runs the generation keeps the user interface responsive and can
    /// be cancelled promptly. A cancelled run throws `CancellationError` and is recorded as
    /// unsuccessful in ``statistics``.
    ///
    /// - Parameters:
    ///   - mainTemplate: The name of the main template to execute
    ///   - arguments: The arguments to pass to the template
    ///   - models: The input models keyed by alias (e.g., "IN", "LIB")
    ///   - progress: The handler to tell about progress, or `nil` for none
    ///
    /// - Throws: `MTLExecutionError` if generation fails, or `CancellationError` if the task
    ///   running the generation is cancelled
    public func generate(
        mainTemplate: String,
        arguments: [(any EcoreValue)?],
        models: [String: Resource],
        progress: (@MainActor @Sendable (MTLProgress) -> Void)?
    ) async throws {
        let startTime = Date()
        executionContext.beginRun(reportingTo: progress)
        defer { executionContext.progressHandler = nil }
        statistics.reset()

        do {
            if debug {
                print("MTL Generation Started")
                print("  Module: \(module.name)")
                print("  Main template: \(mainTemplate)")
                print("  Arguments: \(arguments.count)")
                print("  Models: \(models.keys.joined(separator: ", "))")
            }

            // Register all models
            for (alias, resource) in models {
                await executionContext.registerModel(alias, resource: resource)
            }

            // Package bindings allow overload selection at the entry point as well as nested calls.
            let owner = module.inheritanceChain.first { !$0.templates(named: mainTemplate).isEmpty }
            let candidates = owner?.templates(named: mainTemplate) ?? []
            let selected: MTLTemplate?
            if typeBindings != nil, let owner {
                let matching = candidates.filter { $0.parameters.count == arguments.count }.map {
                    MTLCallable(element: .template($0), owner: owner, rank: 0)
                }
                guard let choice = try executionContext.bestCallable(among: matching, for: arguments),
                    case .template(let template) = choice.element else {
                    throw MTLExecutionError.typeError("No matching main template '\(mainTemplate)'")
                }
                selected = template
            } else {
                selected = candidates.first(where: { $0.parameters.count == arguments.count }) ?? candidates.first
            }
            guard let template = selected else {
                throw MTLExecutionError.templateNotFound(
                    "Main template '\(mainTemplate)' not found in module '\(module.name)'"
                )
            }

            // Verify it's marked as main (warning only)
            if !template.isMain && debug {
                print("Warning: Template '\(mainTemplate)' is not marked as main")
            }

            // Execute the template
            if options.cachesContainers {
                try await executionContext.withContainmentCaching {
                    try await executeTemplate(template, arguments: arguments, owner: owner)
                }
            } else {
                try await executeTemplate(template, arguments: arguments, owner: owner)
            }

            // Finalize
            try await executionContext.finalize()
            executionContext.reportProgress()

            // Record success
            statistics.successful = true
            statistics.executionTime = Date().timeIntervalSince(startTime)
            statistics.warnings = executionContext.warnings

            if debug {
                print("MTL Generation Completed Successfully")
                print(statistics.summary())
            }

        } catch {
            // Record failure
            statistics.successful = false
            statistics.executionTime = Date().timeIntervalSince(startTime)
            statistics.lastError = error
            statistics.warnings = executionContext.warnings

            if debug {
                print("MTL Generation Failed")
                print("  Error: \(error)")
                print(statistics.summary())
            }

            throw error
        }
    }

    // MARK: - Template Execution

    /// Executes a template with the specified arguments.
    ///
    /// This method handles:
    /// 1. Parameter binding
    /// 2. Guard condition evaluation
    /// 3. Template body execution
    /// 4. Post-condition evaluation
    /// 5. Statistics updates
    ///
    /// - Parameters:
    ///   - template: The template to execute
    ///   - arguments: The arguments matching the template parameters
    ///
    /// - Throws: `MTLExecutionError` if execution fails
    ///
    /// ## Guard Conditions
    ///
    /// If the template has a guard condition and it evaluates to `false`,
    /// the template body is not executed:
    /// ```swift
    /// let template = MTLTemplate(
    ///     name: "generatePublicClass",
    ///     parameters: [MTLVariable(name: "class", type: "Class")],
    ///     guard: MTLExpression(/* class.isPublic */),
    ///     body: ...
    /// )
    ///
    /// // If guard fails, body is skipped
    /// try await generator.executeTemplate(template, arguments: [privateClass])
    /// ```
    ///
    /// ## Post-conditions
    ///
    /// If the template has a post-condition and it evaluates to `false`
    /// after execution, an error is thrown:
    /// ```swift
    /// let template = MTLTemplate(
    ///     name: "generateFile",
    ///     parameters: [MTLVariable(name: "path", type: "String")],
    ///     post: MTLExpression(/* fileExists(path) */),
    ///     body: ...
    /// )
    ///
    /// // If post fails, throws error
    /// try await generator.executeTemplate(template, arguments: ["/output/file.txt"])
    /// ```
    public func executeTemplate(
        _ template: MTLTemplate,
        arguments: [(any EcoreValue)?]
    ) async throws {
        try await executeTemplate(template, arguments: arguments, owner: nil)
    }

    /// Executes a template declared in a specific module.
    ///
    /// Names used inside the template are resolved in the scope of the
    /// declaring module, which may be one of the modules the generator's
    /// module extends.
    ///
    /// - Parameters:
    ///   - template: The template to execute
    ///   - arguments: The arguments matching the template parameters
    ///   - owner: The module that declares the template, or `nil` for the generator's module
    ///
    /// - Throws: `MTLExecutionError` if execution fails
    func executeTemplate(
        _ template: MTLTemplate,
        arguments: [(any EcoreValue)?],
        owner: MTLModule?
    ) async throws {
        if debug {
            print("Executing template: \(template.name)")
            print("  Parameters: \(template.parameters.map { $0.name }.joined(separator: ", "))")
            print("  Arguments: \(arguments.count)")
        }

        try await executionContext.runTemplate(
            template,
            owner: owner ?? module,
            arguments: arguments,
            capture: false
        )

        // Update statistics
        statistics.templatesExecuted += 1

        if debug {
            print("  Template completed successfully")
        }
    }

    // MARK: - Query Execution

    /// Executes a query and returns its result.
    ///
    /// Queries are side-effect-free operations that compute values from
    /// model elements without generating text output.
    ///
    /// - Parameters:
    ///   - query: The query to execute
    ///   - arguments: The arguments matching the query parameters
    ///
    /// - Returns: The query result, or nil if the result is null
    ///
    /// - Throws: `MTLExecutionError` if execution fails
    ///
    /// ## Example
    ///
    /// ```swift
    /// let query = MTLQuery(
    ///     name: "isPublic",
    ///     parameters: [MTLVariable(name: "element", type: "Element")],
    ///     returnType: "Boolean",
    ///     body: MTLExpression(/* element.visibility = 'public' */)
    /// )
    ///
    /// let result = try await generator.executeQuery(query, arguments: [element])
    /// if let isPublic = result as? Bool, isPublic {
    ///     print("Element is public")
    /// }
    /// ```
    public func executeQuery(
        _ query: MTLQuery,
        arguments: [(any EcoreValue)?]
    ) async throws -> (any EcoreValue)? {
        if debug {
            print("Executing query: \(query.name)")
        }

        // Check parameter count
        guard arguments.count == query.parameters.count else {
            throw MTLExecutionError.invalidOperation(
                "Query '\(query.name)' expects \(query.parameters.count) arguments, got \(arguments.count)"
            )
        }

        // Push new scope for query execution
        executionContext.pushScope()
        defer { executionContext.popScope() }

        // Bind parameters
        for (parameter, argument) in zip(query.parameters, arguments) {
            try executionContext.checkType(of: argument, against: parameter.type)
            executionContext.setVariable(
                parameter.name,
                value: try MTLTypeMatcher.boundValue(
                    of: argument, to: parameter.type, collectionParameters: options.collectionParameters, bindings: typeBindings))
        }

        // Evaluate query body
        let result = try await executionContext.evaluateExpression(query.body)
        try executionContext.checkType(of: result, against: query.returnType)

        if debug {
            let resultDesc = result.map { String(describing: $0) } ?? "nil"
            print("  Query result: \(resultDesc)")
        }

        return result
    }

    // MARK: - Macro Expansion (Advanced)

    /// Expands a macro invocation with the specified arguments.
    ///
    /// Macros are language extension mechanisms that accept both regular
    /// parameters and captured body content.
    ///
    /// - Parameters:
    ///   - macro: The macro to expand
    ///   - arguments: The arguments matching the macro parameters
    ///   - bodyContent: The captured body content (if macro has body parameter)
    ///
    /// - Throws: `MTLExecutionError` if expansion fails
    ///
    /// ## Example
    ///
    /// ```swift
    /// let macro = MTLMacro(
    ///     name: "repeat",
    ///     parameters: [MTLVariable(name: "count", type: "Integer")],
    ///     bodyParameter: "content",
    ///     body: MTLBlock(statements: [
    ///         MTLForStatement(
    ///             binding: MTLBinding(...),
    ///             body: MTLBlock(statements: [
    ///                 // Execute captured content here
    ///             ])
    ///         )
    ///     ])
    /// )
    ///
    /// try await generator.expandMacro(
    ///     macro,
    ///     arguments: [3],
    ///     bodyContent: MTLBlock(statements: [
    ///         MTLTextStatement(value: "Repeated line")
    ///     ])
    /// )
    /// ```
    public func expandMacro(
        _ macro: MTLMacro,
        arguments: [(any EcoreValue)?],
        bodyContent: MTLBlock? = nil
    ) async throws {
        if debug {
            print("Expanding macro: \(macro.name)")
        }

        // Generate the body in the scope of the caller
        var bodyText: String?
        if let bodyContent = bodyContent {
            let context = executionContext
            bodyText = try await context.captureOutput {
                try await bodyContent.execute(in: context)
            }
        }

        try await executionContext.expandMacro(
            macro,
            owner: module,
            arguments: arguments,
            bodyText: bodyText,
            capture: false
        )

        if debug {
            print("  Macro expanded successfully")
        }
    }

    // MARK: - Statistics Access

    /// Returns a detailed summary of the current statistics.
    ///
    /// - Returns: A formatted string describing generation statistics
    public func statisticsSummary() -> String {
        return statistics.summary()
    }
}

// MARK: - MTL Generation Statistics

/// Statistics about MTL template execution.
///
/// The statistics structure tracks performance metrics and outcomes
/// for MTL generation runs.
public struct MTLGenerationStatistics: Sendable {

    // MARK: - Properties

    /// Total execution time in seconds.
    public var executionTime: TimeInterval = 0

    /// Whether the generation was successful.
    public var successful: Bool = false

    /// Number of templates executed.
    public var templatesExecuted: Int = 0

    /// Number of files generated.
    public var filesGenerated: Int = 0

    /// Number of lines generated.
    public var linesGenerated: Int = 0

    /// Number of protected areas preserved.
    public var protectedAreasPreserved: Int = 0

    /// The last error that occurred (if any).
    public var lastError: Error?

    /// The distinct warnings of the run, in the order in which they were first reported.
    ///
    /// Each warning is a `SourceDiagnostic` with the severity `warning`, a stable code from
    /// ``MTLDiagnosticCode``, or from `AQLDiagnosticCode` for a warning about an expression, and,
    /// where known, the range of the construct in its template.
    /// Warnings are recorded whether or not the run succeeds; a warning that repeats an
    /// earlier one, such as the same mismatch in every iteration of a loop, is recorded once.
    public var warnings: [SourceDiagnostic] = []

    // MARK: - Operations

    /// Resets all statistics to their initial state.
    public mutating func reset() {
        executionTime = 0
        successful = false
        templatesExecuted = 0
        filesGenerated = 0
        linesGenerated = 0
        protectedAreasPreserved = 0
        lastError = nil
        warnings = []
    }

    /// Returns a formatted summary of the statistics.
    ///
    /// - Returns: A multi-line string describing the statistics
    public func summary() -> String {
        var lines: [String] = []
        lines.append("MTL Generation Statistics:")
        lines.append("  Status: \(successful ? "Success" : "Failed")")
        lines.append("  Execution time: \(String(format: "%.3f", executionTime))s")
        lines.append("  Templates executed: \(templatesExecuted)")
        lines.append("  Files generated: \(filesGenerated)")
        lines.append("  Lines generated: \(linesGenerated)")
        lines.append("  Protected areas preserved: \(protectedAreasPreserved)")
        lines.append("  Warnings: \(warnings.count)")

        if let error = lastError {
            lines.append("  Last error: \(error)")
        }

        return lines.joined(separator: "\n")
    }
}
