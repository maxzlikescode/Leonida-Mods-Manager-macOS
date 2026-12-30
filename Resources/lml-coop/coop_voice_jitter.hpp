// SPDX-License-Identifier: GPL-3.0-or-later
// Leonida Mod Loader — 16 kHz Voice Chat DSP & Adaptive Jitter Buffer
//
// Zero-dependency real-time voice pipeline helpers:
//  - RMS Voice Activity Detection (VAD) with hangover timer (zero idle bandwidth)
//  - Automatic Gain Control (AGC) + soft-clip limiter (prevents mic clipping)
//  - 16-frame adaptive PCM jitter buffer (20 ms frames = 320 samples/frame)
//  - Packet-Loss Concealment (PLC) via smooth exponential fade-out
//  - Per-peer gain & mute controls

#pragma once

#include "coop_protocol.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstring>

namespace lml::coop {

struct VoiceDSPStats {
    uint32_t frames_pushed = 0;
    uint32_t frames_popped = 0;
    uint32_t frames_dropped_late = 0;
    uint32_t plc_concealed_frames = 0;
    uint32_t vad_active_frames = 0;
    uint32_t vad_silenced_frames = 0;
    float current_gain = 1.0f;
    float last_rms = 0.0f;
};

class VoiceActivityDetector {
public:
    static constexpr float    kOpenThreshold  = 0.018f; // ~-35 dBFS
    static constexpr float    kCloseThreshold = 0.010f; // hysteresis
    static constexpr uint32_t kHangoverFrames = 12u;    // ~240 ms after speech stops

    void reset() {
        speaking_ = false;
        hangover_ = 0;
        last_rms_ = 0.0f;
    }

    // Analyzes one PCM16 frame and returns true if it should be transmitted.
    bool process(const int16_t* samples, size_t count) {
        if (!samples || count == 0) return false;
        double sum_sq = 0.0;
        for (size_t i = 0; i < count; ++i) {
            const double s = static_cast<double>(samples[i]) / 32768.0;
            sum_sq += s * s;
        }
        last_rms_ = static_cast<float>(std::sqrt(sum_sq / static_cast<double>(count)));

        if (!speaking_) {
            if (last_rms_ >= kOpenThreshold) {
                speaking_ = true;
                hangover_ = kHangoverFrames;
            }
        } else {
            if (last_rms_ >= kCloseThreshold) {
                hangover_ = kHangoverFrames;
            } else if (hangover_ > 0) {
                --hangover_;
            } else {
                speaking_ = false;
            }
        }
        return speaking_;
    }

    bool is_speaking() const { return speaking_; }
    float last_rms() const { return last_rms_; }

private:
    bool speaking_ = false;
    uint32_t hangover_ = 0;
    float last_rms_ = 0.0f;
};

class VoiceDSPProcessor {
public:
    static constexpr float kTargetRMS = 0.14f;
    static constexpr float kMinGain   = 0.40f;
    static constexpr float kMaxGain   = 3.50f;

    void reset() {
        gain_ = 1.0f;
        user_volume_ = 1.0f;
        muted_ = false;
        vad_.reset();
    }

    void set_muted(bool muted) { muted_ = muted; }
    void set_user_volume(float vol) { user_volume_ = clampf(vol, 0.0f, 2.0f); }

    // Processes mic input in-place with AGC + soft limiter. Returns true if speech detected.
    bool process_capture(int16_t* samples, size_t count) {
        if (!samples || count == 0 || muted_) return false;
        const bool active = vad_.process(samples, count);
        if (!active) return false;

        // Smooth AGC towards kTargetRMS
        const float rms = std::max(0.005f, vad_.last_rms());
        const float desired = clampf(kTargetRMS / rms, kMinGain, kMaxGain);
        const float rate = (desired < gain_) ? 0.25f : 0.04f; // fast attack, slow release
        gain_ += (desired - gain_) * rate;

        const float total_gain = gain_ * user_volume_;
        for (size_t i = 0; i < count; ++i) {
            float x = (static_cast<float>(samples[i]) / 32768.0f) * total_gain;
            // Smooth tanh soft-clipper so loud laughs never hard-clip
            x = std::tanh(x);
            samples[i] = static_cast<int16_t>(clampf(x * 32767.0f, -32767.0f, 32767.0f));
        }
        return true;
    }

    float current_gain() const { return gain_; }
    float last_rms() const { return vad_.last_rms(); }

private:
    float gain_ = 1.0f;
    float user_volume_ = 1.0f;
    bool muted_ = false;
    VoiceActivityDetector vad_{};
};

class VoiceJitterBuffer {
public:
    static constexpr size_t kFrameSamples = 320u; // 20 ms at 16 kHz mono
    static constexpr size_t kRingSlots    = 16u;  // 320 ms max buffer
    static constexpr size_t kTargetDepth  = 3u;   // 60 ms nominal jitter cushion

    void reset() {
        for (auto& s : slots_) {
            s.seq = 0;
            s.valid = false;
            s.pcm.fill(0);
        }
        last_pcm_.fill(0);
        next_play_seq_ = 0;
        primed_ = false;
        plc_streak_ = 0;
        stats_ = VoiceDSPStats{};
    }

    bool push_frame(uint32_t seq, const int16_t* samples, size_t count) {
        if (!samples || count == 0) return false;
        const size_t copy_n = std::min(count, kFrameSamples);

        if (primed_ && seq < next_play_seq_) {
            ++stats_.frames_dropped_late;
            return false;
        }

        const size_t idx = seq % kRingSlots;
        slots_[idx].seq = seq;
        slots_[idx].valid = true;
        slots_[idx].pcm.fill(0);
        std::memcpy(slots_[idx].pcm.data(), samples, copy_n * sizeof(int16_t));
        ++stats_.frames_pushed;

        if (!primed_) {
            if (stats_.frames_pushed == 1 || seq < next_play_seq_) {
                next_play_seq_ = seq;
            }
            if (buffered_count() >= kTargetDepth) {
                primed_ = true;
            }
        }
        return true;
    }

    // Pops the next 20 ms frame for playback. Uses smooth PLC fade-out on missing frames.
    bool pop_frame(int16_t* out_samples) {
        if (!out_samples) return false;
        if (!primed_) {
            std::memset(out_samples, 0, kFrameSamples * sizeof(int16_t));
            return false;
        }

        const size_t idx = next_play_seq_ % kRingSlots;
        if (slots_[idx].valid && slots_[idx].seq == next_play_seq_) {
            std::memcpy(out_samples, slots_[idx].pcm.data(), kFrameSamples * sizeof(int16_t));
            last_pcm_ = slots_[idx].pcm;
            slots_[idx].valid = false;
            ++next_play_seq_;
            plc_streak_ = 0;
            ++stats_.frames_popped;
            return true;
        }

        // Packet-loss concealment: repeat attenuated last frame up to 4 frames before silence.
        ++next_play_seq_;
        ++plc_streak_;
        ++stats_.plc_concealed_frames;
        if (plc_streak_ <= 4u) {
            const float atten = std::pow(0.55f, static_cast<float>(plc_streak_));
            for (size_t i = 0; i < kFrameSamples; ++i) {
                out_samples[i] = static_cast<int16_t>(static_cast<float>(last_pcm_[i]) * atten);
            }
        } else {
            std::memset(out_samples, 0, kFrameSamples * sizeof(int16_t));
        }
        return true;
    }

    size_t buffered_count() const {
        size_t n = 0;
        for (const auto& s : slots_) {
            if (s.valid) ++n;
        }
        return n;
    }

    const VoiceDSPStats& stats() const { return stats_; }

private:
    struct Slot {
        uint32_t seq = 0;
        bool valid = false;
        std::array<int16_t, kFrameSamples> pcm{};
    };

    std::array<Slot, kRingSlots> slots_{};
    std::array<int16_t, kFrameSamples> last_pcm_{};
    uint32_t next_play_seq_ = 0;
    bool primed_ = false;
    uint32_t plc_streak_ = 0;
    VoiceDSPStats stats_{};
};

} // namespace lml::coop
