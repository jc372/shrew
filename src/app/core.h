// Shrew's core, in Rust (core/, shrew-core): the logic every Shrew window shares. Declarations of core/src/ffi.rs,
// and small owners for its handles. Strings go in as UTF-8 and length; strings coming back are freed here.
#pragma once
#include <QByteArray>
#include <QString>
#include <cstddef>
#include <cstdint>

extern "C" {
struct ShrewBudget;
struct ShrewMood;
struct ShrewTracker;

void shrew_free_string(char *text);

ShrewBudget *shrew_budget_new();
void shrew_budget_free(ShrewBudget *budget);
int32_t shrew_budget_update(ShrewBudget *budget, double share, double now, double allowance);
void shrew_budget_reset(ShrewBudget *budget);
int32_t shrew_budget_level(const ShrewBudget *budget);
double shrew_budget_allowance(double systemCpu);

ShrewMood *shrew_mood_new();
void shrew_mood_free(ShrewMood *mood);
void shrew_mood_reset(ShrewMood *mood);
void shrew_mood_clear_loads(ShrewMood *mood);
bool shrew_mood_count(ShrewMood *mood, double total, double idle, double *now, double *sustained);
void shrew_mood_feel(ShrewMood *mood, double load, double *now, double *sustained);
bool shrew_cpu_total(const uint8_t *stat, size_t length, double *total, double *idle);

bool shrew_ping_reply(const uint8_t *line, size_t length, int32_t *number, double *ms);
char *shrew_router_from_table(const uint8_t *table, size_t length);
int32_t shrew_battery_discharging(const uint8_t *supplies, size_t length);
char *shrew_collector_command(const uint8_t *name, size_t nameLength, const uint8_t *folder, size_t folderLength,
                              const uint8_t *python, size_t pythonLength);
int32_t shrew_pick_vulkan_device(const uint32_t *types, size_t count);

ShrewTracker *shrew_tracker_new();
void shrew_tracker_free(ShrewTracker *tracker);
bool shrew_tracker_has_previous(const ShrewTracker *tracker);
void shrew_tracker_reset(ShrewTracker *tracker, const uint8_t *stat, size_t length);
char *shrew_tracker_accept(ShrewTracker *tracker, const uint8_t *sample, size_t length);
}

namespace shrew::core {

inline const uint8_t *bytes(const QByteArray &text) { return reinterpret_cast<const uint8_t *>(text.constData()); }

// A string from the core, as UTF-8 bytes (empty for null), freed at once.
inline QByteArray take(char *text)
{
    if (!text)
        return {};
    QByteArray copy(text);
    shrew_free_string(text);
    return copy;
}

// Owns one core handle, freed with `Free`.
template<typename Handle, Handle *(*New)(), void (*Free)(Handle *)>
class Owned
{
public:
    Owned() : m_handle(New()) {}
    ~Owned() { Free(m_handle); }
    Owned(const Owned &) = delete;
    Owned &operator=(const Owned &) = delete;
    Handle *get() const { return m_handle; }

private:
    Handle *m_handle;
};

}  // namespace shrew::core
