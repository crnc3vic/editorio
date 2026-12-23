//
//  driver.swift
//  The hands and eyes of the VM tests. It runs inside the VM, reads one JSON request per
//  line and answers with one JSON line. Input is posted as real mouse, wheel and key events;
//  the state is read back through the accessibility tree, the screen and the pasteboard.
//

import AppKit
import ApplicationServices
import Carbon
import PDFKit
import Vision

typealias JSON = [String: Any]

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ text: String) { description = text }
}

func number(_ request: JSON, _ key: String, _ fallback: Double? = nil) throws -> Double {
    if let value = request[key] as? NSNumber { return value.doubleValue }
    if let fallback { return fallback }
    throw Failure("missing number '\(key)'")
}

func string(_ request: JSON, _ key: String, _ fallback: String? = nil) throws -> String {
    if let value = request[key] as? String { return value }
    if let fallback { return fallback }
    throw Failure("missing text '\(key)'")
}

func pause(_ seconds: Double) { usleep(UInt32(seconds * 1_000_000)) }

// MARK: - Accessibility

/// Every element that a `tree` answer named, by its number. A number stays good after a newer answer.
var elements: [Int: AXUIElement] = [:]
var nextElement = 0

func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

func plain(_ value: AnyObject?, limit: Int = 400) -> Any? {
    guard let value else { return nil }
    if CFGetTypeID(value) == AXValueGetTypeID() {
        let boxed = value as! AXValue
        var range = CFRange(), rect = CGRect.zero, point = CGPoint.zero, size = CGSize.zero
        if AXValueGetValue(boxed, .cfRange, &range) { return [range.location, range.length] }
        if AXValueGetValue(boxed, .cgRect, &rect) { return box(rect) }
        if AXValueGetValue(boxed, .cgPoint, &point) { return [Double(point.x), Double(point.y)] }
        if AXValueGetValue(boxed, .cgSize, &size) { return [Double(size.width), Double(size.height)] }
        return nil
    }
    if let text = value as? String { return limit > 0 ? String(text.prefix(limit)) : text }
    if let number = value as? NSNumber { return number }
    if let text = value as? NSAttributedString { return text.string }
    if let url = value as? URL { return url.absoluteString }
    if let list = value as? [AnyObject] { return list.compactMap { plain($0, limit: limit) } }
    return nil
}

func box(_ rect: CGRect) -> [Double] { [rect.minX, rect.minY, rect.width, rect.height].map { Double($0) } }

func element(_ request: JSON) throws -> AXUIElement {
    let index = Int(try number(request, "id"))
    guard let found = elements[index] else { throw Failure("no element \(index)") }
    return found
}

func tree(_ request: JSON) throws -> JSON {
    let root: AXUIElement
    if request["id"] != nil {
        root = try element(request)
    } else {
        root = AXUIElementCreateApplication(pid_t(try number(request, "pid")))
        if elements.count > 100_000 { elements = elements.filter { $0.key > nextElement - 50_000 } }
    }
    AXUIElementSetMessagingTimeout(root, Float(try number(request, "timeout", 10)))
    let skipped = Set(request["skip"] as? [String] ?? [])
    let limit = Int(try number(request, "max", 1500))
    let childLimit = Int(try number(request, "children", 250))
    var nodes: [JSON] = []
    var queue: [(AXUIElement, Int, Int)] = [(root, -1, 0)]
    let names = [kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXIdentifierAttribute,
                 kAXEnabledAttribute, kAXFocusedAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXHelpAttribute,
                 kAXSelectedAttribute, kAXMainAttribute, kAXMenuItemMarkCharAttribute]
    let keys = ["role", "subrole", "title", "label", "ident", "enabled", "focused", "pos", "size", "help", "selected", "main", "mark"]
    var first = true
    while !queue.isEmpty, nodes.count < limit {
        let (item, parent, depth) = queue.removeLast()
        var values: CFArray?
        let status = AXUIElementCopyMultipleAttributeValues(item, names as CFArray, AXCopyMultipleAttributeOptions(), &values)
        if first, status != .success { throw Failure("accessibility error \(status.rawValue)") }
        first = false
        var node: JSON = ["id": nextElement, "parent": parent, "depth": depth]
        for (key, value) in zip(keys, (values as? [AnyObject]) ?? []) {
            if let value = plain(value), (value as? String) != "" { node[key] = value }
        }
        let role = node["role"] as? String ?? ""
        if role == "AXTextArea" {
            node["count"] = plain(attribute(item, kAXNumberOfCharactersAttribute))
        } else if let value = plain(attribute(item, kAXValueAttribute)) {
            node["value"] = value
        }
        let index = nextElement
        elements[index] = item
        nextElement += 1
        nodes.append(node)
        if skipped.contains(role) { continue }
        var total: CFIndex = 0
        AXUIElementGetAttributeValueCount(item, kAXChildrenAttribute as CFString, &total)
        guard total > 0 else { continue }
        if role == "AXTextArea" {  // its open context menu, and not its hundreds of links and images
            var last: CFArray?
            AXUIElementCopyAttributeValues(item, kAXChildrenAttribute as CFString, total - 1, 1, &last)
            for child in (last as? [AXUIElement]) ?? [] where attribute(child, kAXRoleAttribute) as? String == "AXMenu" { queue.append((child, index, depth + 1)) }
            continue
        }
        var children: CFArray?
        AXUIElementCopyAttributeValues(item, kAXChildrenAttribute as CFString, 0, min(total, childLimit), &children)
        for child in ((children as? [AXUIElement]) ?? []).reversed() { queue.append((child, index, depth + 1)) }
    }
    return ["nodes": nodes, "more": !queue.isEmpty]
}

func parameterized(_ element: AXUIElement, _ name: String, _ value: AnyObject) throws -> Any {
    var result: CFTypeRef?
    let status = AXUIElementCopyParameterizedAttributeValue(element, name as CFString, value, &result)
    guard status == .success else { throw Failure("\(name): accessibility error \(status.rawValue)") }
    return plain(result, limit: 0) ?? NSNull()
}

func rangeValue(_ request: JSON) throws -> AXValue {
    var range = CFRange(location: Int(try number(request, "location")), length: Int(try number(request, "length")))
    return AXValueCreate(.cfRange, &range)!
}

// MARK: - Input

let source = CGEventSource(stateID: .hidSystemState)
var pointer = CGPoint(x: 5, y: 500)

let modifierFlags: [String: CGEventFlags] = ["cmd": .maskCommand, "shift": .maskShift, "opt": .maskAlternate, "ctrl": .maskControl,
                                             "fn": .maskSecondaryFn]
let modifierKeys: [String: CGKeyCode] = ["cmd": 55, "shift": 56, "opt": 58, "ctrl": 59, "fn": 63]
let namedKeys: [String: CGKeyCode] = ["return": 36, "tab": 48, "space": 49, "delete": 51, "escape": 53, "left": 123, "right": 124,
                                      "down": 125, "up": 126, "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
                                      "forwarddelete": 117, "f5": 96, "eisu": 102, "kana": 104]
let letterKeys: [Character: CGKeyCode] = {
    var map: [Character: CGKeyCode] = [:]
    for (character, code) in zip("asdfhgzxcv", 0...9) { map[character] = CGKeyCode(code) }
    for (character, code) in zip("bqweryt123465=97-80]ou[ip", 11...35) { map[character] = CGKeyCode(code) }
    for (character, code) in zip("lj'k;\\,/nm.", 37...47) { map[character] = CGKeyCode(code) }
    map["`"] = 50
    map[" "] = 49
    return map
}()
let shifted: [Character: Character] = Dictionary(uniqueKeysWithValues: zip("!@#$%^&*()_+{}|:\"<>?~", "1234567890-=[]\\;',./`"))

func post(_ event: CGEvent?) { event?.post(tap: .cghidEventTap) }

func flags(_ request: JSON) -> CGEventFlags {
    (request["mods"] as? [String] ?? []).reduce(into: CGEventFlags()) { $0.formUnion(modifierFlags[$1] ?? []) }
}

func press(_ code: CGKeyCode, _ mods: [String], times: Int = 1) {
    var held = CGEventFlags()
    for name in mods {
        held.formUnion(modifierFlags[name] ?? [])
        let event = CGEvent(keyboardEventSource: source, virtualKey: modifierKeys[name] ?? 0, keyDown: true)
        event?.flags = held
        post(event)
    }
    let moves = (115...126).contains(code) && code != 118 && code != 120 && code != 122
    let extra: CGEventFlags = moves ? [.maskSecondaryFn, .maskNumericPad] : []
    for round in 0..<times {
        if round > 0 { pause(0.03) }  // as a held key repeats
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
            event?.flags = held.union(extra)
            post(event)
            pause(0.004)
        }
    }
    for name in mods.reversed() {
        held.subtract(modifierFlags[name] ?? [])
        let event = CGEvent(keyboardEventSource: source, virtualKey: modifierKeys[name] ?? 0, keyDown: false)
        event?.flags = held
        post(event)
    }
}

/// Characters of the US keyboard go through their own keys, so an input method sees them. The rest arrive as text.
func type(_ text: String, delay: Double) {
    for character in text {
        let lower = Character(character.lowercased())
        if character == "\n" {
            press(36, [])
        } else if character == "\t" {
            press(48, [])
        } else if let code = letterKeys[character] {
            press(code, [])
        } else if let base = shifted[character] ?? (character.isUppercase ? lower : nil), let code = letterKeys[base] {
            press(code, ["shift"])
        } else {
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                let units = Array(String(character).utf16)
                event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                post(event)
            }
        }
        pause(delay)
    }
}

func mouse(_ kind: CGEventType, _ point: CGPoint, _ flags: CGEventFlags = [], clicks: Int = 1, right: Bool = false) {
    let event = CGEvent(mouseEventSource: source, mouseType: kind, mouseCursorPosition: point, mouseButton: right ? .right : .left)
    event?.flags = flags
    event?.setIntegerValueField(.mouseEventClickState, value: Int64(clicks))
    post(event)
    pointer = point
}

func glide(to point: CGPoint, _ kind: CGEventType, _ flags: CGEventFlags, steps: Int, seconds: Double) {
    let start = pointer
    for step in 1...max(1, steps) {
        let part = CGFloat(step) / CGFloat(max(1, steps))
        mouse(kind, CGPoint(x: start.x + (point.x - start.x) * part, y: start.y + (point.y - start.y) * part), flags)
        pause(seconds / Double(max(1, steps)))
    }
}

func click(_ request: JSON) throws {
    let point = CGPoint(x: try number(request, "x"), y: try number(request, "y"))
    let right = request["right"] as? Bool ?? false
    let held = flags(request)
    glide(to: point, .mouseMoved, held, steps: 4, seconds: 0.04)
    for click in 1...Int(try number(request, "count", 1)) {
        mouse(right ? .rightMouseDown : .leftMouseDown, point, held, clicks: click, right: right)
        pause(0.03)
        mouse(right ? .rightMouseUp : .leftMouseUp, point, held, clicks: click, right: right)
        pause(0.04)
    }
}

func drag(_ request: JSON) throws {
    let points = (request["points"] as? [[Double]] ?? []).map { CGPoint(x: $0[0], y: $0[1]) }
    guard let first = points.first, points.count > 1 else { throw Failure("a drag needs two points") }
    let held = flags(request)
    glide(to: first, .mouseMoved, held, steps: 4, seconds: 0.04)
    mouse(.leftMouseDown, first, held)
    pause(try number(request, "hold", 0.15))
    let steps = Int(try number(request, "steps", 30))
    for point in points.dropFirst() { glide(to: point, .leftMouseDragged, held, steps: steps, seconds: try number(request, "seconds", 0.5)) }
    pause(try number(request, "rest", 0.15))
    if request["release"] as? Bool ?? true { mouse(.leftMouseUp, points.last!, held) }
}

func wheel(_ request: JSON) throws {
    let point = CGPoint(x: try number(request, "x"), y: try number(request, "y"))
    glide(to: point, .mouseMoved, [], steps: 2, seconds: 0.02)
    let lines = Int32(try number(request, "lines"))
    let sideways = Int32(try number(request, "sideways", 0))
    let units: CGScrollEventUnit = (request["pixels"] as? Bool ?? false) ? .pixel : .line
    for _ in 0..<Int(try number(request, "times", 1)) {
        let event = CGEvent(scrollWheelEvent2Source: source, units: units, wheelCount: 2, wheel1: -lines, wheel2: -sideways, wheel3: 0)
        event?.flags = flags(request)
        post(event)
        pause(try number(request, "gap", 0.01))
    }
}

// MARK: - Screen

func capture(_ request: JSON) throws -> CGImage {
    var area = CGRect.infinite
    if let rect = request["rect"] as? [Double] { area = CGRect(x: rect[0], y: rect[1], width: rect[2], height: rect[3]) }
    let path = NSTemporaryDirectory() + "vm-tests-capture.png"
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    var arguments = ["-x", "-t", "png"]
    if !area.isInfinite { arguments.append("-R\(area.minX),\(area.minY),\(area.width),\(area.height)") }
    task.arguments = arguments + [path]
    try task.run()
    task.waitUntilExit()
    guard let data = FileManager.default.contents(atPath: path), let image = NSBitmapImageRep(data: data)?.cgImage else {
        throw Failure("no picture: does the terminal or guest agent have the Screen Recording right?")
    }
    return image
}

func shot(_ request: JSON) throws -> JSON {
    let image = try capture(request)
    let width = min(image.width, Int(try number(request, "width", 1600)))
    let height = image.height * width / image.width
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    let data = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .jpeg, properties: [.compressionFactor: 0.7])!
    try data.write(to: URL(fileURLWithPath: try string(request, "path")))
    return [:]
}

/// Raw pixels of the pictures that `pixels` was asked to keep, for a later comparison.
var keptPixels: [String: [UInt8]] = [:]

/// Mean colour, share of pixels that differ from the commonest colour (ink), and the change against a kept picture.
func pixels(_ request: JSON) throws -> JSON {
    let image = try capture(request)
    let width = image.width, height = image.height
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    var vivid = 0  // pixels of a real colour; black or grey text on any grey has none
    var sums = [0, 0, 0], counts: [UInt32: Int] = [:], colours = Set<UInt32>()
    for offset in stride(from: 0, to: bytes.count, by: 4) {
        for channel in 0..<3 { sums[channel] += Int(bytes[offset + channel]) }
        let (red, green, blue) = (bytes[offset], bytes[offset + 1], bytes[offset + 2])
        if max(red, green, blue) - min(red, green, blue) > 60 { vivid += 1 }
        let key = UInt32(bytes[offset] >> 3) << 16 | UInt32(bytes[offset + 1] >> 3) << 8 | UInt32(bytes[offset + 2] >> 3)
        counts[key, default: 0] += 1
        colours.insert(key)
    }
    let total = width * height
    let common = counts.max { $0.value < $1.value }!
    // Ink per horizontal band, so that a caller can see where the drawing is.
    let bands = Int(try number(request, "bands", 1))
    var ink = [Int](repeating: 0, count: bands), size = [Int](repeating: 0, count: bands)
    for row in 0..<height {
        let band = row * bands / height
        for offset in stride(from: row * width * 4, to: (row + 1) * width * 4, by: 4) {
            let key = UInt32(bytes[offset] >> 3) << 16 | UInt32(bytes[offset + 1] >> 3) << 8 | UInt32(bytes[offset + 2] >> 3)
            size[band] += 1
            if key != common.key { ink[band] += 1 }
        }
    }
    var answer: JSON = ["mean": sums.map { Double($0) / Double(total) }, "ink": 1 - Double(common.value) / Double(total),
                        "colours": colours.count, "vivid": Double(vivid) / Double(total), "bands": zip(ink, size).map { Double($0) / Double(max(1, $1)) },
                        "common": [Int(common.key >> 16) << 3, Int(common.key >> 8 & 255) << 3, Int(common.key & 255) << 3]]
    if let name = request["compare"] as? String {
        guard let old = keptPixels[name], old.count == bytes.count else { throw Failure("no kept picture '\(name)' of this size") }
        var changed = 0
        for offset in stride(from: 0, to: bytes.count, by: 4)
        where (0..<3).contains(where: { abs(Int(bytes[offset + $0]) - Int(old[offset + $0])) > 24 }) { changed += 1 }
        answer["changed"] = Double(changed) / Double(total)
    }
    if let name = request["keep"] as? String { keptPixels[name] = bytes }
    return answer
}

/// The brightness (0 to 255) of each point along a vertical line, from top to bottom.
func column(_ request: JSON) throws -> JSON {
    let x = try number(request, "x"), top = try number(request, "y"), height = try number(request, "h")
    let image = try capture(["rect": [x, top, 1, height]])
    let bitmap = NSBitmapImageRep(cgImage: image)
    let values = (0..<Int(height)).map { row -> Int in
        let colour = bitmap.colorAt(x: 0, y: row * image.height / Int(height))?.usingColorSpace(.sRGB)
        return Int(255 * ((colour?.redComponent ?? 0) + (colour?.greenComponent ?? 0) + (colour?.blueComponent ?? 0)) / 3)
    }
    return ["values": values]
}

func pdf(_ request: JSON) throws -> JSON {
    guard let document = PDFDocument(url: URL(fileURLWithPath: try string(request, "path"))) else { throw Failure("no PDF there") }
    let page = document.page(at: 0)?.bounds(for: .mediaBox) ?? .zero
    return ["pages": document.pageCount, "text": document.string ?? "", "size": [Double(page.width), Double(page.height)]]
}

/// Light or dark for the whole system, as in System Settings.
func appearance(_ request: JSON) throws -> JSON {
    typealias Setter = @convention(c) (Bool) -> Void
    guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW),
          let symbol = dlsym(library, "SLSSetAppearanceThemeLegacy") else { throw Failure("this macOS has no way to set the appearance") }
    unsafeBitCast(symbol, to: Setter.self)(request["dark"] as? Bool ?? false)
    return [:]
}

func readText(_ request: JSON) throws -> JSON {
    let image = try capture(request)
    let area = request["rect"] as? [Double]
    let recognizer = VNRecognizeTextRequest()
    recognizer.recognitionLevel = .accurate
    recognizer.usesLanguageCorrection = false
    if let languages = request["languages"] as? [String] { recognizer.recognitionLanguages = languages }
    try VNImageRequestHandler(cgImage: image).perform([recognizer])
    let origin = area.map { ($0[0], $0[1], $0[2], $0[3]) } ?? (0, 0, Double(CGDisplayBounds(CGMainDisplayID()).width),
                                                              Double(CGDisplayBounds(CGMainDisplayID()).height))
    let lines: [JSON] = (recognizer.results ?? []).compactMap { result in
        guard let best = result.topCandidates(1).first else { return nil }
        let rect = result.boundingBox
        return ["text": best.string, "rect": [origin.0 + rect.minX * origin.2, origin.1 + (1 - rect.maxY) * origin.3,
                                              rect.width * origin.2, rect.height * origin.3]]
    }
    return ["lines": lines]
}

// MARK: - The rest

func shell(_ request: JSON) throws -> JSON {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/bin/bash")
    task.arguments = ["-c", try string(request, "command")]
    let output = NSTemporaryDirectory() + "vm-tests-output"
    FileManager.default.createFile(atPath: output, contents: nil)
    let file = FileHandle(forWritingAtPath: output)!
    task.standardInput = FileHandle.nullDevice
    task.standardOutput = file
    task.standardError = file
    try task.run()
    let end = Date().addingTimeInterval(try number(request, "timeout", 60))
    while task.isRunning, Date() < end { pause(0.01) }
    let late = task.isRunning
    if late { task.terminate() } else { task.waitUntilExit() }
    let data = FileManager.default.contents(atPath: output) ?? Data()
    return ["out": String(decoding: data.prefix(1_000_000), as: UTF8.self), "code": late ? -1 : Int(task.terminationStatus)]
}

func pasteboard(_ request: JSON) throws -> JSON {
    let board = NSPasteboard.general
    if let text = request["set"] as? String {
        board.clearContents()
        board.setString(text, forType: .string)
    }
    if request["clear"] as? Bool ?? false { board.clearContents() }
    let limit = Int(try number(request, "max", 200_000))
    func text(_ type: NSPasteboard.PasteboardType) -> Any { board.string(forType: type).map { String($0.prefix(limit)) } ?? NSNull() }
    return ["change": board.changeCount, "types": (board.types ?? []).map(\.rawValue), "text": text(.string), "html": text(.html),
            "length": board.string(forType: .string)?.utf16.count ?? 0, "rtf": board.data(forType: .rtf).map { String(decoding: $0.prefix(limit), as: UTF8.self) } ?? NSNull()]
}

func inputSource(_ request: JSON) throws -> JSON {
    let list = TISCreateInputSourceList(nil, true).takeRetainedValue() as! [TISInputSource]
    func name(_ item: TISInputSource) -> String {
        Unmanaged<CFString>.fromOpaque(TISGetInputSourceProperty(item, kTISPropertyInputSourceID)).takeUnretainedValue() as String
    }
    if let wanted = request["select"] as? String {
        for item in list where name(item) == wanted || wanted.hasPrefix(name(item) + ".") { TISEnableInputSource(item) }
        guard let item = list.first(where: { name($0) == wanted }) else { return ["ok": false, "all": list.map(name)] }
        TISSelectInputSource(item)
    }
    let current = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
    return ["current": name(current), "all": request["list"] != nil ? list.map(name) : []]
}

func windows(_ request: JSON) throws -> JSON {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [JSON] ?? []
    return ["windows": list.map { item -> JSON in
        let bounds = item["kCGWindowBounds"] as? [String: Double] ?? [:]
        return ["owner": item["kCGWindowOwnerName"] ?? "", "pid": item["kCGWindowOwnerPID"] ?? 0, "name": item["kCGWindowName"] ?? "",
                "layer": item["kCGWindowLayer"] ?? 0,
                "rect": [bounds["X"] ?? 0, bounds["Y"] ?? 0, bounds["Width"] ?? 0, bounds["Height"] ?? 0]]
    }]
}

func apps(_ request: JSON) throws -> JSON {
    RunLoop.current.run(until: Date().addingTimeInterval(0.001))
    let running = NSWorkspace.shared.runningApplications
    if let pid = request["activate"] as? NSNumber { running.first { $0.processIdentifier == pid.int32Value }?.activate() }
    let front = NSWorkspace.shared.frontmostApplication
    return ["front": front?.bundleIdentifier ?? "", "apps": running.compactMap { app -> JSON? in
        guard let bundle = app.bundleIdentifier else { return nil }
        return ["bundle": bundle, "pid": app.processIdentifier, "active": app.isActive, "ready": app.isFinishedLaunching]
    }]
}

func answer(_ request: JSON) throws -> JSON {
    switch try string(request, "op") {
    case "status": return ["trusted": AXIsProcessTrusted(), "screen": CGPreflightScreenCaptureAccess(), "post": CGPreflightPostEventAccess(),
                           "display": box(CGDisplayBounds(CGMainDisplayID()))]
    case "tree": return try tree(request)
    case "attributes":
        var names: CFArray?
        AXUIElementCopyAttributeNames(try element(request), &names)
        return ["names": names as? [String] ?? []]
    case "get": return ["value": plain(attribute(try element(request), try string(request, "name")), limit: 0) ?? NSNull()]
    case "set":
        let status = AXUIElementSetAttributeValue(try element(request), try string(request, "name") as CFString, request["value"] as AnyObject)
        return ["code": Int(status.rawValue)]
    case "setFrame":
        var origin = CGPoint(x: try number(request, "x"), y: try number(request, "y"))
        var size = CGSize(width: try number(request, "w"), height: try number(request, "h"))
        let window = try element(request)
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &origin)!)
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &size)!)
        return [:]
    case "select":
        let status = AXUIElementSetAttributeValue(try element(request), kAXSelectedTextRangeAttribute as CFString, try rangeValue(request))
        return ["code": Int(status.rawValue)]
    case "text": return ["value": try parameterized(try element(request), kAXStringForRangeParameterizedAttribute, try rangeValue(request))]
    case "bounds": return ["value": try parameterized(try element(request), kAXBoundsForRangeParameterizedAttribute, try rangeValue(request))]
    case "action":
        let status = AXUIElementPerformAction(try element(request), try string(request, "name") as CFString)
        return ["code": Int(status.rawValue)]
    case "key":
        let name = try string(request, "key")
        guard let code = namedKeys[name] ?? name.first.flatMap({ letterKeys[$0] }) else { throw Failure("unknown key '\(name)'") }
        press(code, request["mods"] as? [String] ?? [], times: Int(try number(request, "times", 1)))
        return [:]
    case "type":
        type(try string(request, "text"), delay: try number(request, "delay", 0.012))
        return [:]
    case "click": try click(request); return [:]
    case "move": glide(to: CGPoint(x: try number(request, "x"), y: try number(request, "y")), .mouseMoved, [], steps: 6, seconds: 0.06); return [:]
    case "drag": try drag(request); return [:]
    case "release": mouse(.leftMouseUp, pointer); return [:]
    case "wheel": try wheel(request); return [:]
    case "shot": return try shot(request)
    case "pixels": return try pixels(request)
    case "column": return try column(request)
    case "pdf": return try pdf(request)
    case "appearance": return try appearance(request)
    case "read": return try readText(request)
    case "shell": return try shell(request)
    case "pasteboard": return try pasteboard(request)
    case "input": return try inputSource(request)
    case "windows": return try windows(request)
    case "apps": return try apps(request)
    case let other: throw Failure("unknown request '\(other)'")
    }
}

setbuf(stdout, nil)
while let line = readLine() {
    guard let request = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? JSON else { continue }
    var reply: JSON
    do { reply = try autoreleasepool { try answer(request) } } catch { reply = ["error": "\(error)"] }
    if reply["ok"] == nil { reply["ok"] = reply["error"] == nil }
    if let text = reply["value"] as? String { reply["value"] = String(decoding: text.utf16, as: UTF16.self) }  // half a character is not JSON
    var data = (try? JSONSerialization.data(withJSONObject: reply)) ?? Data("{\"ok\":false,\"error\":\"answer is not JSON\"}".utf8)
    // The guest agent's pipe breaks on long answers: those go through the shared folder.
    if data.count > 30_000, let path = request["spill"] as? String {
        try? data.write(to: URL(fileURLWithPath: path))
        data = Data("{\"spilled\":true}".utf8)
    }
    FileHandle.standardOutput.write(data + Data("\n".utf8))
}
