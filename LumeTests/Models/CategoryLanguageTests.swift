//
//  CategoryLanguageTests.swift
//  LumeTests
//

@testable import Lume
import Testing

struct CategoryLanguageTests {
    @Test(arguments: [
        ("DE • Sport • Bundesliga", ["de"]),
        ("FR | Cinéma", ["fr"]),
        ("IT: Calcio", ["it"]),
        ("ES - Deportes", ["es"]),
        ("|PL| Filmy", ["pl"]),
        ("[TR] Spor", ["tr"]),
        ("ENG • Documentary", ["en"]),
        ("GER • Kinder", ["de"])
    ])
    func `a leading tag names the language`(name: String, expected: [String]) {
        #expect(CategoryLanguage.codes(in: name) == Set(expected))
    }

    @Test(arguments: [
        ("DE • Sport • Austria", ["de"]),
        ("DE • Kinder • English", ["de"]),
        ("NL • Sport • FR", ["nl"])
    ])
    func `a leading tag wins on its own`(name: String, expected: [String]) {
        #expect(CategoryLanguage.codes(in: name) == Set(expected))
    }

    @Test(arguments: [
        ("DE/EN | Kids", ["de", "en"]),
        ("DE-AT-CH | Sport", ["de", "fr", "it"]),
        ("[DE] [EN] Kinderfilme", ["de", "en"]),
        ("FR+NL • Nieuws", ["fr", "nl"])
    ])
    func `several leading tags give every language`(name: String, expected: [String]) {
        #expect(CategoryLanguage.codes(in: name) == Set(expected))
    }

    @Test(arguments: [
        ("Radio • DE", ["de"]),
        ("Adult-free • Kids • EN", ["en"]),
        ("Movies [FR]", ["fr"]),
        ("Sport (IT)", ["it"]),
        ("PPV • DE • Boxing", ["de"])
    ])
    func `a tag elsewhere names the language`(name: String, expected: [String]) {
        #expect(CategoryLanguage.codes(in: name) == Set(expected))
    }

    @Test(arguments: [
        ("German Movies", ["de"]),
        ("Filme Deutsch", ["de"]),
        ("Cine Español", ["es"]),
        ("العربية", ["ar"]),
        ("Turkish Series", ["tr"])
    ])
    func `a spelled-out language names the language`(name: String, expected: [String]) {
        #expect(CategoryLanguage.codes(in: name) == Set(expected))
    }

    @Test(arguments: [
        ("Kids Austria", ["de"]),
        ("Sport Switzerland", ["de", "fr", "it"]),
        ("Movies United Kingdom", ["en"]),
        ("Österreich Regional", ["de"])
    ])
    func `a spelled-out country names its languages`(name: String, expected: [String]) {
        #expect(CategoryLanguage.codes(in: name) == Set(expected))
    }

    @Test(arguments: [
        ("Kids China", ["zh"]),
        ("Turkey Movies", ["tr"]),
        ("Israel News", ["he"]),
        ("Chile Deportes", ["es"]),
        ("Panama Novelas", ["es"])
    ])
    func `country names providers use name their language`(name: String, expected: [String]) {
        #expect(CategoryLanguage.codes(in: name) == Set(expected))
    }

    @Test(arguments: [
        "Chad Specials",
        "Jordan Classics",
        "Georgia Night",
        "Jersey Kits Weekly",
        "Guinea Pig Cartoons",
        "India Pale Ale Show",
        "Niger Delta Docs",
        "Kenya Safari Tales"
    ])
    func `country names that are common words are skipped`(name: String) {
        #expect(CategoryLanguage.codes(in: name).isEmpty)
    }

    @Test(arguments: [
        ("🇩🇪 Sport", ["de"]),
        ("Kids 🇫🇷", ["fr"]),
        ("🇨🇭 Regional", ["de", "fr", "it"]),
        ("🇦🇷 Fútbol", ["es"]),
        ("🏴󠁧󠁢󠁥󠁮󠁧󠁿 Premier", ["en"]),
        ("🇩🇪🇦🇹 Kinder", ["de"])
    ])
    func `flags name their region's languages`(name: String, expected: [String]) {
        #expect(CategoryLanguage.codes(in: name) == Set(expected))
    }

    @Test(arguments: [
        ("ᴰᴱ • Sport", ["de"]),
        ("ＤＥ｜Sport", ["de"]),
        ("Sport ┃ FR ┃ Ligue", ["fr"]),
        ("━━ IT ━━", ["it"]),
        ("Kids \\ ES", ["es"])
    ])
    func `compatibility forms and decorative bars read as plain text`(name: String, expected: [String]) {
        #expect(CategoryLanguage.codes(in: name) == Set(expected))
    }

    @Test(arguments: [
        ("AT • ORF • ServusTV", ["de"]),
        ("UK • Sports • Sky • BT", ["en"]),
        ("US • NBA • League Pass", ["en"]),
        ("LAT • Deportes", ["es"]),
        ("AR • beIN • MENA", ["ar"]),
        ("CH • SRF • RSI • RTS", ["de", "fr", "it"]),
        ("CA • Hockey", ["en", "fr"]),
        ("BE • Nieuws", ["nl", "fr"]),
        ("SI • Šport", ["sl"]),
        ("EE • Uudised", ["et"]),
        ("BA • Filmovi", ["bs"]),
        ("MX • Novelas", ["es"]),
        ("IE • Sport", ["en"]),
        ("SE • Sport", ["sv"]),
        ("EX-YU • Filmovi", ["sr", "hr", "bs"]),
        ("EXYU | Sport", ["sr", "hr", "bs"])
    ])
    func `country tags map to their languages`(name: String, expected: [String]) {
        #expect(CategoryLanguage.codes(in: name) == Set(expected))
    }

    @Test(arguments: [
        "PPV • Events • Boxing • UFC",
        "Formula 1 • Multi-Cam",
        "24/7 • Movies • Series",
        "MIX • 4K • UHD • HDR",
        "MULTI • Sport",
        "VOD • SD • HD",
        "RAW • PPV • VIP",
        "XXX • Night",
        "NBA • UFC • SRF",
        "Movies 4K",
        "Kinderfilme",
        ""
    ])
    func `names without a language give nothing`(name: String) {
        #expect(CategoryLanguage.codes(in: name).isEmpty)
    }
}
