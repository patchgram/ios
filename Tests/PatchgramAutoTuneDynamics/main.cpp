#include "PatchgramAudioDSP/PatchgramAudioDSP.h"
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <functional>
#include <vector>

namespace {
constexpr double pi = 3.14159265358979323846;
constexpr int rate = 48000;
int checks = 0, failures = 0;
void check(bool condition, const char *message) {
    ++checks;
    if (!condition) { ++failures; std::printf("FAIL: %s\n", message); }
}
double cents(double frequency, double reference) {
    return 1200.0 * std::log2(frequency / reference);
}
// Continuous phase and four harmonics, without input discontinuities at note changes.
std::vector<int16_t> voice(double duration, const std::function<double(double)> &frequency,
                           const std::function<double(double)> &envelope = [](double) { return 1.0; }) {
    std::vector<int16_t> result(std::lround(duration * rate));
    double phase = 0;
    for (size_t i = 0; i < result.size(); ++i) {
        double time = double(i) / rate;
        phase += 2 * pi * frequency(time) / rate;
        double value = std::sin(phase) + 0.45 * std::sin(2 * phase)
            + 0.22 * std::sin(3 * phase) + 0.1 * std::sin(4 * phase);
        result[i] = int16_t(std::lround(13000 * envelope(time) * value));
    }
    return result;
}
std::vector<int16_t> tuned(const std::vector<int16_t> &input, int chunk, int key = 0, int scale = 0, int strength = 100) {
    auto output = input;
    auto *processor = BGAutoTuneCreate();
    for (size_t offset = 0; offset < output.size();) {
        size_t count = std::min<size_t>(chunk, output.size() - offset);
        BGAutoTuneProcess(processor, output.data() + offset, count, 1, rate, key, scale, strength, 0);
        offset += count;
    }
    BGAutoTuneDestroy(processor);
    return output;
}
// Independent Hann-window spectral fundamental estimate. Scan +/- three semitones,
// rather than using the DSP's detector or assuming the strongest bin is the target.
// Decimation to 16 kHz retains all four synthetic harmonics below Nyquist.
double fundamental(const std::vector<int16_t> &samples, double center, double duration, double target) {
    int start = int(std::lround((center - duration / 2) * rate));
    int count = int(std::lround(duration * rate)) / 3;
    std::vector<double> window(count);
    for (int i = 0; i < count; ++i) {
        window[i] = samples.at(start + i * 3) * (0.5 - 0.5 * std::cos(2 * pi * i / (count - 1)));
    }
    auto power = [&](double frequency) {
        double coefficient = 2 * std::cos(2 * pi * frequency / 16000);
        double previous = 0, beforePrevious = 0;
        for (double value : window) {
            double current = value + coefficient * previous - beforePrevious;
            beforePrevious = previous; previous = current;
        }
        return previous * previous + beforePrevious * beforePrevious - coefficient * previous * beforePrevious;
    };
    double bestFrequency = 0, bestPower = -1;
    for (double f = target * std::exp2(-300.0 / 1200); f <= target * std::exp2(300.0 / 1200); f += 0.5) {
        double currentPower = power(f);
        if (currentPower > bestPower) { bestPower = currentPower; bestFrequency = f; }
    }
    double left = power(bestFrequency - 0.5), right = power(bestFrequency + 0.5);
    double curvature = left - 2 * bestPower + right;
    if (curvature < 0) bestFrequency += std::clamp(0.25 * (left - right) / curvature, -0.5, 0.5);
    return bestFrequency;
}
double percentile(std::vector<double> values, double quantile) {
    std::sort(values.begin(), values.end());
    return values.at(size_t(std::ceil(quantile * values.size())) - 1);
}
void locked(const char *name, const std::vector<int16_t> &output, double target,
            double first, double last, double window, double tolerance) {
    std::vector<double> errors;
    for (double t = first; t < last; t += 0.025) {
        errors.push_back(std::abs(cents(fundamental(output, t, window, target), target)));
    }
    double p90 = percentile(errors, 0.90);
    std::printf("%s: median %.2f cents, p90 %.2f cents, maximum %.2f cents (limit %.1f)\n",
        name, percentile(errors, 0.50), p90, *std::max_element(errors.begin(), errors.end()), tolerance);
    check(p90 <= tolerance, name);
}
} // namespace

int main() {
    // Sanity-check the estimator independently on literal musical reference frequencies.
    for (double frequency : {130.8127827, 220.0, 246.9416506, 293.6647679, 440.0}) {
        auto reference = voice(0.3, [=](double) { return frequency; });
        check(std::abs(cents(fundamental(reference, 0.15, 0.080, frequency), frequency)) < 2,
            "spectral estimator resolves harmonic reference within two cents");
    }
    // The full 10..80-cent excursion stays closer to A than adjacent C-major notes.
    auto vibrato = voice(2.0, [](double t) { return 220 * std::exp2((45 + 35 * std::sin(2 * pi * 5 * t)) / 1200); });
    auto vibratoOutput = tuned(vibrato, 960);
    locked("full strength locks harmonic vibrato to A3", vibratoOutput, 220, 0.35, 1.85, 0.080, 20);
    check(vibratoOutput == tuned(vibrato, 137), "moving voice output is callback-size independent");
    locked("changing the key moves the whole voiced phrase to A-sharp", tuned(vibrato, 960, 1, 0), 233.0818808, 0.35, 1.85, 0.080, 20);
    locked("changing major to minor moves the phrase to A-sharp", tuned(vibrato, 960, 0, 1), 233.0818808, 0.35, 1.85, 0.080, 20);
    check(tuned(vibrato, 960, 0, 0, 0) == vibrato, "moving voice is exact passthrough when disabled");
    auto lowVibrato = voice(2.0, [](double t) { return 130.8127827 * std::exp2((45 + 35 * std::sin(2 * pi * 4 * t)) / 1200); });
    locked("full strength locks low harmonic vibrato to C3", tuned(lowVibrato, 960), 130.8127827, 0.35, 1.85, 0.100, 20);
    auto glide = voice(1.6, [](double t) { return 220 * std::exp2((20 + 60 * std::min(t / 1.6, 1.0)) / 1200); });
    locked("full strength locks within-note glide to A3", tuned(glide, 960), 220, 0.25, 1.45, 0.080, 20);
    // Short 180-ms vowels separated by 100-ms silence. Inspect the late voiced portion,
    // allowing 90 ms from onset for detection and retuning before a 60-ms window begins.
    auto vowels = voice(1.4, [](double) { return 240.0; }, [](double t) {
        double local = std::fmod(t, 0.28);
        if (local >= 0.18) return 0.0;
        return std::min({1.0, local / 0.008, (0.18 - local) / 0.008});
    });
    auto vowelsOutput = tuned(vowels, 960);
    std::vector<double> vowelErrors;
    for (int note = 0; note < 5; ++note) {
        double measured = fundamental(vowelsOutput, note * 0.28 + 0.12, 0.060, 246.9416506);
        double error = std::abs(cents(measured, 246.9416506));
        vowelErrors.push_back(error);
        std::printf("short vowel %d: %.2f Hz, %.2f cents from B3\n", note, measured, error);
    }
    check(percentile(vowelErrors, 0.90) <= 25, "180-ms harmonic vowels reach the target before release");
    // A first short syllable must tune before its release, not wait for a
    // 64-ms startup plus a slow correction ramp.
    auto shortAttack = voice(0.3, [](double) { return 240.0; }, [](double t) {
        return t < 0.100 ? std::min({1.0, t / 0.006, (0.100 - t) / 0.006}) : 0.0;
    });
    auto attackOutput = tuned(shortAttack, 960);
    double attackError = std::abs(cents(fundamental(attackOutput, 0.065, 0.040, 246.9416506), 246.9416506));
    std::printf("100-ms vowel attack: %.2f cents from B3\n", attackError);
    check(attackError <= 20, "short first vowel reaches a musical note during its attack");
    auto notes = voice(1.4, [](double t) { return t < 0.7 ? 240.0 : 285.0; });
    auto notesOutput = tuned(notes, 960);
    locked("note transition settles to D4", notesOutput, 293.6647679, 0.84, 1.3, 0.080, 20);
    std::printf("%d/%d dynamic audio checks passed\n", checks - failures, checks);
    return failures ? 1 : 0;
}
