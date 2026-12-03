#include "submodules/TgVoipWebrtc/Sources/PatchgramPremiumAudioLease.h"
#include <cassert>
#include <limits>
#include <cstdio>
int main() {
    PatchgramPremiumAudioLease lease;
    assert(!lease.allowsFrames(480, 48000, 100));
    lease.setDeadline(220, 100);
    assert(lease.allowsFrames(480, 48000, 219));
    assert(!lease.allowsFrames(480, 48000, 220));
    assert(!lease.allowsFrames(480, 48000, 219.995));
    assert(!lease.allowsFrames(480, 48000, 500));
    assert(!lease.allowsFrames(480, 48000, 99));
    lease.setDeadline(220, 119);
    assert(!lease.allowsFrames(480, 48000, 220));
    lease.setDeadline(10000, 100);
    assert(!lease.allowsFrames(480, 48000, 220));
    lease.setDeadline(250, 130);
    assert(lease.allowsFrames(480, 48000, 220));
    lease.setDeadline(0, 140);
    assert(!lease.allowsFrames(480, 48000, 141));
    lease.setDeadline(std::numeric_limits<double>::infinity(), 100);
    assert(!lease.allowsFrames(480, 48000, 101));
    lease.setDeadline(220, 100);
    assert(!lease.allowsFrames(480, 0, 101));
    assert(!lease.allowsFrames(480, 48000, std::numeric_limits<double>::quiet_NaN()));
    assert(PatchgramPremiumAudioLease::continuousNow() > 0);
    std::puts("Native audio-buffer deadline/renewal/rollback/cross-boundary tests passed");
}
