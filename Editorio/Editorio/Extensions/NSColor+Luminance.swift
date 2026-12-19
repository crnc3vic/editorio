//
//  NSColor+Luminance.swift
//  Editorio
//
//  Created on 2026-02-09.
//

import Cocoa

extension NSColor {
    
    /// Relative luminance per ITU-R BT.709.
    /// Returns 0.0 (pure black) to 1.0 (pure white).
    /// Falls back to 0.5 if color cannot be converted to sRGB.
    var luminance: CGFloat {
        guard let rgb = usingColorSpace(.sRGB) else { return 0.5 }
        return 0.2126 * rgb.redComponent
             + 0.7152 * rgb.greenComponent
             + 0.0722 * rgb.blueComponent
    }
    
    /// Convenience: true if luminance < 0.5.
    var isDark: Bool { luminance < 0.5 }
    
    // MARK: - Hex Conversion
    
    /// Returns the color as a 6-digit hex string (e.g. "#2E3440").
    /// Falls back to "#808080" if the color can't be converted to sRGB.
    var hexString: String {
        guard let rgb = usingColorSpace(.sRGB) else { return "#808080" }
        let r = Int(round(rgb.redComponent * 255))
        let g = Int(round(rgb.greenComponent * 255))
        let b = Int(round(rgb.blueComponent * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }
    
    /// Creates an NSColor from a 6-digit hex string (e.g. "#2E3440").
    /// Returns nil if the string is invalid.
    convenience init?(hex: String) {
        var hexString = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if hexString.hasPrefix("#") {
            hexString = String(hexString.dropFirst())
        }
        guard hexString.count == 6 else { return nil }
        
        var rgbValue: UInt64 = 0
        guard Scanner(string: hexString).scanHexInt64(&rgbValue) else { return nil }
        
        let r = CGFloat((rgbValue >> 16) & 0xFF) / 255.0
        let g = CGFloat((rgbValue >> 8) & 0xFF) / 255.0
        let b = CGFloat(rgbValue & 0xFF) / 255.0
        
        self.init(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }
}
