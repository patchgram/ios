import Foundation
import SwiftSignalKit
import Speech

private var sharedRecognizers: [String: NSObject] = [:]

/// Patchgram: why the last local transcription produced nothing. Every failure in here ends as a
/// nil result, and the caller can only redraw the row as if nothing happened — this carries the
/// reason out so it can be shown instead of silence.
public final class PatchgramTranscriptionDiagnostics {
    private static let lock = NSLock()
    private static var value: String?

    static func report(_ reason: String) {
        self.lock.lock()
        self.value = reason
        self.lock.unlock()
    }

    public static func takeLastFailureReason() -> String? {
        self.lock.lock()
        let result = self.value
        self.value = nil
        self.lock.unlock()
        return result
    }
}

private struct TranscriptionResult {
    var text: String
    var confidence: Float
    var isFinal: Bool
}

private func transcribeAudio(path: String, locale: String, requiresOnDevice: Bool) -> Signal<TranscriptionResult?, NoError> {
    return Signal { subscriber in
        let disposable = MetaDisposable()
        
        if #available(iOS 13.0, *) {
            SFSpeechRecognizer.requestAuthorization { status in
                Queue.mainQueue().async {
                    switch status {
                    case .notDetermined:
                        PatchgramTranscriptionDiagnostics.report("speech recognition permission was not answered")
                        subscriber.putNext(nil)
                        subscriber.putCompletion()
                    case .restricted:
                        PatchgramTranscriptionDiagnostics.report("speech recognition is restricted on this device")
                        subscriber.putNext(nil)
                        subscriber.putCompletion()
                    case .denied:
                        PatchgramTranscriptionDiagnostics.report("speech recognition permission is denied")
                        subscriber.putNext(nil)
                        subscriber.putCompletion()
                    case .authorized:
                        let speechRecognizer: SFSpeechRecognizer
                        if let sharedRecognizer = sharedRecognizers[locale] as? SFSpeechRecognizer {
                            speechRecognizer = sharedRecognizer
                        } else {
                            guard let speechRecognizerValue = SFSpeechRecognizer(locale: Locale(identifier: locale)) else {
                                PatchgramTranscriptionDiagnostics.report("no recogniser for \(locale)")
                                subscriber.putNext(nil)
                                subscriber.putCompletion()
                                
                                return
                            }
                            guard speechRecognizerValue.isAvailable else {
                                PatchgramTranscriptionDiagnostics.report("recogniser for \(locale) is unavailable")
                                subscriber.putNext(nil)
                                subscriber.putCompletion()
                                
                                return
                            }
                            speechRecognizerValue.defaultTaskHint = .dictation
                            sharedRecognizers[locale] = speechRecognizerValue
                            speechRecognizer = speechRecognizerValue
                            
                            // Asking for on-device support, not reading it back: this property is a
                            // preference, so its getter returns whatever was last written to it.
                            speechRecognizer.supportsOnDeviceRecognition = true
                        }
                        
                        let tempFilePath = NSTemporaryDirectory() + "/\(UInt64.random(in: 0 ... UInt64.max)).m4a"
                        let _ = try? FileManager.default.copyItem(atPath: path, toPath: tempFilePath)
                        
                        let request = SFSpeechURLRecognitionRequest(url: URL(fileURLWithPath: tempFilePath))
                        if #available(iOS 16.0, *) {
                            request.addsPunctuation = true
                        }
                        // Only the first attempt insists on staying offline. Reading the preference
                        // back said "yes" whatever the device could actually do, so a locale whose
                        // offline assets are not installed failed every time with nothing to show.
                        request.requiresOnDeviceRecognition = requiresOnDevice
                        request.shouldReportPartialResults = false
                        
                        let task = speechRecognizer.recognitionTask(with: request, resultHandler: { result, error in
                            if let result = result {
                                var confidence: Float = 0.0
                                for segment in result.bestTranscription.segments {
                                    confidence += segment.confidence
                                }
                                confidence /= Float(result.bestTranscription.segments.count)
                                subscriber.putNext(TranscriptionResult(text: result.bestTranscription.formattedString, confidence: confidence, isFinal: result.isFinal))
                                
                                if result.isFinal {
                                    subscriber.putCompletion()
                                }
                            } else {
                                print("transcribeAudio: locale: \(locale), error: \(String(describing: error))")
                                PatchgramTranscriptionDiagnostics.report("\(locale): \((error as NSError?)?.localizedDescription ?? "recognition failed")")
                                
                                subscriber.putNext(nil)
                                subscriber.putCompletion()
                            }
                        })
                        
                        disposable.set(ActionDisposable {
                            task.cancel()
                        })
                    @unknown default:
                        subscriber.putNext(nil)
                        subscriber.putCompletion()
                    }
                }
            }
        } else {
            subscriber.putNext(nil)
            subscriber.putCompletion()
        }
        
        return disposable
    }
    |> runOn(.mainQueue())
}

public struct LocallyTranscribedAudio {
    public var text: String
    public var isFinal: Bool
}

public func transcribeAudio(path: String, appLocale: String) -> Signal<LocallyTranscribedAudio?, NoError> {
    var signals: [Signal<TranscriptionResult?, NoError>] = []
    var locales: [String] = []
    if !locales.contains(Locale.current.identifier) {
        locales.append(Locale.current.identifier)
    }
    // The app's own language as a second candidate: the device region decides nothing about which
    // language people are speaking, and this argument used to be accepted and then ignored.
    let appLocaleIdentifier = appLocale.hasSuffix("-raw") ? String(appLocale.dropLast(4)) : appLocale
    if !appLocaleIdentifier.isEmpty, !locales.contains(where: { $0.hasPrefix(appLocaleIdentifier) }) {
        locales.append(appLocaleIdentifier)
    }
    if locales.isEmpty {
        locales.append("en-US")
    }
    for locale in locales {
        // Offline first, and only if that comes back empty is the same audio sent the way the
        // system would send it anyway — otherwise a missing offline asset means no transcription
        // at all rather than a slower one.
        signals.append(transcribeAudio(path: path, locale: locale, requiresOnDevice: true)
        |> mapToSignal { result -> Signal<TranscriptionResult?, NoError> in
            if let result {
                return .single(result)
            }
            return transcribeAudio(path: path, locale: locale, requiresOnDevice: false)
        })
    }
    var resultSignal: Signal<[TranscriptionResult?], NoError> = .single([])
    for signal in signals {
        resultSignal = resultSignal |> mapToSignal { result -> Signal<[TranscriptionResult?], NoError> in
            return signal |> map { next in
                return result + [next]
            }
        }
    }
    
    return resultSignal
    |> map { results -> LocallyTranscribedAudio? in
        let sortedResults = results.compactMap({ $0 }).sorted(by: { lhs, rhs in
            return lhs.confidence > rhs.confidence
        })
        return sortedResults.first.flatMap { result -> LocallyTranscribedAudio in
            return LocallyTranscribedAudio(text: result.text, isFinal: result.isFinal)
        }
    }
}
