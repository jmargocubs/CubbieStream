import Foundation

// HayReel guide import status (Build 4 "IPTV EPG repair"). Original HayReel code.
// Before Build 4 a guide that downloaded fine but matched nothing was recorded as a successful,
// empty import, and a failure lived only in `IPTVImportProgress` (memory), so after a relaunch the
// Guide could only say "Program guide unavailable" with no reason. This status is small, persisted
// per provider, and holds only sanitized text: never a URL, credential or provider response.

struct IPTVGuideStatus: Codable, Equatable, Sendable {
    enum State: String, Codable, Sendable {
        case notLoaded, importing, ready, partial, failed
    }

    enum Reason: String, Codable, Sendable {
        case none
        case noGuideURL
        case http
        case network
        case timeout
        case unsupportedCompression
        case corruptArchive
        case notXMLTV
        case malformedXML
        case emptyBody
        case noProgrammes
        case emptyWindow
        case unreadableTimes
        case noChannelsMatched
        case limitReached
        case cancelled
        case interrupted
        case tooLarge
        case unknown
    }

    var state: State = .notLoaded
    var reason: Reason = .none
    /// One sanitized, user-facing sentence.
    var message: String?
    var httpStatus: Int?
    var updatedAt: Date = .now
    var programmeCount = 0
    var matchedChannelCount = 0
    var feedChannelCount = 0

    static let notLoaded = IPTVGuideStatus()

    static func importing(now: Date = .now) -> IPTVGuideStatus {
        IPTVGuideStatus(state: .importing, reason: .none, message: nil, updatedAt: now)
    }

    static func failed(_ reason: Reason, _ message: String, httpStatus: Int? = nil, now: Date = .now) -> IPTVGuideStatus {
        IPTVGuideStatus(state: .failed, reason: reason, message: message, httpStatus: httpStatus, updatedAt: now)
    }

    var isFailure: Bool { state == .failed }
    var hasData: Bool { state == .ready || state == .partial }

    /// Whether an automatic re-import is worth trying (not for a settled, fresh guide).
    func isFresh(now: Date = .now, maximumAge: TimeInterval = 6 * 3600) -> Bool {
        hasData && programmeCount > 0 && now.timeIntervalSince(updatedAt) < maximumAge
    }
}

/// Maps whatever a guide import threw to a status with a specific, sanitized reason.
enum IPTVGuideFailure {
    static func status(for error: Error, now: Date = .now) -> IPTVGuideStatus {
        if error is CancellationError {
            return .failed(.cancelled, "The guide update was cancelled before it finished.", now: now)
        }
        if let feed = error as? IPTVGuideFeedError {
            let reason: IPTVGuideStatus.Reason = switch feed {
            case .notXMLTV: .notXMLTV
            case .malformed: .malformedXML
            case .emptyBody: .emptyBody
            case .unsupportedCompression: .unsupportedCompression
            case .corruptCompressed: .corruptArchive
            case .expandedTooLarge: .tooLarge
            }
            return .failed(reason, feed.errorDescription ?? "The program guide could not be read.", now: now)
        }
        if let iptv = error as? IPTVError {
            switch iptv {
            case .requestFailed(let code):
                return .failed(.http, httpMessage(code), httpStatus: code, now: now)
            case .sourceExceedsLimit:
                return .failed(.tooLarge, iptv.errorDescription ?? "The program guide is too large.", now: now)
            case .invalidSource:
                return .failed(.noGuideURL, "This provider has no usable guide address.", now: now)
            default:
                return .failed(.unknown, iptv.errorDescription ?? "The program guide could not be loaded.", now: now)
            }
        }
        if let url = error as? URLError {
            return networkStatus(url.code, now: now)
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            return networkStatus(URLError.Code(rawValue: nsError.code), now: now)
        }
        // Unknown errors may embed a URL in their description; report only the type.
        return .failed(.unknown, "The program guide could not be loaded (\(nsError.domain) \(nsError.code)).", now: now)
    }

    static func httpMessage(_ code: Int) -> String {
        switch code {
        case 401, 403: "The provider refused the guide request (HTTP \(code)). The account may not include a guide."
        case 404: "The provider has no guide at this address (HTTP 404)."
        case 408, 429, 500...599: "The provider's guide server is not responding properly (HTTP \(code)). Try again later."
        default: "The provider returned HTTP \(code) for the guide."
        }
    }

    private static func networkStatus(_ code: URLError.Code, now: Date) -> IPTVGuideStatus {
        switch code {
        case .timedOut:
            return .failed(.timeout, "The provider took too long to send the guide. Large guides can take a minute; try again.", now: now)
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
            return .failed(.network, "No internet connection while loading the guide.", now: now)
        case .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost:
            return .failed(.network, "HayReel could not reach the provider's server.", now: now)
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateHasUnknownRoot, .appTransportSecurityRequiresSecureConnection:
            return .failed(.network, "The secure connection to the provider failed.", now: now)
        case .cancelled:
            return .failed(.cancelled, "The guide update was cancelled before it finished.", now: now)
        default:
            return .failed(.network, "The guide download failed (network error \(code.rawValue)).", now: now)
        }
    }
}

/// How an import ended, judged from the parse (never from "no error was thrown").
enum IPTVGuideOutcome {
    private static func channels(_ count: Int) -> String {
        "\(count.formatted()) \(count == 1 ? "channel" : "channels")"
    }

    static func status(for result: IPTVGuideResult, channelCount: Int, now: Date = .now) -> IPTVGuideStatus {
        var status = IPTVGuideStatus(state: .ready, reason: .none, message: nil, updatedAt: now)
        status.programmeCount = result.programs.count
        status.matchedChannelCount = result.keptChannelCount
        status.feedChannelCount = result.feedChannelCount

        if result.programs.isEmpty {
            status.state = .failed
            if result.programmesSeen == 0, result.droppedUnreadableTimes > 0 {
                status.reason = .unreadableTimes
                status.message = "The guide's programme times could not be read."
            } else if result.programmesSeen == 0 {
                status.reason = .noProgrammes
                status.message = result.feedChannelCount > 0
                    ? "The guide lists \(Self.channels(result.feedChannelCount)) but contains no programmes."
                    : "The guide contains no programmes."
            } else if result.droppedOutsideWindow == result.programmesSeen {
                status.reason = .emptyWindow
                if let newest = result.latestProgrammeEnd {
                    status.message = "The guide has no programmes for today; its newest entry ends "
                        + newest.formatted(date: .abbreviated, time: .shortened) + ". The provider's guide may be out of date."
                } else {
                    status.message = "The guide has no programmes for today. The provider's guide may be out of date."
                }
            } else {
                status.reason = .noChannelsMatched
                status.message = "The guide covers \(Self.channels(result.feedChannelCount)) but none match your "
                    + "\(Self.channels(channelCount)) (channel IDs and names differ)."
            }
            return status
        }
        if let line = result.syntaxErrorLine, result.sourceTruncated {
            status.state = .partial
            status.reason = .malformedXML
            status.message = "The guide file is damaged after line \(line.formatted(.number.grouping(.never))); showing the part that could be read."
        } else if result.sourceTruncated {
            status.state = .partial
            status.reason = .malformedXML
            status.message = "The guide download was cut off; showing the part that was received."
        } else if result.hitProgramLimit {
            status.state = .partial
            status.reason = .limitReached
            status.message = "The guide is larger than HayReel keeps (\(result.programs.count.formatted()) programmes); some channels may have no listings."
        }
        return status
    }
}

/// What the Guide shows above its grid when something about the guide needs the viewer's attention.
struct IPTVGuideNotice: Equatable, Sendable {
    enum Tone: Equatable, Sendable { case error, warning, info }

    let text: String
    let tone: Tone
    /// Re-run only the guide import (Retry).
    let offersRetry: Bool
    /// Reload channels and the guide (Refresh).
    let offersRefresh: Bool
    /// Clears a channel-refresh error banner instead of re-running the guide import.
    let isChannelError: Bool

    /// Priority: a channel refresh error, the channel-limit notice, then the guide's own status.
    static func resolve(errorMessage: String?, catalogNotice: String?, status: IPTVGuideStatus?,
                        hasGuide: Bool, isGuideLoading: Bool) -> IPTVGuideNotice? {
        if let errorMessage {
            return IPTVGuideNotice(text: errorMessage, tone: .error, offersRetry: false, offersRefresh: true, isChannelError: true)
        }
        if let catalogNotice {
            return IPTVGuideNotice(text: catalogNotice, tone: .info, offersRetry: false, offersRefresh: false, isChannelError: false)
        }
        if isGuideLoading || status?.state == .importing { return nil }
        if let status {
            switch status.state {
            case .failed:
                let text = status.message ?? "The program guide could not be loaded."
                let suffix = hasGuide ? " Showing the previous guide." : ""
                return IPTVGuideNotice(text: text + suffix, tone: .error, offersRetry: true, offersRefresh: true, isChannelError: false)
            case .partial:
                return IPTVGuideNotice(text: status.message ?? "The program guide is incomplete.", tone: .warning,
                                       offersRetry: false, offersRefresh: true, isChannelError: false)
            case .ready, .notLoaded, .importing:
                break
            }
        }
        if hasGuide { return nil }
        return IPTVGuideNotice(text: "The program guide has not loaded yet.", tone: .warning,
                               offersRetry: true, offersRefresh: true, isChannelError: false)
    }
}
