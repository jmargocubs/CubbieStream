import Foundation
import MediaPlayer

/// What the system Now Playing surfaces need to know about the current session.
struct NowPlayingSnapshot: Equatable {
    var title: String
    var duration: Double
    var position: Double
    /// 0 when paused; the playback speed when playing.
    var rate: Double
    var isLive: Bool
}

enum NowPlayingInfoBuilder {
    static func dictionary(_ snapshot: NowPlayingSnapshot) -> [String: Any] {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: snapshot.title,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
            MPNowPlayingInfoPropertyPlaybackRate: snapshot.rate,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyIsLiveStream: snapshot.isLive
        ]
        if !snapshot.isLive, snapshot.duration.isFinite, snapshot.duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = snapshot.duration
        }
        if snapshot.position.isFinite, snapshot.position >= 0 {
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = snapshot.position
        }
        return info
    }

    /// The system extrapolates elapsed time from the rate, so only publish when
    /// identity, rate, or duration changed, or the position left that extrapolation.
    static func needsPublish(previous: (snapshot: NowPlayingSnapshot, at: TimeInterval)?,
                             next: NowPlayingSnapshot, now: TimeInterval) -> Bool {
        guard let previous else { return true }
        let old = previous.snapshot
        if old.title != next.title || old.isLive != next.isLive || old.rate != next.rate { return true }
        if abs(old.duration - next.duration) > 1 { return true }
        let expected = old.position + old.rate * max(0, now - previous.at)
        return abs(next.position - expected) > 2
    }
}
