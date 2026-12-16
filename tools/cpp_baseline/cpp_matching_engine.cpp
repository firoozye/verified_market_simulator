#include <iostream>
#include <fstream>
#include <vector>
#include <map>
#include <unordered_map>
#include <chrono>
#include <cstdint>
#include <cstring>
#include <algorithm>
#include <cstdio>
#include <ctime>

// Dense Binary Message Format Structures
#pragma pack(push, 1)
struct RawHeader {
    char magic[4];
    uint8_t version;
    uint64_t midnight_epoch;
};

struct RawOrder {
    uint64_t id;
    uint64_t size;
    int64_t price;
};

struct RawMessage {
    uint8_t event_type;
    int8_t side;
    uint64_t time_ns;
    uint64_t id;
    uint64_t size;
    int64_t price;
};
#pragma pack(pop)

struct Order {
    uint64_t id;
    uint64_t size;
    int64_t price;
    int8_t side; // 1 = Buy, -1 = Sell
};

struct PriceLevel {
    int64_t price;
    uint64_t total_volume;
    std::vector<Order> queue;
};

class CppMatchingEngine {
public:
    std::map<int64_t, PriceLevel, std::greater<int64_t>> bids; // Highest bid first
    std::map<int64_t, PriceLevel, std::less<int64_t>> asks;    // Lowest ask first
    std::unordered_map<uint64_t, std::pair<int8_t, int64_t>> order_location; // id -> (side, price)

    uint64_t processed_count = 0;
    uint64_t executed_volume = 0;

    void process_initial_order(int8_t side, uint64_t id, uint64_t size, int64_t price) {
        Order o{id, size, price, side};
        order_location[id] = {side, price};
        if (side == 1) { // Buy
            auto& level = bids[price];
            level.price = price;
            level.total_volume += size;
            level.queue.push_back(o);
        } else { // Sell
            auto& level = asks[price];
            level.price = price;
            level.total_volume += size;
            level.queue.push_back(o);
        }
    }

    void process_submit(int8_t side, uint64_t id, uint64_t size, int64_t price) {
        Order o{id, size, price, side};
        order_location[id] = {side, price};
        if (side == 1) {
            auto& level = bids[price];
            level.price = price;
            level.total_volume += size;
            level.queue.push_back(o);
        } else {
            auto& level = asks[price];
            level.price = price;
            level.total_volume += size;
            level.queue.push_back(o);
        }
        processed_count++;
    }

    void process_cancel_or_delete(uint64_t id, uint64_t rem_size) {
        auto it = order_location.find(id);
        if (it == order_location.end()) {
            processed_count++;
            return;
        }
        int8_t side = it->second.first;
        int64_t price = it->second.second;

        if (side == 1) {
            auto lvl_it = bids.find(price);
            if (lvl_it != bids.end()) {
                auto& q = lvl_it->second.queue;
                for (auto q_it = q.begin(); q_it != q.end(); ++q_it) {
                    if (q_it->id == id) {
                        uint64_t dec = (rem_size == 0 || rem_size >= q_it->size) ? q_it->size : rem_size;
                        q_it->size -= dec;
                        lvl_it->second.total_volume -= dec;
                        if (q_it->size == 0) {
                            q.erase(q_it);
                            order_location.erase(it);
                        }
                        break;
                    }
                }
                if (lvl_it->second.queue.empty()) {
                    bids.erase(lvl_it);
                }
            }
        } else {
            auto lvl_it = asks.find(price);
            if (lvl_it != asks.end()) {
                auto& q = lvl_it->second.queue;
                for (auto q_it = q.begin(); q_it != q.end(); ++q_it) {
                    if (q_it->id == id) {
                        uint64_t dec = (rem_size == 0 || rem_size >= q_it->size) ? q_it->size : rem_size;
                        q_it->size -= dec;
                        lvl_it->second.total_volume -= dec;
                        if (q_it->size == 0) {
                            q.erase(q_it);
                            order_location.erase(it);
                        }
                        break;
                    }
                }
                if (lvl_it->second.queue.empty()) {
                    asks.erase(lvl_it);
                }
            }
        }
        processed_count++;
    }

    void process_execute(uint64_t id, uint64_t exec_size) {
        executed_volume += exec_size;
        process_cancel_or_delete(id, exec_size);
    }
};

// Usage: cpp_matching_engine <tvms_file> [--dump-levels <levels.csv>]
// All messages are read into memory before the timer starts, so the timed loop is engine
// work only (as for VMS, whose timing excludes decoding). Both CPU and wall time are reported.
int main(int argc, char* argv[]) {
    if (argc < 2) {
        std::cerr << "Usage: " << argv[0] << " <tvms_file> [--dump-levels <levels.csv>]\n";
        return 1;
    }

    const char* path = argv[1];
    const char* dump_levels = nullptr;
    for (int i = 2; i + 1 < argc; ++i) {
        if (std::strcmp(argv[i], "--dump-levels") == 0) dump_levels = argv[i + 1];
    }
    std::ifstream file(path, std::ios::binary);
    if (!file.is_open()) {
        std::cerr << "Failed to open binary dataset: " << path << "\n";
        return 1;
    }

    RawHeader header;
    file.read(reinterpret_cast<char*>(&header), sizeof(header));
    if (std::memcmp(header.magic, "TVMS", 4) != 0) {
        std::cerr << "Invalid TVMS magic header!\n";
        return 1;
    }

    CppMatchingEngine engine;

    // Read Initial Asks
    uint32_t num_asks = 0;
    file.read(reinterpret_cast<char*>(&num_asks), sizeof(num_asks));
    for (uint32_t i = 0; i < num_asks; ++i) {
        RawOrder order;
        file.read(reinterpret_cast<char*>(&order), sizeof(order));
        engine.process_initial_order(-1, order.id, order.size, order.price);
    }

    // Read Initial Bids
    uint32_t num_bids = 0;
    file.read(reinterpret_cast<char*>(&num_bids), sizeof(num_bids));
    for (uint32_t i = 0; i < num_bids; ++i) {
        RawOrder order;
        file.read(reinterpret_cast<char*>(&order), sizeof(order));
        engine.process_initial_order(1, order.id, order.size, order.price);
    }

    // Load every message before timing
    std::vector<RawMessage> msgs;
    RawMessage m;
    while (file.read(reinterpret_cast<char*>(&m), sizeof(m))) msgs.push_back(m);
    file.close();

    std::cout << "Starting Reference C++20 Matching Engine Benchmark...\n";
    std::clock_t cpu_start = std::clock();
    auto start_time = std::chrono::steady_clock::now();

    for (const RawMessage& msg : msgs) {
        switch (msg.event_type) {
            case 1: // Submit
                engine.process_submit(msg.side, msg.id, msg.size, msg.price);
                break;
            case 2: // Cancel
            case 3: // Delete
                engine.process_cancel_or_delete(msg.id, msg.size);
                break;
            case 4: // ExecuteVisible
            case 5: // ExecuteHidden
                engine.process_execute(msg.id, msg.size);
                break;
            default:
                engine.processed_count++;
                break;
        }
    }

    auto end_time = std::chrono::steady_clock::now();
    std::clock_t cpu_end = std::clock();
    double wall = std::chrono::duration<double>(end_time - start_time).count();
    double cpu = double(cpu_end - cpu_start) / CLOCKS_PER_SEC;

    std::cout << "=== Reference C++20 Benchmark Finished ===\n";
    std::cout << "Processed Messages: " << engine.processed_count << "\n";
    std::cout << "Elapsed Time: " << wall << " seconds\n";
    std::cout << "Throughput: " << (engine.processed_count / wall) << " msg/sec\n";
    std::printf("RUN: variant=cpp    cpu= %.4fs wall= %.4fs throughput= %8.0f msg/s\n",
                cpu, wall, engine.processed_count / cpu);

    if (dump_levels) {
        // Same layout as VMS's <prefix>_levels.csv: side,price,volume,n_orders
        std::ofstream out(dump_levels);
        out << "side,price,volume,n_orders\n";
        for (const auto& [p, lvl] : engine.bids)
            out << "bid," << p << "," << lvl.total_volume << "," << lvl.queue.size() << "\n";
        for (const auto& [p, lvl] : engine.asks)
            out << "ask," << p << "," << lvl.total_volume << "," << lvl.queue.size() << "\n";
        std::cout << "DUMP_LEVELS: " << engine.bids.size() << " bid levels, " << engine.asks.size()
                  << " ask levels -> " << dump_levels << "\n";
    }

    return 0;
}
