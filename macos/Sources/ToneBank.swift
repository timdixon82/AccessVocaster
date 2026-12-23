import Foundation

/// The tones of design.md section 6.2, made by code. Sine tones with 5 ms
/// fades, 48 kHz, mono, 300 to 1000 Hz. Nothing is recorded or taken from
/// anyone: every sample is computed here. No audio file exists in the repo
/// or in the app.
enum ToneBank {
    static let sampleRate = 48_000
    /// Minus 3 dBFS: the peak at the top of the volume sliders.
    static let peakCap: Float = 0.707_945_8
    static let fadeMs = 5

    /// One note: a frequency and a length. A frequency of 0 is a gap.
    struct Note: Equatable {
        var hz: Double
        var ms: Int
        var level: Float = 1
        static func gap(_ ms: Int) -> Note { Note(hz: 0, ms: ms) }
    }

    /// The pattern for an `AV_TONE_*` value. `gainDb` shapes the gain tones.
    static func pattern(tone: Int32, gainDb: Int?) -> [Note] {
        switch tone {
        case AV_TONE_MUTED: return [Note(hz: 880, ms: 60), Note(hz: 587, ms: 60)]
        case AV_TONE_UNMUTED: return [Note(hz: 587, ms: 60), Note(hz: 880, ms: 60)]
        // Three pulses of 40 ms with 60 ms gaps: 240 ms, inside the 300 ms
        // Tim allows (Q15). Softer than the mute tone.
        case AV_TONE_REMINDER:
            return [Note(hz: 440, ms: 40, level: 0.5), .gap(60), Note(hz: 440, ms: 40, level: 0.5), .gap(60), Note(hz: 440, ms: 40, level: 0.5)]
        case AV_TONE_GAIN_HOST: return [Note(hz: gainHz(gainDb), ms: 80)]
        case AV_TONE_GAIN_GUEST: return [Note(hz: gainHz(gainDb), ms: 70), .gap(20), Note(hz: gainHz(gainDb), ms: 70)]
        case AV_TONE_SELECTED_HOST: return [Note(hz: 660, ms: 70)]
        case AV_TONE_SELECTED_GUEST: return [Note(hz: 660, ms: 70), .gap(30), Note(hz: 660, ms: 70)]
        case AV_TONE_ENHANCE_ON: return [Note(hz: 700, ms: 50), Note(hz: 1000, ms: 50)]
        case AV_TONE_ENHANCE_OFF: return [Note(hz: 1000, ms: 50), Note(hz: 700, ms: 50)]
        case AV_TONE_AUTO_GAIN_START: return [Note(hz: 350, ms: 100)]
        case AV_TONE_AUTO_GAIN_RESULT: return [Note(hz: 500, ms: 50), Note(hz: 650, ms: 50), Note(hz: 800, ms: 50)]
        case AV_TONE_CONNECTED: return [Note(hz: 400, ms: 50), Note(hz: 533, ms: 130)]
        case AV_TONE_DISCONNECTED: return [Note(hz: 533, ms: 60), Note(hz: 400, ms: 60), Note(hz: 300, ms: 60)]
        case AV_TONE_OUTPUT_RESUMED: return [Note(hz: 500, ms: 50), Note(hz: 750, ms: 50)]
        default: return []
        }
    }

    /// 500 Hz at 0 dB rising to 900 Hz at 70 dB. Unknown gain sits in the middle.
    static func gainHz(_ db: Int?) -> Double {
        let clamped = Double(min(max(db ?? 35, 0), 70))
        return 500 + 400 * clamped / 70
    }

    /// The first whole number in an announcement text, such as the 24 in
    /// "Host gain 24 decibels." Nil when there is none.
    static func gainFromText(_ text: String) -> Int? {
        let digits = text.split(whereSeparator: { !$0.isNumber }).first
        return digits.flatMap { Int($0) }
    }

    /// The samples for a pattern. `volume` is 0 to 1 and never lifts the peak
    /// above the cap.
    static func samples(for notes: [Note], volume: Float = 1) -> [Float] {
        let level = min(max(volume, 0), 1) * peakCap
        var out: [Float] = []
        for note in notes {
            let count = sampleRate * note.ms / 1000
            if note.hz <= 0 { out += [Float](repeating: 0, count: count); continue }
            let fade = sampleRate * fadeMs / 1000
            for i in 0..<count {
                // Raised cosine in and out: exactly zero at both ends.
                let edge = min(i, count - 1 - i)
                let env: Float = edge >= fade ? 1 : 0.5 * (1 - Float(cos(Double.pi * Double(edge) / Double(fade))))
                let phase = 2 * Double.pi * note.hz * Double(i) / Double(sampleRate)
                out.append(Float(sin(phase)) * env * note.level * level)
            }
        }
        return out
    }

    static func samples(tone: Int32, gainDb: Int? = nil, volume: Float = 1) -> [Float] {
        samples(for: pattern(tone: tone, gainDb: gainDb), volume: volume)
    }
}
