import AQL
import ECore
import EMFBase
import Testing

@testable import MTL

/// Exercises MTL declarations and AQL expressions against the same classifier identities.
///
/// Two packages declare Node. A third has a child of the first Node only.
@Suite("Checked MTL package names")
@MainActor
struct MTLTypeBindingTests {
    /// The base of the derived class.
    let node = EClass(name: "Node")
    /// A class with the same name but an unrelated identity.
    let other = EClass(name: "Node")
    /// The subclass declared in a third package.
    let leaf: EClass
    /// The aliases in scope for the module.
    let bindings: AQLTypeBindings

    /// Constructs the three independent packages and their cross-package inheritance.
    init() {
        leaf = EClass(name: "Leaf", eSuperTypes: [node])
        bindings = AQLTypeBindings(aliases: [
            "base": EPackage(name: "first", eClassifiers: [node]),
            "other": EPackage(name: "second", eClassifiers: [other]),
            "derived": EPackage(name: "third", eClassifiers: [leaf]),
        ])
    }

    /// Runs a main template and returns its standard output.
    ///
    /// - Parameters:
    ///   - source: The declarations after the module header.
    ///   - argument: The only argument of the main template.
    ///   - checked: Whether the generator should check classifier identities.
    /// - Returns: The generated text.
    /// - Throws: A parsing, type or execution error.
    private func output(_ source: String, _ argument: (any EcoreValue)?, checked: Bool = true) async throws -> String {
        let module = try await MTLTestSupport.parse("[module example('urn:example')/]\n" + source)
        let strategy = MTLInMemoryStrategy()
        let generator = MTLGenerator(module: module, generationStrategy: strategy, options: .standard)
        if checked { generator.typeBindings = bindings }
        try await generator.generate(mainTemplate: "main", arguments: [argument], models: [:])
        return await strategy.getGeneratedFiles()[MTLTestSupport.standardOutput] ?? ""
    }

    /// The main template and its nested calls share one type environment.
    @Test("Qualified names distinguish main templates, queries, macros, collections and AQL type tests")
    func dispatch() async throws {
        let source = """
            [template main(n : other::Node)]other[/template]
            [template main(n : base::Node)][show(n)/],[kind(n)/],[wrap(n)/],[items(Sequence{n})/],[n.oclIsKindOf(other::Node)/][/template]
            [template show(n : other::Node)]wrong[/template]
            [template show(n : base::Node)]base[/template]
            [query kind(n : other::Node) : String = 'wrong'/]
            [query kind(n : base::Node) : String = 'node'/]
            [macro wrap(n : base::Node)]wrapped[/macro]
            [template items(xs : Sequence(other::Node))]wrong[/template]
            [template items(xs : Sequence(base::Node))]items[/template]
            """
        #expect(try await output(source, DynamicEObject(eClass: leaf)) == "base,node,wrapped,items,false")
        #expect(try await output(source, DynamicEObject(eClass: other)) == "other")
        #expect(try await output(source, DynamicEObject(eClass: leaf), checked: false) == "other")
    }

    /// The nearest type must win independently of declaration order.
    @Test("A subtype is more specific than its cross-package parent")
    func specificity() async throws {
        let source = """
            [template main(n : base::Node)]base[/template]
            [template main(n : derived::Leaf)]leaf[/template]
            """
        #expect(try await output(source, DynamicEObject(eClass: leaf)) == "leaf")
    }

    /// A missing or ambiguous name must fail even if no collection element would be inspected.
    @Test("Invalid parameter names are diagnosed", arguments: ["Node", "missing::Node", "base::Missing", "Sequence(missing::Node)"])
    func unknown(_ name: String) async {
        await #expect(throws: (any Error).self) {
            try await output("[template main(n : \(name))]wrong[/template]", nil)
        }
    }

    /// Null and empty collections cannot conceal a misspelt declaration.
    @Test("Checked let declarations validate names and values")
    func checkedLet() async throws {
        let body = "[template main(n : OclAny)][let x : base::Node = n]valid[/let][/template]"
        #expect(try await output(body, DynamicEObject(eClass: leaf)) == "valid")
        await #expect(throws: MTLExecutionError.self) { try await output(body, DynamicEObject(eClass: other)) }
        await #expect(throws: (any Error).self) {
            try await output("[template main(n : OclAny)][let x : wrong::Node = null]wrong[/let][/template]", nil)
        }
        await #expect(throws: (any Error).self) {
            try await output("[template main(n : Sequence(Sequence(wrong::Node)))]wrong[/template]", EcoreValueArray([]))
        }
    }

    /// A helper exposed to another host follows the generator's overload rules.
    @Test("Query helpers select by package and reject incompatible arguments")
    func helpers() async throws {
        let module = try await MTLTestSupport.parse("""
            [module example('urn:example')/]
            [query kind(n : other::Node) : String = 'other'/]
            [query kind(n : base::Node) : String = 'base'/]
            """)
        let generator = MTLGenerator(module: module, generationStrategy: MTLInMemoryStrategy(), options: .standard)
        generator.typeBindings = bindings
        let helpers = MTLQueryHelpers.helpers(for: module, generator: generator)
        let value = DynamicEObject(eClass: leaf)
        let result = try await MTLQueryHelpers.call("kind", arguments: [value], among: helpers)
        #expect(result as? String == "base")
        let wrong = try #require(helpers.first { $0.parameterTypes == ["other::Node"] })
        await #expect(throws: MTLExecutionError.self) { try await wrong.call([value]) }
    }

    /// A statement-style invocation must not fall back to the first macro on a type mismatch.
    @Test("An incompatible macro body fails before expansion")
    func macroBody() async {
        let source = """
            [macro wrap(n : other::Node, body : Body)][body/][/macro]
            [template main(n : OclAny)][wrap(n)]wrong[/wrap][/template]
            """
        await #expect(throws: MTLExecutionError.self) { try await output(source, DynamicEObject(eClass: leaf)) }
    }

    /// The result of a query and the values of a typed iterator use the same package as its declaration.
    @Test("A query result and typed iterator cannot cross unrelated packages")
    func resultAndIterator() async throws {
        let query = """
            [query identity(n : base::Node) : other::Node = n/]
            [template main(n : base::Node)][identity(n)/][/template]
            """
        let loop = "[template main(n : OclAny)][for (i : other::Node | Sequence{n})]wrong[/for][/template]"
        let argument = DynamicEObject(eClass: leaf)
        await #expect(throws: MTLExecutionError.self) { try await output(query, argument) }
        await #expect(throws: MTLExecutionError.self) { try await output(loop, argument) }
        #expect(try await output(loop, DynamicEObject(eClass: other)) == "wrong")
    }

    /// A qualified classifier whose spelling matches a primitive remains a model type.
    @Test("A model can declare a class named String")
    func primitiveCollision() throws {
        let string = EClass(name: "String")
        let bindings = AQLTypeBindings(packages: [EPackage(name: "model", eClassifiers: [string])])
        let value = DynamicEObject(eClass: string)
        #expect(try MTLTypeMatcher.distance(of: value, to: "model::String", collectionParameters: .conforming, bindings: bindings) == 0)
        #expect(try MTLTypeMatcher.distance(of: "text", to: "model::String", collectionParameters: .conforming, bindings: bindings) == nil)
        #expect(try MTLTypeMatcher.distance(of: "text", to: "String", collectionParameters: .conforming, bindings: bindings) == 0)
    }

    /// Qualified model classes retain their identity even when named like a collection.
    @Test("A classifier called Sequence is bound as a single object")
    func collectionName() async throws {
        let sequence = EClass(name: "Sequence")
        let bindings = AQLTypeBindings(packages: [EPackage(name: "model", eClassifiers: [sequence])])
        let value = DynamicEObject(eClass: sequence)
        let module = try await MTLTestSupport.parse("""
            [module example('urn:example')/]
            [query identity(n : model::Sequence) : model::Sequence = n/]
            """)
        let generator = MTLGenerator(module: module, generationStrategy: MTLInMemoryStrategy(), options: .standard)
        generator.typeBindings = bindings
        let query = try #require(module.queries["identity"])
        let result = try await generator.executeQuery(query, arguments: [value])
        #expect((result as? DynamicEObject)?.id == value.id)
        #expect(try MTLTypeMatcher.distance(of: value, to: "model::Sequence", collectionParameters: .exact, bindings: bindings) == 0)
    }

    /// Every element must independently conform unless the caller requested exact collection handling.
    @Test("Nested collection matching distinguishes the classifiers of all elements")
    func nestedCollections() throws {
        let good = EcoreValueArray([DynamicEObject(eClass: leaf), DynamicEObject(eClass: node)])
        let bad = EcoreValueArray([DynamicEObject(eClass: leaf), DynamicEObject(eClass: other)])
        let type = "Sequence(Sequence(base::Node))"
        #expect(try MTLTypeMatcher.distance(
            of: EcoreValueArray([good]), to: type, collectionParameters: .conforming, bindings: bindings) == 3)
        #expect(try MTLTypeMatcher.distance(
            of: EcoreValueArray([good, bad]), to: type, collectionParameters: .conforming, bindings: bindings) == nil)
        #expect(try MTLTypeMatcher.distance(
            of: EcoreValueArray([bad]), to: type, collectionParameters: .exact, bindings: bindings) == 1)
    }

    /// The native metamodel and a user class with the same spelling are distinct.
    @Test("A native Ecore qualifier cannot refer to a model class")
    func nativeType() throws {
        let type = EClass(name: "EClass")
        let bindings = AQLTypeBindings(packages: [EPackage(name: "model", eClassifiers: [type])])
        let value = DynamicEObject(eClass: type)
        #expect(try MTLTypeMatcher.distance(of: value, to: "model::EClass", collectionParameters: .conforming, bindings: bindings) == 0)
        #expect(try MTLTypeMatcher.distance(of: value, to: "ecore::EClass", collectionParameters: .conforming, bindings: bindings) == nil)
        #expect(try MTLTypeMatcher.distance(of: type, to: "ecore::EClass", collectionParameters: .conforming, bindings: bindings) == 0)
        #expect(try MTLTypeMatcher.distance(
            of: EPackage(name: "other"), to: "ecore::EClass", collectionParameters: .conforming, bindings: bindings) == nil)
    }
}
