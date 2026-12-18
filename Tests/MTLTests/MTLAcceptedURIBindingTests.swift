//
//  MTLAcceptedURIBindingTests.swift
//  MTL
//
//  Copyright (c) 2026 Rene Hexel. All rights reserved.
//

import AQL
import ECore
import EMFBase
import Testing

@testable import MTL

/// Tests for binding module header URIs to packages under accepted namespace URIs.
@Suite("MTL Metamodel Binding with Accepted URIs")
struct MTLAcceptedURIBindingTests {

    /// The namespace URI a header names in the examples.
    static let headerURI = "http://example.org/earlier/shop"

    /// The namespace URI the package carries in the examples.
    static let currentURI = "http://example.org/current/shop"

    /// A further namespace URI accepted for the header URI.
    static let alternativeURI = "http://example.org/alternative/shop"

    /// Accepts the current and alternative URIs for the header URI and nothing else.
    ///
    /// - Parameter uri: A metamodel URI of a module header.
    /// - Returns: The namespace URIs under which a package also satisfies `uri`.
    static func accepted(_ uri: String) -> [String] {
        uri == headerURI ? [currentURI, alternativeURI] : []
    }

    /// Parses a module whose header names the given URIs.
    ///
    /// - Parameter uris: The metamodel URIs of the header.
    /// - Returns: The parsed module without bound packages.
    /// - Throws: A parse error.
    static func module(_ uris: String...) async throws -> MTLModule {
        let list = uris.map { "'\($0)'" }.joined(separator: ", ")
        return try await MTLTestSupport.parse("[module m(\(list))/]")
    }

    // MARK: - Binding

    @Test("Binding without accepted URIs behaves like exact binding")
    func exactBindingUnchanged() async throws {
        let module = try await Self.module("http://a", "http://b", "http://c")
        let nested = EPackage(name: "nested", nsURI: "http://b")
        let root = EPackage(name: "root", nsURI: "http://a", eSubpackages: [nested])
        let exact = module.binding(to: [root])
        let accepting = module.binding(to: [root], accepting: { _ in [] })
        #expect(exact == accepting)
        #expect(Array(accepting.metamodels.keys) == ["root", "nested"])
        #expect(accepting.unboundMetamodelURIs == ["http://c"])
        #expect(exact.unboundMetamodelURIs == ["http://c"])
    }

    @Test("Exact binding leaves a header URI unbound that only an accepted URI satisfies")
    func exactBindingIgnoresAcceptedURIs() async throws {
        let module = try await Self.module(Self.headerURI)
        let bound = module.binding(to: [EPackage(name: "shop", nsURI: Self.currentURI)])
        #expect(bound.metamodels.isEmpty)
        #expect(bound.unboundMetamodelURIs == [Self.headerURI])
    }

    @Test("A header URI is bound to a package carrying an accepted URI")
    func bindsThroughAcceptedURI() async throws {
        let module = try await Self.module(Self.headerURI)
        let shop = EPackage(name: "shop", nsURI: Self.currentURI)
        let bound = module.binding(to: [shop], accepting: Self.accepted)
        #expect(Array(bound.metamodels.keys) == ["shop"])
        #expect(bound.metamodels["shop"]?.nsURI == Self.currentURI)
        #expect(bound.unboundMetamodelURIs.isEmpty)
        #expect(bound.metamodelURIs == [Self.headerURI])
    }

    @Test("An exactly matching package wins over one with an accepted URI")
    func exactMatchWins() async throws {
        let module = try await Self.module(Self.headerURI)
        let current = EPackage(name: "current", nsURI: Self.currentURI)
        let earlier = EPackage(name: "earlier", nsURI: Self.headerURI)
        let bound = module.binding(to: [current, earlier], accepting: Self.accepted)
        #expect(Array(bound.metamodels.keys) == ["earlier"])
        #expect(bound.unboundMetamodelURIs.isEmpty)
    }

    @Test("The order of the accepted URIs decides between packages")
    func acceptedOrderDecides() async throws {
        let module = try await Self.module(Self.headerURI)
        let alternative = EPackage(name: "alternative", nsURI: Self.alternativeURI)
        let current = EPackage(name: "current", nsURI: Self.currentURI)
        let bound = module.binding(to: [alternative, current], accepting: Self.accepted)
        #expect(Array(bound.metamodels.keys) == ["current"])
        let reversed = module.binding(to: [alternative, current]) { _ in [Self.alternativeURI, Self.currentURI] }
        #expect(Array(reversed.metamodels.keys) == ["alternative"])
    }

    @Test("A subpackage carrying an accepted URI is bound")
    func bindsSubpackage() async throws {
        let module = try await Self.module("http://a", Self.headerURI)
        let nested = EPackage(name: "nested", nsURI: Self.currentURI)
        let root = EPackage(name: "root", nsURI: "http://a", eSubpackages: [nested])
        let bound = module.binding(to: [root], accepting: Self.accepted)
        #expect(Array(bound.metamodels.keys) == ["root", "nested"])
        #expect(bound.unboundMetamodelURIs.isEmpty)
    }

    @Test("A header URI without any matching package stays unbound")
    func noMatchStaysUnbound() async throws {
        let module = try await Self.module(Self.headerURI, "http://unknown")
        let unrelated = EPackage(name: "other", nsURI: "http://example.org/other")
        let bound = module.binding(to: [unrelated], accepting: Self.accepted)
        #expect(bound.metamodels.isEmpty)
        #expect(bound.unboundMetamodelURIs == [Self.headerURI, "http://unknown"])
    }

    @Test("Returning the header URI itself or duplicates changes nothing")
    func selfAndDuplicates() async throws {
        let module = try await Self.module(Self.headerURI)
        let current = EPackage(name: "current", nsURI: Self.currentURI)
        let plain = module.binding(to: [current], accepting: Self.accepted)
        let repeated = module.binding(to: [current]) { uri in [uri, Self.currentURI, uri, Self.currentURI] }
        #expect(repeated == plain)
        #expect(repeated.unboundMetamodelURIs.isEmpty)
        let onlyItself = module.binding(to: [current]) { uri in [uri, uri] }
        #expect(onlyItself.metamodels.isEmpty)
        #expect(onlyItself.unboundMetamodelURIs == [Self.headerURI])
    }

    @Test("Binding is a deterministic function of its arguments")
    func deterministic() async throws {
        let module = try await Self.module(Self.headerURI, "http://a")
        let packages = [EPackage(name: "a", nsURI: "http://a"), EPackage(name: "shop", nsURI: Self.currentURI)]
        let first = module.binding(to: packages, accepting: Self.accepted)
        let second = module.binding(to: packages, accepting: Self.accepted)
        #expect(first == second)
        #expect(first.hashValue == second.hashValue)
        #expect(Array(first.metamodels.keys) == ["shop", "a"])
    }

    // MARK: - The record of accepted bindings

    @Test("A header URI bound through an accepted URI stays bound in linked and located copies")
    func recordSurvivesCopies() async throws {
        let module = try await Self.module(Self.headerURI)
        let bound = module.binding(to: [EPackage(name: "shop", nsURI: Self.currentURI)], accepting: Self.accepted)
        let linked = bound.linking(imports: [module], extending: module)
        #expect(linked.unboundMetamodelURIs.isEmpty)
        let located = bound.located(at: MTLTestSupport.resource("located.mtl"))
        #expect(located.unboundMetamodelURIs.isEmpty)
        #expect(located.linking(imports: [], extending: nil).unboundMetamodelURIs.isEmpty)
        #expect(bound.located(at: nil) == bound)
    }

    @Test("Binding again keeps earlier accepted bindings")
    func bindingTwice() async throws {
        let module = try await Self.module(Self.headerURI, "http://a")
        let shop = EPackage(name: "shop", nsURI: Self.currentURI)
        let a = EPackage(name: "a", nsURI: "http://a")
        let once = module.binding(to: [shop], accepting: Self.accepted)
        #expect(once.unboundMetamodelURIs == ["http://a"])
        let twice = once.binding(to: [a])
        #expect(Array(twice.metamodels.keys) == ["shop", "a"])
        #expect(twice.unboundMetamodelURIs.isEmpty)
        let again = once.binding(to: [shop], accepting: Self.accepted)
        #expect(again == once)
        let nothing = once.binding(to: [], accepting: Self.accepted)
        #expect(nothing == once)
    }

    @Test("A later exact binding satisfies a header URI earlier bound through an accepted URI")
    func laterExactBinding() async throws {
        let module = try await Self.module(Self.headerURI)
        let once = module.binding(to: [EPackage(name: "current", nsURI: Self.currentURI)], accepting: Self.accepted)
        let exact = once.binding(to: [EPackage(name: "earlier", nsURI: Self.headerURI)])
        #expect(Array(exact.metamodels.keys) == ["current", "earlier"])
        #expect(exact.unboundMetamodelURIs.isEmpty)
    }

    @Test("An exactly matching package given to the initialiser satisfies a header URI")
    func initialiserExactMatch() {
        let module = MTLModule(
            name: "m",
            metamodels: ["shop": EPackage(name: "shop", nsURI: Self.headerURI)],
            metamodelURIs: [Self.headerURI, "http://a"]
        )
        #expect(module.unboundMetamodelURIs == ["http://a"])
    }

    @Test("A module bound through an accepted URI differs from one that only holds the same packages")
    func recordTakesPartInEquality() async throws {
        let module = try await Self.module(Self.headerURI)
        let bound = module.binding(to: [EPackage(name: "shop", nsURI: Self.currentURI)], accepting: Self.accepted)
        let assembled = MTLModule(
            name: bound.name,
            metamodels: bound.metamodels,
            metamodelURIs: bound.metamodelURIs,
            origin: bound.origin
        )
        #expect(assembled.unboundMetamodelURIs == [Self.headerURI])
        #expect(bound.unboundMetamodelURIs.isEmpty)
        #expect(assembled != bound)
    }

    // MARK: - Generation

    /// The package of the generation examples.
    ///
    /// - Parameter uri: The namespace URI of the package.
    /// - Returns: The package `shop` with an `Item` class that has a name and a next item.
    static func shopPackage(nsURI uri: String) -> (EPackage, EClass) {
        let string = EDataType(name: EcoreDataType.eString.rawValue)
        var item = EClass(name: "Item")
        item.eStructuralFeatures.append(EAttribute(name: "name", eType: string))
        item.eStructuralFeatures.append(EReference(name: "next", eType: item))
        return (EPackage(name: "shop", nsURI: uri, eClassifiers: [item]), item)
    }

    /// Generates text with a module whose header names the given URI.
    ///
    /// The module is bound to a package carrying ``currentURI``, and the package
    /// names of the bound metamodels serve as the type bindings of the generator.
    ///
    /// - Parameter uri: The metamodel URI of the module header.
    /// - Returns: The generated text and the bound module.
    /// - Throws: A parse, type or execution error.
    @MainActor
    static func generate(header uri: String) async throws -> (String, MTLModule) {
        let (shop, item) = shopPackage(nsURI: currentURI)
        var first = DynamicEObject(eClass: item)
        var second = DynamicEObject(eClass: item)
        first.eSet("name", value: "first")
        second.eSet("name", value: "second")
        first.eSet("next", value: second.id)
        let resource = Resource()
        await resource.add(first)
        await resource.add(second)
        let module = try await MTLTestSupport.parse("""
            [module m('\(uri)')/]
            [template main(i : shop::Item)][i.name/] -> [i.next.name/][/template]
            """)
        let bound = module.binding(to: [shop], accepting: accepted)
        let strategy = MTLInMemoryStrategy()
        let generator = MTLGenerator(module: bound, generationStrategy: strategy, options: .standard)
        generator.typeBindings = AQLTypeBindings(
            aliases: Dictionary(uniqueKeysWithValues: bound.metamodels.map { ($0.key, $0.value) }))
        try await generator.generate(mainTemplate: "main", arguments: [first], models: ["shop": resource])
        return (await strategy.getGeneratedFiles()[MTLTestSupport.standardOutput] ?? "", bound)
    }

    @Test("A template naming an accepted URI generates the same text as one naming the exact URI")
    @MainActor
    func generationThroughAcceptedURI() async throws {
        let (exactText, exact) = try await Self.generate(header: Self.currentURI)
        let (acceptedText, accepted) = try await Self.generate(header: Self.headerURI)
        #expect(exact.unboundMetamodelURIs.isEmpty)
        #expect(accepted.unboundMetamodelURIs.isEmpty)
        #expect(exactText == "first -> second")
        #expect(acceptedText == exactText)
        await #expect(throws: (any Error).self) {
            try await Self.generate(header: "http://example.org/unknown/shop")
        }
    }
}
