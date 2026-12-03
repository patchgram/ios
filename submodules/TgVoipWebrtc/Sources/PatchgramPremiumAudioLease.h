#ifndef PATCHGRAM_PREMIUM_AUDIO_LEASE_H
#define PATCHGRAM_PREMIUM_AUDIO_LEASE_H

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <mach/mach_time.h>

// The control queue receives only verified, absolute runtime deadlines. Audio callbacks
// independently check this atomic state; a stalled control/ADM worker cannot prolong paid
// recording, pitch or soundpad processing. No disk access or queue hop on the audio thread.
class PatchgramPremiumAudioLease {
public:
    static PatchgramPremiumAudioLease &shared() {
        static PatchgramPremiumAudioLease value;
        return value;
    }

    static double continuousNow() {
        static const mach_timebase_info_data_t info = [] {
            mach_timebase_info_data_t value;
            mach_timebase_info(&value);
            return value;
        }();
        return double(mach_continuous_time()) * double(info.numer) / double(info.denom) / 1000000000.0;
    }

    void setDeadline(double deadline, double now = continuousNow()) {
        _deadline.store(0, std::memory_order_release);
        if (!std::isfinite(deadline) || !std::isfinite(now) || now < 0 || deadline <= now) {
            return;
        }
        _notBefore.store(now, std::memory_order_release);
        _deadline.store(std::min(deadline, now + 120.0), std::memory_order_release);
    }

    bool allowsFrames(size_t frameCount, uint32_t sampleRate, double now = continuousNow()) const {
        const double deadline = _deadline.load(std::memory_order_acquire);
        const double notBefore = _notBefore.load(std::memory_order_acquire);
        if (sampleRate == 0 || !std::isfinite(now) || now < notBefore || now >= deadline) {
            return false;
        }
        // Reject the whole chunk when its frames would cross expiry. Ordinary unmodified
        // call audio continues; only the paid transformation/capture is skipped.
        return now + double(frameCount) / double(sampleRate) <= deadline;
    }

private:
    std::atomic<double> _deadline { 0 };
    std::atomic<double> _notBefore { 0 };
};

#endif
