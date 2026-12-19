//
//  EmojiShortcodeMapTests.swift
//  EditorioTests
//
//  Created on 2026-08-24.
//
//  Covers `EmojiShortcodeMap.convertShortcodesToEmojis` — the DECODE
//  direction, which is live on the preview render path (the encode
//  direction is deprecated, see UX-12).
//
//  These tests exist because of D-029: that method was rewritten from a
//  reverse in-place `replaceSubrange` loop (quadratic — 55 s for 1 MB) to a
//  single forward pass over the `NSString` view (24.8 ms for the same input),
//  behind a byte-level pre-scan that skips the regex entirely when the
//  document contains no `:name:` pattern. Semantics had to stay bit-identical,
//  so the bulk of this suite pins the *edge* behaviour that a naive rewrite
//  would silently change: unknown shortcodes, invalid hex, adjacency, and the
//  colons that appear in ordinary prose.
//

import XCTest
@testable import Editorio

final class EmojiShortcodeMapTests: XCTestCase {

    // MARK: - Known shortcodes decode

    func test_knownShortcode_decodesToEmoji() {
        XCTAssertEqual(EmojiShortcodeMap.convertShortcodesToEmojis(":sparkles:"), "✨")
    }

    func test_knownShortcode_decodesInSurroundingText() {
        XCTAssertEqual(
            EmojiShortcodeMap.convertShortcodesToEmojis("Ship it :rocket: today"),
            "Ship it 🚀 today"
        )
    }

    func test_multipleShortcodes_allDecode() {
        let out = EmojiShortcodeMap.convertShortcodesToEmojis("a :sparkles: b :rocket: c")
        XCTAssertEqual(out, "a ✨ b 🚀 c")
    }

    func test_adjacentShortcodes_bothDecode() {
        // No separator between them — the forward pass must not drop either.
        let out = EmojiShortcodeMap.convertShortcodesToEmojis(":sparkles::rocket:")
        XCTAssertEqual(out, "✨🚀")
    }

    func test_repeatedSameShortcode_decodesEveryOccurrence() {
        let input = String(repeating: ":sparkles:", count: 20)
        XCTAssertEqual(EmojiShortcodeMap.convertShortcodesToEmojis(input),
                       String(repeating: "✨", count: 20))
    }

    // MARK: - Hex-encoded form (`:emoji_HEX:`)

    func test_hexShortcode_singleScalar_decodes() {
        XCTAssertEqual(EmojiShortcodeMap.convertShortcodesToEmojis(":emoji_1F600:"), "😀")
    }

    func test_hexShortcode_multiScalarFlag_decodes() {
        // Regional-indicator pair — dropping a scalar would lose the flag.
        XCTAssertEqual(EmojiShortcodeMap.convertShortcodesToEmojis(":emoji_1F1FA_1F1F8:"), "🇺🇸")
    }

    func test_hexShortcode_lowercaseHex_decodes() {
        XCTAssertEqual(EmojiShortcodeMap.convertShortcodesToEmojis(":emoji_1f600:"), "😀")
    }

    func test_hexShortcode_invalidHex_isLeftUntouched() {
        // Not valid hex → no replacement, and the text must survive verbatim.
        XCTAssertEqual(EmojiShortcodeMap.convertShortcodesToEmojis(":emoji_ZZZZ:"), ":emoji_ZZZZ:")
    }

    func test_hexShortcode_outOfRangeScalar_isLeftUntouched() {
        // 0x110000 is past the last valid Unicode scalar.
        XCTAssertEqual(EmojiShortcodeMap.convertShortcodesToEmojis(":emoji_110000:"),
                       ":emoji_110000:")
    }

    // MARK: - Unknown shortcodes are preserved

    func test_unknownShortcode_isLeftUntouched() {
        XCTAssertEqual(EmojiShortcodeMap.convertShortcodesToEmojis(":definitelynotanemoji:"),
                       ":definitelynotanemoji:")
    }

    func test_unknownShortcode_doesNotDisturbNeighbouringKnownOne() {
        // The unknown match must not advance the copy cursor — otherwise the
        // text between it and the next real replacement gets eaten.
        XCTAssertEqual(EmojiShortcodeMap.convertShortcodesToEmojis(":nope::sparkles:"),
                       ":nope:✨")
        XCTAssertEqual(EmojiShortcodeMap.convertShortcodesToEmojis(":sparkles::nope:"),
                       "✨:nope:")
    }

    func test_onlyUnknownShortcodes_returnsInputUnchanged() {
        let input = String(repeating: ":nope:", count: 30)
        XCTAssertEqual(EmojiShortcodeMap.convertShortcodesToEmojis(input), input)
    }

    func test_shortcodeIsCaseSensitive() {
        XCTAssertEqual(EmojiShortcodeMap.convertShortcodesToEmojis(":SPARKLES:"), ":SPARKLES:")
    }

    // MARK: - Fast path: no `:name:` candidate at all (D-029)

    func test_noColon_returnsInputUnchanged() {
        let input = "# Heading\n\nPlain prose with **bold** and _em_, no colons at all.\n"
        XCTAssertEqual(EmojiShortcodeMap.convertShortcodesToEmojis(input), input)
    }

    func test_emptyString_returnsEmpty() {
        XCTAssertEqual(EmojiShortcodeMap.convertShortcodesToEmojis(""), "")
    }

    /// The pre-scan must be stricter than "contains a colon", otherwise it
    /// would never fire on real markdown — URLs, clock times and type
    /// annotations all contain colons.
    func test_colonsThatAreNotShortcodes_returnInputUnchanged() {
        let cases = [
            "See https://example.com/path for details",
            "Meeting at 10:30, ends 11:45",
            "let x: Int = 1",
            "ratio 3:4",
            "trailing colon only :",
            "double colon :: here",
            "unterminated :sparkles",
            "no opener sparkles:",
        ]
        for input in cases {
            XCTAssertEqual(EmojiShortcodeMap.convertShortcodesToEmojis(input), input,
                           "should be unchanged: \(input)")
        }
    }

    func test_shortcodeAmongNonShortcodeColons_stillDecodes() {
        let input = "At 10:30 see https://x.com and celebrate :sparkles: now"
        XCTAssertEqual(EmojiShortcodeMap.convertShortcodesToEmojis(input),
                       "At 10:30 see https://x.com and celebrate ✨ now")
    }

    // MARK: - Content preservation

    func test_multilineContent_isPreservedAroundReplacement() {
        let input = "line one\n\n:sparkles:\n\nline three\n"
        XCTAssertEqual(EmojiShortcodeMap.convertShortcodesToEmojis(input),
                       "line one\n\n✨\n\nline three\n")
    }

    func test_nonASCIIContent_isPreserved() {
        // Multi-byte UTF-8 either side of the match: a UTF-16-offset bug here
        // would corrupt or truncate the surrounding text.
        let input = "日本語テキスト :sparkles: と絵文字 ✅ です"
        XCTAssertEqual(EmojiShortcodeMap.convertShortcodesToEmojis(input),
                       "日本語テキスト ✨ と絵文字 ✅ です")
    }

    func test_existingEmojiAdjacentToHexShortcode_isPreserved() {
        // Surrogate pairs on both sides — the classic off-by-one range hazard.
        XCTAssertEqual(EmojiShortcodeMap.convertShortcodesToEmojis("🇺🇸:emoji_1F600:🇺🇸"),
                       "🇺🇸😀🇺🇸")
    }

    func test_largeDocumentWithShortcodes_decodesEveryOccurrence() {
        // Guards the quadratic regression: the old implementation took ~55 s on
        // 1 MB of this shape, so a reintroduction shows up as a hung test
        // rather than a wrong value.
        let unit = "## Section\n\nStatus :sparkles: and :rocket: plus https://example.com at 09:15.\n\n"
        let input = String(repeating: unit, count: 2_000)
        let output = EmojiShortcodeMap.convertShortcodesToEmojis(input)

        XCTAssertEqual(output.components(separatedBy: "✨").count - 1, 2_000)
        XCTAssertEqual(output.components(separatedBy: "🚀").count - 1, 2_000)
        XCTAssertFalse(output.contains(":sparkles:"))
        // Untouched colons must survive intact.
        XCTAssertEqual(output.components(separatedBy: "https://example.com").count - 1, 2_000)
        XCTAssertEqual(output.components(separatedBy: "09:15").count - 1, 2_000)
    }

    func test_largeDocumentWithoutShortcodes_isReturnedUnchanged() {
        let unit = "## Section\n\nProse with https://example.com/page and a 10:30 slot.\n\n"
        let input = String(repeating: unit, count: 2_000)
        XCTAssertEqual(EmojiShortcodeMap.convertShortcodesToEmojis(input), input)
    }
}
