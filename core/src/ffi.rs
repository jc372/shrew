//! The C interface the Qt window calls, declared in src/app/core.h. Strings come in as UTF-8 pointer and length;
//! strings going out are owned by Rust and given back with `shrew_free_string`. Handles are freed with their `_free`.

use crate::budget::FrameBudget;
use crate::mood::{cpu_counters, Mood};
use crate::readings::Tracker;
use serde_json::{json, Map, Value};
use std::ffi::{c_char, CString};
use std::path::Path;

unsafe fn text<'a>(data: *const u8, length: usize) -> &'a str {
    if data.is_null() || length == 0 {
        return "";
    }
    std::str::from_utf8(std::slice::from_raw_parts(data, length)).unwrap_or("")
}

fn give(text: String) -> *mut c_char {
    CString::new(text).map(CString::into_raw).unwrap_or(std::ptr::null_mut())
}

fn counters_json(stat: &str) -> Value {
    Value::Object(cpu_counters(stat).into_iter().map(|(name, total, idle)| (name, json!([total, idle]))).collect::<Map<_, _>>())
}

#[no_mangle]
pub unsafe extern "C" fn shrew_free_string(text: *mut c_char) {
    if !text.is_null() {
        drop(CString::from_raw(text));
    }
}

// Frame budget.

#[no_mangle]
pub extern "C" fn shrew_budget_new() -> *mut FrameBudget {
    Box::into_raw(Box::default())
}
#[no_mangle]
pub unsafe extern "C" fn shrew_budget_free(budget: *mut FrameBudget) {
    if !budget.is_null() {
        drop(Box::from_raw(budget));
    }
}
#[no_mangle]
pub unsafe extern "C" fn shrew_budget_update(budget: *mut FrameBudget, share: f64, now: f64, allowance: f64) -> i32 {
    (*budget).update(share, now, allowance)
}
#[no_mangle]
pub unsafe extern "C" fn shrew_budget_reset(budget: *mut FrameBudget) {
    (*budget).reset()
}
#[no_mangle]
pub unsafe extern "C" fn shrew_budget_level(budget: *const FrameBudget) -> i32 {
    (*budget).level()
}
#[no_mangle]
pub extern "C" fn shrew_budget_allowance(system_cpu: f64) -> f64 {
    FrameBudget::allowance(system_cpu)
}

// The shrew's mood.

#[no_mangle]
pub extern "C" fn shrew_mood_new() -> *mut Mood {
    Box::into_raw(Box::default())
}
#[no_mangle]
pub unsafe extern "C" fn shrew_mood_free(mood: *mut Mood) {
    if !mood.is_null() {
        drop(Box::from_raw(mood));
    }
}
#[no_mangle]
pub unsafe extern "C" fn shrew_mood_reset(mood: *mut Mood) {
    (*mood).reset()
}
#[no_mangle]
pub unsafe extern "C" fn shrew_mood_clear_loads(mood: *mut Mood) {
    (*mood).clear_loads()
}
/// Returns whether there is a feeling yet (from the second reading), and writes it.
#[no_mangle]
pub unsafe extern "C" fn shrew_mood_count(mood: *mut Mood, total: f64, idle: f64, now: *mut f64, sustained: *mut f64) -> bool {
    match (*mood).count(total, idle) {
        Some(feeling) => {
            *now = feeling.now;
            *sustained = feeling.sustained;
            true
        }
        None => false,
    }
}
#[no_mangle]
pub unsafe extern "C" fn shrew_mood_feel(mood: *mut Mood, load: f64, now: *mut f64, sustained: *mut f64) {
    let feeling = (*mood).feel(load);
    *now = feeling.now;
    *sustained = feeling.sustained;
}
/// The whole computer's [total, idle] CPU counters from /proc/stat's text; false when there are none.
#[no_mangle]
pub unsafe extern "C" fn shrew_cpu_total(stat: *const u8, length: usize, total: *mut f64, idle: *mut f64) -> bool {
    match cpu_counters(text(stat, length)).into_iter().find(|row| row.0 == "cpu") {
        Some((_, all, rest)) => {
            *total = all;
            *idle = rest;
            true
        }
        None => false,
    }
}

// Small facts.

/// A line of ping output: returns whether it was a reply or a lost packet; `ms` is negative for a lost one.
#[no_mangle]
pub unsafe extern "C" fn shrew_ping_reply(line: *const u8, length: usize, number: *mut i32, ms: *mut f64) -> bool {
    match crate::ping::ping_reply(text(line, length)) {
        Some(reply) => {
            *number = reply.number;
            *ms = reply.ms.unwrap_or(-1.0);
            true
        }
        None => false,
    }
}
/// The default IPv4 gateway from /proc/net/route's text, or null.
#[no_mangle]
pub unsafe extern "C" fn shrew_router_from_table(table: *const u8, length: usize) -> *mut c_char {
    crate::route::router_from_table(text(table, length)).map_or(std::ptr::null_mut(), give)
}
/// 1 discharging, 0 not, -1 unknown.
#[no_mangle]
pub unsafe extern "C" fn shrew_battery_discharging(supplies: *const u8, length: usize) -> i32 {
    match crate::power::battery_discharging(Path::new(text(supplies, length))) {
        Some(true) => 1,
        Some(false) => 0,
        None => -1,
    }
}
/// {"program": ..., "arguments": [...]} for a collector, or null when there is none.
#[no_mangle]
pub unsafe extern "C" fn shrew_collector_command(
    name: *const u8, name_length: usize, folder: *const u8, folder_length: usize, python: *const u8, python_length: usize,
) -> *mut c_char {
    crate::collectors::collector_command(text(name, name_length), text(folder, folder_length), text(python, python_length))
        .map_or(std::ptr::null_mut(), |command| give(json!({"program": command.program, "arguments": command.arguments}).to_string()))
}
/// The Vulkan device to draw on, or -1 for OpenGL.
#[no_mangle]
pub unsafe extern "C" fn shrew_pick_vulkan_device(types: *const u32, count: usize) -> i32 {
    let devices = if types.is_null() || count == 0 { &[][..] } else { std::slice::from_raw_parts(types, count) };
    crate::graphics::pick_vulkan_device(devices).map_or(-1, |index| index as i32)
}

// Readings.

#[no_mangle]
pub extern "C" fn shrew_tracker_new() -> *mut Tracker {
    Box::into_raw(Box::new(Tracker::new()))
}
#[no_mangle]
pub unsafe extern "C" fn shrew_tracker_free(tracker: *mut Tracker) {
    if !tracker.is_null() {
        drop(Box::from_raw(tracker));
    }
}
#[no_mangle]
pub unsafe extern "C" fn shrew_tracker_has_previous(tracker: *const Tracker) -> bool {
    (*tracker).has_previous()
}
/// After a pause: start again from a baseline, the CPU's from /proc/stat's text if given (empty without /proc).
#[no_mangle]
pub unsafe extern "C" fn shrew_tracker_reset(tracker: *mut Tracker, stat: *const u8, length: usize) {
    let stat = text(stat, length);
    (*tracker).reset_baseline();
    (*tracker).set_cpu_baseline((!stat.is_empty()).then(|| counters_json(stat)));
}
/// A sample's JSON in; what the window shows, as JSON (see Tracker::accept), out. Null if the sample isn't a JSON
/// object.
#[no_mangle]
pub unsafe extern "C" fn shrew_tracker_accept(tracker: *mut Tracker, sample: *const u8, length: usize) -> *mut c_char {
    match serde_json::from_str::<Value>(text(sample, length)) {
        Ok(value) if value.is_object() => give((*tracker).accept(value).to_string()),
        _ => std::ptr::null_mut(),
    }
}
