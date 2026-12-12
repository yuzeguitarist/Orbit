import CoreGraphics
import Darwin
import Foundation

func legacyTruncatedText(_ text: String, limit: Int) -> String {
    guard limit > 0 else { return "" }
    let normalized = text
        .components(separatedBy: .whitespacesAndNewlines)
        .filter { !$0.isEmpty }
        .joined(separator: " ")
    guard normalized.count > limit else { return normalized }
    return String(normalized.prefix(limit)) + "..."
}

func legacyMaxRadiusAlong(
    direction: CGVector,
    windowCenter: CGPoint,
    safeBounds: CGRect,
    fallbackRadius: CGFloat
) -> CGFloat {
    guard safeBounds.width > 0, safeBounds.height > 0 else { return fallbackRadius }

    var candidates: [CGFloat] = []
    if abs(direction.dx) > 0.0001 {
        candidates.append((safeBounds.minX - windowCenter.x) / direction.dx)
        candidates.append((safeBounds.maxX - windowCenter.x) / direction.dx)
    }
    if abs(direction.dy) > 0.0001 {
        candidates.append((safeBounds.minY - windowCenter.y) / direction.dy)
        candidates.append((safeBounds.maxY - windowCenter.y) / direction.dy)
    }

    let positive = candidates.filter { $0 > 0 }
    return positive.min() ?? fallbackRadius
}

func legacyFirstLetter(of name: String) -> Character? {
    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedName.isEmpty else { return nil }

    let latinized = trimmedName.applyingTransform(.toLatin, reverse: false) ?? trimmedName
    let stripped = latinized.applyingTransform(.stripDiacritics, reverse: false) ?? latinized
    guard let firstLetter = stripped.unicodeScalars.first(where: CharacterSet.letters.contains) else { return nil }
    return String(firstLetter).uppercased().first
}

func legacyWindowOwnerProcessIdentifiers() -> Set<pid_t>? {
    guard let infoList = CGWindowListCopyWindowInfo(
        [.optionAll, .excludeDesktopElements],
        kCGNullWindowID
    ) as? [[String: Any]] else { return nil }
    return Set(infoList.compactMap { info in
        guard let owner = info[kCGWindowOwnerPID as String] as? Int,
              let pid = pid_t(exactly: owner), pid > 0,
              let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
              let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
              let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
              bounds.width > 1, bounds.height > 1 else { return nil }
        return pid
    })
}

struct Measurement {
    let wall: Double
    let cpu: Double
    let checksum: Int
}

func processCPUSeconds() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    func seconds(_ value: timeval) -> Double {
        Double(value.tv_sec) + Double(value.tv_usec) / 1_000_000
    }
    return seconds(usage.ru_utime) + seconds(usage.ru_stime)
}

func measure(iterations: Int, rounds: Int = 5, _ body: () -> Int) -> Measurement {
    _ = body()
    var bestWall = Double.infinity
    var bestCPU = Double.infinity
    var checksum = 0
    for _ in 0..<rounds {
        let wallStart = Date.timeIntervalSinceReferenceDate
        let cpuStart = processCPUSeconds()
        var roundChecksum = 0
        for _ in 0..<iterations {
            roundChecksum &+= body()
        }
        let cpu = processCPUSeconds() - cpuStart
        let wall = Date.timeIntervalSinceReferenceDate - wallStart
        bestWall = min(bestWall, wall)
        bestCPU = min(bestCPU, cpu)
        checksum = roundChecksum
    }
    return Measurement(wall: bestWall, cpu: bestCPU, checksum: checksum)
}

@discardableResult
func report(_ name: String, legacy: Measurement, current: Measurement, iterations: Int) -> Double {
    let wallSpeedup = legacy.wall / current.wall
    let cpuSpeedup = legacy.cpu / current.cpu
    print(String(format: "%@: legacy %.3f ms wall / %.3f ms cpu; current %.3f ms wall / %.3f ms cpu; speedup %.2fx wall / %.2fx cpu (checksum %d/%d, %d iterations)",
                 name,
                 legacy.wall * 1000, legacy.cpu * 1000,
                 current.wall * 1000, current.cpu * 1000,
                 wallSpeedup, cpuSpeedup,
                 legacy.checksum, current.checksum, iterations))
    return cpuSpeedup
}

let textCorpus = (0..<512).map { index in
    "  Line \(index) with repeated words\nand a second line\twith columns  \n\n plus trailing space   "
}
for text in textCorpus {
    precondition(legacyTruncatedText(text, limit: 16) == ClipboardTextFormatter.truncatedText(text, limit: 16))
}
// Production normalizes each clipboard summary once when it is decoded; rendering only truncates that stored value.
let normalizedTextCorpus = textCorpus.map(ClipboardTextFormatter.normalizedText)

let names = [
    "Safari", "Xcode", "Finder", "Visual Studio Code", "1Password", "Éditeur", "腾讯视频",
    "Google Chrome", "Terminal", "Notion", "Discord", "123 Browser", "123"
]
for name in names {
    precondition(legacyFirstLetter(of: name) == AppNameLetterFormatter.firstLetter(of: name))
}

let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
let center = CGPoint(x: 720, y: 450)
let directions = (0..<1024).map { index -> CGVector in
    let angle = Double(index) * 0.613 + 0.17
    return CGVector(dx: cos(angle) * 0.83, dy: sin(angle) * 1.19)
}
for direction in directions {
    let legacy = legacyMaxRadiusAlong(direction: direction, windowCenter: center, safeBounds: bounds, fallbackRadius: 300)
    let current = DragGeometry.maxRadiusAlong(direction: direction, windowCenter: center, safeBounds: bounds, fallbackRadius: 300)
    precondition(legacy == current)
}

let textIterations = 20_000
let legacyText = measure(iterations: textIterations) {
    var value = 0
    for text in textCorpus.prefix(32) {
        value &+= legacyTruncatedText(text, limit: 16).count
    }
    return value
}

let currentText = measure(iterations: textIterations) {
    var value = 0
    for text in normalizedTextCorpus.prefix(32) {
        value &+= ClipboardTextFormatter.truncatedNormalizedText(text, limit: 16).count
    }
    return value
}
let textRenderingSpeedup = report("clipboard card text rendering", legacy: legacyText, current: currentText, iterations: textIterations)

let letterIterations = 20_000
let legacyLetters = measure(iterations: letterIterations) {
    var value = 0
    for name in names {
        value &+= Int(legacyFirstLetter(of: name)?.asciiValue ?? 0)
    }
    return value
}
let currentLetters = measure(iterations: letterIterations) {
    var value = 0
    for name in names {
        value &+= Int(AppNameLetterFormatter.firstLetter(of: name)?.asciiValue ?? 0)
    }
    return value
}
let firstLetterSpeedup = report("application first-letter extraction", legacy: legacyLetters, current: currentLetters, iterations: letterIterations)

let dragIterations = 30_000
let legacyDrag = measure(iterations: dragIterations) {
    var value = 0
    for direction in directions.prefix(64) {
        value &+= Int(legacyMaxRadiusAlong(direction: direction, windowCenter: center, safeBounds: bounds, fallbackRadius: 300))
    }
    return value
}
let currentDrag = measure(iterations: dragIterations) {
    var value = 0
    for direction in directions.prefix(64) {
        value &+= Int(DragGeometry.maxRadiusAlong(direction: direction, windowCenter: center, safeBounds: bounds, fallbackRadius: 300))
    }
    return value
}
let dragGeometrySpeedup = report("drag edge-radius calculation", legacy: legacyDrag, current: currentDrag, iterations: dragIterations)

let windowIterations = 200
let legacyWindows = measure(iterations: windowIterations, rounds: 3) {
    legacyWindowOwnerProcessIdentifiers()?.count ?? 0
}
let currentWindows = measure(iterations: windowIterations, rounds: 3) {
    WindowVisibilityChecker.windowOwnerProcessIdentifiers()?.count ?? 0
}
report("window-owner extraction", legacy: legacyWindows, current: currentWindows, iterations: windowIterations)

let requiredSpeedups = [
    (name: "clipboard card text rendering", speedup: textRenderingSpeedup, minimum: 3.0),
    (name: "application first-letter extraction", speedup: firstLetterSpeedup, minimum: 1.05),
    (name: "drag edge-radius calculation", speedup: dragGeometrySpeedup, minimum: 5.0),
]
for requirement in requiredSpeedups where requirement.speedup < requirement.minimum {
    print(String(format: "regression gate failed: %@ speedup %.2fx is below %.2fx", requirement.name, requirement.speedup, requirement.minimum))
    exit(1)
}
print("regression gates passed")
