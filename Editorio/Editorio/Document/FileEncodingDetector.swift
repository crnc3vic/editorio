//
//  FileEncodingDetector.swift
//  Editorio
//
//  Created on 2026-08-23 — Batch A of the App Store feedback fixes
//  (fix A4: legacy CJK encodings destroyed at read time).
//
//  Owns ALL encoding detection for document loading. Extracted from
//  `MarkdownDocument.read(from:)` (URL path) / `read(from:ofType:)`,
//  which each carried their own divergent probe ladder.
//
//  ## Why the old ladder corrupted GBK files
//
//  The previous order was UTF-8 → UTF-16 → isoLatin1 → macOSRoman.
//  Both of those fallbacks are effectively total functions over
//  arbitrary bytes, so a GBK file never reached a smarter probe:
//
//   * `String(data:encoding:.utf16)` treats BOM-less input as
//     UTF-16BE/LE and accepts most even-length byte sequences.
//     Measured on real GBK fixtures: 4 of 6 falsely accepted, every
//     one decoding to newline-free CJK garbage.
//   * `.isoLatin1` accepts *every* byte sequence, producing the
//     classic "ÖÐÎÄ²âÊÔ" mojibake for the remainder.
//
//  Either way the newline scalars disappear, which is precisely the
//  reported symptom: the editor looks empty and the minimap collapses
//  into one dense band because the document is a single huge line.
//
//  The fix is ordering, not new probes: byte-order marks are authoritative and
//  checked first, then ICU's statistical detector (which knows
//  GB18030/Big5/Shift-JIS/EUC-KR), and only then the legacy guesses.
//  Bare UTF-16 is now LAST precisely because it accepts almost
//  anything.
//

import Foundation

/// Detects the text encoding of file data and decodes it.
///
/// Pure and side-effect-free: every entry point takes bytes and
/// returns `(String, String.Encoding)`. The returned encoding is
/// what the caller stores as `fileEncoding` so a later save
/// round-trips the file in its original encoding.
enum FileEncodingDetector {

    /// Encodings tried after ICU declines, in ascending order of
    /// promiscuity. Every entry here is a total (or near-total)
    /// function over arbitrary bytes, so this ladder can only ever be
    /// a last resort — reaching it means detection genuinely failed.
    ///
    /// Bare `.utf16` is LAST on purpose. Foundation decodes BOM-less
    /// even-length input as UTF-16BE/LE, so it falsely accepts most
    /// GBK files (measured: 4 of 6 real GBK samples) and produces
    /// newline-free CJK garbage. Placing it ahead of ICU — as the
    /// pre-fix ladder did — is the whole defect.
    private static let fallbackEncodings: [String.Encoding] = [
        .isoLatin1, .macOSRoman, .utf16,
    ]

    /// Decodes `data`, returning the text and the encoding used.
    ///
    /// Precedence:
    ///  1. **ISO-2022-JP**: its bytes are all ASCII, so it would pass as UTF-8.
    ///     Only its escape sequences tell it apart.
    ///  2. **UTF-8**: the overwhelmingly common case.
    ///  3. **UTF-32 and UTF-16 by their byte-order mark**: authoritative;
    ///     never overridden by a statistical guess.
    ///  4. **ICU statistical detection**: identifies GB18030 (a
    ///     superset of GBK), Big5, Shift-JIS, EUC-JP/KR. A single-byte guess
    ///     goes through `SingleByteGuess`, which knows encodings that ICU
    ///     confuses.
    ///  5. **Legacy fallbacks**: isoLatin1, macOSRoman, bare
    ///     UTF-16. UTF-16 is deliberately last: BOM-less UTF-16
    ///     accepts virtually any even-length input and would
    ///     otherwise re-introduce the GBK corruption this type exists
    ///     to prevent.
    ///
    /// - Returns: `nil` only when every strategy fails, which for
    ///   single-byte fallbacks is practically unreachable. Callers
    ///   still handle it so a corrupt read surfaces as an error
    ///   rather than silent empty content.
    static func decode(_ data: Data) -> (content: String, encoding: String.Encoding)? {
        if let content = decodeISO2022JP(data) { return (content, .iso2022JP) }
        if let result = decodeUTF8(data) { return result }
        if let result = MarkedUnicode.decode(data) { return result }
        // Damaged UTF-32: ICU drops the bytes that it cannot read, and a save would lose them.
        if data.starts(with: [0, 0, 0xFE, 0xFF]) { return nil }

        // A single-byte legacy guess (or none) for a file that is UTF-8 with
        // damaged bytes would garble every valid multi-byte character; such a
        // file decodes as UTF-8 that keeps each damaged byte (saved back as is).
        let icu = decodeUsingICU(data)
        let isSingleByteGuess = icu.map { isSingleByte($0.1) } ?? true
        if isSingleByteGuess, BrokenUTF8.isLikely(data) {
            return (BrokenUTF8.decodeKeepingBytes(data), BrokenUTF8.encoding)
        }
        if isSingleByteGuess, let better = SingleByteGuess.better(than: icu?.1, for: data),
           let content = String(data: data, encoding: better) {
            return (content, better)
        }
        if let (content, encoding) = icu {
            return (content, encoding)
        }

        for encoding in fallbackEncodings {
            if let content = String(data: data, encoding: encoding) {
                return (content, encoding)
            }
        }

        return nil
    }

    /// Memory-mapped convenience wrapper used by the URL read path.
    /// `.alwaysMapped` avoids a redundant copy of the file bytes.
    static func decodeFile(at url: URL) throws -> (content: String, encoding: String.Encoding) {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        if let result = decode(data) { return result }

        // Last resort: let Foundation try, and surface its error if it
        // cannot manage either.
        var usedEncoding: String.Encoding = .utf8
        let content = try String(contentsOf: url, usedEncoding: &usedEncoding)
        return (content, usedEncoding)
    }

    // MARK: - Strategies

    /// Strict UTF-8. The mark is taken off here, and not by Foundation: some
    /// releases of macOS drop a leading U+FEFF and others keep it. A second mark is text.
    private static func decodeUTF8(_ data: Data) -> (String, String.Encoding)? {
        let mark = MarkedUnicode.utf8Mark
        guard data.starts(with: mark) else { return String(data: data, encoding: .utf8).map { ($0, .utf8) } }
        var rest = data.dropFirst(mark.count)
        var extraMarks = 0
        while rest.starts(with: mark) { rest = rest.dropFirst(mark.count); extraMarks += 1 }
        guard let content = String(data: rest, encoding: .utf8) else { return nil }
        return (String(repeating: "\u{FEFF}", count: extraMarks) + content, MarkedUnicode.utf8WithMark)
    }

    /// Text that switches to Japanese by an escape sequence (ESC $ @ or ESC $ B), if a save gives the same bytes.
    private static func decodeISO2022JP(_ data: Data) -> String? {
        guard [0x40, 0x42].contains(where: { data.range(of: Data([0x1B, 0x24, $0])) != nil }),
              let content = String(data: data, encoding: .iso2022JP),
              content.data(using: .iso2022JP) == data else { return nil }
        return content
    }

    /// ICU-backed statistical detection. This is the probe that
    /// correctly classifies GBK/GB18030 instead of letting BOM-less
    /// UTF-16 swallow it. Also covers Big5, Shift-JIS, EUC-JP/KR.
    ///
    /// **No `suggestedEncodingsKey` hints are passed, deliberately.**
    /// Measured on real fixtures (2026-08-23): supplying a candidate
    /// list makes ICU return `.isoLatin1` with a nil converted string
    /// for short GBK input (`"你好\n"`, 5 bytes) instead of GB18030,
    /// because a single-byte encoding "validly" decodes any byte
    /// sequence and short samples give the statistics nothing to work
    /// with. Hint-free detection classified 11/11 fixtures correctly
    /// across GBK/Big5/EUC-KR/EUC-JP/Shift-JIS/Latin-1/UTF-8; the
    /// hinted variant failed the short-GBK case. Do not "improve"
    /// this by adding hints back without re-running that matrix.
    ///
    /// `usedLossyConversion` is rejected on purpose: a lossy decode
    /// means substitution characters were produced, which is exactly
    /// the silent-corruption outcome being fixed. Failing here lets
    /// the caller fall through to the legacy probes.
    private static func decodeUsingICU(_ data: Data) -> (String, String.Encoding)? {
        var converted: NSString?
        var lossy: ObjCBool = false
        let raw = NSString.stringEncoding(
            for: data,
            encodingOptions: [:],
            convertedString: &converted,
            usedLossyConversion: &lossy
        )

        guard raw != 0, !lossy.boolValue, let content = converted as String? else { return nil }
        return (content, String.Encoding(rawValue: raw))
    }

    /// Status-bar name of `encoding`.
    static func displayName(_ encoding: String.Encoding) -> String {
        switch encoding {
        case .utf8: return "UTF-8"
        case BrokenUTF8.encoding: return "UTF-8 (invalid bytes)"
        case let marked where MarkedUnicode.isMarked(marked): return MarkedUnicode.displayName(marked)
        case .utf16: return "UTF-16"
        case .utf16BigEndian: return "UTF-16 BE"
        case .utf16LittleEndian: return "UTF-16 LE"
        case .ascii: return "ASCII"
        case .isoLatin1: return "Latin-1"
        case .macOSRoman: return "MacRoman"
        default: return String.localizedName(of: encoding)
        }
    }

    private static func isSingleByte(_ encoding: String.Encoding) -> Bool {
        CFStringGetMaximumSizeForEncoding(1, CFStringConvertNSStringEncodingToEncoding(encoding.rawValue)) == 1
    }

    /// `content` in `encoding` for saving. Whatever decoding took off (a byte-order
    /// mark) or could not read (damaged bytes) is written back.
    static func encode(_ content: String, as encoding: String.Encoding) -> Data? {
        if encoding == BrokenUTF8.encoding { return BrokenUTF8.encodeKeepingBytes(content) }
        if MarkedUnicode.isMarked(encoding) { return MarkedUnicode.encode(content, as: encoding) }
        return content.data(using: encoding)
    }
}
