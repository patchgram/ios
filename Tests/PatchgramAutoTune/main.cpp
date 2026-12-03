#include "PatchgramAudioDSP/PatchgramAudioDSP.h"
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <vector>

constexpr double pi = 3.14159265358979323846;
int failures = 0, checks = 0;
void check(bool condition, const char *name) {
    ++checks;
    if (!condition) { ++failures; std::printf("FAIL: %s\n", name); }
}
std::vector<int16_t> tone(double frequency, int rate, int channels = 1, double amplitude = 0.5) {
    std::vector<int16_t> samples(rate * 2 * channels);
    for (int i = 0; i < rate * 2; ++i) {
        int16_t value = int16_t(std::lround(amplitude * 32767 * std::sin(2 * pi * frequency * i / rate)));
        for (int c = 0; c < channels; ++c) samples[i * channels + c] = value;
    }
    return samples;
}
void process(BGAutoTuneProcessor *processor, std::vector<int16_t> &samples, int rate,
             int key, int scale, int strength, int pitch = 0, int channels = 1, int chunk = 160) {
    for (size_t offset = 0; offset < samples.size() / channels;) {
        size_t count = std::min<size_t>(chunk, samples.size() / channels - offset);
        BGAutoTuneProcess(processor, samples.data() + offset * channels, count, channels, rate, key, scale, strength, pitch);
        offset += count;
    }
}
// Independent spectral measurement on output, not the implementation's pitch estimate.
double peakFrequency(const std::vector<int16_t> &samples, int rate, double nearFrequency, int channels = 1) {
    const size_t start = rate * channels;
    double bestPower = -1, bestFrequency = 0;
    for (double f = nearFrequency - 9; f <= nearFrequency + 9; f += 0.25) {
        double re = 0, im = 0;
        for (int i = 0; i < rate; i += 2) {
            const double window = 0.5 - 0.5 * std::cos(2 * pi * i / rate);
            const double value = samples[start + i * channels] * window;
            re += value * std::cos(2 * pi * f * i / rate);
            im += value * std::sin(2 * pi * f * i / rate);
        }
        const double power = re * re + im * im;
        if (power > bestPower) { bestPower = power; bestFrequency = f; }
    }
    return bestFrequency;
}
int main() {
    auto *processor = BGAutoTuneCreate();
    auto original = tone(240, 16000);
    auto off = original;
    process(processor, off, 16000, 0, 0, 0);
    check(off == original, "disabled is bit-exact");
    for (int scale = 0; scale < 3; ++scale) {
        BGAutoTuneReset(processor);
        auto audio = original;
        process(processor, audio, 16000, 0, scale, 100);
        const double expected = scale == 1 ? 233.08188 : 246.94165;
        const double measured = peakFrequency(audio, 16000, expected);
        std::printf("scale %d: %.2f Hz, target %.2f Hz\n", scale, measured, expected);
        check(std::abs(measured - expected) < 1.5, "tunes audio to selected scale");
    }
    BGAutoTuneReset(processor);
    auto otherKey = original;
    process(processor, otherKey, 16000, 1, 0, 100);
    check(std::abs(peakFrequency(otherKey, 16000, 233.08188) - 233.08188) < 1.5, "root note changes allowed pitches");
    for (auto pair : {std::pair<double, double>{83, 82.40689}, {118, 116.54094}, {445, 440.0}, {700, 698.45646}, {980, 987.7666}}) {
        BGAutoTuneReset(processor);
        auto audio = tone(pair.first, 48000);
        process(processor, audio, 48000, 0, 2, 100, 0, 1, 480);
        const double measured = peakFrequency(audio, 48000, pair.second);
        std::printf("range %.0f Hz -> %.2f Hz (%.2f Hz target)\n", pair.first, measured, pair.second);
        check(std::abs(measured - pair.second) < 2.0, "low and high voices tune to chromatic notes");
    }
    BGAutoTuneReset(processor);
    auto harmonics = original;
    for (size_t i = 0; i < harmonics.size(); ++i) {
        harmonics[i] = int16_t(10000 * (std::sin(2 * pi * 240 * i / 16000) + 0.5 * std::sin(2 * pi * 480 * i / 16000) + 0.25 * std::sin(2 * pi * 720 * i / 16000)));
    }
    process(processor, harmonics, 16000, 0, 0, 100);
    check(std::abs(peakFrequency(harmonics, 16000, 246.94165) - 246.94165) < 1.5, "harmonic voice tracks fundamental");
    BGAutoTuneReset(processor);
    auto exact = tone(440, 16000), exactOriginal = exact;
    process(processor, exact, 16000, 0, 0, 100);
    check(exact == exactOriginal, "in-tune note stays dry within deadband");
    BGAutoTuneReset(processor);
    auto partial = original;
    process(processor, partial, 16000, 0, 0, 50);
    double partialTarget = std::sqrt(240.0 * 246.94165);
    check(std::abs(peakFrequency(partial, 16000, partialTarget) - partialTarget) < 1.5, "strength interpolates in cents");
    BGAutoTuneReset(processor);
    auto transposed = tone(230, 16000);
    process(processor, transposed, 16000, 0, 0, 100, 5);
    const double transposedFrequency = peakFrequency(transposed, 16000, 329.62756);
    std::printf("manual + autotune: %.2f Hz, target 329.63 Hz\n", transposedFrequency);
    check(std::abs(transposedFrequency - 329.62756) < 1.5, "manual pitch combines with scale correction");
    for (int manual : {-10, 10}) {
        BGAutoTuneReset(processor);
        auto audio = tone(230, 16000);
        process(processor, audio, 16000, 0, 0, 100, manual);
        const double target = manual < 0 ? 110.0 : 440.0;
        check(std::abs(peakFrequency(audio, 16000, target) - target) < 1.5, "manual pitch endpoints retain tuning");
    }
    BGAutoTuneReset(processor);
    auto first = original, second = original;
    process(processor, first, 16000, 3, 1, 100, 0, 1, 37);
    BGAutoTuneReset(processor);
    process(processor, second, 16000, 3, 1, 100, 0, 1, 1024);
    check(first == second, "output independent of callback size");
    for (int rate : {8000, 44100, 48000, 96000}) {
        BGAutoTuneReset(processor);
        auto stereo = tone(240, rate, 2);
        process(processor, stereo, rate, 0, 0, 100, 0, 2, 480);
        bool equal = true;
        for (size_t i = 0; i < stereo.size(); i += 2) equal &= stereo[i] == stereo[i+1];
        check(equal, "stereo stays phase aligned");
        check(std::abs(peakFrequency(stereo, rate, 246.94165, 2) - 246.94165) < 1.5, "sample-rate independent tuning");
    }
    BGAutoTuneReset(processor);
    std::vector<int16_t> silence(32000, 0);
    process(processor, silence, 16000, 0, 0, 100);
    check(std::all_of(silence.begin(), silence.end(), [](int16_t x) { return x == 0; }), "silence remains silent");
    auto quiet = tone(240, 16000, 1, 0.001), quietOriginal = quiet;
    BGAutoTuneReset(processor);
    process(processor, quiet, 16000, 0, 0, 100);
    check(quiet == quietOriginal, "noise floor is not tuned");
    uint32_t seed = 17;
    std::vector<int16_t> noise(32000);
    for (auto &sample : noise) { seed = seed * 1664525u + 1013904223u; sample = int16_t((int(seed >> 16) - 32768) / 4); }
    auto beforeNoise = noise;
    BGAutoTuneReset(processor);
    process(processor, noise, 16000, 0, 0, 100);
    check(noise == beforeNoise, "unvoiced noise remains dry");
    auto invalid = original;
    BGAutoTuneProcess(processor, invalid.data(), invalid.size(), 0, 16000, 0, 0, 100, 0);
    BGAutoTuneProcess(processor, invalid.data(), invalid.size(), 1, 0, 0, 0, 100, 0);
    BGAutoTuneProcess(nullptr, invalid.data(), invalid.size(), 1, 16000, 0, 0, 100, 0);
    check(invalid == original, "invalid formats safely bypass");
    // Disable/re-enable must not replay audio from the preceding stream.
    BGAutoTuneReset(processor);
    auto warm = original;
    process(processor, warm, 16000, 0, 0, 100);
    auto bypass = original;
    process(processor, bypass, 16000, 0, 0, 0);
    check(bypass == original, "live disable returns exact dry input");
    std::vector<int16_t> afterReset(32000, 0);
    process(processor, afterReset, 16000, 0, 0, 100);
    check(std::all_of(afterReset.begin(), afterReset.end(), [](int16_t x) { return x == 0; }), "re-enable cannot replay old samples");
    // Run the actual voice-recorder rates, not an idealized DSP-only call.
    BGAutoTuneReset(processor);
    auto recordedVoice = tone(150, BG_RECORDER_CAPTURE_RATE);
    process(processor, recordedVoice, BG_RECORDER_EFFECT_RATE, 0, 0, 100);
    double recordedPitch = peakFrequency(recordedVoice, BG_RECORDER_CAPTURE_RATE, 146.83238);
    std::printf("recorder: capture %d, effect %d -> %.2f Hz (146.83 Hz target)\n", BG_RECORDER_CAPTURE_RATE, BG_RECORDER_EFFECT_RATE, recordedPitch);
    check(std::abs(recordedPitch - 146.83238) < 1.5, "captured low voice is tuned using its true sample rate");
    check(BG_RECORDER_CAPTURE_RATE == BG_RECORDER_EFFECT_RATE, "recorder and effect sample rates agree");
    BGAutoTuneDestroy(processor);
    std::printf("%d/%d audio checks passed\n", checks - failures, checks);
    return failures ? 1 : 0;
}
