import AppKit
import ApplicationServices
import Carbon
import Foundation

let hotKeyCode = UInt32(kVK_ANSI_T)
let hotKeyModifiers = UInt32(optionKey)
let hotKeySignature = OSType(0x54415247) // "TARG"
let hotKeyIDValue = UInt32(1)

let terminalBundleIDs: Set<String> = [
    "com.apple.Terminal",
    "com.googlecode.iterm2",
    "com.github.wez.wezterm",
    "io.alacritty",
    "org.alacritty",
    "net.kovidgoyal.kitty",
    "dev.warp.Warp-Stable",
    "com.mitchellh.ghostty"
]

let terminalNames: Set<String> = [
    "Terminal",
    "iTerm2",
    "WezTerm",
    "Alacritty",
    "kitty",
    "Warp",
    "Ghostty"
]

let logURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Logs/TerminalArranger.log")

struct WindowItem {
    let appName: String
    let bundleID: String?
    let pid: pid_t
    let index: Int
    let element: AXUIElement
    let title: String
    let position: CGPoint
    let size: CGSize
    let visibleOrder: Int
    let visibleRect: CGRect
}

struct VisibleWindow {
    let pid: pid_t
    let title: String
    let rect: CGRect
}

struct TerminalScriptWindow {
    let id: Int
    let title: String
    let rect: CGRect
}

struct Layout {
    let rowCounts: [Int]

    var description: String {
        rowCounts.map(String.init).joined(separator: "+")
    }
}

struct TargetFrame {
    let position: CGPoint
    let size: CGSize
}

func log(_ message: String) {
    let formatter = ISO8601DateFormatter()
    let line = "[\(formatter.string(from: Date()))] \(message)\n"
    do {
        try FileManager.default.createDirectory(
            at: logURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        if FileManager.default.fileExists(atPath: logURL.path) {
            let handle = try FileHandle(forWritingTo: logURL)
            try handle.seekToEnd()
            if let data = line.data(using: .utf8) {
                try handle.write(contentsOf: data)
            }
            try handle.close()
        } else {
            try line.write(to: logURL, atomically: true, encoding: .utf8)
        }
    } catch {
        fputs("\(line)", stderr)
    }
}

func isAccessibilityTrusted(prompt: Bool) -> Bool {
    let options = [
        kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt
    ] as CFDictionary

    return AXIsProcessTrustedWithOptions(options)
}

func axString(_ element: AXUIElement, _ attribute: String) -> String? {
    var value: CFTypeRef?
    let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
    guard error == .success else {
        return nil
    }

    return value as? String
}

func axBool(_ element: AXUIElement, _ attribute: String) -> Bool? {
    var value: CFTypeRef?
    let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
    guard error == .success else {
        return nil
    }

    return value as? Bool
}

func axPoint(_ element: AXUIElement, _ attribute: String) -> CGPoint? {
    var value: CFTypeRef?
    let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
    guard error == .success, let axValue = value else {
        return nil
    }

    guard CFGetTypeID(axValue) == AXValueGetTypeID() else {
        return nil
    }

    var point = CGPoint.zero
    guard AXValueGetValue((axValue as! AXValue), .cgPoint, &point) else {
        return nil
    }

    return point
}

func axSize(_ element: AXUIElement, _ attribute: String) -> CGSize? {
    var value: CFTypeRef?
    let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
    guard error == .success, let axValue = value else {
        return nil
    }

    guard CFGetTypeID(axValue) == AXValueGetTypeID() else {
        return nil
    }

    var size = CGSize.zero
    guard AXValueGetValue((axValue as! AXValue), .cgSize, &size) else {
        return nil
    }

    return size
}

func setAXPoint(_ element: AXUIElement, _ attribute: String, _ point: CGPoint) -> AXError {
    var mutablePoint = point
    guard let value = AXValueCreate(.cgPoint, &mutablePoint) else {
        return .failure
    }

    return AXUIElementSetAttributeValue(element, attribute as CFString, value)
}

func setAXSize(_ element: AXUIElement, _ attribute: String, _ size: CGSize) -> AXError {
    var mutableSize = size
    guard let value = AXValueCreate(.cgSize, &mutableSize) else {
        return .failure
    }

    return AXUIElementSetAttributeValue(element, attribute as CFString, value)
}

func runAppleScript(_ source: String) -> (ok: Bool, output: String) {
    guard let script = NSAppleScript(source: source) else {
        return (false, "Failed to create AppleScript.")
    }

    var errorInfo: NSDictionary?
    let result = script.executeAndReturnError(&errorInfo)
    if let errorInfo {
        return (false, "\(errorInfo)")
    }

    return (true, (result.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
}

func appleTerminalWindows() -> [TerminalScriptWindow] {
    let script = """
    set oldDelimiters to AppleScript's text item delimiters
    set tabChar to ASCII character 9
    set rows to {}
    tell application "Terminal"
      repeat with w in windows
        if visible of w is true and miniaturized of w is false then
          set b to bounds of w
          set rowText to ((id of w as string) & tabChar & (name of w as string) & tabChar & ((item 1 of b) as string) & tabChar & ((item 2 of b) as string) & tabChar & ((item 3 of b) as string) & tabChar & ((item 4 of b) as string))
          set end of rows to rowText
        end if
      end repeat
    end tell
    set AppleScript's text item delimiters to linefeed
    set resultText to rows as string
    set AppleScript's text item delimiters to oldDelimiters
    return resultText
    """

    let result = runAppleScript(script)
    guard result.ok, !result.output.isEmpty else {
        if !result.ok {
            log("Failed to read Terminal windows via AppleScript: \(result.output)")
        }
        return []
    }

    return result.output.split(separator: "\n").compactMap { line -> TerminalScriptWindow? in
        let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
        guard parts.count == 6,
              let id = Int(parts[0]),
              let left = Double(parts[2]),
              let top = Double(parts[3]),
              let right = Double(parts[4]),
              let bottom = Double(parts[5]) else {
            return nil
        }

        return TerminalScriptWindow(
            id: id,
            title: String(parts[1]),
            rect: CGRect(
                x: CGFloat(left),
                y: CGFloat(top),
                width: CGFloat(right - left),
                height: CGFloat(bottom - top)
            )
        )
    }
}

func visibleWindows() -> [VisibleWindow] {
    guard let windowInfo = CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements],
        kCGNullWindowID
    ) as? [[String: Any]] else {
        return []
    }

    return windowInfo.compactMap { item -> VisibleWindow? in
        guard let pidNumber = item[kCGWindowOwnerPID as String] as? NSNumber,
              let layerNumber = item[kCGWindowLayer as String] as? NSNumber,
              layerNumber.intValue == 0,
              let bounds = item[kCGWindowBounds as String] as? [String: Any],
              let x = bounds["X"] as? CGFloat,
              let y = bounds["Y"] as? CGFloat,
              let width = bounds["Width"] as? CGFloat,
              let height = bounds["Height"] as? CGFloat,
              width > 120,
              height > 80 else {
            return nil
        }

        return VisibleWindow(
            pid: pidNumber.int32Value,
            title: item[kCGWindowName as String] as? String ?? "",
            rect: CGRect(x: x, y: y, width: width, height: height)
        )
    }
}

func rectsMatch(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
    abs(lhs.minX - rhs.minX) <= 16
        && abs(lhs.minY - rhs.minY) <= 16
        && abs(lhs.width - rhs.width) <= 32
        && abs(lhs.height - rhs.height) <= 32
}

func matchingVisibleWindow(
    pid: pid_t,
    title: String,
    position: CGPoint,
    size: CGSize,
    visibleByPID: [pid_t: [(offset: Int, window: VisibleWindow)]]
) -> (offset: Int, window: VisibleWindow)? {
    let rect = CGRect(origin: position, size: size)
    guard let candidates = visibleByPID[pid] else {
        return nil
    }

    if let titleMatch = candidates.first(where: { candidate in
        !title.isEmpty && !candidate.window.title.isEmpty && title == candidate.window.title
    }) {
        return titleMatch
    }

    return candidates.first { candidate in
        rectsMatch(rect, candidate.window.rect)
    }
}

func compareWindowRects(_ left: CGRect, _ right: CGRect) -> Bool {
    if abs(left.minY - right.minY) > 20 {
        return left.minY < right.minY
    }

    if abs(left.minX - right.minX) > 20 {
        return left.minX < right.minX
    }

    if abs(left.height - right.height) > 20 {
        return left.height > right.height
    }

    return left.width > right.width
}

func compareWindows(_ left: WindowItem, _ right: WindowItem) -> Bool {
    if !rectsMatch(left.visibleRect, right.visibleRect) {
        return compareWindowRects(left.visibleRect, right.visibleRect)
    }

    if left.visibleOrder != right.visibleOrder {
        return left.visibleOrder < right.visibleOrder
    }

    if left.pid != right.pid {
        return left.pid < right.pid
    }

    return left.index < right.index
}

func shouldUseEqualColumns(_ layout: Layout) -> Bool {
    guard let first = layout.rowCounts.first else {
        return true
    }

    return layout.rowCounts.allSatisfy { $0 == first }
}

func equalColumnFrames(count: Int, frame: CGRect, layout: Layout) -> [TargetFrame] {
    let columns = layout.rowCounts.max() ?? 1
    let rows = layout.rowCounts.count
    let gap = CGFloat(count == 1 ? 0 : 6)
    let cellWidth = floor((frame.width - gap * CGFloat(columns - 1)) / CGFloat(columns))
    let rowHeight = floor((frame.height - gap * CGFloat(rows - 1)) / CGFloat(rows))
    var frames: [TargetFrame] = []

    for row in 0..<rows {
        for column in 0..<columns {
            guard frames.count < count else {
                break
            }

            let x = frame.minX + CGFloat(column) * (cellWidth + gap)
            let y = frame.minY + CGFloat(row) * (rowHeight + gap)
            frames.append(TargetFrame(
                position: CGPoint(x: round(x), y: round(y)),
                size: CGSize(width: cellWidth, height: rowHeight)
            ))
        }
    }

    return frames
}

func matchingTerminalScriptWindow(
    for window: WindowItem,
    candidates: [TerminalScriptWindow],
    usedIDs: Set<Int>
) -> TerminalScriptWindow? {
    if let titleMatch = candidates.first(where: { candidate in
        !usedIDs.contains(candidate.id)
            && !window.title.isEmpty
            && !candidate.title.isEmpty
            && window.title == candidate.title
    }) {
        return titleMatch
    }

    return candidates.first { candidate in
        !usedIDs.contains(candidate.id)
            && rectsMatch(window.visibleRect, candidate.rect)
    }
}

func rowIndexAndColumnCount(
    for offset: Int,
    targets: [(window: WindowItem, target: TargetFrame)]
) -> (rowIndex: Int, columnCount: Int, rowCount: Int) {
    var rows: [[Int]] = []

    for (index, item) in targets.enumerated() {
        if let rowIndex = rows.firstIndex(where: { existingRow in
            guard let first = existingRow.first else {
                return false
            }

            return abs(targets[first].target.position.y - item.target.position.y) <= 4
        }) {
            rows[rowIndex].append(index)
        } else {
            rows.append([index])
        }
    }

    rows.sort { left, right in
        guard let leftFirst = left.first, let rightFirst = right.first else {
            return left.count > right.count
        }

        return targets[leftFirst].target.position.y < targets[rightFirst].target.position.y
    }

    for (rowIndex, row) in rows.enumerated() where row.contains(offset) {
        return (rowIndex, row.count, rows.count)
    }

    return (0, targets.count, 1)
}

func terminalAdjustedTarget(
    offset: Int,
    targets: [(window: WindowItem, target: TargetFrame)]
) -> TargetFrame {
    let rowInfo = rowIndexAndColumnCount(for: offset, targets: targets)
    let target = targets[offset].target
    var position = target.position
    var size = target.size

    if rowInfo.rowCount == 2 {
        size.height += 1
        if rowInfo.rowIndex == 1 {
            position.y += 3
        }
    }

    if rowInfo.columnCount == 2 {
        size.width += 2
    }

    return TargetFrame(position: position, size: size)
}

func rowInfoForLayout(offset: Int, layout: Layout) -> (rowIndex: Int, columnCount: Int, rowCount: Int) {
    var currentOffset = 0

    for (rowIndex, columnCount) in layout.rowCounts.enumerated() {
        if offset < currentOffset + columnCount {
            return (rowIndex, columnCount, layout.rowCounts.count)
        }

        currentOffset += columnCount
    }

    return (0, layout.rowCounts.first ?? 1, layout.rowCounts.count)
}

func terminalAdjustedTarget(
    target: TargetFrame,
    rowInfo: (rowIndex: Int, columnCount: Int, rowCount: Int),
    adjustHeight: Bool = true
) -> TargetFrame {
    var position = target.position
    var size = target.size

    if adjustHeight && rowInfo.rowCount == 2 {
        size.height += 1
        if rowInfo.rowIndex == 1 {
            position.y += 3
        }
    }

    if rowInfo.columnCount == 2 {
        size.width += 2
    }

    return TargetFrame(position: position, size: size)
}

func terminalGridCharacterSize(columnCount: Int) -> (columns: Int, rows: Int)? {
    switch columnCount {
    case 2:
        return (102, 25)
    case 3:
        return (66, 25)
    default:
        return nil
    }
}

func describeTerminalScriptWindows(_ windows: [TerminalScriptWindow]) -> String {
    windows.enumerated().map { offset, window in
        "#\(offset + 1) \(Int(round(window.rect.minX))),\(Int(round(window.rect.minY))) \(Int(round(window.rect.width)))x\(Int(round(window.rect.height)))"
    }.joined(separator: "; ")
}

func arrangeAppleTerminalDirectly() -> Bool {
    let terminalWindows = appleTerminalWindows()
    guard !terminalWindows.isEmpty else {
        return false
    }

    let count = terminalWindows.count
    let layout = layoutForWindowCount(count)
    let frame = visibleFrameForAXCoordinates()
    let frames = targetFrames(count: count, frame: frame, layout: layout)
    var sizeCommands: [String] = []
    var boundsCommands: [String] = []

    for index in 0..<count {
        let rowInfo = rowInfoForLayout(offset: index, layout: layout)
        let adjustedTarget = terminalAdjustedTarget(target: frames[index], rowInfo: rowInfo)
        let left = Int(round(adjustedTarget.position.x))
        let top = Int(round(adjustedTarget.position.y))
        let right = Int(round(adjustedTarget.position.x + adjustedTarget.size.width))
        let bottom = Int(round(adjustedTarget.position.y + adjustedTarget.size.height))
        let appleScriptIndex = index + 1

        if let characterSize = terminalGridCharacterSize(columnCount: rowInfo.columnCount) {
            sizeCommands.append("""
            try
              set number of columns of item \(appleScriptIndex) of visibleWindows to \(characterSize.columns)
              set number of rows of item \(appleScriptIndex) of visibleWindows to \(characterSize.rows)
            end try
            """)
        }

        boundsCommands.append("""
        try
          set bounds of item \(appleScriptIndex) of visibleWindows to {\(left), \(top), \(right), \(bottom)}
        end try
        """)
    }

    let script = """
    tell application "Terminal"
      set visibleWindows to {}
      repeat with w in windows
        if visible of w is true and miniaturized of w is false then set end of visibleWindows to w
      end repeat
      \(sizeCommands.joined(separator: "\n"))
      delay 0.1
      \(boundsCommands.joined(separator: "\n"))
      delay 0.1
      \(boundsCommands.joined(separator: "\n"))
    end tell
    """

    let result = runAppleScript(script)
    if !result.ok {
        log("Failed to arrange Apple Terminal directly: \(result.output)")
        return false
    }

    let actual = appleTerminalWindows()
    log("Arranged \(count) visible Apple Terminal window(s) as rows \(layout.description). \(describeTerminalScriptWindows(actual))")
    return true
}

func isSettable(_ element: AXUIElement, _ attribute: String) -> Bool {
    var settable = DarwinBoolean(false)
    let error = AXUIElementIsAttributeSettable(element, attribute as CFString, &settable)
    return error == .success && settable.boolValue
}

func isManageableWindow(_ window: AXUIElement) -> Bool {
    if axBool(window, kAXMinimizedAttribute) == true {
        return false
    }

    if let role = axString(window, kAXRoleAttribute), role != kAXWindowRole {
        return false
    }

    return isSettable(window, kAXPositionAttribute)
        && isSettable(window, kAXSizeAttribute)
}

func terminalWindows() -> [WindowItem] {
    let visibleList = visibleWindows()
    let visibleByPID = Dictionary(grouping: visibleList.enumerated().map { (offset, window) in
        (offset: offset, window: window)
    }, by: { $0.window.pid })
    let apps = NSWorkspace.shared.runningApplications.filter { app in
        guard !app.isTerminated else {
            return false
        }

        if let bundleID = app.bundleIdentifier, terminalBundleIDs.contains(bundleID) {
            return true
        }

        if let name = app.localizedName, terminalNames.contains(name) {
            return true
        }

        return false
    }

    return apps.flatMap { app -> [WindowItem] in
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &value)
        guard error == .success, let windowList = value as? [AXUIElement] else {
            return []
        }

        let appName = app.localizedName ?? app.bundleIdentifier ?? "\(app.processIdentifier)"

        return windowList.enumerated().compactMap { index, window in
            guard isManageableWindow(window) else {
                return nil
            }

            let title = axString(window, kAXTitleAttribute) ?? ""
            let position = axPoint(window, kAXPositionAttribute) ?? .zero
            let size = axSize(window, kAXSizeAttribute) ?? .zero

            guard let visibleMatch = matchingVisibleWindow(
                pid: app.processIdentifier,
                title: title,
                position: position,
                size: size,
                visibleByPID: visibleByPID
            ) else {
                return nil
            }

            return WindowItem(
                appName: appName,
                bundleID: app.bundleIdentifier,
                pid: app.processIdentifier,
                index: index,
                element: window,
                title: title,
                position: position,
                size: size,
                visibleOrder: visibleMatch.offset,
                visibleRect: visibleMatch.window.rect
            )
        }
    }
}

func visibleFrameForAXCoordinates() -> CGRect {
    let screen = NSScreen.main ?? NSScreen.screens.first
    guard let screen else {
        return CGRect(x: 0, y: 0, width: 1280, height: 800)
    }

    let screenFrame = screen.frame
    let visibleFrame = screen.visibleFrame

    // AX window coordinates use a top-left origin. NSScreen uses a bottom-left
    // origin, so convert the visible work area into AX coordinates.
    let topY = screenFrame.maxY - visibleFrame.maxY

    return CGRect(
        x: visibleFrame.minX,
        y: topY,
        width: visibleFrame.width,
        height: visibleFrame.height
    )
}

func layoutForWindowCount(_ count: Int) -> Layout {
    switch count {
    case 0, 1:
        return Layout(rowCounts: [1])
    case 2:
        return Layout(rowCounts: [2])
    case 3:
        return Layout(rowCounts: [2, 1])
    case 4:
        return Layout(rowCounts: [2, 2])
    case 5:
        return Layout(rowCounts: [2, 3])
    case 6:
        return Layout(rowCounts: [3, 3])
    default:
        let columns = Int(ceil(sqrt(Double(count))))
        let rows = Int(ceil(Double(count) / Double(columns)))
        var remaining = count
        var rowCounts: [Int] = []
        for _ in 0..<rows {
            let inRow = min(columns, remaining)
            rowCounts.append(inRow)
            remaining -= inRow
        }
        return Layout(rowCounts: rowCounts)
    }
}

func targetFrames(count: Int, frame: CGRect, layout: Layout) -> [TargetFrame] {
    if shouldUseEqualColumns(layout) {
        return equalColumnFrames(count: count, frame: frame, layout: layout)
    }

    let gap = CGFloat(count == 1 ? 0 : 6)
    let rowCount = layout.rowCounts.count
    let rowHeight = floor((frame.height - gap * CGFloat(rowCount - 1)) / CGFloat(rowCount))
    var frames: [TargetFrame] = []

    for (row, columns) in layout.rowCounts.enumerated() {
        let cellWidth = floor((frame.width - gap * CGFloat(columns - 1)) / CGFloat(columns))
        let y = frame.minY + CGFloat(row) * (rowHeight + gap)

        for column in 0..<columns {
            let x = frame.minX + CGFloat(column) * (cellWidth + gap)
            frames.append(TargetFrame(
                position: CGPoint(x: round(x), y: round(y)),
                size: CGSize(width: cellWidth, height: rowHeight)
            ))
        }
    }

    return Array(frames.prefix(count))
}

func applyAppleTerminalTargets(_ targets: [(window: WindowItem, target: TargetFrame)]) -> Set<Int> {
    let terminalTargets = targets.enumerated().filter { _, item in
        item.window.bundleID == "com.apple.Terminal"
    }
    guard !terminalTargets.isEmpty else {
        return []
    }

    let terminalCandidates = appleTerminalWindows()
    guard !terminalCandidates.isEmpty else {
        return []
    }

    var usedTerminalIDs = Set<Int>()
    var handledTargetOffsets = Set<Int>()
    var sizeCommands: [String] = []
    var boundsCommands: [String] = []

    if terminalTargets.count == targets.count, terminalCandidates.count >= terminalTargets.count {
        let terminalCount = terminalTargets.count
        let frame = visibleFrameForAXCoordinates()
        let layout = layoutForWindowCount(terminalCount)
        let terminalFrames = targetFrames(count: terminalCount, frame: frame, layout: layout)

        for index in 0..<terminalCount {
            let offset = terminalTargets[index].offset
            handledTargetOffsets.insert(offset)

            let rowInfo = rowInfoForLayout(offset: index, layout: layout)
            let adjustedTarget = terminalAdjustedTarget(target: terminalFrames[index], rowInfo: rowInfo)
            let left = Int(round(adjustedTarget.position.x))
            let top = Int(round(adjustedTarget.position.y))
            let right = Int(round(adjustedTarget.position.x + adjustedTarget.size.width))
            let bottom = Int(round(adjustedTarget.position.y + adjustedTarget.size.height))
            let characterSize = terminalGridCharacterSize(columnCount: rowInfo.columnCount)
            let appleScriptIndex = index + 1

            if let characterSize {
                sizeCommands.append("""
                try
                  set number of columns of item \(appleScriptIndex) of visibleWindows to \(characterSize.columns)
                  set number of rows of item \(appleScriptIndex) of visibleWindows to \(characterSize.rows)
                end try
                """)
            }

            boundsCommands.append("""
            try
              set bounds of item \(appleScriptIndex) of visibleWindows to {\(left), \(top), \(right), \(bottom)}
            end try
            """)
        }

        let script = """
        tell application "Terminal"
          set visibleWindows to {}
          repeat with w in windows
            if visible of w is true and miniaturized of w is false then set end of visibleWindows to w
          end repeat
          \(sizeCommands.joined(separator: "\n"))
          delay 0.1
          \(boundsCommands.joined(separator: "\n"))
          delay 0.1
          \(boundsCommands.joined(separator: "\n"))
        end tell
        """

        let result = runAppleScript(script)
        if !result.ok {
            log("Failed to arrange Terminal via AppleScript: \(result.output)")
            return []
        }

        return handledTargetOffsets
    }

    for (_, pair) in terminalTargets.enumerated() {
        let offset = pair.offset
        let item = pair.element
        let match: TerminalScriptWindow?

        match = matchingTerminalScriptWindow(
            for: item.window,
            candidates: terminalCandidates,
            usedIDs: usedTerminalIDs
        )

        guard let match else {
            continue
        }

        usedTerminalIDs.insert(match.id)
        handledTargetOffsets.insert(offset)

        let adjustedTarget = terminalAdjustedTarget(offset: offset, targets: targets)
        let left = Int(round(adjustedTarget.position.x))
        let top = Int(round(adjustedTarget.position.y))
        let right = Int(round(adjustedTarget.position.x + adjustedTarget.size.width))
        let bottom = Int(round(adjustedTarget.position.y + adjustedTarget.size.height))
        let rowInfo = rowIndexAndColumnCount(for: offset, targets: targets)
        let characterSize = terminalGridCharacterSize(columnCount: rowInfo.columnCount)

        if let characterSize {
            sizeCommands.append("""
            try
              set number of columns of window id \(match.id) to \(characterSize.columns)
              set number of rows of window id \(match.id) to \(characterSize.rows)
            end try
            """)
        }

        boundsCommands.append("""
        try
          set bounds of window id \(match.id) to {\(left), \(top), \(right), \(bottom)}
        end try
        """)
    }

    guard !boundsCommands.isEmpty else {
        return []
    }

    let script = """
    tell application "Terminal"
    \(sizeCommands.joined(separator: "\n"))
    delay 0.05
    \(boundsCommands.joined(separator: "\n"))
    delay 0.05
    \(boundsCommands.joined(separator: "\n"))
    end tell
    """

    let result = runAppleScript(script)
    if !result.ok {
        log("Failed to arrange Terminal via AppleScript: \(result.output)")
        return []
    }

    return handledTargetOffsets
}

func applyAXTargets(_ targets: [(window: WindowItem, target: TargetFrame)]) {
    for pass in 1...4 {
        for item in targets {
            _ = setAXSize(item.window.element, kAXSizeAttribute, item.target.size)
        }

        usleep(50_000)

        for item in targets {
            _ = setAXPoint(item.window.element, kAXPositionAttribute, item.target.position)
        }

        usleep(pass == 4 ? 90_000 : 50_000)
    }
}

func applyTargets(_ targets: [(window: WindowItem, target: TargetFrame)]) {
    let appleTerminalHandledOffsets = applyAppleTerminalTargets(targets)
    let axTargets = targets.enumerated().compactMap { offset, item in
        appleTerminalHandledOffsets.contains(offset) ? nil : item
    }

    applyAXTargets(axTargets)
    usleep(90_000)
}

func describeActualFrames(_ targets: [(window: WindowItem, target: TargetFrame)]) -> String {
    targets.enumerated().map { offset, item in
        let position = axPoint(item.window.element, kAXPositionAttribute) ?? .zero
        let size = axSize(item.window.element, kAXSizeAttribute) ?? .zero
        return "#\(offset + 1) \(Int(round(position.x))),\(Int(round(position.y))) \(Int(round(size.width)))x\(Int(round(size.height)))"
    }.joined(separator: "; ")
}

func arrangeTerminals() {
    if arrangeAppleTerminalDirectly() {
        return
    }

    guard isAccessibilityTrusted(prompt: false) else {
        log("Accessibility permission is not granted. Apple Terminal can be arranged through Automation; other terminal apps need Accessibility enabled manually in System Settings.")
        return
    }

    var windows = terminalWindows()
    guard !windows.isEmpty else {
        log("No terminal windows found.")
        return
    }

    windows.sort(by: compareWindows)

    let frame = visibleFrameForAXCoordinates()
    let count = windows.count
    let layout = layoutForWindowCount(count)
    let frames = targetFrames(count: count, frame: frame, layout: layout)
    let targets = Array(zip(windows, frames))

    applyTargets(targets)

    log("Arranged \(count) visible terminal window(s) as rows \(layout.description). \(describeActualFrames(targets))")
}

let hotKeyHandler: EventHandlerUPP = { _, event, _ in
    var receivedHotKeyID = EventHotKeyID()
    let error = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &receivedHotKeyID
    )

    guard error == noErr,
          receivedHotKeyID.signature == hotKeySignature,
          receivedHotKeyID.id == hotKeyIDValue else {
        return OSStatus(eventNotHandledErr)
    }

    log("Option+T pressed.")
    arrangeTerminals()

    return noErr
}

func installHotKey() -> Bool {
    var eventType = EventTypeSpec(
        eventClass: OSType(kEventClassKeyboard),
        eventKind: UInt32(kEventHotKeyPressed)
    )

    let target = GetApplicationEventTarget()

    let handlerError = InstallEventHandler(
        target,
        hotKeyHandler,
        1,
        &eventType,
        nil,
        nil
    )

    guard handlerError == noErr else {
        log("Failed to install hotkey handler: \(handlerError)")
        return false
    }

    var hotKeyRef: EventHotKeyRef?
    let hotKeyID = EventHotKeyID(signature: hotKeySignature, id: hotKeyIDValue)
    let registerError = RegisterEventHotKey(
        hotKeyCode,
        hotKeyModifiers,
        hotKeyID,
        target,
        UInt32(0),
        &hotKeyRef
    )

    guard registerError == noErr else {
        log("Failed to register Option+T hotkey: \(registerError)")
        return false
    }

    return true
}

if CommandLine.arguments.contains("--arrange-once") {
    arrangeTerminals()
    exit(0)
}

log("Starting Terminal Arranger.")

guard installHotKey() else {
    exit(1)
}

log("Ready. Press Option+T to arrange terminal windows.")
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.run()
