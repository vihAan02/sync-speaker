import Foundation

/// Turns a role into the channels, frequency range and delay a speaker plays.
///
/// Most music and video is stereo. The surround roles then play what differs between left and right (ambience, reverb,
/// wide effects), a little later than the front, so voices and lead instruments stay in front.
/// A 7.1 stream already has a channel per role. Channels nobody plays move to the speakers that are there.
enum SurroundMix {
    static let subwooferHz = 120.0
    /// Below this, small speakers only distort.
    private static let effectsLowHz = 200.0
    private static let sideDelay = 0.012
    private static let backDelay = 0.020

    /// What a speaker with `role` plays from a stream of `channels` channels, next to speakers with `roles` (including it).
    static func render(_ role: SpeakerRole, among roles: Set<SpeakerRole>, channels: Int, band: [Double]) -> SpeakerRender {
        var render = SpeakerRender(role: role)
        if channels == 8 {
            // One scale for everyone, so folding channels together never clips or changes the balance.
            let loudest = roles.flatMap { surround($0, among: roles) }.map { $0.reduce(0, +) }.max() ?? 1
            render.mix = surround(role, among: roles).map { $0.map { $0 / max(1, loudest) } }
        } else {
            render.mix = stereo(role)
            render.delaySeconds = switch role {
            case .sideLeft, .sideRight: sideDelay
            case .backLeft, .backRight: backDelay
            default: 0
            }
        }
        switch role {
        case .subwoofer:
            render.highHz = subwooferHz
        case .effects:
            render.lowHz = effectsLowHz
            render.punch = 1
        case .band:
            (render.lowHz, render.highHz) = (band.first, band.last)
        default:
            break
        }
        return render
    }

    /// Bit `n` is set when any of these speakers plays stream channel `n`.
    static func channelMask(_ renders: [SpeakerRender]) -> UInt8 {
        renders.flatMap(\.mix).reduce(0) { mask, weights in
            weights.enumerated().reduce(mask) { $1.element == 0 ? $0 : $0 | 1 << $1.offset }
        }
    }

    private static func stereo(_ role: SpeakerRole) -> [[Double]] {
        let weights: [Double] = switch role {
        case .stereo: []
        case .left: [1, 0]
        case .right: [0, 1]
        case .sideLeft: [0.8, -0.45]
        case .sideRight: [-0.45, 0.8]
        case .backLeft: [0.7, -0.5]
        case .backRight: [-0.5, 0.7]
        case .mono, .center, .subwoofer, .effects, .band: [0.5, 0.5]
        }
        return role == .stereo ? [[1, 0], [0, 1]] : [weights, weights]
    }

    /// The 7.1 channels in stream order: who plays each one, and how much of it goes to the front left and right when
    /// none of those speakers are there.
    private static let surroundChannels: [(seats: [SpeakerRole], left: Double, right: Double)] = [
        ([.left], 1, 0), ([.right], 0, 1), ([.center], 0.7, 0.7), ([.subwoofer], 0.5, 0.5),
        ([.sideLeft, .backLeft], 0.7, 0), ([.sideRight, .backRight], 0, 0.7),
        ([.backLeft, .sideLeft], 0.7, 0), ([.backRight, .sideRight], 0, 0.7),
    ]

    private static func surround(_ role: SpeakerRole, among roles: Set<SpeakerRole>) -> [[Double]] {
        let pairs = surroundChannels.enumerated().map { index, channel -> (Double, Double) in
            switch role {
            case .effects:
                // Everything but the center, where the voices are.
                return index == 2 ? (0, 0) : (0.4, 0.4)
            case .band:
                return (0.4, 0.4)
            case .subwoofer:
                return index == 3 ? (1, 1) : index < 3 ? (0.35, 0.35) : (0, 0)
            default:
                break
            }
            let taker = channel.seats.first(where: roles.contains)
            if role == taker { return (1, 1) }
            // The front pair is on every stereo speaker, even next to separate front speakers.
            guard taker == nil || index < 2 else { return (0, 0) }
            return switch role {
            case .stereo: (channel.left, channel.right)
            case .mono: ((channel.left + channel.right) / 2, (channel.left + channel.right) / 2)
            case .left where taker == nil: (channel.left, channel.left)
            case .right where taker == nil: (channel.right, channel.right)
            default: (0, 0)
            }
        }
        return [pairs.map(\.0), pairs.map(\.1)]
    }
}
