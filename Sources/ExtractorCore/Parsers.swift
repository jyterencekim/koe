import CoreGraphics
import Foundation

public enum RSVPKind: Equatable {
    case attending
    case notAttending
}

public struct ParsedParticipantRow: Equatable {
    public var name: String
    public var role: String
    public var isMe: Bool
    public var rawRole: String?
    public var rawText: String
}

public struct IndexedScheduleItem: Equatable {
    public var rowIndex: Int
    public var item: ScheduleItem
    public var isUpcoming: Bool
}

public struct RawScheduleRow: Equatable {
    public var rowIndex: Int
    public var texts: [String]
    public var hasAlertIcon: Bool

    public init(rowIndex: Int, texts: [String], hasAlertIcon: Bool = false) {
        self.rowIndex = rowIndex
        self.texts = texts
        self.hasAlertIcon = hasAlertIcon
    }
}

public struct RawDetailImage: Equatable {
    public var description: String
    public var frame: CGRect

    public init(description: String, frame: CGRect) {
        self.description = description
        self.frame = frame
    }
}

public struct RawCommentRow: Equatable {
    public var staticTexts: [String]
    public var textBody: String
    public var links: [String]
    public var hasProfileButton: Bool
    public var hasTextArea: Bool
    public var images: [RawDetailImage]

    public init(
        staticTexts: [String],
        textBody: String,
        links: [String] = [],
        hasProfileButton: Bool,
        hasTextArea: Bool,
        images: [RawDetailImage] = []
    ) {
        self.staticTexts = staticTexts
        self.textBody = textBody
        self.links = links
        self.hasProfileButton = hasProfileButton
        self.hasTextArea = hasTextArea
        self.images = images
    }
}

public enum Parsers {
    public static let englishWeekdays: Set<String> = [
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        "mon", "tue", "wed", "thu", "fri", "sat", "sun",
        "today", "tomorrow", "yesterday",
    ]

    public static let koreanWeekdays: Set<String> = [
        "월요일", "화요일", "수요일", "목요일", "금요일", "토요일", "일요일",
        "월", "화", "수", "목", "금", "토", "일",
        "오늘", "내일", "어제",
    ]

    public static let rsvpButtonLabels: Set<String> = [
        "attending", "not attending", "참석", "불참", "미정",
    ]

    public static func normalize(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
    }

    public static func parseParticipantRow(staticTexts: [String], imageDescriptions: [String]) -> ParsedParticipantRow? {
        let texts = staticTexts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard let name = texts.first else { return nil }

        var role = "멤버"
        var isMe = false
        var rawBadges: [String] = []

        for raw in imageDescriptions {
            let d = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if d.isEmpty { continue }
            rawBadges.append(d)
            let lower = d.lowercased()
            if lower.contains("king") || lower.contains("host") || lower.contains("owner") || (d.contains("방장") && !d.contains("부방장")) {
                role = "방장"
            } else if lower.contains("staff") || lower.contains("subhost") || lower.contains("manager") || d.contains("부방장") {
                if role != "방장" { role = "부방장" }
            } else if lower.contains("badge me") || lower == "me" || lower.hasPrefix("badge_me") || d == "나" {
                isMe = true
            }
        }

        return ParsedParticipantRow(
            name: name,
            role: role,
            isMe: isMe,
            rawRole: rawBadges.isEmpty ? nil : rawBadges.joined(separator: ", "),
            rawText: (texts + rawBadges).joined(separator: " | ")
        )
    }

    public static func parseScheduleListRows(_ rows: [RawScheduleRow], referenceDate: Date = Date()) -> [IndexedScheduleItem] {
        var results: [IndexedScheduleItem] = []
        var seenKeys: Set<String> = []
        var currentMonth: String?
        var currentDay: String?
        var currentWeekday: String?
        var seenTodayOrLater = false

        let todayStart = Calendar.current.startOfDay(for: referenceDate)

        for row in rows {
            let texts = row.texts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            let nonEmpty = texts.filter { !$0.isEmpty }
            if nonEmpty.isEmpty { continue }

            if row.hasAlertIcon
                || nonEmpty.contains(where: {
                    $0.localizedCaseInsensitiveContains("Expiry Date for Posts")
                        || $0.contains("보관 기간")
                        || $0.contains("Posts in Boards are saved")
                }) {
                continue
            }

            if nonEmpty.count == 1 && isMonthHeader(nonEmpty[0]) {
                currentMonth = nonEmpty[0]
                currentDay = nil
                currentWeekday = nil
                continue
            }

            var idx = 0
            if texts.count >= 2 && isDayNumber(texts[0]) && isWeekday(texts[1]) {
                currentDay = texts[0]
                currentWeekday = texts[1]
                idx = 2
                let wl = texts[1].lowercased()
                if wl == "today" || texts[1] == "오늘" || wl == "tomorrow" || texts[1] == "내일" {
                    seenTodayOrLater = true
                }
            }

            let remaining = Array(texts[idx...])
            guard let title = remaining.first(where: { !$0.isEmpty }), !title.isEmpty else { continue }
            let titleIdx = remaining.firstIndex(of: title) ?? 0
            let afterTitle = Array(remaining[(titleIdx + 1)...])

            var timeParts: [String] = []
            var locationParts: [String] = []
            var readingTime = true

            for part in afterTitle {
                if part.isEmpty {
                    readingTime = false
                    continue
                }
                if readingTime {
                    if looksLikeTimeLine(part) || timeParts.last?.hasSuffix("~") == true {
                        timeParts.append(part)
                        if !part.hasSuffix("~") && !part.hasSuffix("-") {
                            readingTime = false
                        }
                    } else {
                        readingTime = false
                        locationParts.append(part)
                    }
                } else {
                    locationParts.append(part)
                }
            }

            let dateStr: String?
            if let m = currentMonth, let d = currentDay {
                dateStr = currentWeekday.map { "\(m) \(d) (\($0))" } ?? "\(m) \(d)"
            } else {
                dateStr = currentMonth
            }

            let timeStr = timeParts.isEmpty ? nil : timeParts.joined(separator: " ")
            let locStr = locationParts.isEmpty ? nil : locationParts.joined(separator: " ")
            let datetime = [dateStr, timeStr].compactMap { $0 }.joined(separator: " ")
            let rawText = [dateStr, title, timeStr, locStr].compactMap { $0 }.joined(separator: " | ")

            let dedupKey = "\(dateStr ?? "")|\(normalize(title))|\(timeStr ?? "")|\(locStr ?? "")"
            if seenKeys.contains(dedupKey) { continue }
            seenKeys.insert(dedupKey)

            var isUpcoming = seenTodayOrLater
            if !isUpcoming, let parsedDate = parseDate(month: currentMonth, day: currentDay) {
                isUpcoming = parsedDate >= todayStart
            }

            let item = ScheduleItem(
                title: title,
                datetime: datetime.isEmpty ? nil : datetime,
                date: dateStr,
                time: timeStr,
                location: locStr,
                detailsLoaded: false,
                rawText: rawText,
                source: "ax"
            )
            results.append(IndexedScheduleItem(rowIndex: row.rowIndex, item: item, isUpcoming: isUpcoming))
        }

        return results
    }

    public static func parseCountLabel(_ s: String, kind: RSVPKind) -> Int? {
        let lower = s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .notAttending:
            return firstRegexInt(lower, patterns: [
                #"^(\d+)\s*not attending$"#,
                #"^not attending\s*(\d+)$"#,
                #"^(\d+)\s*명?\s*불참$"#,
                #"^불참\s*(\d+)\s*명?$"#,
            ])
        case .attending:
            if lower.contains("not attending") || lower.contains("불참") { return nil }
            return firstRegexInt(lower, patterns: [
                #"^(\d+)\s*attending$"#,
                #"^attending\s*(\d+)$"#,
                #"^(\d+)\s*명?\s*참석$"#,
                #"^참석\s*(\d+)\s*명?$"#,
            ])
        }
    }

    public static func isStatusLine(_ s: String) -> Bool {
        let lower = s.lowercased()
        return lower.hasPrefix("reminder:")
            || lower.contains("has ended")
            || lower.contains("알림:")
            || lower.contains("종료된")
    }

    public static func isSafeToClick(point: CGPoint, elementFrame: CGRect, guardedFrames: [CGRect]) -> Bool {
        guard elementFrame.width > 0 && elementFrame.height > 0 else { return false }
        for gf in guardedFrames {
            if gf.insetBy(dx: -3, dy: -3).contains(point) || gf.intersects(elementFrame) {
                return false
            }
        }
        return true
    }

    /// Finds the closest arrowdown icon strictly to the right of a count label on the same vertical band.
    public static func findPairedArrowIndex(for labelFrame: CGRect, among images: [RawDetailImage]) -> Int? {
        var bestIdx: Int?
        var bestDist = CGFloat.greatestFiniteMagnitude
        for (idx, img) in images.enumerated() {
            guard img.description.lowercased().contains("arrowdown") else { continue }
            let yDiff = abs(img.frame.midY - labelFrame.midY)
            let xGap = img.frame.minX - labelFrame.maxX
            if yDiff <= 12.0 && xGap >= -6.0 && xGap <= 36.0 && xGap < bestDist {
                bestDist = xGap
                bestIdx = idx
            }
        }
        return bestIdx
    }

    public static func parseCommentRow(_ raw: RawCommentRow) -> ScheduleComment? {
        // Skip likes/reaction rows (no profile button and no textarea)
        guard raw.hasProfileButton || raw.hasTextArea else { return nil }

        let statics = raw.staticTexts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard let author = statics.first else { return nil }
        let timestamp = statics.count >= 2 ? statics[1] : nil
        let textBody = raw.textBody.trimmingCharacters(in: .whitespacesAndNewlines)

        var attachmentType: String?
        for img in raw.images {
            let d = img.description.lowercased()
            if d.contains("emoticon") || d.contains("sticker") {
                attachmentType = "emoticon"
            } else if d.contains("photo") || d.contains("image") || (d.isEmpty && img.frame.height > 20 && img.frame.width > 20) {
                attachmentType = "image"
            }
        }

        if textBody.isEmpty && attachmentType == nil { return nil }
        let uniqueLinks = raw.links.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }

        return ScheduleComment(
            author: author,
            timestamp: timestamp,
            text: textBody,
            links: uniqueLinks.isEmpty ? nil : uniqueLinks,
            attachmentType: attachmentType
        )
    }

    /// Computes outward search order starting at `targetRowIndex + (currentCount - initialCount)`.
    public static func outwardSearchIndices(
        targetRowIndex: Int,
        initialRowCount: Int,
        currentRowCount: Int,
        matches: (Int) -> Bool
    ) -> Int? {
        guard currentRowCount > 0 else { return nil }
        let delta = currentRowCount - initialRowCount
        let center = max(0, min(currentRowCount - 1, targetRowIndex + delta))
        if matches(center) { return center }
        let maxRadius = max(center, currentRowCount - 1 - center)
        if maxRadius >= 1 {
            for r in 1...maxRadius {
                let plus = center + r
                if plus < currentRowCount && matches(plus) { return plus }
                let minus = center - r
                if minus >= 0 && matches(minus) { return minus }
            }
        }
        return nil
    }

    public static func isMonthHeader(_ s: String) -> Bool {
        if s.range(of: #"^[A-Za-z]+ \d{4}$"#, options: .regularExpression) != nil { return true }
        if s.range(of: #"^\d{4}년\s*\d{1,2}월$"#, options: .regularExpression) != nil { return true }
        if s.range(of: #"^\d{4}\.\d{1,2}$"#, options: .regularExpression) != nil { return true }
        return false
    }

    public static func isDayNumber(_ s: String) -> Bool {
        guard let n = Int(s), n >= 1 && n <= 31 else { return false }
        return s.count <= 2
    }

    public static func isWeekday(_ s: String) -> Bool {
        englishWeekdays.contains(s.lowercased()) || koreanWeekdays.contains(s)
    }

    public static func looksLikeTimeLine(_ s: String) -> Bool {
        let lower = s.lowercased()
        if lower == "all-day" || s == "종일" { return true }
        if s.contains("~") || s.range(of: #"\d{1,2}:\d{2}"#, options: .regularExpression) != nil { return true }
        if s.contains("AM") || s.contains("PM") || s.contains("오전") || s.contains("오후") { return true }
        return false
    }

    public static func parseDate(month: String?, day: String?) -> Date? {
        guard let m = month, let d = day, let dayNum = Int(d) else { return nil }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        for fmt in ["MMMM yyyy", "yyyy년 M월", "yyyy.MM"] {
            df.dateFormat = fmt
            if let base = df.date(from: m) {
                var comps = Calendar.current.dateComponents([.year, .month], from: base)
                comps.day = dayNum
                return Calendar.current.date(from: comps)
            }
        }
        return nil
    }

    private static func firstRegexInt(_ text: String, patterns: [String]) -> Int? {
        for p in patterns {
            if let r = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]),
               let m = r.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
               m.numberOfRanges >= 2,
               let range = Range(m.range(at: 1), in: text),
               let n = Int(text[range]) {
                return n
            }
        }
        return nil
    }
}
