#include "police_matcher.hpp"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdlib>
#include <filesystem>
#include <iostream>
#include <random>
#include <stdexcept>
#include <utility>

namespace gamesub {

struct PoliceWaveformTest {
    using Wave = std::vector<float>;
    using Clock = std::chrono::steady_clock;

    PoliceMatcher original;
    PoliceMatcher accelerated;
    std::mt19937 random{314159};
    std::normal_distribution<float> noise;
    std::vector<double> original_ms, accelerated_ms;

    PoliceWaveformTest() { accelerated.set_fft_enabled(true); }

    static auto timed(PoliceMatcher& matcher, const Wave& q, const Wave& r, double pos) {
        const auto start = Clock::now();
        const auto check = matcher.verify_wvt1(q, r, pos);
        return std::pair{check, std::chrono::duration<double, std::milli>(Clock::now() - start).count()};
    }

    bool compare(const Wave& q, const Wave& r, double pos, bool reverse) {
        const auto a = timed(reverse ? accelerated : original, q, r, pos);
        const auto b = timed(reverse ? original : accelerated, q, r, pos);
        if (a.first.ok != b.first.ok || a.first.correlation != b.first.correlation ||
            a.first.position != b.first.position || a.first.decoy_floor != b.first.decoy_floor)
            throw std::runtime_error("WVT1 decision, winning lag or exact score changed");
        original_ms.push_back(reverse ? b.second : a.second);
        accelerated_ms.push_back(reverse ? a.second : b.second);
        return a.first.ok;
    }

    void report(const char* name) {
        auto median = [](std::vector<double>& v) {
            std::sort(v.begin(), v.end());
            return v[v.size() / 2];
        };
        const double slow = median(original_ms), fast = median(accelerated_ms);
        std::cout << name << "  " << original_ms.size() << " comparisons, median "
                  << slow << " -> " << fast << " ms (" << slow / fast << "x)\n";
        original_ms.clear();
        accelerated_ms.clear();
    }

    void exercise(const Wave& ref, const char* name) {
        constexpr int rate = PoliceMatcher::kRate;
        constexpr int samples = 25909, radius = 827;
        const int origin = (int(ref.size()) - samples) / 2;
        const double pos = double(samples + origin) / rate;
        Wave q(samples), background(samples), signal(samples);
        double power = 0;
        for (float v : ref) power += double(v) * v;
        const float rms = std::sqrt(power / ref.size());
        for (int trial = 0; trial < 30; ++trial) {
            const int shift = trial == 0 ? -radius : trial == 1 ? radius :
                              int(random() % (2 * radius + 1)) - radius;
            for (int j = 0; j < samples; ++j) {
                const int i = j + origin - shift;
                signal[j] = i >= 0 && i < int(ref.size()) ? ref[i] : 0;
                background[j] = noise(random) * rms;
                q[j] = (trial % 3 == 2 ? 0.f : 0.85f) * signal[j] + background[j];
            }
            compare(q, ref, pos, trial % 2);
        }
        report(name);
        // Approach a real decision boundary with the scalar verifier as the oracle.
        double lo = 0, hi = 4;
        bool rejected = false, accepted = false;
        for (int step = 0; step < 32; ++step) {
            const double mix = (hi + lo) * 0.5;
            for (int j = 0; j < samples; ++j) q[j] = background[j] + mix * signal[j];
            if (compare(q, ref, pos, step % 2)) { hi = mix; accepted = true; }
            else { lo = mix; rejected = true; }
        }
        if (!accepted || !rejected) throw std::runtime_error("Test audio did not straddle a threshold");
        report("threshold");
    }

    void run() {
        for (int length : {13230, 28004}) {
            Wave ref(length);
            for (auto& v : ref) v = noise(random) * 0.1f;
            exercise(ref, "synthetic");
        }
        Wave flat(25909, 0.125f), periodic(25909);
        compare(flat, flat, double(flat.size()) / PoliceMatcher::kRate, false);
        for (size_t i = 0; i < periodic.size(); ++i)
            periodic[i] = i < 128 ? noise(random) : periodic[i % 128];
        if (!compare(periodic, periodic, double(periodic.size()) / PoliceMatcher::kRate, true))
            throw std::runtime_error("Expected a positive match for a periodic template");
        compare(Wave(300, 0), flat, 1.0, false);
        // Oversized queries use the original exhaustive search.
        Wave oversized(40000);
        for (float& v : oversized) v = noise(random);
        compare(oversized, oversized, double(oversized.size()) / PoliceMatcher::kRate, true);
        report("ties and boundaries");
    }
};
} // namespace gamesub

int main(int argc, char** argv) {
    using namespace gamesub;
    try {
        PoliceWaveformTest test;
        test.run();
        if (argc > 1) {
            if (argc < 3) throw std::runtime_error("Expected PACK_DIRECTORY TRACK [TRACK ...]");
            const std::filesystem::path dir(argv[1]);
            std::string error;
            DctTemplateReader reader;
            if (!reader.open((dir / "dct.entries.bin").string(), (dir / "dct.packets.bin").string(), error))
                throw std::runtime_error(error);
            for (int i = 2; i < argc; ++i) {
                const auto* wave = reader.get(std::stoul(argv[i]));
                if (!wave) throw std::runtime_error("Missing or invalid template");
                test.exercise(*wave, argv[i]);
            }
        }
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
