import AppKit
import ApplicationServices
import ExtractorCore
import Foundation

struct CLI {
    static func run() throws {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let cmd = args.first else {
            printUsage()
            return
        }
        let rest = Array(args.dropFirst())

        switch cmd {
        case "doctor":
            try cmdDoctor()
        case "windows":
            try cmdWindows()
        case "dump":
            try cmdDump(rest)
        case "extract":
            try cmdExtract(rest)
        case "-h", "--help", "help":
            printUsage()
        default:
            fputs("Unknown command: \(cmd)\n", stderr)
            printUsage()
            exit(2)
        }
    }

    static func printUsage() {
        print("""
        kakao-openchat-extractor — Fast macOS Accessibility extractor for KakaoTalk OpenChat

        Commands:
          doctor                          Check Accessibility permission and KakaoTalk status
          windows                         List open KakaoTalk windows as JSON
          extract [options]               Extract participants and Schedule list (100% cursor-free by default)
            --room <title>                Target OpenChat window title (exact or substring)
            --window-index <n>            Or target window index from `windows`
            --out <path>                  Write full JSON result to file (mode 0600)
            --roster-out <path>           Write [[index, name, role, isMe]] JSON for check_roster.py (mode 0600)
            --timeout <seconds>           Overall timeout guard (default 45, or 90 with --with-details)
            --with-details                OPT-IN (uses mouse): open each Schedule row's Details for attending/notAttending/comments
            --no-details                  Force cursor-free list-only mode (default)
            --current-detail              Cursor-free: read only the currently open Schedule Details window
            --upcoming-only               With --with-details, drill only into schedules from today onward
            --schedule-filter <substr>    With --with-details, drill only into schedules matching substring
            --schedule-limit <n>          With --with-details, max number of schedules to drill into
            --keep-open                   Leave Friends popover open after extraction
            --no-stdout                   Do not print full JSON to stdout when --out is given
          dump [options]                  Dump AX tree of a KakaoTalk window
            --room <title> | --window-index <n>
            --max-depth <n>               Max tree depth (default 10)
            --max-nodes <n>             Max nodes (default 400)
            --table-limit <n>             Truncate AXTable children after n
            --actions                     Include AX action names
        """)
    }

    static func parseFlags(_ args: [String]) -> [String: String] {
        var out: [String: String] = [:]
        var i = 0
        while i < args.count {
            let a = args[i]
            if a.hasPrefix("--") {
                if i + 1 < args.count && !args[i + 1].hasPrefix("--") {
                    out[a] = args[i + 1]
                    i += 2
                } else {
                    out[a] = "true"
                    i += 1
                }
            } else {
                i += 1
            }
        }
        return out
    }

    static func cmdDoctor() throws {
        let trusted = AXHelpers.isTrusted()
        let app = AXHelpers.findKakaoApp()
        var info: [String: Any] = [
            "axTrusted": trusted,
            "kakaoRunning": app != nil,
            "pid": app?.processIdentifier as Any,
            "bundleIdentifier": app?.bundleIdentifier ?? "",
            "bundleURL": app?.bundleURL?.path ?? "",
        ]
        if let app = app, trusted {
            let axApp = AXHelpers.makeAppElement(for: app)
            let wins = AXHelpers.windowInfoList(axApp)
            info["windowCount"] = wins.count
        }
        let data = try JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted, .sortedKeys])
        print(String(data: data, encoding: .utf8) ?? "{}")
        if !trusted || app == nil { exit(1) }
    }

    static func cmdWindows() throws {
        guard AXHelpers.isTrusted() else { throw AXErrorInfo.accessibilityNotTrusted }
        guard let app = AXHelpers.findKakaoApp() else { throw AXErrorInfo.appNotRunning }
        let axApp = AXHelpers.makeAppElement(for: app)
        AXHelpers.enableEnhancedAccessibility(on: axApp)
        let wins = AXHelpers.windowInfoList(axApp)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted]
        let data = try enc.encode(wins)
        print(String(data: data, encoding: .utf8) ?? "[]")
    }

    static func cmdExtract(_ args: [String]) throws {
        let start = Date()
        guard AXHelpers.isTrusted() else { throw AXErrorInfo.accessibilityNotTrusted }
        guard let app = AXHelpers.findKakaoApp() else { throw AXErrorInfo.appNotRunning }
        let flags = parseFlags(args)
        let room = flags["--room"]
        let winIdx = flags["--window-index"].flatMap(Int.init)
        let outPath = flags["--out"]
        let rosterOutPath = flags["--roster-out"]
        let currentDetailOnly = flags["--current-detail"] != nil
        let withDetails = flags["--with-details"] != nil && flags["--no-details"] == nil
        let timeoutSec = flags["--timeout"].flatMap(Double.init) ?? (withDetails ? 90.0 : 45.0)
        let keepOpen = flags["--keep-open"] != nil
        let noStdout = flags["--no-stdout"] != nil
        let deadline = start.addingTimeInterval(timeoutSec)

        let axApp = AXHelpers.makeAppElement(for: app)
        AXHelpers.enableEnhancedAccessibility(on: axApp)

        let iso = ISO8601DateFormatter()
        iso.timeZone = TimeZone.current
        iso.formatOptions = [.withInternetDateTime]

        if currentDetailOnly {
            let sOut = try SchedulesExtractor.extractCurrentDetail(axApp: axApp, deadline: deadline)
            let totalDur = round3(Date().timeIntervalSince(start))
            let result = ExtractionResult(
                chatRoomTitle: room ?? "",
                expectedParticipantCount: nil,
                extractedAt: iso.string(from: Date()),
                durationSeconds: totalDur,
                participantsDurationSeconds: 0,
                schedulesDurationSeconds: totalDur,
                participants: [],
                schedules: sOut.schedules,
                warnings: sOut.warnings.isEmpty ? nil : sOut.warnings
            )
            try emitResult(result, outPath: outPath, rosterOutPath: nil, noStdout: noStdout)
            return
        }

        let scheduleOpts = SchedulesExtractor.Options(
            includeDetails: withDetails,
            upcomingOnly: flags["--upcoming-only"] != nil,
            scheduleFilter: flags["--schedule-filter"],
            scheduleLimit: flags["--schedule-limit"].flatMap(Int.init)
        )

        let chatWin = try AXHelpers.findWindow(axApp: axApp, room: room, windowIndex: winIdx)
        let chatRoomTitle = AXHelpers.title(chatWin).isEmpty ? (room ?? "") : AXHelpers.title(chatWin)

        var warnings: [String] = []

        // 1. Participants (100% cursor-free AXPress on Friends popover)
        let pStart = Date()
        let pOut = try ParticipantsExtractor.extract(from: chatWin, deadline: deadline, closeAfter: !keepOpen)
        let pDur = round3(Date().timeIntervalSince(pStart))
        warnings.append(contentsOf: pOut.warnings)

        // 2. Schedules (Schedule window, NOT Talk Board; cursor-free list by default, opt-in --with-details)
        let sStart = Date()
        var schedules: [ScheduleItem] = []
        if Date() < deadline {
            do {
                let sOut = try SchedulesExtractor.extract(
                    app: app,
                    axApp: axApp,
                    chatWindow: chatWin,
                    roomTitle: chatRoomTitle,
                    deadline: deadline,
                    options: scheduleOpts
                )
                schedules = sOut.schedules
                warnings.append(contentsOf: sOut.warnings)
            } catch {
                warnings.append("Schedule extraction failed: \(error)")
            }
        } else {
            warnings.append("Skipped schedule extraction due to timeout.")
        }
        let sDur = round3(Date().timeIntervalSince(sStart))
        let totalDur = round3(Date().timeIntervalSince(start))

        let result = ExtractionResult(
            chatRoomTitle: chatRoomTitle,
            expectedParticipantCount: pOut.expectedCount,
            extractedAt: iso.string(from: Date()),
            durationSeconds: totalDur,
            participantsDurationSeconds: pDur,
            schedulesDurationSeconds: sDur,
            participants: pOut.participants,
            schedules: schedules,
            warnings: warnings.isEmpty ? nil : warnings
        )

        try emitResult(result, outPath: outPath, rosterOutPath: rosterOutPath, noStdout: noStdout)
    }

    static func emitResult(_ result: ExtractionResult, outPath: String?, rosterOutPath: String?, noStdout: Bool) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let jsonData = try enc.encode(result)

        if let outPath = outPath {
            try writePrivateFile(data: jsonData, path: outPath)
        }
        if let rosterOutPath = rosterOutPath {
            let rosterRows: [[Any]] = result.participants.map { p in
                [p.index, p.name, p.role ?? "멤버", p.isMe]
            }
            let rosterData = try JSONSerialization.data(withJSONObject: rosterRows, options: [.prettyPrinted])
            try writePrivateFile(data: rosterData, path: rosterOutPath)
        }
        if !(noStdout && outPath != nil) {
            print(String(data: jsonData, encoding: .utf8) ?? "{}")
        }
    }

    static func writePrivateFile(data: Data, path: String) throws {
        let url = URL(fileURLWithPath: path)
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try data.write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func round3(_ v: TimeInterval) -> Double {
        (v * 1000.0).rounded() / 1000.0
    }

    static func cmdDump(_ args: [String]) throws {
        guard AXHelpers.isTrusted() else { throw AXErrorInfo.accessibilityNotTrusted }
        guard let app = AXHelpers.findKakaoApp() else { throw AXErrorInfo.appNotRunning }
        let flags = parseFlags(args)
        let axApp = AXHelpers.makeAppElement(for: app)
        AXHelpers.enableEnhancedAccessibility(on: axApp)

        let room = flags["--room"]
        let winIdx = flags["--window-index"].flatMap(Int.init)
        let maxDepth = flags["--max-depth"].flatMap(Int.init) ?? 10
        let maxNodes = flags["--max-nodes"].flatMap(Int.init) ?? 400
        let tableLimit = flags["--table-limit"].flatMap(Int.init)
        let showActions = flags["--actions"] != nil

        let win = try AXHelpers.findWindow(axApp: axApp, room: room, windowIndex: winIdx)
        AXHelpers.enableEnhancedAccessibility(on: win)
        print("=== WINDOW title=\"\(AXHelpers.title(win))\" id=\"\(AXHelpers.identifier(win))\" ===")
        var count = 0
        AXHelpers.dumpTree(win, depth: 0, maxDepth: maxDepth, count: &count, maxNodes: maxNodes, skipTableRowsAfter: tableLimit, showActions: showActions)
        print("--- dumped \(count) nodes ---")
    }
}

do {
    try CLI.run()
} catch {
    fputs("ERROR: \(error)\n", stderr)
    exit(1)
}
