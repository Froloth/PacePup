import os
import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import PacePupPackKit

/// A visible, non-occluded line of text inside a native `AXTextArea` or `AXTextField` (e.g. Xcode `SourceEditorView`,
/// `NSTextView`, Notes, TextEdit) that PacePup can land on, walk along, and ride during scrolling.
public struct PerchableTextLineSurface: Sendable, Equatable, Identifiable {
    public var id: String
    public var areaKey: String
    public var windowID: Int
    public var ownerPID: pid_t
    public var ownerName: String
    /// Trimmed non-whitespace character bounding box in AppKit global screen coordinates (bottom-left origin).
    public var appKitFrame: CGRect
    /// Visible scroll/editor clip rectangle in AppKit global screen coordinates.
    public var viewportAppKitFrame: CGRect
    /// UTF-16 range of the trimmed text line within the target `AXTextArea`.
    public var utf16Location: Int
    public var utf16Length: Int
    /// Leading trimmed prefix used to re-anchor this exact line when lines above are edited.
    public var anchorSnippet: String
    /// True when preceded by a blank line, start-of-file padding, or a wide horizontal overhang shelf.
    public var isBlockTopShelf: Bool
    /// True when this line is within the safety radius of the focused insertion caret.
    public var isNearActiveCaret: Bool

    public init(
        id: String,
        areaKey: String,
        windowID: Int,
        ownerPID: pid_t,
        ownerName: String,
        appKitFrame: CGRect,
        viewportAppKitFrame: CGRect,
        utf16Location: Int,
        utf16Length: Int,
        anchorSnippet: String,
        isBlockTopShelf: Bool,
        isNearActiveCaret: Bool
    ) {
        self.id = id
        self.areaKey = areaKey
        self.windowID = windowID
        self.ownerPID = ownerPID
        self.ownerName = ownerName
        self.appKitFrame = appKitFrame
        self.viewportAppKitFrame = viewportAppKitFrame
        self.utf16Location = utf16Location
        self.utf16Length = utf16Length
        self.anchorSnippet = anchorSnippet
        self.isBlockTopShelf = isBlockTopShelf
        self.isNearActiveCaret = isNearActiveCaret
    }

    public var topY: CGFloat { appKitFrame.maxY }
    public var minX: CGFloat { appKitFrame.minX }
    public var maxX: CGFloat { appKitFrame.maxX }
}

/// Pure parsed metadata for a single visible logical line before AX screen-bounds projection.
public struct ParsedVisibleTextLine: Sendable, Equatable {
    public var logicalLineIndex: Int
    public var trimmedUTF16Location: Int
    public var trimmedUTF16Length: Int
    public var leadingIndentColumns: Int
    public var anchorSnippet: String
    public var hasBlankLineAbove: Bool
    public var isNearActiveCaret: Bool

    public init(
        logicalLineIndex: Int,
        trimmedUTF16Location: Int,
        trimmedUTF16Length: Int,
        leadingIndentColumns: Int,
        anchorSnippet: String,
        hasBlankLineAbove: Bool,
        isNearActiveCaret: Bool
    ) {
        self.logicalLineIndex = logicalLineIndex
        self.trimmedUTF16Location = trimmedUTF16Location
        self.trimmedUTF16Length = trimmedUTF16Length
        self.leadingIndentColumns = leadingIndentColumns
        self.anchorSnippet = anchorSnippet
        self.hasBlankLineAbove = hasBlankLineAbove
        self.isNearActiveCaret = isNearActiveCaret
    }
}

public struct TrackedTextLineQuery: Sendable, Equatable {
    public var id: String
    public var areaKey: String
    public var windowID: Int
    public var ownerPID: pid_t
    public var ownerName: String
    public var utf16Location: Int
    public var utf16Length: Int
    public var anchorSnippet: String
    public var isBlockTopShelf: Bool

    public init(from surface: PerchableTextLineSurface) {
        self.id = surface.id
        self.areaKey = surface.areaKey
        self.windowID = surface.windowID
        self.ownerPID = surface.ownerPID
        self.ownerName = surface.ownerName
        self.utf16Location = surface.utf16Location
        self.utf16Length = surface.utf16Length
        self.anchorSnippet = surface.anchorSnippet
        self.isBlockTopShelf = surface.isBlockTopShelf
    }
}

/// Pure parsed word/identifier token slice within a single visible line.
public struct ParsedTextToken: Sendable, Equatable {
    public var text: String
    public var utf16Location: Int
    public var utf16Length: Int

    public init(text: String, utf16Location: Int, utf16Length: Int) {
        self.text = text
        self.utf16Location = utf16Location
        self.utf16Length = utf16Length
    }
}

/// A live, non-destructively pluckable word/token in a visible `AXTextArea` / `AXTextField`,
/// complete with exact screen geometry and syntax/theme colors queried via `AXAttributedStringForRange`.
public struct PluckableTextToken: Sendable, Equatable, Identifiable {
    public var id: String
    public var text: String
    public var areaKey: String
    public var windowID: Int
    public var ownerPID: pid_t
    public var ownerName: String
    /// Exact screen rectangle of this word/token in AppKit global coordinates (bottom-left origin).
    public var appKitFrame: CGRect
    public var lineSurface: PerchableTextLineSurface
    public var fontName: String
    public var fontSize: CGFloat
    public var foregroundColor: RGBAColor
    public var editorBackgroundColor: RGBAColor
    public var isDarkEditor: Bool

    public init(
        id: String,
        text: String,
        areaKey: String,
        windowID: Int,
        ownerPID: pid_t,
        ownerName: String,
        appKitFrame: CGRect,
        lineSurface: PerchableTextLineSurface,
        fontName: String = "SFMono-Regular",
        fontSize: CGFloat = 13.0,
        foregroundColor: RGBAColor,
        editorBackgroundColor: RGBAColor,
        isDarkEditor: Bool
    ) {
        self.id = id
        self.text = text
        self.areaKey = areaKey
        self.windowID = windowID
        self.ownerPID = ownerPID
        self.ownerName = ownerName
        self.appKitFrame = appKitFrame
        self.lineSurface = lineSurface
        self.fontName = fontName
        self.fontSize = fontSize
        self.foregroundColor = foregroundColor
        self.editorBackgroundColor = editorBackgroundColor
        self.isDarkEditor = isDarkEditor
    }
}

public enum DesktopTextLineScanner {
    public static var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    @discardableResult
    public static func requestAccessibilityPermissionPrompt() -> Bool {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// Clears any stale code-signature entry in macOS TCC for `com.froloth.pacepup` via Apple's documented
    /// `/usr/bin/tccutil` CLI so macOS presents a fresh user-consent Accessibility prompt for the current binary.
    @discardableResult
    public static func resetStaleTCCAndRequestAccessibilityPrompt() -> Bool {
        if AXIsProcessTrusted() { return true }
        let bundleID = Bundle.main.bundleIdentifier ?? "com.froloth.pacepup"
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        proc.arguments = ["reset", "Accessibility", bundleID]
        try? proc.run()
        proc.waitUntilExit()
        return requestAccessibilityPermissionPrompt()
    }

    // MARK: - Pure Testable UTF-16 Line & Caret Geometry Parsers

    /// Extracts trimmed non-whitespace UTF-16 line ranges from a viewport substring (`kAXStringForRangeParameterizedAttribute`)
    /// without reading the entire document buffer.
    public static func extractTrimmedVisibleLines(
        from visibleText: String,
        baseUTF16Offset: Int,
        caretUTF16Location: Int?,
        caretSafeLineRadius: Int = 3
    ) -> [ParsedVisibleTextLine] {
        let ns = visibleText as NSString
        let totalLen = ns.length
        guard totalLen > 0 else { return [] }

        struct RawLine {
            var logicalIndex: Int
            var lineRange: NSRange
            var firstNonWSOffset: Int?
            var lastNonWSOffset: Int?
            var indentCols: Int
        }

        var rawLines: [RawLine] = []
        var cursor = 0
        var logicalIdx = 0
        var caretLogicalLine: Int?

        while cursor < totalLen {
            let lineRange = ns.lineRange(for: NSRange(location: cursor, length: 0))
            guard lineRange.length > 0 else { break }

            let absLineStart = baseUTF16Offset + lineRange.location
            let absLineEnd = absLineStart + lineRange.length
            if let caret = caretUTF16Location {
                if caret >= absLineStart && caret < absLineEnd {
                    caretLogicalLine = logicalIdx
                } else if caret == absLineEnd && NSMaxRange(lineRange) == totalLen {
                    caretLogicalLine = logicalIdx
                }
            }

            var firstNonWS: Int?
            var lastNonWS: Int?
            var indentCols = 0
            var countingIndent = true

            for offset in 0..<lineRange.length {
                let unit = ns.character(at: lineRange.location + offset)
                if isLineWhitespace(unit) {
                    if countingIndent {
                        if unit == 0x09 {
                            indentCols += 4
                        } else if unit == 0x20 {
                            indentCols += 1
                        }
                    }
                } else {
                    countingIndent = false
                    if firstNonWS == nil {
                        firstNonWS = offset
                    }
                    lastNonWS = offset
                }
            }

            rawLines.append(
                RawLine(
                    logicalIndex: logicalIdx,
                    lineRange: lineRange,
                    firstNonWSOffset: firstNonWS,
                    lastNonWSOffset: lastNonWS,
                    indentCols: indentCols
                )
            )
            logicalIdx += 1
            cursor = NSMaxRange(lineRange)
        }

        var results: [ParsedVisibleTextLine] = []
        results.reserveCapacity(rawLines.count)

        for (idx, raw) in rawLines.enumerated() {
            guard let first = raw.firstNonWSOffset,
                  let last = raw.lastNonWSOffset,
                  last >= first else {
                continue
            }
            let trimmedLen = last - first + 1
            let trimmedInStringLoc = raw.lineRange.location + first
            let absTrimmedLoc = baseUTF16Offset + trimmedInStringLoc

            let hasBlankAbove: Bool
            if idx == 0 {
                // Only treat the first line of the visible buffer as having open space above if it is line 0 of the document
                hasBlankAbove = (baseUTF16Offset == 0)
            } else {
                hasBlankAbove = (rawLines[idx - 1].firstNonWSOffset == nil)
            }

            let nearCaret: Bool
            if let cLine = caretLogicalLine {
                nearCaret = abs(raw.logicalIndex - cLine) <= caretSafeLineRadius
            } else {
                nearCaret = false
            }

            let snippet = safeSubstringSnippet(in: ns, start: trimmedInStringLoc, maxLength: min(28, trimmedLen))

            results.append(
                ParsedVisibleTextLine(
                    logicalLineIndex: raw.logicalIndex,
                    trimmedUTF16Location: absTrimmedLoc,
                    trimmedUTF16Length: trimmedLen,
                    leadingIndentColumns: raw.indentCols,
                    anchorSnippet: snippet,
                    hasBlankLineAbove: hasBlankAbove,
                    isNearActiveCaret: nearCaret
                )
            )
        }

        return results
    }

    /// Re-anchors a previously perched line within a local text window when lines above are inserted or deleted.
    public static func relocateAnchorLine(
        in windowText: String,
        windowBaseUTF16Offset: Int,
        previousLocation: Int,
        anchorSnippet: String,
        caretUTF16Location: Int?,
        caretSafeLineRadius: Int = 3
    ) -> (utf16Location: Int, utf16Length: Int, anchorSnippet: String, isNearActiveCaret: Bool)? {
        guard !anchorSnippet.isEmpty else { return nil }
        let parsed = extractTrimmedVisibleLines(
            from: windowText,
            baseUTF16Offset: windowBaseUTF16Offset,
            caretUTF16Location: caretUTF16Location,
            caretSafeLineRadius: caretSafeLineRadius
        )
        let prefixProbe = String(anchorSnippet.prefix(12))

        let exactMatches = parsed.filter { line in
            line.anchorSnippet == anchorSnippet
                || line.anchorSnippet.hasPrefix(prefixProbe)
                || anchorSnippet.hasPrefix(line.anchorSnippet)
        }
        guard let best = exactMatches.min(by: {
            abs($0.trimmedUTF16Location - previousLocation) < abs($1.trimmedUTF16Location - previousLocation)
        }) else {
            return nil
        }
        return (best.trimmedUTF16Location, best.trimmedUTF16Length, best.anchorSnippet, best.isNearActiveCaret)
    }

    /// Clips a raw text-line rectangle against the editor scroll viewport, screen walkable bounds, and any
    /// windows layered in front of the target editor window, returning the widest exposed horizontal segment.
    public static func clipExposedHorizontalSegment(
        lineAppKitRect: CGRect,
        viewportAppKitRect: CGRect,
        walkableFrame: CGRect,
        pupHeight: CGFloat,
        minSegmentWidth: CGFloat,
        occludingRectsAbove: [CGRect]
    ) -> CGRect? {
        guard lineAppKitRect.height >= 7.0,
              lineAppKitRect.height <= 52.0,
              lineAppKitRect.width >= minSegmentWidth else {
            return nil
        }

        // Must lie genuinely inside the visible scroll viewport (not clipped under toolbar or bottom status bar)
        guard lineAppKitRect.minY >= viewportAppKitRect.minY + 1.0,
              lineAppKitRect.maxY <= viewportAppKitRect.maxY - 1.0 else {
            return nil
        }

        // Must sit distinctly above the main floor/Dock and leave headroom below the macOS menu bar
        let aboveMainFloor = lineAppKitRect.maxY - walkableFrame.minY
        let menuBarHeadroom = walkableFrame.maxY - lineAppKitRect.maxY
        guard aboveMainFloor >= 34.0,
              menuBarHeadroom >= pupHeight * 0.80 else {
            return nil
        }

        let initialMinX = max(lineAppKitRect.minX, viewportAppKitRect.minX, walkableFrame.minX)
        let initialMaxX = min(lineAppKitRect.maxX, viewportAppKitRect.maxX, walkableFrame.maxX)
        guard initialMaxX - initialMinX >= minSegmentWidth else {
            return nil
        }

        // Vertical band occupied by the text line + standing pup body
        let standingBandMinY = lineAppKitRect.minY
        let standingBandMaxY = lineAppKitRect.maxY + pupHeight * 0.58

        var intervals: [(CGFloat, CGFloat)] = [(initialMinX, initialMaxX)]
        for occ in occludingRectsAbove {
            guard occ.maxY > standingBandMinY && occ.minY < standingBandMaxY else { continue }
            var nextIntervals: [(CGFloat, CGFloat)] = []
            for (a, b) in intervals {
                if occ.maxX <= a || occ.minX >= b {
                    nextIntervals.append((a, b))
                } else {
                    if occ.minX > a {
                        nextIntervals.append((a, occ.minX))
                    }
                    if occ.maxX < b {
                        nextIntervals.append((occ.maxX, b))
                    }
                }
            }
            intervals = nextIntervals
            if intervals.isEmpty {
                return nil
            }
        }

        guard let widest = intervals.max(by: { ($0.1 - $0.0) < ($1.1 - $1.0) }),
              (widest.1 - widest.0) >= minSegmentWidth else {
            return nil
        }

        return CGRect(
            x: widest.0,
            y: lineAppKitRect.origin.y,
            width: widest.1 - widest.0,
            height: lineAppKitRect.height
        )
    }

    private static func isLineWhitespace(_ unit: unichar) -> Bool {
        switch unit {
        case 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x20, 0x00A0, 0xFEFF, 0x3000:
            return true
        default:
            return false
        }
    }

    private static func safeSubstringSnippet(in ns: NSString, start: Int, maxLength: Int) -> String {
        guard maxLength > 0, start >= 0, start < ns.length else { return "" }
        var len = min(maxLength, ns.length - start)
        let lastIdx = start + len - 1
        // Never slice right after a high UTF-16 surrogate
        if len > 1 {
            let lastUnit = ns.character(at: lastIdx)
            if lastUnit >= 0xD800 && lastUnit <= 0xDBFF {
                len -= 1
            }
        }
        return ns.substring(with: NSRange(location: start, length: len))
    }

    /// Extracts clean word/identifier tokens (`3...14` characters) from a trimmed line for playful visual plucking.
    public static func extractPluckableTokens(
        from lineText: String,
        baseUTF16Offset: Int
    ) -> [ParsedTextToken] {
        let ns = lineText as NSString
        let len = ns.length
        guard len >= 3 else { return [] }

        var tokens: [ParsedTextToken] = []
        var tokenStart: Int?
        var idx = 0

        func flushToken(endExclusive: Int) {
            guard let start = tokenStart else { return }
            tokenStart = nil
            let utf16Len = endExclusive - start
            guard utf16Len >= 3 && utf16Len <= 14 else { return }
            let word = ns.substring(with: NSRange(location: start, length: utf16Len))
            // Ensure at least one letter (avoid pure line numbers like "2026")
            guard word.unicodeScalars.contains(where: { CharacterSet.letters.contains($0) }) else {
                return
            }
            tokens.append(
                ParsedTextToken(
                    text: word,
                    utf16Location: baseUTF16Offset + start,
                    utf16Length: utf16Len
                )
            )
        }

        while idx < len {
            let range = ns.rangeOfComposedCharacterSequence(at: idx)
            let seq = ns.substring(with: range)
            let isTokenChar = seq.unicodeScalars.allSatisfy { scalar in
                CharacterSet.alphanumerics.contains(scalar) || scalar == "_" || scalar == "@"
            }
            if isTokenChar {
                if tokenStart == nil {
                    tokenStart = range.location
                }
            } else {
                flushToken(endExclusive: range.location)
            }
            idx = NSMaxRange(range)
        }
        flushToken(endExclusive: len)
        return tokens
    }

    /// Infers whether an editor canvas background is dark or light strictly from `AXForegroundColor` contrast samples
    /// (zero Screen Recording permission needed!).
    public static func inferEditorBackgroundTheme(
        explicitBackground: RGBAColor?,
        lineForegroundSamples: [RGBAColor],
        fallbackSystemDark: Bool
    ) -> (background: RGBAColor, isDark: Bool) {
        if let bg = explicitBackground, bg.a >= 0.35 {
            let lum = 0.2126 * bg.r + 0.7152 * bg.g + 0.0722 * bg.b
            return (RGBAColor(r: bg.r, g: bg.g, b: bg.b, a: 1.0), lum < 0.45)
        }
        if !lineForegroundSamples.isEmpty {
            let luminances = lineForegroundSamples.map { 0.2126 * $0.r + 0.7152 * $0.g + 0.0722 * $0.b }
            if let minLum = luminances.min(), minLum < 0.28 {
                // Dark ink text exists on this line -> editor background MUST be light!
                return (RGBAColor(hex: "#FFFFFF"), false)
            }
            if let maxLum = luminances.max(), maxLum > 0.74 {
                // Bright white/pastel text exists on this line -> editor background MUST be dark!
                return (RGBAColor(hex: "#1F1F24"), true)
            }
        }
        return fallbackSystemDark
            ? (RGBAColor(hex: "#1F1F24"), true)
            : (RGBAColor(hex: "#FFFFFF"), false)
    }
}

// MARK: - Off-Main-Thread Background AX Text Scanner & Active Perch Tracker

actor BackgroundAXTextScanner {
    // The main actor can stop an in-progress scan without waiting behind AX IPC.
    private let invalidated = OSAllocatedUnfairLock(initialState: false)
    nonisolated func invalidate() { invalidated.withLock { $0 = true } }
    private var active: Bool { invalidated.withLock { !$0 } }

    private struct CachedTextAreaEntry {
        var element: AXUIElement
        var role: String
        var windowID: Int
        var pid: pid_t
        var ownerName: String
    }

    private struct CandidateWindowInfo {
        var windowID: Int
        var pid: pid_t
        var ownerName: String
        var quartzRect: CGRect
        var appKitRect: CGRect
        var occludersAbove: [CGRect]
    }

    private var cachedAreas: [String: CachedTextAreaEntry] = [:]

    func scanVisibleTextLines(
        excludingPID: pid_t,
        frontmostPID: pid_t?,
        primaryScreenHeight: CGFloat,
        walkableFrame: CGRect,
        pupSize: CGFloat
    ) -> [PerchableTextLineSurface] {
        guard active, AXIsProcessTrusted(), primaryScreenHeight > 0 else {
            cachedAreas.removeAll()
            return []
        }

        let windows = discoverVisibleLayerZeroWindows(
            excludingPID: excludingPID,
            primaryScreenHeight: primaryScreenHeight,
            walkableFrame: walkableFrame
        )
        guard !windows.isEmpty else {
            cachedAreas.removeAll()
            return []
        }

        let minLineWidth = max(44.0, pupSize * 0.54)
        var freshAreas: [String: CachedTextAreaEntry] = [:]
        var allSurfaces: [PerchableTextLineSurface] = []

        for win in windows.prefix(4) {
            guard permitsProcess(win.pid, owner: win.ownerName) else { continue }
            let axApp = AXUIElementCreateApplication(win.pid)
            AXUIElementSetMessagingTimeout(axApp, 0.045)

            let textElements = discoverTextElements(
                in: axApp,
                window: win,
                primaryScreenHeight: primaryScreenHeight
            )

            for (areaIdx, found) in textElements.enumerated() {
                guard permitsText(found.element) else { continue }
                AXUIElementSetMessagingTimeout(found.element, 0.045)
                let areaKey = "\(win.pid):\(win.windowID):\(areaIdx)"
                freshAreas[areaKey] = CachedTextAreaEntry(
                    element: found.element,
                    role: found.role,
                    windowID: win.windowID,
                    pid: win.pid,
                    ownerName: win.ownerName
                )

                guard let viewportAppKit = resolveViewportAppKitRect(
                    for: found.element,
                    role: found.role,
                    windowQuartzRect: win.quartzRect,
                    primaryScreenHeight: primaryScreenHeight
                ),
                viewportAppKit.width >= 90,
                viewportAppKit.height >= 20,
                viewportAppKit.intersects(walkableFrame) else {
                    continue
                }

                guard let visRange = queryVisibleCharacterRange(for: found.element, role: found.role),
                      visRange.length > 0 else {
                    continue
                }

                let clampedRange = CFRange(
                    location: max(0, visRange.location),
                    length: min(10_000, visRange.length)
                )
                guard let visibleString = queryString(for: found.element, range: clampedRange),
                      !visibleString.isEmpty else {
                    continue
                }

                let activeCaret: Int? = (win.pid == frontmostPID)
                    ? querySelectedCaretLocation(for: found.element)
                    : nil

                let parsedLines = DesktopTextLineScanner.extractTrimmedVisibleLines(
                    from: visibleString,
                    baseUTF16Offset: clampedRange.location,
                    caretUTF16Location: activeCaret,
                    caretSafeLineRadius: 3
                )

                var previousLineMaxX: CGFloat?
                var previousLogicalLineIndex: Int = -10
                var linesSinceLastShelf: Int = 99
                var visibleCapturedCount = 0
                var rawIPCQueries = 0

                for line in parsedLines where line.trimmedUTF16Length >= 3 {
                    if visibleCapturedCount >= 72 || rawIPCQueries >= 110 { break }
                    rawIPCQueries += 1

                    guard let lineAppKit = queryTrimmedLineAppKitBounds(
                        for: found.element,
                        utf16Location: line.trimmedUTF16Location,
                        utf16Length: line.trimmedUTF16Length,
                        primaryScreenHeight: primaryScreenHeight
                    ) else {
                        continue
                    }

                    // Lines in a document progress downward (decreasing AppKit Y):
                    // skip buffered lines scrolled above the viewport top, and stop early once below the viewport bottom!
                    if lineAppKit.maxY > viewportAppKit.maxY + 2.0 {
                        continue
                    }
                    if lineAppKit.minY < viewportAppKit.minY - 6.0 {
                        break
                    }

                    guard let clipped = DesktopTextLineScanner.clipExposedHorizontalSegment(
                        lineAppKitRect: lineAppKit,
                        viewportAppKitRect: viewportAppKit,
                        walkableFrame: walkableFrame,
                        pupHeight: pupSize,
                        minSegmentWidth: minLineWidth,
                        occludingRectsAbove: win.occludersAbove
                    ) else {
                        continue
                    }

                    visibleCapturedCount += 1

                    // Right-terrace shelf: if the immediately preceding line ended far to the left of this line,
                    // the exposed right terrace has open air directly above it!
                    let hasRightTerraceOverhang: Bool
                    if line.logicalLineIndex == previousLogicalLineIndex + 1,
                       let prevMaxX = previousLineMaxX,
                       (clipped.maxX - prevMaxX) >= max(72.0, pupSize * 0.95) {
                        hasRightTerraceOverhang = true
                    } else {
                        hasRightTerraceOverhang = false
                    }

                    // Also promote every 5th visible code line inside tall blank-free blocks so lower editor regions always have ledges
                    let isSteppedBlockShelf = (linesSinceLastShelf >= 5) && (clipped.width >= max(96.0, pupSize * 1.15))
                    let isShelf = line.hasBlankLineAbove || hasRightTerraceOverhang || isSteppedBlockShelf
                    linesSinceLastShelf = isShelf ? 0 : (linesSinceLastShelf + 1)

                    previousLineMaxX = lineAppKit.maxX
                    previousLogicalLineIndex = line.logicalLineIndex

                    let surfaceID = "\(areaKey):L\(line.logicalLineIndex):\(line.trimmedUTF16Location)"
                    allSurfaces.append(
                        PerchableTextLineSurface(
                            id: surfaceID,
                            areaKey: areaKey,
                            windowID: win.windowID,
                            ownerPID: win.pid,
                            ownerName: win.ownerName,
                            appKitFrame: clipped,
                            viewportAppKitFrame: viewportAppKit,
                            utf16Location: line.trimmedUTF16Location,
                            utf16Length: line.trimmedUTF16Length,
                            anchorSnippet: line.anchorSnippet,
                            isBlockTopShelf: isShelf,
                            isNearActiveCaret: line.isNearActiveCaret
                        )
                    )
                }
            }
        }

        cachedAreas = freshAreas
        // Sort highest topY first so falling/parachuting checks upper ledges naturally in order
        allSurfaces.sort { $0.topY > $1.topY }
        return allSurfaces
    }

    func refreshTrackedLines(
        _ queries: [TrackedTextLineQuery],
        excludingPID: pid_t,
        frontmostPID: pid_t?,
        primaryScreenHeight: CGFloat,
        walkableFrame: CGRect,
        pupSize: CGFloat
    ) -> [String: PerchableTextLineSurface] {
        guard active, AXIsProcessTrusted(), !queries.isEmpty, primaryScreenHeight > 0 else {
            return [:]
        }

        let windows = discoverVisibleLayerZeroWindows(
            excludingPID: excludingPID,
            primaryScreenHeight: primaryScreenHeight,
            walkableFrame: walkableFrame
        )
        let windowByID = Dictionary(uniqueKeysWithValues: windows.map { ($0.windowID, $0) })
        let minLineWidth = max(40.0, pupSize * 0.48)
        var updates: [String: PerchableTextLineSurface] = [:]

        for q in queries {
            guard let area = cachedAreas[q.areaKey],
                  let win = windowByID[q.windowID], win.pid == area.pid, permitsText(area.element) else {
                continue
            }

            guard let viewportAppKit = resolveViewportAppKitRect(
                for: area.element,
                role: area.role,
                windowQuartzRect: win.quartzRect,
                primaryScreenHeight: primaryScreenHeight
            ),
            viewportAppKit.intersects(walkableFrame) else {
                continue
            }

            let activeCaret: Int? = (win.pid == frontmostPID)
                ? querySelectedCaretLocation(for: area.element)
                : nil

            // Read a small local text window around the previous UTF-16 offset so edits/newlines above re-anchor cleanly
            let searchStart = max(0, q.utf16Location - 220)
            let searchLen = q.utf16Length + 440
            var resolvedLoc = q.utf16Location
            var resolvedLen = q.utf16Length
            var resolvedSnippet = q.anchorSnippet
            var nearCaret = false

            if let localStr = queryString(for: area.element, range: CFRange(location: searchStart, length: searchLen)),
               !localStr.isEmpty {
                if let relocated = DesktopTextLineScanner.relocateAnchorLine(
                    in: localStr,
                    windowBaseUTF16Offset: searchStart,
                    previousLocation: q.utf16Location,
                    anchorSnippet: q.anchorSnippet,
                    caretUTF16Location: activeCaret,
                    caretSafeLineRadius: 2
                ) {
                    resolvedLoc = relocated.utf16Location
                    resolvedLen = relocated.utf16Length
                    resolvedSnippet = relocated.anchorSnippet
                    nearCaret = relocated.isNearActiveCaret
                } else {
                    // The anchored text line was deleted or completely rewritten
                    continue
                }
            }

            guard let lineAppKit = queryTrimmedLineAppKitBounds(
                for: area.element,
                utf16Location: resolvedLoc,
                utf16Length: resolvedLen,
                primaryScreenHeight: primaryScreenHeight
            ),
            let clipped = DesktopTextLineScanner.clipExposedHorizontalSegment(
                lineAppKitRect: lineAppKit,
                viewportAppKitRect: viewportAppKit,
                walkableFrame: walkableFrame,
                pupHeight: pupSize,
                minSegmentWidth: minLineWidth,
                occludingRectsAbove: win.occludersAbove
            ) else {
                continue
            }

            updates[q.id] = PerchableTextLineSurface(
                id: q.id,
                areaKey: q.areaKey,
                windowID: q.windowID,
                ownerPID: q.ownerPID,
                ownerName: q.ownerName,
                appKitFrame: clipped,
                viewportAppKitFrame: viewportAppKit,
                utf16Location: resolvedLoc,
                utf16Length: resolvedLen,
                anchorSnippet: resolvedSnippet,
                isBlockTopShelf: q.isBlockTopShelf,
                isNearActiveCaret: nearCaret
            )
        }

        return updates
    }

    // MARK: - AX & Quartz Window Helpers

    private func discoverVisibleLayerZeroWindows(
        excludingPID: pid_t,
        primaryScreenHeight: CGFloat,
        walkableFrame: CGRect
    ) -> [CandidateWindowInfo] {
        guard let infoList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return []
        }

        var candidates: [CandidateWindowInfo] = []
        var occludersAbove: [CGRect] = []

        for entry in infoList {
            let pid = entry[kCGWindowOwnerPID as String] as? pid_t ?? 0
            if pid == excludingPID || pid <= 0 { continue }

            let layer = entry[kCGWindowLayer as String] as? Int ?? -1
            if layer != 0 { continue }

            let alpha = entry[kCGWindowAlpha as String] as? Double ?? 1.0
            if alpha < 0.25 { continue }

            guard let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let qRect = CGRect(dictionaryRepresentation: boundsDict) else {
                continue
            }

            let appKitRect = DesktopWindowScanner.quartzToAppKitRect(
                quartzRect: qRect,
                primaryScreenHeight: primaryScreenHeight
            )

            if appKitRect.width >= 220,
               appKitRect.height >= 120,
               appKitRect.intersects(walkableFrame) {
                let winID = entry[kCGWindowNumber as String] as? Int ?? 0
                let owner = entry[kCGWindowOwnerName as String] as? String ?? ""
                // Skip if a single foreground window completely covers this window
                let completelyCovered = occludersAbove.contains { $0.contains(appKitRect.insetBy(dx: 8, dy: 8)) }
                if winID != 0 && !completelyCovered && permitsProcess(pid, owner: owner) {
                    candidates.append(
                        CandidateWindowInfo(
                            windowID: winID,
                            pid: pid,
                            ownerName: owner,
                            quartzRect: qRect,
                            appKitRect: appKitRect,
                            occludersAbove: occludersAbove
                        )
                    )
                }
            }

            if appKitRect.width > 80 && appKitRect.height > 80 {
                occludersAbove.append(appKitRect)
            }
        }

        return candidates
    }

    private func permitsProcess(_ pid: pid_t, owner: String?) -> Bool {
        active && DesktopSurfacePolicy.permitsProcess(
            bundle: NSRunningApplication(processIdentifier: pid)?.bundleIdentifier, owner: owner
        )
    }

    private func classifiedRole(_ element: AXUIElement) -> String? {
        guard active else { return nil }
        let role = copyStringAttribute(element, kAXRoleAttribute as CFString)
        var ref: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &ref)
        let subrole: String?
        switch status {
        case .success: subrole = ref as? String
        case .attributeUnsupported, .noValue: subrole = ""
        default: subrole = nil
        }
        return DesktopSurfacePolicy.permitsNode(role: role, subrole: subrole) ? role : nil
    }

    private func permitsText(_ element: AXUIElement) -> Bool {
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success, permitsProcess(pid, owner: nil) else { return false }
        return DesktopSurfacePolicy.permitsText(element, roleOf: classifiedRole) { child in
            var ref: CFTypeRef?
            guard AXUIElementCopyAttributeValue(child, kAXParentAttribute as CFString, &ref) == .success,
                  let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
            return (ref as! AXUIElement)
        } && active
    }

    private func discoverTextElements(
        in axApp: AXUIElement,
        window: CandidateWindowInfo,
        primaryScreenHeight: CGFloat
    ) -> [(element: AXUIElement, role: String)] {
        var found: [(element: AXUIElement, role: String)] = []

        func appendIfUniqueTextControl(_ candidate: AXUIElement) {
            guard let resolved = climbToTextControl(from: candidate) else { return }
            if !found.contains(where: { CFEqual($0.element, resolved.element) }) {
                // Verify this text control belongs to `window.quartzRect` (via its scroll container or own frame)
                if let vp = resolveViewportAppKitRect(
                    for: resolved.element,
                    role: resolved.role,
                    windowQuartzRect: window.quartzRect,
                    primaryScreenHeight: primaryScreenHeight
                ), vp.intersects(window.appKitRect) {
                    found.append(resolved)
                }
            }
        }

        // 1. Direct O(1) focused UI element check on target application
        var focusedRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(axApp, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
           let focusedRef,
           CFGetTypeID(focusedRef) == AXUIElementGetTypeID() {
            appendIfUniqueTextControl(focusedRef as! AXUIElement)
        }

        // 2. Multi-point interior hit-testing directly on `axApp` (bypasses PacePup's floating overlay panels
        //    and catches Xcode split-editor panes as well as unfocused Notes/TextEdit/chat editors!)
        let q = window.quartzRect
        let probePoints: [CGPoint] = [
            CGPoint(x: q.minX + q.width * 0.64, y: q.midY),
            CGPoint(x: q.midX, y: q.midY),
            CGPoint(x: q.minX + q.width * 0.34, y: q.midY),
            CGPoint(x: q.minX + q.width * 0.64, y: q.minY + q.height * 0.78)
        ]

        for qPt in probePoints {
            let appKitPt = CGPoint(x: qPt.x, y: primaryScreenHeight - qPt.y)
            if window.occludersAbove.contains(where: { $0.contains(appKitPt) }) {
                continue
            }
            var hitEl: AXUIElement?
            if AXUIElementCopyElementAtPosition(axApp, Float(qPt.x), Float(qPt.y), &hitEl) == .success,
               let hitEl {
                appendIfUniqueTextControl(hitEl)
            }
        }

        // 3. Downward bounded window-tree fallback so even when Xcode's Project Navigator sidebar, Debug Console,
        //    or PacePup's own menu bar popover holds focus, Xcode's `SourceEditorView` `AXTextArea` is still found!
        if found.isEmpty {
            var winRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(axApp, kAXMainWindowAttribute as CFString, &winRef) != .success || winRef == nil {
                AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &winRef)
            }
            if let winRef, CFGetTypeID(winRef) == AXUIElementGetTypeID() {
                searchWindowTreeForTextAreas(
                    winRef as! AXUIElement,
                    depth: 0,
                    into: &found,
                    window: window,
                    primaryScreenHeight: primaryScreenHeight
                )
            }
        }

        return found
    }

    private func searchWindowTreeForTextAreas(
        _ element: AXUIElement,
        depth: Int,
        into found: inout [(element: AXUIElement, role: String)],
        window: CandidateWindowInfo,
        primaryScreenHeight: CGFloat
    ) {
        guard depth <= 10, found.count < 3 else { return }
        guard let role = classifiedRole(element) else { return }
        if role == "AXMenuBar" || role == "AXToolbar" || role == "AXOutline" || role == "AXTable" {
            return
        }
        if role == (kAXTextAreaRole as String) {
            if let vis = queryVisibleCharacterRange(for: element, role: role),
               vis.length > 0,
               !found.contains(where: { CFEqual($0.element, element) }),
               let vp = resolveViewportAppKitRect(
                for: element,
                role: role,
                windowQuartzRect: window.quartzRect,
                primaryScreenHeight: primaryScreenHeight
               ),
               vp.intersects(window.appKitRect) {
                found.append((element, role))
            }
            return
        }
        var childrenRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
           let children = childrenRef as? [AXUIElement] {
            for child in children.prefix(12) {
                searchWindowTreeForTextAreas(
                    child,
                    depth: depth + 1,
                    into: &found,
                    window: window,
                    primaryScreenHeight: primaryScreenHeight
                )
            }
        }
    }

    private func climbToTextControl(from start: AXUIElement) -> (element: AXUIElement, role: String)? {
        var current: AXUIElement? = start
        for _ in 0..<5 {
            guard let el = current else { break }
            guard let role = classifiedRole(el) else { return nil }
            if role == (kAXTextAreaRole as String) || role == (kAXTextFieldRole as String) {
                return (el, role)
            }
            var parentRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, kAXParentAttribute as CFString, &parentRef) == .success,
               let parentRef,
               CFGetTypeID(parentRef) == AXUIElementGetTypeID() {
                current = (parentRef as! AXUIElement)
            } else {
                current = nil
            }
        }
        return nil
    }

    /// Resolves the clipped visible viewport for a text control by intersecting its ancestor `AXScrollArea`
    /// (crucial for Xcode/NSTextView whose `AXTextArea` frame spans the entire unclipped 8,000pt+ document!)
    /// with the containing window bounds.
    private func resolveViewportAppKitRect(
        for textElement: AXUIElement,
        role: String,
        windowQuartzRect: CGRect,
        primaryScreenHeight: CGFloat
    ) -> CGRect? {
        var clipQuartz = windowQuartzRect
        var sawScrollContainer = false

        if role == (kAXTextFieldRole as String),
           let ownFrame = copyQuartzFrame(textElement) {
            clipQuartz = clipQuartz.intersection(ownFrame)
        } else {
            let ownFrame = copyQuartzFrame(textElement)
            var current: AXUIElement? = textElement
            for level in 0..<7 {
                var parentRef: CFTypeRef?
                guard let cur = current,
                      AXUIElementCopyAttributeValue(cur, kAXParentAttribute as CFString, &parentRef) == .success,
                      let parentRef,
                      CFGetTypeID(parentRef) == AXUIElementGetTypeID() else {
                    break
                }
                let parent = parentRef as! AXUIElement
                current = parent
                let parentRole = copyStringAttribute(parent, kAXRoleAttribute as CFString) ?? ""
                if parentRole == "AXScrollArea" || parentRole == "AXSplitGroup" || parentRole == (kAXWindowRole as String) {
                    if let pFrame = copyQuartzFrame(parent), pFrame.width > 24, pFrame.height > 16 {
                        clipQuartz = clipQuartz.intersection(pFrame)
                        if parentRole == "AXScrollArea" {
                            sawScrollContainer = true
                        }
                    }
                }
                if parentRole == (kAXWindowRole as String) || level == 6 {
                    break
                }
            }

            if !sawScrollContainer,
               let ownFrame,
               ownFrame.height <= windowQuartzRect.height + 4,
               ownFrame.width > 24,
               ownFrame.height > 14 {
                clipQuartz = clipQuartz.intersection(ownFrame)
            }
        }

        guard !clipQuartz.isNull, !clipQuartz.isEmpty, clipQuartz.width > 24, clipQuartz.height > 14 else {
            return nil
        }
        return DesktopWindowScanner.quartzToAppKitRect(
            quartzRect: clipQuartz,
            primaryScreenHeight: primaryScreenHeight
        )
    }

    private func queryVisibleCharacterRange(for element: AXUIElement, role: String) -> CFRange? {
        guard permitsText(element) else { return nil }
        var ref: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXVisibleCharacterRangeAttribute as CFString, &ref) == .success,
           let ref,
           CFGetTypeID(ref) == AXValueGetTypeID() {
            var rng = CFRange(location: 0, length: 0)
            if AXValueGetValue(ref as! AXValue, .cfRange, &rng), rng.length > 0 {
                return rng
            }
        }
        // Fallback strictly for compact `AXTextField` controls that only expose `AXNumberOfCharacters`
        if role == (kAXTextFieldRole as String), permitsText(element) {
            var countRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXNumberOfCharactersAttribute as CFString, &countRef) == .success,
               let num = (countRef as? Int) ?? (countRef as? NSNumber)?.intValue,
               num > 0 && num <= 400 {
                return CFRange(location: 0, length: num)
            }
        }
        return nil
    }

    private func querySelectedCaretLocation(for element: AXUIElement) -> Int? {
        guard permitsText(element) else { return nil }
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &ref) == .success,
              let ref,
              CFGetTypeID(ref) == AXValueGetTypeID() else {
            return nil
        }
        var rng = CFRange(location: 0, length: 0)
        guard AXValueGetValue(ref as! AXValue, .cfRange, &rng), rng.location >= 0 else {
            return nil
        }
        return rng.location
    }

    private func queryString(for element: AXUIElement, range: CFRange) -> String? {
        guard permitsText(element) else { return nil }
        var mutableRange = range
        guard mutableRange.length > 0,
              let param = AXValueCreate(.cfRange, &mutableRange) else {
            return nil
        }
        var strRef: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXStringForRangeParameterizedAttribute as CFString,
            param,
            &strRef
        ) == .success else {
            return nil
        }
        return strRef as? String
    }

    private func queryTrimmedLineAppKitBounds(
        for element: AXUIElement,
        utf16Location: Int,
        utf16Length: Int,
        primaryScreenHeight: CGFloat
    ) -> CGRect? {
        guard var qRect = queryQuartzBounds(
            for: element,
            range: CFRange(location: utf16Location, length: utf16Length)
        ),
        qRect.width > 4,
        qRect.height > 4 else {
            return nil
        }

        // If a long line soft-wrapped onto 2+ visual rows, anchor the ledge accurately to its top visual row!
        if qRect.height > 30.0,
           let firstCharRect = queryQuartzBounds(
            for: element,
            range: CFRange(location: utf16Location, length: 1)
           ),
           firstCharRect.height >= 7.0,
           firstCharRect.height < qRect.height * 0.75 {
            let spanWidth = max(firstCharRect.width, qRect.maxX - firstCharRect.minX)
            qRect = CGRect(
                x: firstCharRect.minX,
                y: firstCharRect.minY,
                width: spanWidth,
                height: firstCharRect.height
            )
        }

        return DesktopWindowScanner.quartzToAppKitRect(
            quartzRect: qRect,
            primaryScreenHeight: primaryScreenHeight
        )
    }

    private func queryQuartzBounds(for element: AXUIElement, range: CFRange) -> CGRect? {
        guard permitsText(element) else { return nil }
        var mutableRange = range
        guard mutableRange.length > 0,
              let param = AXValueCreate(.cfRange, &mutableRange) else {
            return nil
        }
        var bRef: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            param,
            &bRef
        ) == .success,
        let bRef,
        CFGetTypeID(bRef) == AXValueGetTypeID() else {
            return nil
        }
        var rect = CGRect.zero
        guard AXValueGetValue(bRef as! AXValue, .cgRect, &rect) else {
            return nil
        }
        return rect
    }

    private func copyStringAttribute(_ element: AXUIElement, _ attr: CFString) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr, &ref) == .success else {
            return nil
        }
        return ref as? String
    }

    private func copyQuartzFrame(_ element: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posRef,
              let sizeRef,
              CFGetTypeID(posRef) == AXValueGetTypeID(),
              CFGetTypeID(sizeRef) == AXValueGetTypeID() else {
            return nil
        }
        var pt = CGPoint.zero
        var sz = CGSize.zero
        guard AXValueGetValue(posRef as! AXValue, .cgPoint, &pt),
              AXValueGetValue(sizeRef as! AXValue, .cgSize, &sz) else {
            return nil
        }
        return CGRect(origin: pt, size: sz)
    }

    // MARK: - Non-Destructive Pluckable Word / Token Discovery

    func pickPluckableTextToken(
        from candidateLines: [PerchableTextLineSurface],
        preferredLineID: String?,
        nearAppKitX: CGFloat?,
        excludedTokenIDs: Set<String>,
        avoidNearCaret: Bool,
        systemDarkFallback: Bool,
        excludingPID: pid_t,
        primaryScreenHeight: CGFloat,
        walkableFrame: CGRect
    ) -> PluckableTextToken? {
        guard active, AXIsProcessTrusted(), !candidateLines.isEmpty, primaryScreenHeight > 0 else {
            return nil
        }

        let windows = discoverVisibleLayerZeroWindows(
            excludingPID: excludingPID,
            primaryScreenHeight: primaryScreenHeight,
            walkableFrame: walkableFrame
        )
        let windowByID = Dictionary(uniqueKeysWithValues: windows.map { ($0.windowID, $0) })

        // Prioritize the exact line the pup is currently standing on if available!
        var orderedLines: [PerchableTextLineSurface] = []
        if let prefID = preferredLineID,
           let exact = candidateLines.first(where: { $0.id == prefID && (!avoidNearCaret || !$0.isNearActiveCaret) }) {
            orderedLines.append(exact)
        }
        let others = candidateLines
            .filter { line in
                line.id != preferredLineID && (!avoidNearCaret || !line.isNearActiveCaret)
            }
            .shuffled()
        orderedLines.append(contentsOf: others.prefix(10))

        for line in orderedLines {
            guard let area = cachedAreas[line.areaKey],
                  let win = windowByID[line.windowID], win.pid == area.pid, permitsText(area.element) else {
                continue
            }

            let lineRange = CFRange(location: line.utf16Location, length: line.utf16Length)
            guard let lineStr = queryString(for: area.element, range: lineRange),
                  !lineStr.isEmpty else {
                continue
            }

            var tokens = DesktopTextLineScanner.extractPluckableTokens(
                from: lineStr,
                baseUTF16Offset: line.utf16Location
            )
            guard !tokens.isEmpty else { continue }

            tokens.shuffle()

            let lineStyle = queryLineAttributedColorsAndFont(
                for: area.element,
                lineRange: lineRange,
                systemDarkFallback: systemDarkFallback
            )

            var bestCandidate: PluckableTextToken?
            var bestDistance: CGFloat = .greatestFiniteMagnitude

            for tok in tokens.prefix(6) {
                let tokenID = "\(line.areaKey):T\(tok.utf16Location):\(tok.text)"
                if excludedTokenIDs.contains(tokenID) { continue }

                guard let qTok = queryQuartzBounds(
                    for: area.element,
                    range: CFRange(location: tok.utf16Location, length: tok.utf16Length)
                ),
                qTok.width >= 18,
                qTok.width <= 190,
                qTok.height >= 8,
                qTok.height <= 36 else {
                    continue
                }

                let tokAppKit = DesktopWindowScanner.quartzToAppKitRect(
                    quartzRect: qTok,
                    primaryScreenHeight: primaryScreenHeight
                )

                // Token must sit wholly inside the visible editor scroll viewport and walkable screen area, completely unoccluded
                guard line.viewportAppKitFrame.insetBy(dx: 2, dy: 1).contains(tokAppKit),
                      walkableFrame.contains(tokAppKit),
                      !win.occludersAbove.contains(where: { $0.intersects(tokAppKit.insetBy(dx: -4, dy: -4)) }) else {
                    continue
                }

                let localOffset = max(0, tok.utf16Location - line.utf16Location)
                let fgColor = lineStyle.foregroundAt(localUTF16Offset: localOffset)

                let candidate = PluckableTextToken(
                    id: tokenID,
                    text: tok.text,
                    areaKey: line.areaKey,
                    windowID: line.windowID,
                    ownerPID: line.ownerPID,
                    ownerName: line.ownerName,
                    appKitFrame: tokAppKit,
                    lineSurface: line,
                    fontName: lineStyle.fontName,
                    fontSize: lineStyle.fontSize,
                    foregroundColor: fgColor,
                    editorBackgroundColor: lineStyle.editorBackground,
                    isDarkEditor: lineStyle.isDarkEditor
                )

                if let nearX = nearAppKitX, line.id == preferredLineID {
                    let dist = abs(tokAppKit.midX - nearX)
                    if dist < bestDistance {
                        bestDistance = dist
                        bestCandidate = candidate
                    }
                } else {
                    return candidate
                }
            }

            if let bestCandidate {
                return bestCandidate
            }
        }

        return nil
    }

    private struct ResolvedLineStyle {
        var fontName: String
        var fontSize: CGFloat
        var runForegrounds: [(range: NSRange, color: RGBAColor)]
        var defaultForeground: RGBAColor
        var editorBackground: RGBAColor
        var isDarkEditor: Bool

        func foregroundAt(localUTF16Offset: Int) -> RGBAColor {
            if let hit = runForegrounds.first(where: { NSLocationInRange(localUTF16Offset, $0.range) }) {
                return hit.color
            }
            return defaultForeground
        }
    }

    private func queryLineAttributedColorsAndFont(
        for element: AXUIElement,
        lineRange: CFRange,
        systemDarkFallback: Bool
    ) -> ResolvedLineStyle {
        var fontName = "SFMono-Regular"
        var fontSize: CGFloat = 13.0
        var runForegrounds: [(range: NSRange, color: RGBAColor)] = []
        var explicitBg: RGBAColor?

        var mutableRange = lineRange
        if permitsText(element), mutableRange.length > 0,
           let param = AXValueCreate(.cfRange, &mutableRange) {
            var attrRef: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(
                element,
                kAXAttributedStringForRangeParameterizedAttribute as CFString,
                param,
                &attrRef
            ) == .success,
            let attrStr = attrRef as? NSAttributedString,
            attrStr.length > 0 {
                let fullRange = NSRange(location: 0, length: attrStr.length)
                attrStr.enumerateAttributes(in: fullRange, options: []) { attrs, range, _ in
                    if let fontDict = attrs[NSAttributedString.Key("AXFont")] as? [String: Any] {
                        if let name = fontDict["AXFontName"] as? String, !name.isEmpty {
                            fontName = name
                        }
                        if let sz = (fontDict["AXFontSize"] as? CGFloat)
                            ?? (fontDict["AXFontSize"] as? NSNumber).map({ CGFloat($0.doubleValue) }),
                           sz >= 9 && sz <= 28 {
                            fontSize = sz
                        }
                    }
                    if let fgObj = attrs[NSAttributedString.Key("AXForegroundColor")],
                       CFGetTypeID(fgObj as CFTypeRef) == CGColor.typeID,
                       let rgba = Self.srgbColor(from: fgObj as! CGColor) {
                        runForegrounds.append((range, rgba))
                    }
                    if explicitBg == nil,
                       let bgObj = attrs[NSAttributedString.Key("AXBackgroundColor")],
                       CFGetTypeID(bgObj as CFTypeRef) == CGColor.typeID,
                       let rgba = Self.srgbColor(from: bgObj as! CGColor),
                       rgba.a >= 0.35 {
                        explicitBg = rgba
                    }
                }
            }
        }

        let theme = DesktopTextLineScanner.inferEditorBackgroundTheme(
            explicitBackground: explicitBg,
            lineForegroundSamples: runForegrounds.map(\.color),
            fallbackSystemDark: systemDarkFallback
        )
        let defaultFG = runForegrounds.first?.color
            ?? (theme.isDark ? RGBAColor(hex: "#F1F5F9") : RGBAColor(hex: "#1E293B"))

        return ResolvedLineStyle(
            fontName: fontName,
            fontSize: fontSize,
            runForegrounds: runForegrounds,
            defaultForeground: defaultFG,
            editorBackground: theme.background,
            isDarkEditor: theme.isDark
        )
    }

    private static func srgbColor(from cgColor: CGColor) -> RGBAColor? {
        guard let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let converted = cgColor.converted(to: srgbSpace, intent: .defaultIntent, options: nil),
              let comps = converted.components,
              comps.count >= 4 else {
            return nil
        }
        return RGBAColor(
            r: Double(comps[0]),
            g: Double(comps[1]),
            b: Double(comps[2]),
            a: Double(comps[3])
        )
    }
}
