//
//  RareCharacterFontTests.swift
//  EditorioTests
//

@testable import Editorio
import XCTest

final class RareCharacterFontTests: XCTestCase {
    private let base = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)

    private func fonts(of text: String) -> [NSFont] {
        let storage = NSTextStorage(string: text, attributes: [.font: base])
        let string = text as NSString, all = NSRange(location: 0, length: string.length)
        FontSubstitution.applyEmoji(in: all, nsString: string, storage: storage, baseFont: base)
        FontSubstitution.applyComplexScript(in: all, nsString: string, storage: storage, baseFont: base)
        return (0..<string.length).map { storage.attribute(.font, at: $0, effectiveRange: nil) as! NSFont }
    }

    private func hasGlyphs(_ font: NSFont, _ character: String) -> Bool {
        let units = Array(character.utf16)
        var glyphs = [CGGlyph](repeating: 0, count: units.count)
        return CTFontGetGlyphsForCharacters(font, units, &glyphs, units.count) && glyphs[0] != 0
    }

    func test_charactersOutsideTheBasicPlane_getAFontThatHasThem() {
        for character in ["𠀀", "𠮷", "𝒜", "𝔸", "𐌰", "𓀀"] {
            let all = fonts(of: "a\(character)b")
            XCTAssertTrue(hasGlyphs(all[1], character), "\(character): \(all[1].fontName)")
            XCTAssertEqual(all[1], all[2], "both halves of \(character)")
            XCTAssertEqual(all[0], base)
            XCTAssertEqual(all[3], base)
        }
    }

    func test_emojiKeepTheEmojiFont() {
        for emoji in ["😀", "👩‍👩‍👧‍👦", "🇭🇷", "👍🏽", "❤️", "1️⃣"] {
            XCTAssertTrue(fonts(of: "a \(emoji) b")[2 + emoji.utf16.count - 1].fontName.contains("Emoji"), emoji)
        }
        XCTAssertEqual(fonts(of: "12 #*"), Array(repeating: base, count: 5))
    }
}
