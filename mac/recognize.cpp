#include "recognition_session.hpp"

#include <sqlite3.h>

#include <array>
#include <bit>
#include <charconv>
#include <cstdint>
#include <filesystem>
#include <iomanip>
#include <iostream>
#include <limits>
#include <memory>
#include <stdexcept>
#include <string>
#include <string_view>
#include <vector>

namespace fs = std::filesystem;
using namespace gamesub;

namespace {
constexpr std::array<std::string_view, 4> libraries{"radio", "music", "npc", "police"};

int parse_integer(std::string_view text, int min, int max, const char* name) {
    int value;
    const auto [last, error] = std::from_chars(text.data(), text.data() + text.size(), value);
    if (error != std::errc{} || last != text.data() + text.size() || value < min || value > max) {
        throw std::runtime_error(std::string("Invalid ") + name + " (expected " +
                                 std::to_string(min) + ".." + std::to_string(max) + ")");
    }
    return value;
}

std::vector<double> load_durations(const fs::path& dir) {
    const auto path = dir / "subtitles.sqlite";
    sqlite3* raw = nullptr;
    int rc = sqlite3_open_v2(path.c_str(), &raw, SQLITE_OPEN_READONLY, nullptr);
    std::unique_ptr<sqlite3, decltype(&sqlite3_close)> db(raw, sqlite3_close);
    auto db_error = [&] { return std::runtime_error(path.string() + ": " + sqlite3_errmsg(raw)); };
    if (rc != SQLITE_OK) throw db_error();

    sqlite3_stmt* stmt = nullptr;
    rc = sqlite3_prepare_v2(raw, "SELECT n,duration FROM tracks ORDER BY n DESC", -1, &stmt, nullptr);
    std::unique_ptr<sqlite3_stmt, decltype(&sqlite3_finalize)> rows(stmt, sqlite3_finalize);
    if (rc != SQLITE_OK) throw db_error();
    std::vector<double> durations;
    while ((rc = sqlite3_step(stmt)) == SQLITE_ROW) {
        const auto n = sqlite3_column_int64(stmt, 0);
        if (n < 1 || n > std::numeric_limits<uint32_t>::max()) {
            throw std::runtime_error(path.string() + ": invalid track number");
        }
        // Descending primary-key scan allocates once and preserves holes in track numbering.
        if (durations.empty()) durations.resize(static_cast<size_t>(n) + 1);
        durations.at(n) = sqlite3_column_double(stmt, 1);
    }
    if (rc != SQLITE_DONE) throw db_error();
    if (durations.empty()) throw std::runtime_error(path.string() + ": empty track table");
    return durations;
}

void recognize(const fs::path& root, int rate, int channels, bool police_fft) {
    std::vector<std::shared_ptr<FpIndex>> indices;
    std::string error;
    for (const auto name : {"radio", "music", "npc"}) {
        auto path = root / name;
        auto index = std::make_shared<FpIndex>();
        if (!index->open(path / "fp_index.bin", error)) throw std::runtime_error(path.string() + ": " + error);
        index->set_track_durations(load_durations(path));
        indices.push_back(std::move(index));
    }
    RecognitionSession session(std::move(indices), rate, channels, {
        static_cast<int>(LibDomainRole::BACKGROUND), static_cast<int>(LibDomainRole::BACKGROUND),
        static_cast<int>(LibDomainRole::NPC)});
    session.configure(-70.0, 9, 1.55, 2.5);
    session.configure_advanced(static_cast<int>(SensitivityMode::EXTREME), static_cast<int>(MicPolicy::AUTO_ADAPTIVE));

    const auto conversations = root / "npc" / "conversations.bin";
    if (fs::exists(conversations) && !session.attach_npc_conversations(conversations, error)) {
        throw std::runtime_error(conversations.string() + ": " + error);
    }
    const auto police = root / "police";
    const bool has_police = fs::exists(police / "fp_index.bin") && fs::exists(police / "subtitles.sqlite");
    if (has_police) {
        if (!session.attach_police(police / "fp_index.bin", police, load_durations(police), 3, error)) {
            throw std::runtime_error(police.string() + ": " + error);
        }
        session.set_police_fft_enabled(police_fft);
        session.set_police_enabled(true);
    } else {
        session.set_police_enabled(false);
    }
    std::cout << std::setprecision(12)
              << "{\"ready\":true,\"libraries\":[\"radio\",\"music\",\"npc\""
              << (has_police ? ",\"police\"" : "") << "]}" << std::endl;

    static_assert(std::endian::native == std::endian::little);
    const auto frame_bytes = channels * sizeof(int16_t);
    std::vector<int16_t> pcm(((rate + 3) / 4) * channels);
    uint64_t frames = 0;
    for (uint64_t quarter = 1; ; ++quarter) {
        const auto next = quarter * rate / 4;
        const auto bytes = static_cast<std::streamsize>((next - frames) * frame_bytes);
        std::cin.read(reinterpret_cast<char*>(pcm.data()), bytes);
        const auto got = std::cin.gcount();
        if (std::cin.bad() || (got < bytes && !std::cin.eof())) throw std::runtime_error("PCM input read failed");
        if (got % frame_bytes != 0) throw std::runtime_error("Truncated PCM frame at end of input");
        if (got == 0) break;

        const auto count = got / frame_bytes;
        session.push_interleaved_pcm16(pcm.data(), count);
        frames += count;
        const double now = static_cast<double>(frames) / rate;
        auto snap = session.step(now);
        const bool locked = snap.state == static_cast<int>(TrackerState::LOCKED) &&
                            snap.track_n != 0 && snap.lib_index < libraries.size();
        std::cout << "{\"lib\":\"" << (locked ? libraries[snap.lib_index] : "")
                  << "\",\"track\":" << (locked ? snap.track_n : 0)
                  << ",\"pos\":" << (locked ? snap.pos_sec : 0)
                  << ",\"pos_time\":" << (locked ? snap.pos_time : 0)
                  << ",\"locked\":" << (locked ? "true" : "false")
                  << ",\"time\":" << now << ",\"state\":" << snap.state
                  << ",\"level_db\":" << snap.level_db
                  << ",\"match_ms\":" << snap.match_ms << "}" << std::endl;
        if (!std::cout) throw std::runtime_error("Cannot write recognition output");
        if (got < bytes) break;
    }
}
} // namespace

int main(int argc, char** argv) {
    if ((argc != 4 && argc != 5) || (argc == 5 && std::string_view(argv[4]) != "--police-fft")) {
        std::cerr << "Usage: recognize PACK_ROOT SAMPLE_RATE CHANNELS [--police-fft]\n";
        return 2;
    }
    try {
        std::cin.tie(nullptr);
        recognize(argv[1], parse_integer(argv[2], 8000, 192000, "sample rate"),
                  parse_integer(argv[3], 1, MicArrayDsp::kMaxChannels, "channel count"), argc == 5);
        return 0;
    } catch (const std::exception& e) {
        std::cerr << "recognize: " << e.what() << '\n';
        return 1;
    }
}
