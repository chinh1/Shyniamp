import Foundation
import AVFoundation

enum AudioFileFormatProbe {
    struct Spec: Equatable {
        var codec: String? = nil
        var rateHz: Int? = nil
        var bits: Int? = nil
        var bitrateKbps: Int? = nil
    }

    static func codecFromExtension(_ ext: String) -> String? {
        switch ext.lowercased() {
        case "aac", "m4a": return "AAC"
        case "ape": return "APE"
        case "dff", "dsf": return "DSF"
        case "mp3": return "MP3"
        case "ogg": return "VORBIS"
        case "wav": return "WAV"
        case "wma": return "WMA"
        case "flac": return "FLAC"
        case "opus": return "OPUS"
        case "alac": return "ALAC"
        default: return nil
        }
    }

    static func extFor(codec: String?, serverExt: String? = nil) -> String {
        if let s = serverExt?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")),
           !s.isEmpty {
            return s
        }
        switch (codec ?? "").lowercased() {
        case "vorbis", "ogg": return "ogg"
        case "aac", "alac": return "m4a"
        case "ape": return "ape"
        case "dsd", "dsf": return "dsf"
        case "mp3": return "mp3"
        case "pcm", "wav": return "wav"
        case "wma": return "wma"
        case "flac": return "flac"
        case "opus": return "opus"
        default: return "audio"
        }
    }

    static func probe(url: URL) -> Spec {
        var spec = Spec(codec: codecFromExtension(url.pathExtension))
        if let file = try? AVAudioFile(forReading: url) {
            let asbd = file.fileFormat.streamDescription.pointee
            if asbd.mSampleRate > 0 {
                spec.rateHz = Int(asbd.mSampleRate.rounded())
            }
            if asbd.mBitsPerChannel > 0 {
                spec.bits = Int(asbd.mBitsPerChannel)
            }
            switch asbd.mFormatID {
            case kAudioFormatFLAC: spec.codec = "FLAC"
            case kAudioFormatAppleLossless: spec.codec = "ALAC"
            case kAudioFormatMPEGLayer3: spec.codec = "MP3"
            case kAudioFormatMPEG4AAC: spec.codec = "AAC"
            case kAudioFormatOpus: spec.codec = "OPUS"
            case kAudioFormatLinearPCM: spec.codec = spec.codec ?? "WAV"
            default: break
            }
            let durationSec = Double(file.length) / max(1, asbd.mSampleRate)
            if durationSec > 0, let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               let size = attrs[.size] as? Int64 {
                spec.bitrateKbps = Int((Double(size) * 8.0 / durationSec / 1000.0).rounded())
            }
        }
        return spec
    }
}
