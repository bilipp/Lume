import Foundation
@testable import Lume
import Testing

@MainActor
struct CategoryLanguageSelectionModelTests {
    // MARK: - Languages and groups

    @Test func `found languages are counted and sorted by count then name`() async {
        let model = makeModel(["DE • Sport", "DE • Kinder", "FR • Cinéma", "EN • News", "Cartoons"])
        await model.load()

        #expect(!model.isClassifying)
        #expect(model.languages.map(\.code) == expectedOrder(["de": 2, "fr": 1, "en": 1]))
        #expect(model.languages.first == CategoryLanguageCount(code: "de", count: 2))
        #expect(model.selectedLanguages.isEmpty)
    }

    @Test func `preview splits into matching, unrecognized and other languages`() async {
        let model = makeModel(["DE • Sport", "FR • Cinéma", "Cartoons"])
        await model.load()
        model.selectedLanguages = ["de"]

        #expect(names(model, in: .matching) == ["DE • Sport"])
        #expect(names(model, in: .unrecognized) == ["Cartoons"])
        #expect(names(model, in: .otherLanguages) == ["FR • Cinéma"])
        #expect(model.isVisible("DE • Sport"))
        #expect(model.isVisible("Cartoons"))
        #expect(!model.isVisible("FR • Cinéma"))
        #expect(model.shownCount == 2)
        #expect(model.hiddenCount == 1)
        let plan = model.visibilityPlan()
        #expect(plan.show == ["DE • Sport", "Cartoons"])
        #expect(plan.hide == ["FR • Cinéma"])
    }

    @Test(arguments: ["de", "fr", "it"])
    func `a multi-language category matches any of its languages`(code: String) async {
        let model = makeModel(["CH • Sport", "UK • News"])
        await model.load()
        model.selectedLanguages = [code]

        #expect(model.languages(of: "CH • Sport") == ["de", "fr", "it"])
        #expect(model.group(of: "CH • Sport") == .matching)
        #expect(model.group(of: "UK • News") == .otherLanguages)
    }

    // MARK: - Overrides

    @Test func `a manual toggle changes visibility but not the group`() async {
        let model = makeModel(["DE • Sport", "FR • Cinéma"])
        await model.load()
        model.selectedLanguages = ["de"]

        model.setVisible(true, for: "FR • Cinéma")
        model.setVisible(false, for: "DE • Sport")

        #expect(model.group(of: "FR • Cinéma") == .otherLanguages)
        #expect(model.isVisible("FR • Cinéma"))
        #expect(model.group(of: "DE • Sport") == .matching)
        #expect(!model.isVisible("DE • Sport"))
    }

    @Test func `an override survives a change of selection`() async {
        let model = makeModel(["DE • Sport", "FR • Cinéma"])
        await model.load()
        model.selectedLanguages = ["de"]
        model.setVisible(false, for: "DE • Sport")

        model.selectedLanguages = ["de", "fr"]

        #expect(!model.isVisible("DE • Sport"))
        #expect(model.isVisible("FR • Cinéma"))
    }

    @Test func `the unrecognized group hides and shows at once`() async {
        let model = makeModel(["DE • Sport", "Cartoons", "Documentaries"])
        await model.load()
        model.selectedLanguages = ["de"]
        model.setVisible(true, for: "Documentaries")

        model.setUnrecognizedVisible(false)

        #expect(!model.isVisible("Cartoons"))
        #expect(!model.isVisible("Documentaries"))
        #expect(model.isVisible("DE • Sport"))

        model.setUnrecognizedVisible(true)
        #expect(model.isVisible("Cartoons"))
    }

    @Test func `a hidden category without a language stays hidden by default`() async {
        let model = makeModel(["DE • Sport", "Cartoons", "Documentaries"], hidden: ["Cartoons"])
        await model.load()
        model.selectedLanguages = ["de"]

        #expect(model.unrecognizedVisibility == .keepAsIs)
        #expect(!model.isVisible("Cartoons"))
        #expect(model.isVisible("Documentaries"))
        let plan = model.visibilityPlan()
        #expect(!plan.show.contains("Cartoons"))
        #expect(plan.hide.contains("Cartoons"))
    }

    @Test func `show all and hide all on a mixed group follow what is on screen`() async {
        let model = makeModel(["DE • Sport", "Cartoons", "Documentaries"], hidden: ["Cartoons"])
        await model.load()
        model.selectedLanguages = ["de"]
        model.setVisible(false, for: "Documentaries")

        #expect(!model.isAnyUnrecognizedVisible)

        model.setUnrecognizedVisible(true)

        #expect(model.unrecognizedVisibility == .showAll)
        #expect(model.isVisible("Cartoons"))
        #expect(model.isVisible("Documentaries"))
        #expect(model.isAnyUnrecognizedVisible)

        model.setVisible(true, for: "Cartoons")
        model.setUnrecognizedVisible(false)

        #expect(model.unrecognizedVisibility == .hideAll)
        #expect(!model.isVisible("Cartoons"))
        #expect(!model.isVisible("Documentaries"))
        #expect(!model.isAnyUnrecognizedVisible)
    }

    @Test func `one visible category in the group offers hide all`() async {
        let model = makeModel(["DE • Sport", "Cartoons", "Documentaries"], hidden: ["Cartoons"])
        await model.load()

        #expect(model.isAnyUnrecognizedVisible)
    }

    @Test func `a matching category hidden before is shown and another language stays hidden`() async {
        let model = makeModel(["DE • Sport", "FR • Cinéma"], hidden: ["DE • Sport"])
        await model.load()
        model.selectedLanguages = ["de"]

        #expect(model.isVisible("DE • Sport"))
        let plan = model.visibilityPlan()
        #expect(plan.show == ["DE • Sport"])
        #expect(plan.hide == ["FR • Cinéma"])
    }

    // MARK: - Suggestions

    @Test func `suggestions fill only names the parser left empty`() async {
        let stub = StubCategoryLanguageSuggester(answers: ["Cartoons": "fr", "DE • Sport": "fr"])
        let model = makeModel(["DE • Sport", "FR • Cinéma", "Cartoons"], suggester: stub)
        await model.load()
        model.selectedLanguages = ["de"]

        #expect(stub.requests == [["Cartoons"]])
        #expect(model.isSuggested("Cartoons"))
        #expect(!model.isSuggested("DE • Sport"))
        #expect(model.languages(of: "Cartoons") == ["fr"])
        #expect(model.group(of: "Cartoons") == .otherLanguages)
        #expect(!model.isVisible("Cartoons"))
        #expect(model.languages.first { $0.code == "fr" }?.count == 2)
        #expect(!model.isSuggesting)
    }

    @Test func `suggestions are limited to languages providers ship`() async {
        let stub = StubCategoryLanguageSuggester(answers: ["Cartoons": "la", "Anime": "ja"])
        let model = makeModel(["DE • Sport", "Cartoons", "Anime"], suggester: stub)
        await model.load()

        #expect(!CategoryLanguage.providerLanguages.contains("la"))
        #expect(model.languages(of: "Cartoons").isEmpty)
        #expect(model.group(of: "Cartoons") == .unrecognized)
        #expect(model.languages(of: "Anime") == ["ja"])
        #expect(model.isSuggested("Anime"))
    }

    @Test func `a playlist the parser reads nothing in gets suggested languages`() async {
        let stub = StubCategoryLanguageSuggester(answers: ["Cartoons": "fr", "Abenteuer": "de"])
        let model = makeModel(["Cartoons", "Abenteuer", "Highlights"], suggester: stub)
        await model.load()

        #expect(stub.requests == [["Cartoons", "Abenteuer", "Highlights"]])
        #expect(Set(model.languages.map(\.code)) == ["fr", "de"])
        #expect(model.isSuggested("Cartoons"))
        #expect(model.group(of: "Highlights") == .unrecognized)
        #expect(!model.isSuggesting)
    }

    @Test func `suggesting is on before reading ends`() async throws {
        let stub = StubCategoryLanguageSuggester(answers: ["Cartoons": "fr"], holdsBatches: true)
        let model = makeModel(["Cartoons"], suggester: stub)
        let loading = Task { await model.load() }
        try await waitUntil { !model.isClassifying }

        #expect(model.isSuggesting)
        #expect(model.languages.isEmpty)

        stub.release()
        await loading.value
        #expect(model.languages.map(\.code) == ["fr"])
    }

    @Test func `releasing the route cancels the load`() async throws {
        let stub = StubCategoryLanguageSuggester(answers: ["Cartoons": "fr"], holdsBatches: true)
        let candidates = ["DE • Sport", "Cartoons"].map {
            CategoryLanguageCandidate(id: $0, name: $0, type: .live, isHidden: false)
        }
        var route: CategoryLanguageRoute? = CategoryLanguageRoute(candidates: candidates, suggester: stub)
        let model = try #require(route?.model)
        try await waitUntil { model.isSuggesting }

        route = nil
        try await waitUntil { !model.isSuggesting }
        stub.release()

        #expect(route == nil)
        #expect(!model.isSuggested("Cartoons"))
        #expect(model.languages.map(\.code) == ["de"])
    }

    @Test func `a manual choice survives a late suggestion`() async throws {
        let stub = StubCategoryLanguageSuggester(answers: ["Cartoons": "fr"], holdsBatches: true)
        let model = makeModel(["DE • Sport", "FR • Cinéma", "Cartoons"], suggester: stub)
        let loading = Task { await model.load() }
        try await waitUntil { model.isSuggesting }
        model.selectedLanguages = ["de"]
        model.setVisible(true, for: "Cartoons")

        stub.release()
        await loading.value

        #expect(model.isSuggested("Cartoons"))
        #expect(model.group(of: "Cartoons") == .otherLanguages)
        #expect(model.isVisible("Cartoons"))
    }

    @Test func `stopping suggestions keeps what is on screen`() async throws {
        let stub = StubCategoryLanguageSuggester(answers: ["Cartoons": "fr"], holdsBatches: true)
        let model = makeModel(["DE • Sport", "FR • Cinéma", "Cartoons"], suggester: stub)
        let loading = Task { await model.load() }
        try await waitUntil { model.isSuggesting }
        model.selectedLanguages = ["de"]

        let plan = model.visibilityPlan()
        stub.release()
        await loading.value

        #expect(!model.isSuggesting)
        #expect(!model.isSuggested("Cartoons"))
        #expect(plan.show == ["DE • Sport", "Cartoons"])
        #expect(plan.hide == ["FR • Cinéma"])
    }

    @Test func `cancelling the load cancels the suggestions`() async throws {
        let stub = StubCategoryLanguageSuggester(answers: ["Cartoons": "fr"], holdsBatches: true)
        let model = makeModel(["DE • Sport", "FR • Cinéma", "Cartoons"], suggester: stub)
        let loading = Task { await model.load() }
        try await waitUntil { model.isSuggesting }

        loading.cancel()
        await loading.value
        stub.release()

        #expect(!model.isSuggesting)
        #expect(!model.isSuggested("Cartoons"))
    }

    @Test func `a suggester that ends without answers changes nothing`() async {
        let model = makeModel(["DE • Sport", "Cartoons"], suggester: SilentSuggester(yieldsEmptyBatch: false))
        await model.load()

        #expect(!model.isSuggesting)
        #expect(model.group(of: "Cartoons") == .unrecognized)
    }

    @Test func `a suggester whose batch failed changes nothing`() async {
        let model = makeModel(["DE • Sport", "Cartoons"], suggester: SilentSuggester(yieldsEmptyBatch: true))
        await model.load()

        #expect(!model.isSuggesting)
        #expect(!model.isSuggested("Cartoons"))
        #expect(model.group(of: "Cartoons") == .unrecognized)
    }

    @Test func `no suggester is asked when the parser read every name`() async {
        let stub = StubCategoryLanguageSuggester(answers: [:])
        let model = makeModel(["DE • Sport", "FR • Cinéma"], suggester: stub)
        await model.load()

        #expect(stub.requests.isEmpty)
    }

    // MARK: - Helpers

    /// Snapshots whose id is their name, so expectations read plainly.
    private func makeModel(
        _ names: [String],
        hidden: Set<String> = [],
        suggester: (any CategoryLanguageSuggesting)? = nil
    ) -> CategoryLanguageSelectionModel {
        let candidates = names.map {
            CategoryLanguageCandidate(id: $0, name: $0, type: .live, isHidden: hidden.contains($0))
        }
        return CategoryLanguageSelectionModel(candidates: candidates, suggester: suggester)
    }

    private func names(_ model: CategoryLanguageSelectionModel, in group: CategoryLanguageGroup) -> [String] {
        model.candidates(in: group).map(\.name)
    }

    private func expectedOrder(_ counts: [String: Int]) -> [String] {
        counts.sorted { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return TrackLanguageMatcher.displayName(for: lhs.key)
                .localizedStandardCompare(TrackLanguageMatcher.displayName(for: rhs.key)) == .orderedAscending
        }.map(\.key)
    }

    /// The limit is wall-clock time, and in a full run the suite's tests queue
    /// for the main actor for 15 s and more, so it only has to catch a hang.
    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(60)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}

/// Answers nothing: either finishes at once or reports one empty batch, the
/// way the real suggester reports a batch the model refused or timed out on.
private nonisolated struct SilentSuggester: CategoryLanguageSuggesting {
    let yieldsEmptyBatch: Bool

    func suggestions(
        for names: [String],
        allowedCodes _: Set<String>
    ) -> AsyncStream<CategoryLanguageSuggestionBatch> {
        AsyncStream { continuation in
            if yieldsEmptyBatch {
                continuation.yield(CategoryLanguageSuggestionBatch(range: 0 ..< names.count, codes: [:]))
            }
            continuation.finish()
        }
    }
}
