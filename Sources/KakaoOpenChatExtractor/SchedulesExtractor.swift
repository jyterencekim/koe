import AppKit
import ApplicationServices
import CoreGraphics
import ExtractorCore
import Foundation

enum SchedulesExtractor {
    struct Options {
        /// Defaults to `false` so default extraction is 100% cursor-free and never steals focus.
        /// Pass `--with-details` to opt into double-clicking each Schedule row for attending/notAttending/comments.
        var includeDetails: Bool = false
        var upcomingOnly: Bool = false
        var scheduleFilter: String? = nil
        var scheduleLimit: Int? = nil
    }

    struct Output {
        var schedules: [ScheduleItem]
        var warnings: [String]
    }

    private struct ScheduleDetail {
        var title: String?
        var date: String?
        var time: String?
        var location: String?
        var author: String?
        var createdAt: String?
        var status: String?
        var attendingCount: Int?
        var notAttendingCount: Int?
        var attending: [String]?
        var notAttending: [String]?
        var comments: [ScheduleComment]
    }

    static func extract(
        app: NSRunningApplication,
        axApp: AXUIElement,
        chatWindow: AXUIElement,
        roomTitle: String,
        deadline: Date,
        options: Options = Options()
    ) throws -> Output {
        var warnings: [String] = []

        guard let scheduleWin = try openScheduleWindow(axApp: axApp, chatWindow: chatWindow, roomTitle: roomTitle, deadline: deadline) else {
            throw AXErrorInfo.actionFailed("Could not open Schedule window for '\(roomTitle)'.")
        }

        guard let scrollArea = findScheduleScrollArea(in: scheduleWin),
              let table = AXHelpers.findFirst(scrollArea, maxDepth: 3, where: { AXHelpers.role($0) == "AXTable" }) else {
            let wf = AXHelpers.frame(scheduleWin)
            let ocrLines = OCRHelper.recognizeText(inScreenRect: wf)
            if !ocrLines.isEmpty {
                warnings.append("No AXTable found in Schedule window; fell back to Vision OCR.")
                let joined = ocrLines.joined(separator: "\n")
                return Output(
                    schedules: [ScheduleItem(title: ocrLines.first ?? "Schedule", rawText: joined, source: "ocr")],
                    warnings: warnings
                )
            }
            throw AXErrorInfo.actionFailed("Could not locate AXTable inside Schedule window.")
        }

        // Phase 1: Pure AX single-pass list extraction (100% cursor-free)
        let initialRawRows = readRawScheduleRows(from: table, deadline: deadline)
        let initialRowCount = initialRawRows.count
        var indexed = Parsers.parseScheduleListRows(initialRawRows)

        if indexed.isEmpty && initialRowCount > 0 && Date() < deadline {
            warnings.append("Initial Schedule AXTable pass yielded 0 items; attempting AXScrollBar pass.")
            if let sb = AXHelpers.children(scrollArea).first(where: { AXHelpers.role($0) == "AXScrollBar" }),
               AXHelpers.isAttrSettable(sb, kAXValueAttribute) {
                var seen: Set<String> = []
                for s in 0...15 {
                    if Date() > deadline { break }
                    _ = AXHelpers.setAttr(sb, kAXValueAttribute, value: NSNumber(value: Double(s) / 15.0))
                    usleep(140_000)
                    let batch = Parsers.parseScheduleListRows(readRawScheduleRows(from: table, deadline: deadline))
                    for entry in batch {
                        let key = "\(entry.item.date ?? "")|\(Parsers.normalize(entry.item.title))|\(entry.item.time ?? "")|\(entry.item.location ?? "")"
                        if !seen.contains(key) {
                            seen.insert(key)
                            indexed.append(entry)
                        }
                    }
                }
            }
        }

        // Phase 2 (OPT-IN `--with-details`): Drill into each selected Schedule row's Details view
        if options.includeDetails && !indexed.isEmpty {
            let selected = selectIndices(indexed: indexed, options: options)
            if !selected.isEmpty {
                // Save user's real cursor position and restore it afterward
                let savedCursor = CGEvent(source: nil)?.location
                defer {
                    if let pt = savedCursor {
                        CGWarpMouseCursorPosition(pt)
                    }
                }

                // Iterate in reverse order (newest/bottom -> oldest/top) so KakaoTalk doesn't lazy-load older months mid-run
                let orderedTargets = selected.reversed()

                AXHelpers.raise(scheduleWin)
                app.activate(options: [])
                usleep(80_000)

                var completed = 0
                var failed = 0
                for arrIdx in orderedTargets {
                    if Date() >= deadline {
                        warnings.append("Detail extraction reached timeout after \(completed)/\(selected.count) schedules.")
                        break
                    }
                    let entry = indexed[arrIdx]
                    do {
                        let detail = try fetchDetailsForRow(
                            scheduleWin: scheduleWin,
                            roomTitle: roomTitle,
                            targetRowIndex: entry.rowIndex,
                            initialRowCount: initialRowCount,
                            expectedTitle: entry.item.title,
                            deadline: deadline
                        )
                        applyDetail(detail, to: &indexed[arrIdx].item)
                        completed += 1
                    } catch {
                        failed += 1
                        indexed[arrIdx].item.detailsLoaded = false
                        warnings.append("Detail failed for '\(entry.item.title)': \(error)")
                        _ = ensureBackOnList(scheduleWin: scheduleWin, roomTitle: roomTitle, timeout: 1.5)
                    }
                }
                if failed > 0 {
                    warnings.append("Completed details for \(completed)/\(selected.count) schedules (\(failed) failed).")
                }
            }
        }

        return Output(schedules: indexed.map { $0.item }, warnings: warnings)
    }

    /// 100% cursor-free: reads whatever Schedule `Details` window is currently open (no clicking, no focus stealing).
    static func extractCurrentDetail(axApp: AXUIElement, deadline: Date) throws -> Output {
        guard let detailWin = AXHelpers.windows(axApp).first(where: { AXHelpers.title($0).isEmpty && isDetailsView($0) }) else {
            throw AXErrorInfo.windowNotFound("No open Schedule Details window found. Open a schedule in KakaoTalk first, or run `extract` without `--current-detail`.")
        }
        guard let detailTable = findDetailsTable(in: detailWin) else {
            throw AXErrorInfo.actionFailed("Details AXTable missing.")
        }

        let detail = parseDetailsTable(detailTable: detailTable, interactiveExpand: false, deadline: deadline)
        let title = detail.title ?? "Schedule"
        let datetime = [detail.date, detail.time].compactMap { $0 }.joined(separator: " ")
        var item = ScheduleItem(
            title: title,
            datetime: datetime.isEmpty ? nil : datetime,
            date: detail.date,
            time: detail.time,
            location: detail.location,
            rawText: [detail.date, title, detail.time, detail.location].compactMap { $0 }.joined(separator: " | "),
            source: "ax"
        )
        applyDetail(detail, to: &item)
        var warnings: [String] = []
        if (detail.attendingCount ?? 0) > 0 && (detail.attending?.isEmpty ?? true) {
            warnings.append("Attending popover was not open; only count (\(detail.attendingCount!)) was read without moving the mouse.")
        }
        if (detail.notAttendingCount ?? 0) > 0 && (detail.notAttending?.isEmpty ?? true) {
            warnings.append("Not Attending popover was not open; only count (\(detail.notAttendingCount!)) was read without moving the mouse.")
        }
        return Output(schedules: [item], warnings: warnings)
    }

    private static func readRawScheduleRows(from table: AXUIElement, deadline: Date) -> [RawScheduleRow] {
        let rows = AXHelpers.rows(table)
        var out: [RawScheduleRow] = []
        out.reserveCapacity(rows.count)
        for (idx, row) in rows.enumerated() {
            if Date() > deadline { break }
            guard let cell = AXHelpers.children(row).first else { continue }
            let chs = AXHelpers.children(cell)
            if chs.isEmpty { continue }
            var texts: [String] = []
            var hasAlert = false
            for ch in chs {
                let r = AXHelpers.role(ch)
                if r == "AXStaticText" {
                    texts.append(AXHelpers.valueString(ch))
                } else if r == "AXImage" && AXHelpers.desc(ch).lowercased().contains("alert") {
                    hasAlert = true
                }
            }
            out.append(RawScheduleRow(rowIndex: idx, texts: texts, hasAlertIcon: hasAlert))
        }
        return out
    }

    private static func selectIndices(indexed: [IndexedScheduleItem], options: Options) -> [Int] {
        var result: [Int] = []
        for (i, entry) in indexed.enumerated() {
            if options.upcomingOnly && !entry.isUpcoming { continue }
            if let f = options.scheduleFilter, !f.isEmpty {
                let hay = "\(entry.item.date ?? "") \(entry.item.title) \(entry.item.location ?? "")"
                if !hay.localizedCaseInsensitiveContains(f) { continue }
            }
            result.append(i)
            if let limit = options.scheduleLimit, result.count >= limit { break }
        }
        return result
    }

    private static func fetchDetailsForRow(
        scheduleWin: AXUIElement,
        roomTitle: String,
        targetRowIndex: Int,
        initialRowCount: Int,
        expectedTitle: String,
        deadline: Date
    ) throws -> ScheduleDetail {
        guard ensureBackOnList(scheduleWin: scheduleWin, roomTitle: roomTitle, timeout: 2.0) else {
            throw AXErrorInfo.actionFailed("Could not confirm Schedule list view.")
        }
        guard let scrollArea = findScheduleScrollArea(in: scheduleWin),
              let table = AXHelpers.findFirst(scrollArea, maxDepth: 2, where: { AXHelpers.role($0) == "AXTable" }) else {
            throw AXErrorInfo.actionFailed("Schedule AXTable missing.")
        }

        let rows = AXHelpers.rows(table)
        let normExpected = Parsers.normalize(expectedTitle)
        let matchedIdx = Parsers.outwardSearchIndices(
            targetRowIndex: targetRowIndex,
            initialRowCount: initialRowCount,
            currentRowCount: rows.count
        ) { idx in
            let row = rows[idx]
            guard let cell = AXHelpers.children(row).first else { return false }
            return AXHelpers.children(cell).contains { el in
                AXHelpers.role(el) == "AXStaticText" && Parsers.normalize(AXHelpers.valueString(el)) == normExpected
            }
        }
        guard let foundIdx = matchedIdx else {
            throw AXErrorInfo.actionFailed("Row '\(expectedTitle)' not found in Schedule list.")
        }
        let row = rows[foundIdx]

        // Scroll row cleanly into safe viewport clearing sticky month header (~46px)
        let sf = AXHelpers.frame(scrollArea)
        let tf = AXHelpers.frame(table)
        var rf = AXHelpers.frame(row)
        let safeTop = sf.minY + 46.0
        let safeBottom = sf.maxY - 14.0

        if rf.minY < safeTop || rf.maxY > safeBottom {
            if let sb = AXHelpers.children(scrollArea).first(where: { AXHelpers.role($0) == "AXScrollBar" }),
               AXHelpers.isAttrSettable(sb, kAXValueAttribute) {
                let scrollable = max(1.0, tf.height - sf.height)
                let rowOffset = rf.origin.y - tf.origin.y
                let desiredY = max(0.0, min(scrollable, rowOffset - (sf.height * 0.35)))
                _ = AXHelpers.setAttr(sb, kAXValueAttribute, value: NSNumber(value: desiredY / scrollable))
                usleep(60_000)
                rf = AXHelpers.frame(row)
            }
        }

        _ = AXHelpers.setAttr(row, kAXSelectedAttribute, value: kCFBooleanTrue)
        let titleEl = AXHelpers.children(row).first.flatMap { cell in
            AXHelpers.children(cell).first { el in
                AXHelpers.role(el) == "AXStaticText" && Parsers.normalize(AXHelpers.valueString(el)) == normExpected
            }
        } ?? row
        let elFrame = AXHelpers.frame(titleEl)
        var clickPt = CGPoint(x: elFrame.midX, y: elFrame.midY)
        clickPt.y = min(max(clickPt.y, safeTop), safeBottom)
        clickPt.x = min(max(clickPt.x, sf.minX + 80), sf.maxX - 30)

        AXHelpers.raise(scheduleWin)
        postDoubleClick(at: clickPt)

        let detailTimeout = min(2.2, max(0.6, deadline.timeIntervalSinceNow))
        let loaded = AXHelpers.waitUntil(timeout: detailTimeout, pollMs: 25) {
            guard isDetailsView(scheduleWin), let tbl = findDetailsTable(in: scheduleWin) else { return false }
            return AXHelpers.children(tbl).count >= 2
        }
        if !loaded {
            postDoubleClick(at: clickPt)
            let retryLoaded = AXHelpers.waitUntil(timeout: 1.8, pollMs: 25) {
                guard isDetailsView(scheduleWin), let tbl = findDetailsTable(in: scheduleWin) else { return false }
                return AXHelpers.children(tbl).count >= 2
            }
            guard retryLoaded else {
                throw AXErrorInfo.actionFailed("Details view did not load after double-click.")
            }
        }

        usleep(45_000)
        guard let detailTable = findDetailsTable(in: scheduleWin) else {
            throw AXErrorInfo.actionFailed("Details AXTable missing.")
        }

        let detail = parseDetailsTable(detailTable: detailTable, interactiveExpand: true, deadline: deadline)
        _ = ensureBackOnList(scheduleWin: scheduleWin, roomTitle: roomTitle, timeout: 2.0)
        return detail
    }

    private static func parseDetailsTable(
        detailTable: AXUIElement,
        interactiveExpand: Bool,
        deadline: Date
    ) -> ScheduleDetail {
        let initialRows = AXHelpers.rows(detailTable)

        // Scope RSVP button guard strictly to Row 0
        var rsvpFrames: [CGRect] = []
        if let row0 = initialRows.first, let cell0 = AXHelpers.children(row0).first {
            rsvpFrames = AXHelpers.children(cell0).compactMap { el in
                guard AXHelpers.role(el) == "AXButton" else { return nil }
                let t = AXHelpers.title(el).trimmingCharacters(in: .whitespaces).lowercased()
                let d = AXHelpers.desc(el).trimmingCharacters(in: .whitespaces).lowercased()
                return (Parsers.rsvpButtonLabels.contains(t) || Parsers.rsvpButtonLabels.contains(d)) ? AXHelpers.frame(el) : nil
            }
        }

        // Load previous comments if interactive and present in rows[1...2]
        if interactiveExpand {
            for _ in 0..<5 {
                if Date() > deadline { break }
                guard let prevBtn = findPreviousCommentsButton(in: detailTable, rsvpFrames: rsvpFrames) else { break }
                let beforeCount = AXHelpers.rows(detailTable).count
                let err = AXHelpers.press(prevBtn)
                if err != .success {
                    let f = AXHelpers.frame(prevBtn)
                    if Parsers.isSafeToClick(point: CGPoint(x: f.midX, y: f.midY), elementFrame: f, guardedFrames: rsvpFrames) {
                        AXHelpers.postMouseClick(at: CGPoint(x: f.midX, y: f.midY))
                    }
                }
                _ = AXHelpers.waitUntil(timeout: 0.9, pollMs: 30) {
                    AXHelpers.rows(detailTable).count > beforeCount
                }
            }
        }

        let rows = AXHelpers.rows(detailTable)
        var title: String?
        var date: String?
        var time: String?
        var location: String?
        var author: String?
        var createdAt: String?
        var status: String?
        var attendingCount: Int?
        var notAttendingCount: Int?
        var attending: [String]? = []
        var notAttending: [String]? = []

        var attendingLabelEl: AXUIElement?
        var attendingArrowEl: AXUIElement?
        var notAttendingLabelEl: AXUIElement?
        var notAttendingArrowEl: AXUIElement?

        if let row0 = rows.first, let cell0 = AXHelpers.children(row0).first {
            let children0 = AXHelpers.children(cell0)
            var statics: [(el: AXUIElement, val: String, frame: CGRect)] = []
            var imageEls: [(el: AXUIElement, raw: RawDetailImage)] = []

            for ch in children0 {
                let r = AXHelpers.role(ch)
                if r == "AXStaticText" {
                    let v = AXHelpers.valueString(ch).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !v.isEmpty { statics.append((ch, v, AXHelpers.frame(ch))) }
                } else if r == "AXImage" {
                    imageEls.append((ch, RawDetailImage(description: AXHelpers.desc(ch), frame: AXHelpers.frame(ch))))
                }
            }
            let rawImages = imageEls.map { $0.raw }

            if statics.count >= 1 { author = statics[0].val }
            if statics.count >= 2 { createdAt = statics[1].val }

            var bodyStatics: [String] = []
            for (idx, item) in statics.enumerated() where idx >= 2 {
                if Parsers.isStatusLine(item.val) {
                    status = item.val
                } else if let n = Parsers.parseCountLabel(item.val, kind: .notAttending) {
                    notAttendingCount = n
                    notAttendingLabelEl = item.el
                    if let ai = Parsers.findPairedArrowIndex(for: item.frame, among: rawImages) {
                        notAttendingArrowEl = imageEls[ai].el
                    }
                } else if let n = Parsers.parseCountLabel(item.val, kind: .attending) {
                    attendingCount = n
                    attendingLabelEl = item.el
                    if let ai = Parsers.findPairedArrowIndex(for: item.frame, among: rawImages) {
                        attendingArrowEl = imageEls[ai].el
                    }
                } else {
                    bodyStatics.append(item.val)
                }
            }
            if let t = bodyStatics.first { title = t }
            if bodyStatics.count >= 2 { date = bodyStatics[1] }
            if bodyStatics.count >= 3 { time = bodyStatics[2] }
            if bodyStatics.count >= 4 { location = bodyStatics[3...].joined(separator: " ") }

            if interactiveExpand {
                if let exp = attendingLabelEl, (attendingCount ?? 0) > 0, Date() < deadline {
                    let extracted = readAttendeePopover(
                        labelEl: exp,
                        arrowEl: attendingArrowEl,
                        row0: row0,
                        rsvpFrames: rsvpFrames,
                        deadline: deadline
                    )
                    attending = extracted.primary
                    if !extracted.secondary.isEmpty {
                        notAttending = extracted.secondary
                        if notAttendingCount == nil { notAttendingCount = extracted.secondary.count }
                    }
                }

                // Wait briefly after closing first popover before clicking second expander
                if let exp = notAttendingLabelEl, (notAttendingCount ?? 0) > 0, (notAttending?.isEmpty ?? true), Date() < deadline {
                    usleep(100_000)
                    let extracted = readAttendeePopover(
                        labelEl: exp,
                        arrowEl: notAttendingArrowEl,
                        row0: row0,
                        rsvpFrames: rsvpFrames,
                        deadline: deadline
                    )
                    notAttending = extracted.primary.isEmpty ? extracted.secondary : extracted.primary
                }
            } else {
                // Cursor-free mode: read any popover that is already open right now
                if let openPop = AXHelpers.findFirst(row0, maxDepth: 4, where: { AXHelpers.role($0) == "AXPopover" }),
                   let popTable = AXHelpers.findFirst(openPop, maxDepth: 4, where: { AXHelpers.role($0) == "AXTable" }) {
                    let names = extractPopoverNames(from: popTable, popover: openPop)
                    if !names.isEmpty { attending = names }
                }
            }
        }

        // Parse comment rows (skip likes/reaction row automatically via Parsers.parseCommentRow)
        var comments: [ScheduleComment] = []
        if rows.count >= 2 {
            for row in rows.dropFirst() {
                if let comment = readAndParseCommentRow(row) {
                    comments.append(comment)
                }
            }
        }

        return ScheduleDetail(
            title: title,
            date: date,
            time: time,
            location: location,
            author: author,
            createdAt: createdAt,
            status: status,
            attendingCount: attendingCount,
            notAttendingCount: notAttendingCount,
            attending: attending,
            notAttending: notAttending,
            comments: comments
        )
    }

    private static func readAttendeePopover(
        labelEl: AXUIElement,
        arrowEl: AXUIElement?,
        row0: AXUIElement,
        rsvpFrames: [CGRect],
        deadline: Date
    ) -> (primary: [String], secondary: [String]) {
        // Try label first, then fallback to its paired arrowdown icon (both strictly guarded against RSVP buttons)
        let candidates: [AXUIElement] = [labelEl] + (arrowEl.map { [$0] } ?? [])
        var foundPopover: AXUIElement?

        for candidate in candidates {
            let f = AXHelpers.frame(candidate)
            let pt = CGPoint(x: f.midX, y: f.midY)
            guard Parsers.isSafeToClick(point: pt, elementFrame: f, guardedFrames: rsvpFrames) else { continue }

            AXHelpers.postMouseClick(at: pt)
            let appeared = AXHelpers.waitUntil(timeout: min(1.2, max(0.3, deadline.timeIntervalSinceNow)), pollMs: 25) {
                foundPopover = AXHelpers.findFirst(row0, maxDepth: 4, where: { AXHelpers.role($0) == "AXPopover" })
                return foundPopover != nil
            }
            if appeared && foundPopover != nil { break }
            usleep(60_000)
        }

        guard let popover = foundPopover else {
            return ([], [])
        }
        defer {
            let cancelErr = AXUIElementPerformAction(popover, "AXCancel" as CFString)
            if cancelErr != .success {
                AXHelpers.postKey(keyCode: 53)
            }
            _ = AXHelpers.waitUntil(timeout: 0.5, pollMs: 25) {
                AXHelpers.findFirst(row0, maxDepth: 4, where: { AXHelpers.role($0) == "AXPopover" }) == nil
            }
        }

        usleep(35_000)

        var primaryNames: [String] = []
        var secondaryNames: [String] = []
        if let popTable = AXHelpers.findFirst(popover, maxDepth: 4, where: { AXHelpers.role($0) == "AXTable" }) {
            primaryNames = extractPopoverNames(from: popTable, popover: popover)
        }

        // Check for optional secondary tab inside popover (Not Attending / 불참)
        if let notAttTab = AXHelpers.findFirst(popover, maxDepth: 4, skipRoles: ["AXTable"], where: { el in
            let r = AXHelpers.role(el)
            guard r == "AXButton" || r == "AXRadioButton" || r == "AXStaticText" else { return false }
            let txt = (AXHelpers.title(el).isEmpty ? AXHelpers.valueString(el) : AXHelpers.title(el)).lowercased()
            return txt.contains("not attending") || txt.contains("불참")
        }) {
            let err = AXHelpers.press(notAttTab)
            if err != .success {
                let tf = AXHelpers.frame(notAttTab)
                if Parsers.isSafeToClick(point: CGPoint(x: tf.midX, y: tf.midY), elementFrame: tf, guardedFrames: rsvpFrames) {
                    AXHelpers.postMouseClick(at: CGPoint(x: tf.midX, y: tf.midY))
                }
            }
            usleep(80_000)
            if let popTable = AXHelpers.findFirst(popover, maxDepth: 4, where: { AXHelpers.role($0) == "AXTable" }) {
                secondaryNames = extractPopoverNames(from: popTable, popover: popover)
            }
        }

        return (primaryNames, secondaryNames)
    }

    private static func extractPopoverNames(from table: AXUIElement, popover: AXUIElement) -> [String] {
        func readRows() -> [Int: String] {
            var map: [Int: String] = [:]
            for (idx, row) in AXHelpers.rows(table).enumerated() {
                for cell in AXHelpers.children(row) {
                    for ch in AXHelpers.children(cell) where AXHelpers.role(ch) == "AXStaticText" {
                        let v = AXHelpers.valueString(ch).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !v.isEmpty {
                            map[idx] = v
                            break
                        }
                    }
                    if map[idx] != nil { break }
                }
            }
            return map
        }

        var byIdx = readRows()
        let total = AXHelpers.rows(table).count
        if byIdx.count < total - 1,
           let sb = AXHelpers.findFirst(popover, maxDepth: 3, where: { AXHelpers.role($0) == "AXScrollBar" }),
           AXHelpers.isAttrSettable(sb, kAXValueAttribute) {
            for s in 0...15 {
                _ = AXHelpers.setAttr(sb, kAXValueAttribute, value: NSNumber(value: Double(s) / 15.0))
                usleep(70_000)
                for (k, v) in readRows() where byIdx[k] == nil { byIdx[k] = v }
                if byIdx.count >= total { break }
            }
        }
        return byIdx.keys.sorted().compactMap { byIdx[$0] }
    }

    /// Scoped strictly to rows[1...min(2, count-1)] where KakaoTalk places "View previous comments".
    private static func findPreviousCommentsButton(in table: AXUIElement, rsvpFrames: [CGRect]) -> AXUIElement? {
        let rows = AXHelpers.rows(table)
        guard rows.count >= 2 else { return nil }
        let upper = min(2, rows.count - 1)
        for idx in 1...upper {
            guard let el = AXHelpers.findFirst(rows[idx], maxDepth: 3, where: { el in
                let r = AXHelpers.role(el)
                guard r == "AXButton" || r == "AXStaticText" else { return false }
                let s = (AXHelpers.title(el).isEmpty ? AXHelpers.valueString(el) : AXHelpers.title(el)).lowercased()
                return s.contains("previous comment") || s.contains("more comment") || s.contains("이전 댓글") || s.contains("댓글 더")
            }) else { continue }
            let f = AXHelpers.frame(el)
            if Parsers.isSafeToClick(point: CGPoint(x: f.midX, y: f.midY), elementFrame: f, guardedFrames: rsvpFrames) {
                return el
            }
        }
        return nil
    }

    private static func readAndParseCommentRow(_ row: AXUIElement) -> ScheduleComment? {
        guard let cell = AXHelpers.children(row).first else { return nil }
        let chs = AXHelpers.children(cell)
        if chs.isEmpty { return nil }

        var statics: [String] = []
        var textBody = ""
        var links: [String] = []
        var images: [RawDetailImage] = []
        var hasProfileButton = false
        var hasTextArea = false

        for ch in chs {
            let r = AXHelpers.role(ch)
            if r == "AXButton" && AXHelpers.desc(ch) == "Profile" {
                hasProfileButton = true
            } else if r == "AXStaticText" {
                statics.append(AXHelpers.valueString(ch))
            } else if r == "AXTextArea" {
                hasTextArea = true
                textBody = AXHelpers.valueString(ch)
                for link in AXHelpers.findAll(ch, maxDepth: 2, where: { AXHelpers.role($0) == "AXLink" }) {
                    links.append(AXHelpers.title(link))
                }
            } else if r == "AXImage" {
                images.append(RawDetailImage(description: AXHelpers.desc(ch), frame: AXHelpers.frame(ch)))
            }
        }

        return Parsers.parseCommentRow(RawCommentRow(
            staticTexts: statics,
            textBody: textBody,
            links: links,
            hasProfileButton: hasProfileButton,
            hasTextArea: hasTextArea,
            images: images
        ))
    }

    private static func applyDetail(_ detail: ScheduleDetail, to item: inout ScheduleItem) {
        item.author = detail.author
        item.createdAt = detail.createdAt
        item.status = detail.status
        item.attendingCount = detail.attendingCount
        item.notAttendingCount = detail.notAttendingCount
        item.attending = detail.attending
        item.notAttending = detail.notAttending
        item.commentCount = detail.comments.count
        item.comments = detail.comments
        item.detailsLoaded = true
    }

    private static func isDetailsView(_ win: AXUIElement) -> Bool {
        AXHelpers.children(win).contains {
            AXHelpers.role($0) == "AXStaticText" && (AXHelpers.valueString($0) == "Details" || AXHelpers.valueString($0) == "상세")
        }
    }

    private static func findDetailsTable(in win: AXUIElement) -> AXUIElement? {
        guard let sa = AXHelpers.children(win).first(where: { AXHelpers.role($0) == "AXScrollArea" && AXHelpers.identifier($0) == "_NS:145" })
            ?? AXHelpers.children(win).first(where: { AXHelpers.role($0) == "AXScrollArea" }) else {
            return nil
        }
        return AXHelpers.findFirst(sa, maxDepth: 2, where: { AXHelpers.role($0) == "AXTable" })
    }

    private static func ensureBackOnList(scheduleWin: AXUIElement, roomTitle: String, timeout: TimeInterval) -> Bool {
        let onList: () -> Bool = {
            let hasTitle = AXHelpers.children(scheduleWin).contains {
                AXHelpers.role($0) == "AXStaticText" && AXHelpers.valueString($0) == roomTitle
            }
            guard hasTitle,
                  let sa = findScheduleScrollArea(in: scheduleWin),
                  let tbl = AXHelpers.findFirst(sa, maxDepth: 2, where: { AXHelpers.role($0) == "AXTable" }) else {
                return false
            }
            return AXHelpers.rows(tbl).count >= 2
        }
        if onList() { return true }

        if let backBtn = AXHelpers.children(scheduleWin).first(where: { AXHelpers.role($0) == "AXButton" }) {
            _ = AXHelpers.press(backBtn)
        }
        return AXHelpers.waitUntil(timeout: timeout, pollMs: 25, onList)
    }

    private static func postDoubleClick(at pt: CGPoint) {
        guard let src = CGEventSource(stateID: .hidSystemState),
              let move = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: .left),
              let down1 = CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: pt, mouseButton: .left),
              let up1 = CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: pt, mouseButton: .left),
              let down2 = CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: pt, mouseButton: .left),
              let up2 = CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: pt, mouseButton: .left) else {
            return
        }
        move.post(tap: .cghidEventTap)
        usleep(20_000)
        down1.setIntegerValueField(.mouseEventClickState, value: 1)
        up1.setIntegerValueField(.mouseEventClickState, value: 1)
        down2.setIntegerValueField(.mouseEventClickState, value: 2)
        up2.setIntegerValueField(.mouseEventClickState, value: 2)
        down1.post(tap: .cghidEventTap)
        usleep(12_000)
        up1.post(tap: .cghidEventTap)
        usleep(30_000)
        down2.post(tap: .cghidEventTap)
        usleep(12_000)
        up2.post(tap: .cghidEventTap)
    }

    private static func findExistingScheduleWindow(axApp: AXUIElement, roomTitle: String) -> AXUIElement? {
        for w in AXHelpers.windows(axApp) {
            if !AXHelpers.title(w).isEmpty { continue }
            let top = AXHelpers.children(w)
            let matchesRoom = top.contains {
                AXHelpers.role($0) == "AXStaticText" && AXHelpers.valueString($0) == roomTitle
            }
            if matchesRoom { return w }
        }
        return nil
    }

    private static func openScheduleWindow(
        axApp: AXUIElement,
        chatWindow: AXUIElement,
        roomTitle: String,
        deadline: Date
    ) throws -> AXUIElement? {
        // Fast path: reuse already-open Schedule list window for this room
        if let existing = findExistingScheduleWindow(axApp: axApp, roomTitle: roomTitle),
           findScheduleScrollArea(in: existing) != nil {
            return existing
        }

        let menuBtn = AXHelpers.children(chatWindow).first {
            AXHelpers.role($0) == "AXButton" && (
                AXHelpers.desc($0).localizedCaseInsensitiveContains("Menu")
                || AXHelpers.desc($0).contains("메뉴")
            )
        }

        if let menuBtn = menuBtn {
            var scheduleItem = findScheduleMenuItem(in: menuBtn)
            if scheduleItem == nil {
                _ = AXHelpers.press(menuBtn)
                usleep(200_000)
                scheduleItem = findScheduleMenuItem(in: menuBtn)
            }
            if let item = scheduleItem {
                let beforeWins = AXHelpers.windows(axApp)
                _ = AXHelpers.press(item)
                let ok = AXHelpers.waitUntil(timeout: min(5.0, max(0.5, deadline.timeIntervalSinceNow)), pollMs: 50) {
                    if let existing = findExistingScheduleWindow(axApp: axApp, roomTitle: roomTitle),
                       findScheduleScrollArea(in: existing) != nil {
                        return true
                    }
                    let afterWins = AXHelpers.windows(axApp)
                    return afterWins.contains { w in
                        !beforeWins.contains { AXHelpers.isSameElement($0, w) }
                    }
                }
                if ok {
                    usleep(120_000)
                    if let w = findExistingScheduleWindow(axApp: axApp, roomTitle: roomTitle) {
                        return w
                    }
                    let afterWins = AXHelpers.windows(axApp)
                    if let newW = afterWins.first(where: { w in !beforeWins.contains { AXHelpers.isSameElement($0, w) } }) {
                        return newW
                    }
                }
            }
        }

        for w in AXHelpers.windows(axApp) where AXHelpers.title(w).isEmpty {
            if isDetailsView(w), let backBtn = AXHelpers.children(w).first(where: { AXHelpers.role($0) == "AXButton" }) {
                _ = AXHelpers.press(backBtn)
                usleep(300_000)
                if let existing = findExistingScheduleWindow(axApp: axApp, roomTitle: roomTitle) {
                    return existing
                }
            }
        }

        return nil
    }

    private static func findScheduleMenuItem(in menuBtn: AXUIElement) -> AXUIElement? {
        AXHelpers.findFirst(menuBtn, maxDepth: 4, where: { el in
            guard AXHelpers.role(el) == "AXMenuItem" else { return false }
            let t = AXHelpers.title(el)
            return t == "Schedule" || t == "일정" || t.localizedCaseInsensitiveContains("Schedule")
        })
    }

    private static func findScheduleScrollArea(in win: AXUIElement) -> AXUIElement? {
        AXHelpers.children(win).first { el in
            AXHelpers.role(el) == "AXScrollArea"
                && AXHelpers.findFirst(el, maxDepth: 2, where: { AXHelpers.role($0) == "AXTable" }) != nil
        }
    }
}
