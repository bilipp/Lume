//
//  NaturalAndChatGPTSearchTests.swift
//  LumeTests
//

import Foundation
import Testing
@testable import Lume

struct NaturalAndChatGPTSearchTests {
    @Test func parsesEnglishAndArabicNaturalQueriesLocally() {
        let en = NaturalSearchParser.parse("unwatched action movies over 8 from the 90s")
        #expect(en != nil)
        #expect(en?.target == .movies)
        #expect(en?.unwatchedOnly == true)
        #expect(en?.minRating == 8.0)
        #expect(en?.minYear == 1990)
        #expect(en?.maxYear == 1999)

        let ar = NaturalSearchParser.parse("أفلام أكشن")
        #expect(ar != nil)
        #expect(ar?.target == .movies)
        #expect(ar?.genres.contains { $0.lowercased().contains("action") } == true)

        // Plain title queries should pass through to regular name search, not natural filter
        #expect(NaturalSearchParser.parse("Inception") == nil)
    }

    @Test func chatGPTPrivacySanitizerStripsStreamURLsAndCredentials() {
        let dirty = "Find movies like https://iptv.example.com:8080/live/user/pass/123.m3u8 and 192.168.1.50:9000 password=secret"
        let clean = ChatGPTService.sanitize(dirty)
        #expect(!clean.contains("iptv.example.com"))
        #expect(!clean.contains("123.m3u8"))
        #expect(!clean.contains("192.168.1.50"))
    }
}
