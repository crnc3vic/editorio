//
//  FileEncodingDetectorTests.swift
//  EditorioTests
//
//  Regression guard for App Store feedback fix A4 (2026-08-23):
//  GBK / legacy-CJK files were destroyed at read time.
//
//  The pre-fix probe ladder was UTF-8 → UTF-16 → isoLatin1 →
//  macOSRoman. Both fallbacks accept essentially arbitrary bytes, so a
//  GBK file decoded into newline-free CJK garbage (measured: bare
//  `.utf16` falsely accepted 4 of 6 real GBK samples) or Latin-1
//  mojibake. The user-visible symptom was an editor that looked empty
//  with a single dense minimap band, because every `\n` was gone.
//
//  The invariant these tests lock in: **decoded newline structure and
//  scalar content must survive a round trip for every encoding the app
//  claims to read.** The newline assertions matter as much as the text
//  assertions — they are what the minimap symptom actually was.
//

import XCTest
@testable import Editorio

final class FileEncodingDetectorTests: XCTestCase {

    // MARK: - Helpers

    /// Legacy codepages addressed via CFStringEncodings (no
    /// `String.Encoding` constants exist for these).
    private func legacy(_ encoding: CFStringEncodings) -> String.Encoding {
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(encoding.rawValue)))
    }

    private var gb18030: String.Encoding { legacy(.GB_18030_2000) }
    private var big5: String.Encoding { legacy(.big5) }
    private var eucKR: String.Encoding { legacy(.EUC_KR) }
    private var eucJP: String.Encoding { legacy(.EUC_JP) }

    /// Encodes `text` in `encoding`, decodes it back through the
    /// detector, and asserts the text and its newline count survived.
    private func assertRoundTrip(_ text: String,
                                 in encoding: String.Encoding,
                                 _ label: String,
                                 file: StaticString = #filePath,
                                 line: UInt = #line) {
        guard let data = text.data(using: encoding) else {
            return XCTFail("\(label): fixture could not be encoded", file: file, line: line)
        }
        guard let (decoded, _) = FileEncodingDetector.decode(data) else {
            return XCTFail("\(label): detector returned nil", file: file, line: line)
        }
        XCTAssertEqual(decoded, text, "\(label): decoded text must match the original",
                       file: file, line: line)
        XCTAssertEqual(decoded.filter { $0 == "\n" }.count,
                       text.filter { $0 == "\n" }.count,
                       "\(label): newlines must survive — losing them is the "
                       + "'empty editor / dense minimap band' symptom",
                       file: file, line: line)
    }

    // MARK: - GBK / GB18030 (the reported defect)

    /// The exact fixture from the bug report:
    /// `printf '中文测试\n第二行内容\n' | iconv -f UTF-8 -t GBK`
    func test_gbk_reportedFixture_decodesCorrectly() {
        assertRoundTrip("中文测试\n第二行内容\n", in: gb18030, "GBK reported fixture")
    }

    /// Short input is the hard case: there are barely any bytes for a
    /// statistical detector to work with, and this is the sample that
    /// exposed a wrong ICU configuration during development.
    func test_gbk_shortInput_decodesCorrectly() {
        assertRoundTrip("你好\n", in: gb18030, "GBK short")
    }

    func test_gbk_multiLine_decodesCorrectly() {
        assertRoundTrip("中文文档标题\n这是第二行的内容测试\n第三行也有中文字符\n",
                        in: gb18030, "GBK multi-line")
    }

    /// Markdown syntax mixed with CJK — the realistic case for this app.
    func test_gbk_markdownMixed_decodesCorrectly() {
        assertRoundTrip("# 标题 Title\n\n正文 body text\n", in: gb18030, "GBK markdown")
    }

    /// Direct assertion of the defect: the decoded text must NOT be the
    /// Latin-1 mojibake the old ladder produced.
    func test_gbk_doesNotProduceMojibake() {
        let text = "中文测试\n第二行内容\n"
        guard let data = text.data(using: gb18030),
              let (decoded, encoding) = FileEncodingDetector.decode(data) else {
            return XCTFail("GBK fixture unavailable")
        }
        XCTAssertFalse(decoded.contains("Ö"), "Latin-1 mojibake signature must not appear")
        XCTAssertNotEqual(encoding, .isoLatin1, "GBK must not be misdetected as Latin-1")
        XCTAssertNotEqual(encoding, .utf16, "GBK must not be misdetected as UTF-16")
    }

    // MARK: - Other legacy CJK codepages

    func test_big5_decodesCorrectly() {
        assertRoundTrip("繁體中文測試\n第二行\n", in: big5, "Big5")
    }

    func test_eucKR_decodesCorrectly() {
        assertRoundTrip("한국어 테스트\n둘째 줄\n", in: eucKR, "EUC-KR")
    }

    func test_eucJP_decodesCorrectly() {
        assertRoundTrip("日本語テスト\n二行目\n", in: eucJP, "EUC-JP")
    }

    func test_shiftJIS_decodesCorrectly() {
        assertRoundTrip("日本語テスト\n二行目\n", in: .shiftJIS, "Shift-JIS")
    }

    // MARK: - UTF-8 fast path must be unaffected

    func test_utf8_ascii_usesUTF8FastPath() {
        let text = "hello world\nsecond line\n"
        guard let (decoded, encoding) = FileEncodingDetector.decode(text.data(using: .utf8)!) else {
            return XCTFail("UTF-8 decode returned nil")
        }
        XCTAssertEqual(decoded, text)
        XCTAssertEqual(encoding, .utf8, "Plain ASCII must take the UTF-8 fast path")
    }

    func test_utf8_cjk_staysUTF8() {
        let text = "中文内容\n第二行\n"
        guard let (decoded, encoding) = FileEncodingDetector.decode(text.data(using: .utf8)!) else {
            return XCTFail("UTF-8 CJK decode returned nil")
        }
        XCTAssertEqual(decoded, text)
        XCTAssertEqual(encoding, .utf8,
                       "Valid UTF-8 CJK must be detected as UTF-8, not a legacy codepage")
    }

    func test_utf8_emoji_staysUTF8() {
        let text = "emoji 🎉 test\nsecond\n"
        guard let (decoded, encoding) = FileEncodingDetector.decode(text.data(using: .utf8)!) else {
            return XCTFail("UTF-8 emoji decode returned nil")
        }
        XCTAssertEqual(decoded, text)
        XCTAssertEqual(encoding, .utf8)
    }

    // MARK: - BOM handling (authoritative, and stripped from content)

    func test_utf8BOM_isHonouredAndStripped() {
        let text = "bom text\nline two\n"
        let data = Data([0xEF, 0xBB, 0xBF]) + text.data(using: .utf8)!
        guard let (decoded, _) = FileEncodingDetector.decode(data) else {
            return XCTFail("UTF-8 BOM decode returned nil")
        }
        XCTAssertEqual(decoded, text, "BOM must not leak into document content")
        XCTAssertFalse(decoded.hasPrefix("\u{FEFF}"), "U+FEFF must be stripped")
    }

    func test_utf16LEBOM_isHonouredAndStripped() {
        let text = "utf16 le\nline two\n"
        let data = Data([0xFF, 0xFE]) + text.data(using: .utf16LittleEndian)!
        guard let (decoded, encoding) = FileEncodingDetector.decode(data) else {
            return XCTFail("UTF-16LE BOM decode returned nil")
        }
        XCTAssertEqual(decoded, text)
        XCTAssertEqual(FileEncodingDetector.displayName(encoding), "UTF-16 LE")
        XCTAssertFalse(decoded.hasPrefix("\u{FEFF}"), "U+FEFF must be stripped")
    }

    func test_utf16BEBOM_isHonouredAndStripped() {
        let text = "utf16 be\nline two\n"
        let data = Data([0xFE, 0xFF]) + text.data(using: .utf16BigEndian)!
        guard let (decoded, encoding) = FileEncodingDetector.decode(data) else {
            return XCTFail("UTF-16BE BOM decode returned nil")
        }
        XCTAssertEqual(decoded, text)
        XCTAssertEqual(FileEncodingDetector.displayName(encoding), "UTF-16 BE")
        XCTAssertFalse(decoded.hasPrefix("\u{FEFF}"), "U+FEFF must be stripped")
    }

    // MARK: - Single-byte legacy content

    func test_latin1Accents_decodeWithoutLoss() {
        let text = "Café naïve\nrésumé\n"
        guard let data = text.data(using: .isoLatin1),
              let (decoded, _) = FileEncodingDetector.decode(data) else {
            return XCTFail("Latin-1 fixture unavailable")
        }
        XCTAssertEqual(decoded, text, "Accented Latin-1 must survive detection")
    }

    // MARK: - Damaged UTF-8

    func test_damagedUTF8_keepsValidCharacters() {
        var data = "Grüße 中文 ok\n".data(using: .utf8)!
        data.append(contentsOf: [0xE4, 0xB8])  // a cut 3-byte sequence
        data.append("tail ü €\n".data(using: .utf8)!)
        guard let (decoded, encoding) = FileEncodingDetector.decode(data) else { return XCTFail("decode failed") }
        XCTAssertEqual(decoded, "Grüße 中文 ok\n\u{F7E4}\u{F7B8}tail ü €\n")
        XCTAssertEqual(FileEncodingDetector.encode(decoded, as: encoding), data, "a save writes the damaged bytes back")
    }

    func test_strayContinuationBytes_keepValidCharactersAndBytes() {
        var data = Data("# Title\n".utf8)
        for _ in 0..<200 { data.append(contentsOf: [0x6F, 0x6B, 0x20, 0x80, 0x81, 0x20]) }
        data.append("€ ok\n".data(using: .utf8)!)
        guard let (decoded, encoding) = FileEncodingDetector.decode(data) else { return XCTFail("decode failed") }
        XCTAssertTrue(decoded.hasSuffix("€ ok\n"), "valid characters must not be garbled")
        XCTAssertEqual(FileEncodingDetector.encode(decoded, as: encoding), data)
    }

    func test_windows1251_isNotTakenForDamagedUTF8() {
        let text = String(repeating: "Это длинный текст «ПРИМЕР» с буквами Ё и ё. ", count: 50)
        guard let data = text.data(using: .windowsCP1251),
              let (decoded, _) = FileEncodingDetector.decode(data) else { return XCTFail("fixture unavailable") }
        XCTAssertEqual(decoded, text)
    }

    // MARK: - Save round-trip fidelity

    /// `MarkdownDocument.write(to:ofType:)` re-encodes with the
    /// `fileEncoding` this detector returned, so detection must be
    /// byte-stable: decode → re-encode must reproduce the input bytes.
    /// Otherwise opening and saving a GBK file silently rewrites it.
    func test_detectedEncoding_reEncodesToIdenticalBytes() {
        let cases: [(String, String, String.Encoding)] = [
            ("GBK", "中文测试\n第二行内容\n", gb18030),
            ("Big5", "繁體中文測試\n第二行\n", big5),
            ("EUC-KR", "한국어 테스트\n둘째 줄\n", eucKR),
            ("Shift-JIS", "日本語テスト\n", .shiftJIS),
        ]
        for (label, text, encoding) in cases {
            guard let original = text.data(using: encoding),
                  let (decoded, detected) = FileEncodingDetector.decode(original) else {
                XCTFail("\(label): fixture unavailable")
                continue
            }
            guard let reEncoded = decoded.data(using: detected) else {
                XCTFail("\(label): detected encoding cannot re-encode the content — "
                        + "saving would corrupt the file")
                continue
            }
            XCTAssertEqual(reEncoded, original,
                           "\(label): save round-trip must reproduce the original bytes")
        }
    }

    // MARK: - Degenerate input

    func test_emptyData_decodesToEmptyString() {
        guard let (decoded, _) = FileEncodingDetector.decode(Data()) else {
            return XCTFail("Empty data should decode, not fail")
        }
        XCTAssertEqual(decoded, "", "Empty file must yield empty content, never nil")
    }

    // MARK: - File-based entry point

    func test_decodeFile_readsGBKFromDisk() throws {
        let text = "中文测试\n第二行内容\n"
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("editorio-gbk-\(UUID().uuidString).md")
        try XCTUnwrap(text.data(using: gb18030)).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let (decoded, _) = try FileEncodingDetector.decodeFile(at: url)
        XCTAssertEqual(decoded, text, "URL read path must decode GBK correctly")
        XCTAssertEqual(decoded.filter { $0 == "\n" }.count, 2,
                       "Both lines must be present after reading from disk")
    }

    // MARK: - A save without a change gives the same bytes

    private func assertRoundTrip(_ data: Data, _ text: String?, _ name: String, line: UInt = #line) {
        guard let (content, encoding) = FileEncodingDetector.decode(data) else { return XCTFail("decode failed", line: line) }
        if let text { XCTAssertTrue((content as NSString).isEqual(to: text), "read \(content.debugDescription)", line: line) }
        XCTAssertEqual(FileEncodingDetector.displayName(encoding), name, line: line)
        XCTAssertEqual(FileEncodingDetector.encode(content, as: encoding), data, line: line)
    }

    func test_utf8Mark_isWrittenBack() {
        let mark = Data([0xEF, 0xBB, 0xBF])
        assertRoundTrip(mark + Data("# Titel ü\r\n".utf8), "# Titel ü\r\n", "UTF-8 with BOM")
        assertRoundTrip(mark, "", "UTF-8 with BOM")
        assertRoundTrip(mark + mark + Data("two".utf8), "\u{FEFF}two", "UTF-8 with BOM")
    }

    func test_utf32_opensByItsMark() throws {
        let text = "編 😀 ü\n"
        assertRoundTrip(Data([0xFF, 0xFE, 0, 0]) + text.data(using: .utf32LittleEndian)!, text, "UTF-32 LE")
        let bigEndian = Data([0, 0, 0xFE, 0xFF]) + text.data(using: .utf32BigEndian)!
        assertRoundTrip(bigEndian, text, "UTF-32 BE")
        let cut = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try bigEndian.dropLast(2).write(to: cut)
        defer { try? FileManager.default.removeItem(at: cut) }
        XCTAssertThrowsError(try FileEncodingDetector.decodeFile(at: cut), "a save would lose its last bytes")
        XCTAssertFalse(BinaryDetector.isBinary(Data([0, 0, 0xFE, 0xFF, 0, 0, 0, 0x41])))
    }

    func test_damagedUTF16_keepsItsBytes() {
        let mark = Data([0xFF, 0xFE]), text = "a😀\n".data(using: .utf16LittleEndian)!
        assertRoundTrip(mark + text + Data([0x78]), "a😀\n", "UTF-16 LE (invalid bytes)")
        assertRoundTrip(mark + Data([0x3D, 0xD8]) + text, nil, "UTF-16 LE (invalid bytes)")
        let ownMark = "\u{10F001}".data(using: .utf16LittleEndian)!
        assertRoundTrip(mark + ownMark + Data([0x00, 0xDC]) + text, nil, "UTF-16 LE (invalid bytes)")
        assertRoundTrip(Data([0xFE, 0xFF, 0xD8, 0x3D, 0x00, 0x41, 0x42]), nil, "UTF-16 BE (invalid bytes)")
    }

    func test_damagedUTF8_withAPrivateUseCharacter_keepsItsBytes() {
        assertRoundTrip(Data("日本語 \u{F7E9} ".utf8) + Data([0xE9]) + Data(" 日本語".utf8), nil, "UTF-8 (invalid bytes)")
    }

    // MARK: - Encodings that the system takes for others

    private func encoding(_ value: CFStringEncodings) -> String.Encoding {
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(value.rawValue)))
    }

    func test_oldEncodings_areTold() throws {
        let russian = "Все люди рождаются свободными и равными в своём достоинстве и правах.\n"
        let hebrew = "כל בני אדם נולדו בני חורין ושווים בערכם ובזכויותיהם.\n"
        let french = "Tous les êtres humains naissent libres et égaux en dignité et en droits. Ils sont doués de raison, à côté du château.\n"
        for (text, wanted) in [(russian, encoding(.KOI8_R)), (russian, .windowsCP1251), (hebrew, encoding(.windowsHebrew)),
                               (french, .macOSRoman), ("日本語のテキスト abc\n", .iso2022JP)] {
            let data = try XCTUnwrap(text.data(using: wanted))
            let (content, _) = try XCTUnwrap(FileEncodingDetector.decode(data))
            XCTAssertEqual(content, text)
        }
        let (content, _) = try XCTUnwrap(FileEncodingDetector.decode(try XCTUnwrap(french.data(using: .windowsCP1252))))
        XCTAssertEqual(content, french)
    }
}
