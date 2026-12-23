// RideAlertPrefs.swift — how much a ride may interrupt this rider. Kept on this phone.
//
//   Level 1  small group news (arrived, left, regrouped)   → Riders sheet and feed; a card only if asked for
//   Level 2  things that matter to this rider (separation, a new group stop, sharing stopped, ride ended)
//            → one quiet banner and at most one haptic on the ride map, or one notification elsewhere
//   Level 3  SOS → always shown and always delivered; there is no switch for it
import Foundation

nonisolated struct RideAlertPrefs: Equatable, Sendable {
    enum Level: Int, Sendable { case info = 1, important, emergency }

    /// Small group news stays in the Riders sheet.
    var quiet = true
    var haptics = true
    var important = true
    /// Also say important group alerts out loud (turn guidance is separate).
    var spoken = false

    static let quietKey = "rideAlerts.quiet", hapticsKey = "rideAlerts.haptics"
    static let importantKey = "rideAlerts.important", spokenKey = "rideAlerts.spoken"

    static func load(_ d: UserDefaults) -> RideAlertPrefs {
        func on(_ k: String, _ fallback: Bool) -> Bool { d.object(forKey: k) as? Bool ?? fallback }
        return RideAlertPrefs(quiet: on(quietKey, true), haptics: on(hapticsKey, true),
                              important: on(importantKey, true), spoken: on(spokenKey, false))
    }
    static var current: RideAlertPrefs { load(.standard) }

    enum Delivery: Equatable, Sendable { case feedOnly, card(haptic: Bool), notification }

    /// The single way one event is told.
    func delivery(_ level: Level, mapVisible: Bool) -> Delivery {
        switch level {
        case .info: return quiet || !mapVisible ? .feedOnly : .card(haptic: false)
        case .important: return !important ? .feedOnly : mapVisible ? .card(haptic: haptics) : .notification
        case .emergency: return mapVisible ? .card(haptic: true) : .notification
        }
    }
}
