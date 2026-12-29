import CoreGraphics
@testable import ExtractorCore
import Foundation
import Testing

struct ParsersTests {
    // 1. Participant role & isMe parsing
    @Test func participantBadgesAndSpacer() {
        let me = Parsers.parseParticipantRow(
            staticTexts: ["91/TestMe/Mapo"],
            imageDescriptions: ["badge openchat profile", "badge me en"]
        )
        #expect(me?.name == "91/TestMe/Mapo")
        #expect(me?.role == "멤버")
        #expect(me?.isMe == true)

        let host = Parsers.parseParticipantRow(
            staticTexts: ["92/Host/Seoul"],
            imageDescriptions: ["badge openchat king"]
        )
        #expect(host?.role == "방장")
        #expect(host?.isMe == false)

        let sub = Parsers.parseParticipantRow(
            staticTexts: ["92/Staff/Gwanak"],
            imageDescriptions: ["badge openchat staff"]
        )
        #expect(sub?.role == "부방장")

        let koHost = Parsers.parseParticipantRow(
            staticTexts: ["95/홍길동"],
            imageDescriptions: ["방장", "나"]
        )
        #expect(koHost?.role == "방장")
        #expect(koHost?.isMe == true)

        let koSub = Parsers.parseParticipantRow(
            staticTexts: ["96/김철수"],
            imageDescriptions: ["부방장"]
        )
        #expect(koSub?.role == "부방장")

        let spacer = Parsers.parseParticipantRow(staticTexts: [], imageDescriptions: [])
        #expect(spacer == nil)
    }

    // 2. Schedule list parsing (EN + KO, Today/오늘, same-day, multi-day, All-day, Expiry footer, upcomingOnly)
    @Test func scheduleListParsing() {
        var comps = DateComponents()
        comps.year = 2026; comps.month = 12; comps.day = 29
        let refDate = Calendar.current.date(from: comps)!

        let rows: [RawScheduleRow] = [
            RawScheduleRow(rowIndex: 0, texts: ["December 2026"]),
            RawScheduleRow(rowIndex: 1, texts: ["12", "Saturday", "지리산 산행", "06:50 ~ 20:00"]),
            RawScheduleRow(rowIndex: 2, texts: ["유기견 봉사", "14:00 ~ 17:00", "파주"]),
            RawScheduleRow(rowIndex: 3, texts: []),
            RawScheduleRow(rowIndex: 4, texts: ["13", "Sunday", "마니산", "All-day"]),
            RawScheduleRow(rowIndex: 5, texts: ["29", "Today", "저녁 모임", "19:00 ~ 20:00", "신사"]),
            RawScheduleRow(rowIndex: 6, texts: ["January 2027"]),
            RawScheduleRow(rowIndex: 7, texts: ["15", "Friday", "스키/보드", "January 15, 2027 (Fri) 14:00 ~", "January 17, 2027 (Sun) 15:00", "웰리힐리파크"]),
            RawScheduleRow(rowIndex: 8, texts: ["2027년 2월"]),
            RawScheduleRow(rowIndex: 9, texts: ["3", "오늘", "테스트 일정", "종일", "강남"]),
            RawScheduleRow(rowIndex: 10, texts: ["Expiry Date for Posts", "Posts in Boards are saved for up to 90 days."], hasAlertIcon: true),
        ]

        let parsed = Parsers.parseScheduleListRows(rows, referenceDate: refDate)
        #expect(parsed.count == 6)

        #expect(parsed[0].item.date == "December 2026 12 (Saturday)")
        #expect(parsed[0].isUpcoming == false)

        #expect(parsed[1].item.date == "December 2026 12 (Saturday)")
        #expect(parsed[1].item.title == "유기견 봉사")
        #expect(parsed[1].item.location == "파주")

        #expect(parsed[2].item.time == "All-day")

        #expect(parsed[3].item.date == "December 2026 29 (Today)")
        #expect(parsed[3].item.title == "저녁 모임")
        #expect(parsed[3].item.time == "19:00 ~ 20:00")
        #expect(parsed[3].item.location == "신사")
        #expect(parsed[3].isUpcoming == true)

        #expect(parsed[4].item.time == "January 15, 2027 (Fri) 14:00 ~ January 17, 2027 (Sun) 15:00")
        #expect(parsed[4].item.location == "웰리힐리파크")
        #expect(parsed[4].isUpcoming == true)

        #expect(parsed[5].item.date == "2027년 2월 3 (오늘)")
        #expect(parsed[5].item.time == "종일")
        #expect(parsed[5].item.location == "강남")
        #expect(parsed[5].isUpcoming == true)
    }

    // 3. RSVP count labels, paired arrowdown lookup, and RSVP button click guard
    @Test func rsvpCountsPairedArrowsAndSafetyGuard() {
        #expect(Parsers.parseCountLabel("10 Attending", kind: .attending) == 10)
        #expect(Parsers.parseCountLabel("1 Not Attending", kind: .attending) == nil)
        #expect(Parsers.parseCountLabel("1 Not Attending", kind: .notAttending) == 1)
        #expect(Parsers.parseCountLabel("10명 참석", kind: .attending) == 10)
        #expect(Parsers.parseCountLabel("2명 불참", kind: .notAttending) == 2)
        #expect(Parsers.isStatusLine("Reminder: 30 minutes until event"))
        #expect(Parsers.isStatusLine("The event has ended."))
        #expect(!Parsers.isStatusLine("연말 저녁 모임"))

        let attLabel = CGRect(x: 2383, y: 764, width: 73, height: 17)
        let notAttLabel = CGRect(x: 2477, y: 764, width: 90, height: 17)
        let images = [
            RawDetailImage(description: "openchatProfileBadgecard", frame: CGRect(x: 2312, y: 571, width: 17, height: 17)),
            RawDetailImage(description: "moim view ico arrowdown normal", frame: CGRect(x: 2455, y: 765, width: 14, height: 14)),
            RawDetailImage(description: "moim view ico arrowdown normal", frame: CGRect(x: 2565, y: 765, width: 14, height: 14)),
        ]
        #expect(Parsers.findPairedArrowIndex(for: attLabel, among: images) == 1)
        #expect(Parsers.findPairedArrowIndex(for: notAttLabel, among: images) == 2)

        let rsvpButtons = [
            CGRect(x: 2309, y: 745, width: 89, height: 34),
            CGRect(x: 2402, y: 745, width: 114.5, height: 34),
        ]
        #expect(!Parsers.isSafeToClick(point: CGPoint(x: 2350, y: 760), elementFrame: rsvpButtons[0], guardedFrames: rsvpButtons))
        #expect(!Parsers.isSafeToClick(point: CGPoint(x: 2460, y: 760), elementFrame: CGRect(x: 2450, y: 760, width: 20, height: 14), guardedFrames: rsvpButtons))
        #expect(Parsers.isSafeToClick(point: CGPoint(x: 2530, y: 797), elementFrame: CGRect(x: 2499, y: 789, width: 67, height: 17), guardedFrames: rsvpButtons))
    }

    // 4. Comment parsing (multi-line, links, image/emoticon, skipping likes row)
    @Test func commentParsing() {
        let likesRow = RawCommentRow(
            staticTexts: ["3"],
            textBody: "",
            hasProfileButton: false,
            hasTextArea: false
        )
        #expect(Parsers.parseCommentRow(likesRow) == nil)

        let linkComment = RawCommentRow(
            staticTexts: ["93/SampleUser/Seoul", "12/21/26 15:04"],
            textBody: "참고 링크\nhttps://example.com/room/sample",
            links: ["https://example.com/room/sample"],
            hasProfileButton: true,
            hasTextArea: true
        )
        let c1 = Parsers.parseCommentRow(linkComment)
        #expect(c1?.author == "93/SampleUser/Seoul")
        #expect(c1?.timestamp == "12/21/26 15:04")
        #expect(c1?.links == ["https://example.com/room/sample"])
        #expect(c1?.attachmentType == nil)

        let emoticonComment = RawCommentRow(
            staticTexts: ["95/철수", "12/22/26 10:00"],
            textBody: "",
            hasProfileButton: true,
            hasTextArea: false,
            images: [RawDetailImage(description: "emoticon sticker", frame: CGRect(x: 0, y: 0, width: 80, height: 80))]
        )
        let c2 = Parsers.parseCommentRow(emoticonComment)
        #expect(c2?.attachmentType == "emoticon")
    }

    // 5. Outward O(1) lookup with lazy-loaded prepended rows & NFD/NFC Korean normalization
    @Test func outwardRowSearchWithShiftAndNormalization() {
        let nfdTitle = "신림 클라이밍".decomposedStringWithCanonicalMapping
        let nfcTitle = "신림 클라이밍".precomposedStringWithCanonicalMapping
        var tableTitles = Array(repeating: "old", count: 12)
        tableTitles.append(contentsOf: ["a", "b", "c", nfdTitle, "d", "e"])
        let idx = Parsers.outwardSearchIndices(
            targetRowIndex: 3,
            initialRowCount: 6,
            currentRowCount: tableTitles.count
        ) { i in
            Parsers.normalize(tableTitles[i]) == Parsers.normalize(nfcTitle)
        }
        #expect(idx == 15)
    }
}
