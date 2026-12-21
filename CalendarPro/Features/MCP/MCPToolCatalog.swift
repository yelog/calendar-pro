import Foundation

struct MCPToolDefinition: Codable, Equatable, Hashable, Sendable {
    let name: String
    let title: String
    let description: String
    let inputSchema: MCPJSONValue
    let readOnly: Bool
    let destructive: Bool
    let idempotent: Bool
}

enum MCPToolCatalog {
    static let definitions: [MCPToolDefinition] = [
        MCPToolDefinition(
            name: "list_schedule_sources",
            title: "List schedule sources",
            description: "List accessible calendars and reminder lists with permission and write status.",
            inputSchema: objectSchema(properties: [:]),
            readOnly: true,
            destructive: false,
            idempotent: true
        ),
        MCPToolDefinition(
            name: "get_today_schedule",
            title: "Get today's schedule",
            description: "Return today's calendar events and reminders using Calendar Pro's display time zone.",
            inputSchema: objectSchema(properties: [
                "includeEvents": property("boolean", "Include calendar events", defaultValue: .bool(true)),
                "includeReminders": property("boolean", "Include reminders", defaultValue: .bool(true)),
                "includeCompletedReminders": property("boolean", "Include completed reminders", defaultValue: .bool(false)),
                "sourceIds": arrayProperty("string", "Optional calendar or reminder list IDs"),
                "limit": property("integer", "Maximum results from 1 to 100", defaultValue: .int(50))
            ]),
            readOnly: true,
            destructive: false,
            idempotent: true
        ),
        MCPToolDefinition(
            name: "search_schedule",
            title: "Search schedule",
            description: "Search event and reminder titles, notes, and locations in an explicit date range.",
            inputSchema: objectSchema(properties: [
                "query": property("string", "Optional keyword"),
                "from": property("string", "ISO 8601 start date or date-time"),
                "to": property("string", "ISO 8601 end date or date-time"),
                "kinds": arrayProperty("string", "Optional values event or reminder"),
                "sourceIds": arrayProperty("string", "Optional calendar or reminder list IDs"),
                "includeCompletedReminders": property("boolean", "Include completed reminders", defaultValue: .bool(false)),
                "limit": property("integer", "Maximum results from 1 to 100", defaultValue: .int(50))
            ]),
            readOnly: true,
            destructive: false,
            idempotent: true
        ),
        MCPToolDefinition(
            name: "get_schedule_item",
            title: "Get schedule item",
            description: "Get complete details for one calendar event or reminder by its opaque ID.",
            inputSchema: objectSchema(
                properties: [
                    "kind": property("string", "event or reminder"),
                    "id": property("string", "Opaque EventKit calendar item identifier")
                ],
                required: ["kind", "id"]
            ),
            readOnly: true,
            destructive: false,
            idempotent: true
        ),
        MCPToolDefinition(
            name: "create_event",
            title: "Create event",
            description: "Create one event in an allowed writable calendar. Controlled writes must be enabled in Calendar Pro.",
            inputSchema: objectSchema(
                properties: [
                    "title": property("string", "Event title"),
                    "calendarId": property("string", "Target calendar ID"),
                    "startAt": property("string", "ISO 8601 start date-time"),
                    "endAt": property("string", "ISO 8601 end date-time"),
                    "timeZone": property("string", "Optional IANA time zone identifier"),
                    "allDay": property("boolean", "Use all-day date semantics", defaultValue: .bool(false)),
                    "notes": property("string", "Optional notes"),
                    "location": property("string", "Optional location"),
                    "url": property("string", "Optional URL"),
                    "clientRequestId": property("string", "Optional idempotency key"),
                    "confirm": property("boolean", "Reserved for confirmation flows", defaultValue: .bool(true))
                ],
                required: ["title", "calendarId", "startAt", "endAt"]
            ),
            readOnly: false,
            destructive: false,
            idempotent: false
        ),
        MCPToolDefinition(
            name: "update_event",
            title: "Update event",
            description: "Apply a version-checked patch to one event in an allowed writable calendar.",
            inputSchema: objectSchema(
                properties: [
                    "id": property("string", "Opaque event ID"),
                    "patch": eventPatchSchema(),
                    "expectedVersion": property("string", "Version returned by a previous read"),
                    "clientRequestId": property("string", "Optional idempotency key"),
                    "confirm": property("boolean", "Reserved for confirmation flows", defaultValue: .bool(true))
                ],
                required: ["id", "patch", "expectedVersion"]
            ),
            readOnly: false,
            destructive: false,
            idempotent: true
        ),
        MCPToolDefinition(
            name: "create_reminder",
            title: "Create reminder",
            description: "Create one reminder in an allowed writable reminder list. Controlled writes must be enabled in Calendar Pro.",
            inputSchema: objectSchema(
                properties: [
                    "title": property("string", "Reminder title"),
                    "reminderListId": property("string", "Target reminder list ID"),
                    "dueAt": property("string", "Optional ISO 8601 due date-time"),
                    "includesTime": property("boolean", "Whether dueAt includes a time", defaultValue: .bool(false)),
                    "notes": property("string", "Optional notes"),
                    "clientRequestId": property("string", "Optional idempotency key"),
                    "confirm": property("boolean", "Reserved for confirmation flows", defaultValue: .bool(true))
                ],
                required: ["title", "reminderListId"]
            ),
            readOnly: false,
            destructive: false,
            idempotent: false
        ),
        MCPToolDefinition(
            name: "update_reminder",
            title: "Update reminder",
            description: "Apply a version-checked patch to one reminder in an allowed writable list.",
            inputSchema: objectSchema(
                properties: [
                    "id": property("string", "Opaque reminder ID"),
                    "patch": reminderPatchSchema(),
                    "expectedVersion": property("string", "Version returned by a previous read"),
                    "clientRequestId": property("string", "Optional idempotency key"),
                    "confirm": property("boolean", "Reserved for confirmation flows", defaultValue: .bool(true))
                ],
                required: ["id", "patch", "expectedVersion"]
            ),
            readOnly: false,
            destructive: false,
            idempotent: true
        ),
        MCPToolDefinition(
            name: "set_reminder_completed",
            title: "Set reminder completion",
            description: "Set a reminder's completion state after checking its expected version.",
            inputSchema: objectSchema(
                properties: [
                    "id": property("string", "Opaque reminder ID"),
                    "completed": property("boolean", "Desired completion state"),
                    "expectedVersion": property("string", "Version returned by a previous read"),
                    "clientRequestId": property("string", "Optional idempotency key"),
                    "confirm": property("boolean", "Reserved for confirmation flows", defaultValue: .bool(true))
                ],
                required: ["id", "completed", "expectedVersion"]
            ),
            readOnly: false,
            destructive: false,
            idempotent: true
        ),
        MCPToolDefinition(
            name: "delete_event",
            title: "Delete event",
            description: "Preview and then delete one event instance from an allowed writable calendar after confirmation.",
            inputSchema: deleteSchema(idDescription: "Opaque event ID"),
            readOnly: false,
            destructive: true,
            idempotent: false
        ),
        MCPToolDefinition(
            name: "delete_reminder",
            title: "Delete reminder",
            description: "Preview and then delete one reminder from an allowed writable list after confirmation.",
            inputSchema: deleteSchema(idDescription: "Opaque reminder ID"),
            readOnly: false,
            destructive: true,
            idempotent: false
        )
    ]

    static func definition(named name: String) -> MCPToolDefinition? {
        definitions.first { $0.name == name }
    }

    private static func property(
        _ type: String,
        _ description: String,
        defaultValue: MCPJSONValue? = nil
    ) -> MCPJSONValue {
        var value: [String: MCPJSONValue] = [
            "type": .string(type),
            "description": .string(description)
        ]
        if let defaultValue {
            value["default"] = defaultValue
        }
        return .object(value)
    }

    private static func arrayProperty(_ itemType: String, _ description: String) -> MCPJSONValue {
        .object([
            "type": .string("array"),
            "description": .string(description),
            "items": .object(["type": .string(itemType)])
        ])
    }

    private static func objectSchema(
        properties: [String: MCPJSONValue],
        required: [String] = []
    ) -> MCPJSONValue {
        .object([
            "type": .string("object"),
            "properties": .object(properties),
            "required": .array(required.map(MCPJSONValue.string)),
            "additionalProperties": .bool(false)
        ])
    }

    private static func eventPatchSchema() -> MCPJSONValue {
        objectSchema(properties: [
            "title": property("string", "Replacement title"),
            "calendarId": property("string", "Replacement calendar ID"),
            "startAt": property("string", "Replacement ISO 8601 start"),
            "endAt": property("string", "Replacement ISO 8601 end"),
            "allDay": property("boolean", "Replacement all-day state"),
            "notes": property("string", "Replacement notes or null to clear"),
            "location": property("string", "Replacement location or null to clear"),
            "url": property("string", "Replacement URL or null to clear")
        ])
    }

    private static func reminderPatchSchema() -> MCPJSONValue {
        objectSchema(properties: [
            "title": property("string", "Replacement title"),
            "reminderListId": property("string", "Replacement reminder list ID"),
            "dueAt": property("string", "Replacement ISO 8601 due date or null to clear"),
            "includesTime": property("boolean", "Whether dueAt includes a time"),
            "notes": property("string", "Replacement notes or null to clear")
        ])
    }

    private static func deleteSchema(idDescription: String) -> MCPJSONValue {
        objectSchema(
            properties: [
                "id": property("string", idDescription),
                "expectedVersion": property("string", "Version returned by a previous read"),
                "confirmationToken": property("string", "Token returned by the deletion preview")
            ],
            required: ["id", "expectedVersion"]
        )
    }
}
