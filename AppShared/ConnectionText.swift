import Foundation

// What the lists say about the connection of a device or of a person who looks at a session.
enum ConnectionText {
    static func text(isConnected: Bool, lastSeen: Date?) -> String {
        guard !isConnected else {
            return "Connected"
        }
        guard let lastSeen else {
            return "Not connected"
        }
        return "Not connected · Last seen \(text(for: lastSeen))"
    }

    // "today at 08:12", "yesterday at 17:40" or "3 Dec at 09:05".
    static func text(for moment: Date, calendar: Calendar = .current) -> String {
        let time = moment.formatted(date: .omitted, time: .shortened)
        if calendar.isDateInToday(moment) {
            return "today at \(time)"
        }
        if calendar.isDateInYesterday(moment) {
            return "yesterday at \(time)"
        }
        return "\(moment.formatted(.dateTime.day().month(.abbreviated))) at \(time)"
    }
}
