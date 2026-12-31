//! ltopd: the collector daemon of ltop, Lares' system monitor (docs/ltop.md, protocol docs/contracts/ltop.md).
//! Its collector logic is a Rust port of btop's Linux collector (btop 1.4.8, Apache-2.0, see NOTICE).
pub mod bpf;
pub mod collect;
pub mod cpu;
pub mod exclude;
pub mod gpu;
pub mod gpuprocs;
pub mod guard;
pub mod history;
pub mod mem;
pub mod net;
pub mod npu;
pub mod nvml;
pub mod pam;
pub mod power;
pub mod procs;
pub mod roots;
pub mod sensors;
pub mod server;
pub mod signal;
pub mod tasks;
pub mod util;
