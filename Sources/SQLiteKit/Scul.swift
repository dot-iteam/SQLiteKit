//
//  Scul.swift
//  SQLiteKit
//
//  Created by Dot iTeam on 2026-06-05.
//
// Small-sCale-Unique-Long Identifier

#if hasFeature(Embedded)
#if canImport(Darwin)
import Darwin
#elseif os(Linux)
import CPlatformPOSIX
#endif
#else
import Foundation
#endif
/// Conflict resolution strategy used when two generated identifiers would collide.
public enum SculConflictResolution: Sendable {
    /// Return the previous identifier plus one.
    case increment
    /// Wait until the time-derived identifier space advances.
    case waiting
}
#if hasFeature(Embedded)
/// Generates time-derived identifiers using the platform's POSIX clock.
/// Serialize access to all instances, including calls using different instances.
public final class Scul {
    private nonisolated(unsafe) static var last: UInt64 = 0

    public init() {}

    /// Generates an identifier or returns -1 when the clock is unavailable.
    public func generate(resolve: SculConflictResolution = .increment) -> Int64 {
        var time = timespec()
        guard clock_gettime(CLOCK_REALTIME, &time) == 0 else { return -1 }
        var seconds = time.tv_sec
        var calendar = tm()
        guard gmtime_r(&seconds, &calendar) != nil else { return -1 }

        let year = Int(calendar.tm_year) + 1900
        guard year >= 0, year <= 10000 else { return -1 }
        let days = UInt64(calendar.tm_yday + 1) + UInt64(year) * 366
        let elapsedSeconds = days * 86_400 + UInt64(calendar.tm_hour) * 3600
            + UInt64(calendar.tm_min) * 60 + UInt64(calendar.tm_sec)
        guard elapsedSeconds < UInt64(Int64.max) / 100_000_000,
              Self.last < UInt64(Int64.max) else { return -1 }
        let value = elapsedSeconds * 100_000_000 + UInt64(time.tv_nsec) / 10

        if value <= Self.last {
            let next = Self.last + 1
            if case .waiting = resolve {
                // POSIX sleep blocks the calling execution context.
                let ticks = next - value
                var delay = timespec(tv_sec: Int(ticks / 100_000_000),
                                     tv_nsec: Int(ticks % 100_000_000) * 10)
                _ = nanosleep(&delay, nil)
            }
            Self.last = next
        } else {
            Self.last = value
        }
        return Int64(Self.last)
    }
}
#else
/// Generates compact, time-derived unique 64-bit identifiers.
///
/// `Scul` stands for "Small-sCale-Unique-Long Identifier". Generated values are
/// based on UTC date components and are monotonic within the process.
@available(macOS 15.0, iOS 18.0, watchOS 11.0, tvOS 18.0, visionOS 1.0, *)
public actor Scul {
    /// Creates an identifier generator.
    public init() {
        
    }
    @MainActor private static var last: UInt64 = 0

    @MainActor
    private static func reserve(_ value: UInt64) -> UInt64? {
        guard value <= UInt64(Int64.max), last < UInt64(Int64.max) else { return nil }
        last = max(value, last + 1)
        return last
    }

    /// Generates a new identifier.
    ///
    /// - Parameter resolve: Strategy to use if the current time-derived value is
    ///   not greater than the last generated value.
    /// - Returns: A positive identifier, or `-1` if the current year is outside
    ///   the supported range.
    public func generate(resolve: SculConflictResolution = .increment) async -> Int64 {
        let time = Date.now
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.gmt
        let year = calendar.component(.year, from: time)
        guard year >= 0, year <= 10000 else { return -1 }
        let days = UInt64(calendar.component(.dayOfYear, from: time)) + UInt64(year) * 366
        let elapsedSeconds = days * 86_400
            + UInt64(calendar.component(.hour, from: time)) * 3600
            + UInt64(calendar.component(.minute, from: time)) * 60
            + UInt64(calendar.component(.second, from: time))
        guard elapsedSeconds < UInt64(Int64.max) / 100_000_000 else { return -1 }
        let nanos = UInt64(calendar.component(.nanosecond, from: time)) / 10
        let value = elapsedSeconds * 100_000_000 + nanos
        guard let reserved = await Self.reserve(value) else { return -1 }

        if case .waiting = resolve, reserved > value {
            let ticks = reserved - value
            try? await Task.sleep(for: .seconds(Int64(ticks / 100_000_000))
                + .nanoseconds(Int64(ticks % 100_000_000) * 10))
        }
        return Int64(reserved)
    }
}
#endif
