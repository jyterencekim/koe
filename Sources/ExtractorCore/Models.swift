import Foundation

public struct ExtractionResult: Codable, Equatable {
    public var chatRoomTitle: String
    public var expectedParticipantCount: Int?
    public var extractedAt: String
    public var durationSeconds: Double
    public var participantsDurationSeconds: Double?
    public var schedulesDurationSeconds: Double?
    public var participants: [Participant]
    public var schedules: [ScheduleItem]
    public var warnings: [String]?

    public init(
        chatRoomTitle: String,
        expectedParticipantCount: Int? = nil,
        extractedAt: String,
        durationSeconds: Double,
        participantsDurationSeconds: Double? = nil,
        schedulesDurationSeconds: Double? = nil,
        participants: [Participant],
        schedules: [ScheduleItem],
        warnings: [String]? = nil
    ) {
        self.chatRoomTitle = chatRoomTitle
        self.expectedParticipantCount = expectedParticipantCount
        self.extractedAt = extractedAt
        self.durationSeconds = durationSeconds
        self.participantsDurationSeconds = participantsDurationSeconds
        self.schedulesDurationSeconds = schedulesDurationSeconds
        self.participants = participants
        self.schedules = schedules
        self.warnings = warnings
    }
}

public struct Participant: Codable, Equatable {
    public var index: Int
    public var name: String
    public var role: String?
    public var isMe: Bool
    public var rawRole: String?
    public var rawText: String?

    public init(
        index: Int,
        name: String,
        role: String?,
        isMe: Bool,
        rawRole: String? = nil,
        rawText: String? = nil
    ) {
        self.index = index
        self.name = name
        self.role = role
        self.isMe = isMe
        self.rawRole = rawRole
        self.rawText = rawText
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(index, forKey: .index)
        try container.encode(name, forKey: .name)
        try container.encode(role, forKey: .role)
        try container.encode(isMe, forKey: .isMe)
        try container.encodeIfPresent(rawRole, forKey: .rawRole)
        try container.encodeIfPresent(rawText, forKey: .rawText)
    }
}

public struct ScheduleComment: Codable, Equatable {
    public var author: String
    public var timestamp: String?
    public var text: String
    public var links: [String]?
    public var attachmentType: String?

    public init(
        author: String,
        timestamp: String? = nil,
        text: String,
        links: [String]? = nil,
        attachmentType: String? = nil
    ) {
        self.author = author
        self.timestamp = timestamp
        self.text = text
        self.links = links
        self.attachmentType = attachmentType
    }
}

public struct ScheduleItem: Codable, Equatable {
    public var title: String
    public var datetime: String?
    public var date: String?
    public var time: String?
    public var location: String?
    public var author: String?
    public var createdAt: String?
    public var status: String?
    public var attendingCount: Int?
    public var notAttendingCount: Int?
    public var attending: [String]?
    public var notAttending: [String]?
    public var commentCount: Int?
    public var comments: [ScheduleComment]?
    public var detailsLoaded: Bool?
    public var rawText: String
    public var source: String?

    public init(
        title: String,
        datetime: String? = nil,
        date: String? = nil,
        time: String? = nil,
        location: String? = nil,
        author: String? = nil,
        createdAt: String? = nil,
        status: String? = nil,
        attendingCount: Int? = nil,
        notAttendingCount: Int? = nil,
        attending: [String]? = nil,
        notAttending: [String]? = nil,
        commentCount: Int? = nil,
        comments: [ScheduleComment]? = nil,
        detailsLoaded: Bool? = nil,
        rawText: String,
        source: String? = "ax"
    ) {
        self.title = title
        self.datetime = datetime
        self.date = date
        self.time = time
        self.location = location
        self.author = author
        self.createdAt = createdAt
        self.status = status
        self.attendingCount = attendingCount
        self.notAttendingCount = notAttendingCount
        self.attending = attending
        self.notAttending = notAttending
        self.commentCount = commentCount
        self.comments = comments
        self.detailsLoaded = detailsLoaded
        self.rawText = rawText
        self.source = source
    }
}
