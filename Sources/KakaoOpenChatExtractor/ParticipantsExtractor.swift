import ApplicationServices
import CoreGraphics
import ExtractorCore
import Foundation

enum ParticipantsExtractor {
    struct Output {
        var participants: [Participant]
        var expectedCount: Int?
        var warnings: [String]
    }

    static func findFriendsButton(in chatWindow: AXUIElement) -> (button: AXUIElement, expectedCount: Int?)? {
        let topChildren = AXHelpers.children(chatWindow)
        for el in topChildren {
            guard AXHelpers.role(el) == "AXButton" else { continue }
            let title = AXHelpers.title(el)
            let desc = AXHelpers.desc(el)
            if title.localizedCaseInsensitiveContains("Friends")
                || title.contains("대화상대")
                || title.contains("친구")
                || title.contains("멤버") {
                let count = parseTrailingInt(desc) ?? parseTrailingInt(title)
                return (el, count)
            }
            if !desc.isEmpty, let n = Int(desc.trimmingCharacters(in: .whitespaces)), n > 0 {
                let f = AXHelpers.frame(el)
                let wf = AXHelpers.frame(chatWindow)
                if f.origin.y - wf.origin.y < 120 && f.size.height < 40 {
                    return (el, n)
                }
            }
        }
        return nil
    }

    static func extract(
        from chatWindow: AXUIElement,
        deadline: Date,
        closeAfter: Bool = true
    ) throws -> Output {
        var warnings: [String] = []
        guard let (friendsBtn, expectedCount) = findFriendsButton(in: chatWindow) else {
            throw AXErrorInfo.actionFailed("Could not locate Friends/participant count button in chat window header.")
        }

        let didOpen = openPopover(for: friendsBtn, in: chatWindow)
        if !didOpen {
            throw AXErrorInfo.actionFailed("Participant popover did not appear after pressing Friends button.")
        }
        defer {
            if closeAfter {
                closePopover(for: friendsBtn)
            }
        }

        guard let popover = findPopover(on: friendsBtn, in: chatWindow),
              let scrollArea = AXHelpers.findFirst(popover, maxDepth: 4, where: { AXHelpers.role($0) == "AXScrollArea" }),
              let table = AXHelpers.findFirst(scrollArea, maxDepth: 3, where: { AXHelpers.role($0) == "AXTable" }) else {
            throw AXErrorInfo.actionFailed("Could not locate AXTable inside participant popover.")
        }

        let axRows = AXHelpers.rows(table)
        var byRowIndex: [Int: ParsedParticipantRow] = [:]

        // First pass: KakaoTalk normally exposes every row's AXStaticText immediately without scrolling.
        for (i, row) in axRows.enumerated() {
            if Date() > deadline {
                warnings.append("Participant extraction hit timeout at row \(i)/\(axRows.count).")
                break
            }
            if let parsed = parseRow(row) {
                byRowIndex[i] = parsed
            }
        }

        // Virtualized fallback: scroll through via AXScrollBar (no real mouse movement).
        let targetCount = expectedCount ?? max(0, axRows.count - 1)
        if byRowIndex.count < targetCount && Date() < deadline {
            warnings.append("Participant table appeared virtualized (\(byRowIndex.count)/\(targetCount)); using AXScrollBar fallback.")
            scrollAndCollect(scrollArea: scrollArea, table: table, targetCount: targetCount, deadline: deadline, into: &byRowIndex)
        }

        if byRowIndex.isEmpty {
            let popFrame = AXHelpers.frame(scrollArea)
            let ocrLines = OCRHelper.recognizeText(inScreenRect: popFrame)
            if !ocrLines.isEmpty {
                warnings.append("AX participant rows were empty; fell back to Vision OCR (\(ocrLines.count) lines).")
                let participants = ocrLines.enumerated().map { idx, line in
                    Participant(index: idx + 1, name: line, role: "멤버", isMe: false, rawRole: nil, rawText: line)
                }
                return Output(participants: participants, expectedCount: expectedCount, warnings: warnings)
            }
        }

        let ordered = byRowIndex.keys.sorted().enumerated().map { offset, key -> Participant in
            let r = byRowIndex[key]!
            return Participant(
                index: offset + 1,
                name: r.name,
                role: r.role,
                isMe: r.isMe,
                rawRole: r.rawRole,
                rawText: r.rawText
            )
        }

        if let expected = expectedCount, ordered.count != expected {
            warnings.append("Extracted \(ordered.count) participants, expected \(expected).")
        }

        return Output(participants: ordered, expectedCount: expectedCount, warnings: warnings)
    }

    private static func parseRow(_ row: AXUIElement) -> ParsedParticipantRow? {
        let cells = AXHelpers.children(row)
        guard !cells.isEmpty else { return nil }
        var statics: [String] = []
        var imageDescs: [String] = []
        for cell in cells {
            for el in AXHelpers.children(cell) {
                let r = AXHelpers.role(el)
                if r == "AXStaticText" {
                    statics.append(AXHelpers.valueString(el))
                } else if r == "AXImage" {
                    imageDescs.append(AXHelpers.desc(el))
                }
            }
        }
        return Parsers.parseParticipantRow(staticTexts: statics, imageDescriptions: imageDescs)
    }

    private static func findPopover(on friendsBtn: AXUIElement, in chatWindow: AXUIElement) -> AXUIElement? {
        if let pop = AXHelpers.children(friendsBtn).first(where: { AXHelpers.role($0) == "AXPopover" }) {
            return pop
        }
        return AXHelpers.findFirst(chatWindow, maxDepth: 4, skipRoles: ["AXTable"], where: { AXHelpers.role($0) == "AXPopover" })
    }

    private static func openPopover(for friendsBtn: AXUIElement, in chatWindow: AXUIElement) -> Bool {
        if findPopover(on: friendsBtn, in: chatWindow) != nil {
            return true
        }
        _ = AXHelpers.press(friendsBtn)
        let appeared = AXHelpers.waitUntil(timeout: 2.0, pollMs: 40) {
            findPopover(on: friendsBtn, in: chatWindow) != nil
        }
        if appeared {
            usleep(100_000)
            return true
        }
        return false
    }

    private static func closePopover(for friendsBtn: AXUIElement) {
        if AXHelpers.children(friendsBtn).first(where: { AXHelpers.role($0) == "AXPopover" }) != nil {
            _ = AXHelpers.press(friendsBtn)
            _ = AXHelpers.waitUntil(timeout: 0.8, pollMs: 40) {
                AXHelpers.children(friendsBtn).first(where: { AXHelpers.role($0) == "AXPopover" }) == nil
            }
        }
    }

    private static func scrollAndCollect(
        scrollArea: AXUIElement,
        table: AXUIElement,
        targetCount: Int,
        deadline: Date,
        into byRowIndex: inout [Int: ParsedParticipantRow]
    ) {
        guard let sb = AXHelpers.children(scrollArea).first(where: { AXHelpers.role($0) == "AXScrollBar" }),
              AXHelpers.isAttrSettable(sb, kAXValueAttribute) else {
            return
        }
        let steps = 25
        var staleRounds = 0
        for s in 0...steps {
            if Date() > deadline || byRowIndex.count >= targetCount { break }
            let val = Double(s) / Double(steps)
            _ = AXHelpers.setAttr(sb, kAXValueAttribute, value: NSNumber(value: val))
            usleep(120_000)
            let before = byRowIndex.count
            let rows = AXHelpers.rows(table)
            for (i, row) in rows.enumerated() where byRowIndex[i] == nil {
                if let parsed = parseRow(row) {
                    byRowIndex[i] = parsed
                }
            }
            if byRowIndex.count == before {
                staleRounds += 1
                if staleRounds >= 4 && s >= 5 { break }
            } else {
                staleRounds = 0
            }
        }
        _ = AXHelpers.setAttr(sb, kAXValueAttribute, value: NSNumber(value: 0.0))
    }

    private static func parseTrailingInt(_ text: String) -> Int? {
        let digits = text.components(separatedBy: CharacterSet.decimalDigits.inverted).filter { !$0.isEmpty }
        return digits.last.flatMap(Int.init)
    }
}
