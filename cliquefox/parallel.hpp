#pragma once

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <climits>
#include <cstdint>
#include <future>
#include <iostream>
#include <mutex>
#include <sstream>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

using Clock = std::chrono::steady_clock;

enum class Mode { Independent, Cooperative, Adaptive, Fresh, Auto };

// Both readers already have the distinct degree of every vertex.
// A single pass gives a scale-free measure of how uneven the degrees are.
struct GraphProfile {
    Clock::time_point start = Clock::now();
    long long edges = 0;
    double density = 0, degree_cv = 0;

    template<class Degree>
    GraphProfile(int n, Degree degree) {
        double squares = 0;
        for (int v = 0; v < n; ++v) {
            const int d = degree(v);
            edges += d;
            squares += static_cast<double>(d) * d;
        }
        edges /= 2;
        if (edges && n > 1) {
            const double mean = 2.0 * edges / n;
            density = mean / (n - 1);
            degree_cv = std::sqrt(std::max(0.0, squares / n - mean * mean)) / mean;
        }
    }

    void report(const char* plan) const {
        const double us = std::chrono::duration<double, std::micro>(Clock::now() - start).count();
        std::cerr << "plan=" << plan << " edges=" << edges << " density=" << density
                  << " degree_cv=" << degree_cv << " profile_us=" << us << '\n';
    }
};

struct Options {
    std::string path;
    double seconds = -1;
    std::uint64_t seed = 1;
    unsigned threads = 1;
    Mode mode;
    bool trace = false, diagnostics = false;
    Clock::time_point start;

    bool long_search() const { return mode == Mode::Auto && seconds >= 30; }
};

inline Options parse_options(int argc, char** argv, Mode default_mode) {
    if (argc < 2) throw std::invalid_argument("missing graph path");
    Options opts;
    opts.mode = default_mode;
    opts.path = argv[1];
    bool seeded = false, mode_set = false, threads_set = false;
    auto integer = [](const std::string& text) {
        if (text.empty() || text.find_first_not_of("0123456789") != std::string::npos)
            throw std::invalid_argument("expected an unsigned integer");
        return std::stoull(text);
    };
    for (int i = 2; i < argc; ++i) {
        std::string arg = argv[i];
        if (arg == "--diagnostics") {
            if (opts.diagnostics) throw std::invalid_argument("repeated --diagnostics");
            opts.diagnostics = true;
            continue;
        }
        if (arg == "--trace") {
            if (opts.trace) throw std::invalid_argument("repeated --trace");
            opts.trace = true;
            continue;
        }
        const bool flag = arg.rfind("--", 0) == 0;
        if (flag && ++i == argc) throw std::invalid_argument("missing value for " + arg);
        std::string value = argv[i];
        if ((arg == "--time" || !flag) && opts.seconds < 0) {
            std::size_t parsed;
            opts.seconds = std::stod(value, &parsed);
            if (parsed != value.size() || !std::isfinite(opts.seconds) || opts.seconds < 0 ||
                opts.seconds >= std::chrono::duration<double>(Clock::time_point::max() - Clock::now()).count())
                throw std::invalid_argument("invalid time limit");
        } else if ((arg == "--seed" || !flag) && !seeded) {
            opts.seed = integer(value);
            seeded = true;
        } else if (arg == "--threads" && !threads_set) {
            auto count = integer(value);
            auto limit = std::max(1u, std::thread::hardware_concurrency());
            if (count == 0 || count > limit)
                throw std::invalid_argument("threads must be in 1.." + std::to_string(limit));
            opts.threads = static_cast<unsigned>(count);
            threads_set = true;
        } else if (arg == "--mode" && !mode_set) {
            if (value == "independent") opts.mode = Mode::Independent;
            else if (value == "cooperative") opts.mode = Mode::Cooperative;
            else if (value == "adaptive") opts.mode = Mode::Adaptive;
            else if (value == "fresh") opts.mode = Mode::Fresh;
            else if (value == "auto") opts.mode = Mode::Auto;
            else throw std::invalid_argument("invalid mode: " + value);
            mode_set = true;
        } else {
            throw std::invalid_argument("unexpected or repeated argument: " + arg);
        }
    }
    if (opts.seconds < 0) throw std::invalid_argument("missing time limit");
    return opts;
}

struct Solution {
    int value;
    std::vector<int> witness;
};

// The atomic objective is only a fast filter. The lock protects the full
// solution, so a worker never sees a score paired with another witness.
class Incumbent {
    const bool minimize_;
    const Options& options_;
    std::mutex mutex_;
    std::atomic<int> value_;
    std::atomic<bool> solved_{false};
    std::vector<int> witness_;

public:
    unsigned imports = 0;

    Incumbent(bool minimize, const Options& options)
        : minimize_(minimize), options_(options), value_(minimize ? INT_MAX : -1) {}

    bool better(int a, int b) const { return minimize_ ? a < b : a > b; }

    void mark_solved() { solved_.store(true, std::memory_order_release); }
    bool is_solved() const { return solved_.load(std::memory_order_acquire); }
    bool reached(int bound) const { return value_.load(std::memory_order_relaxed) == bound; }

    void publish(int value, const std::vector<int>& witness) {
        if (!better(value, value_.load(std::memory_order_relaxed))) return;
        std::lock_guard<std::mutex> lock(mutex_);
        if (better(value, value_.load())) {
            witness_ = witness;
            value_.store(value);
            if (options_.trace) {
                std::ostringstream line;
                line.precision(12);
                line << "{\"elapsed_s\":" << std::chrono::duration<double>(Clock::now() - options_.start).count()
                     << ",\"value\":" << value << ",\"witness\":[";
                for (size_t i = 0; i < witness.size(); ++i) {
                    if (i) line << ',';
                    line << witness[i] + (minimize_ ? 0 : 1);
                }
                std::cerr << line.str() << "]}\n";
            }
        }
    }

    bool adopt(int local, std::vector<int>& witness) {
        if (!better(value_.load(std::memory_order_relaxed), local)) return false;
        std::lock_guard<std::mutex> lock(mutex_);
        witness = witness_;
        ++imports;
        return true;
    }

    Solution result() { return {value_.load(), std::move(witness_)}; }
};

struct WorkerLog {
    struct Event {
        double elapsed;
        const char* kind;
        int value;
    };
    struct Sample {
        int decile;
        double elapsed;
        const char* phase;
        std::vector<int> current;
    };
    Clock::time_point start, next;
    bool fresh = false;
    std::vector<Sample> samples;
    std::vector<Event> events;
    std::vector<int> final;

    void record(const char* kind, int value) {
        if (events.empty() || value > events.back().value)
            events.push_back({std::chrono::duration<double>(Clock::now() - start).count(), kind, value});
    }

    // A late start can skip a decile. Never fill missed samples with a later state.
    void sample(Clock::time_point now, Clock::time_point end, const char* phase,
                const std::vector<unsigned char>& selected) {
        if (now < next || now >= end) return;
        const double elapsed = std::chrono::duration<double>(now - start).count();
        const int decile = static_cast<int>(10 * elapsed / std::chrono::duration<double>(end - start).count());
        next = start + (end - start) / 10 * (decile + 1);
        if (!decile || (!samples.empty() && samples.back().decile == decile)) return;
        samples.push_back({decile, elapsed, phase, {}});
        for (size_t v = 0; v < selected.size(); ++v)
            if (selected[v]) samples.back().current.push_back(v + 1);
    }

    void report(unsigned worker) const {
        std::cerr << "{\"worker\":" << worker << ",\"fresh\":" << (fresh ? "true" : "false")
                  << ",\"events\":[";
        bool first = true;
        for (const auto& e : events) {
            if (!first) std::cerr << ',';
            std::cerr << "{\"elapsed_s\":" << e.elapsed << ",\"kind\":\"" << e.kind
                      << "\",\"value\":" << e.value << '}';
            first = false;
        }
        std::cerr << "],\"samples\":[";
        first = true;
        for (const auto& s : samples) {
            if (!first) std::cerr << ',';
            std::cerr << "{\"decile\":" << s.decile << ",\"elapsed_s\":" << s.elapsed
                      << ",\"phase\":\"" << s.phase << "\",\"current\":[";
            for (size_t i = 0; i < s.current.size(); ++i)
                std::cerr << (i ? "," : "") << s.current[i];
            std::cerr << "]}";
            first = false;
        }
        std::cerr << "],\"vertices\":[";
        for (size_t i = 0; i < final.size(); ++i)
            std::cerr << (i ? "," : "") << final[i] + 1;
        std::cerr << "]}\n";
    }
};

// Each worker owns its progress counter. Adaptive worker zero publishes
// improvements but always keeps its own trajectory.
class Exchange {
    Incumbent& best_;
    unsigned patience_;
    unsigned remaining_ = 0;
    WorkerLog* log_;

public:
    Exchange(Incumbent& best, unsigned patience, WorkerLog* log)
        : best_(best), patience_(patience), log_(log) {}

    WorkerLog* diagnostics() const { return log_; }

    void mark_solved() { best_.mark_solved(); }
    bool is_solved() const { return best_.is_solved(); }
    bool reached(int bound) const { return best_.reached(bound); }

    void publish(int value, const std::vector<int>& witness) {
        if (log_) log_->record("local", value);
        best_.publish(value, witness);
        remaining_ = patience_;
    }

    bool adopt(int local, std::vector<int>& witness) {
        if (patience_ == UINT_MAX) return false;
        if (remaining_) {
            --remaining_;
            return false;
        }
        if (!best_.adopt(local, witness)) return false;
        if (log_) log_->record("import", static_cast<int>(witness.size()));
        remaining_ = patience_;
        return true;
    }
};

template<class Search>
Solution portfolio(const Options& opts, bool minimize, Search search) {
    Incumbent best(minimize, opts);
    std::vector<WorkerLog> logs(opts.diagnostics ? opts.threads : 0);
    auto run = [&](unsigned index) {
        WorkerLog* log = opts.diagnostics ? &logs[index] : nullptr;
        if (log) log->start = opts.start;
        const bool adaptive = opts.mode == Mode::Adaptive;
        const bool share = opts.threads > 1 && (adaptive || opts.mode == Mode::Cooperative);
        const bool publish_only = !share || (adaptive && index == 0);
        Exchange exchange(best, publish_only ? UINT_MAX : adaptive ? 2 * index : 0, log);
        auto local = search(index, share || opts.trace || log || opts.threads > 1 ? &exchange : nullptr,
                            adaptive ? index : index);
        best.publish(local.value, local.witness);
        if (log) log->final = std::move(local.witness);
    };
    std::vector<std::future<void>> workers;
    for (unsigned i = 1; i < opts.threads; ++i)
        workers.push_back(std::async(std::launch::async, run, i));
    run(0);
    for (auto& worker : workers) worker.get();
    for (unsigned i = 0; i < logs.size(); ++i) logs[i].report(i);
    if (opts.threads > 1)
        std::cerr << "workers=" << opts.threads << " imports=" << best.imports << '\n';
    return best.result();
}

template<class Solve>
int solver_main(int argc, char** argv, const char* name, const char* command, Mode default_mode, Solve solve) {
    bool help = argc == 2 && std::string(argv[1]) == "--help";
    if (!help) {
        try {
            auto opts = parse_options(argc, argv, default_mode);
            opts.start = Clock::now();
            auto deadline = opts.start + std::chrono::duration_cast<Clock::duration>(
                std::chrono::duration<double>(opts.seconds));
            return solve(opts, deadline);
        } catch (const std::exception& e) {
            std::cerr << e.what() << '\n';
        }
    }
    (help ? std::cout : std::cerr) << name << "\nusage: " << command
        << " GRAPH.dimacs [--time] SECONDS [[--seed] SEED] [--threads N]"
           " [--mode independent|cooperative|adaptive|fresh|auto] [--trace] [--diagnostics]\n"
        << "defaults: --threads 1 --mode "
        << (default_mode == Mode::Auto ? "auto" : default_mode == Mode::Cooperative ? "cooperative" : "independent") << '\n';
    return help ? 0 : 2;
}
