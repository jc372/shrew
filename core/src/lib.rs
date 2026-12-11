//! Shrew's core: what every Shrew window needs, whatever draws it, and nothing that reads hardware (the collectors do,
//! per docs/COLLECTORS.md). Pure logic, unit-tested here. The Qt window reaches it through `ffi` and `src/app/core.h`.

pub mod budget;
pub mod collectors;
pub mod ffi;
pub mod graphics;
pub mod mood;
pub mod ping;
pub mod power;
pub mod readings;
pub mod route;
