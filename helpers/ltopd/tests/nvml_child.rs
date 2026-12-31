// NVML's process (nvml.rs `Child`), the real one: `ltopd --nvml-child` started from the built binary, asked for a
// card that is not there, then let go -- the process must be gone (reaped), and with it every fd it held on
// /dev/nvidia*. Runs only where libnvidia-ml exists AND no NVIDIA device is on the PCI bus (a MUX's Integrated
// mode, or a machine without one): nvmlInit opens every NVIDIA card, and a test must never wake one.
use ltopd::nvml::Child;
use std::fs;

fn nvidia_on_the_bus() -> bool {
    fs::read_dir("/sys/bus/pci/devices")
        .map(|d| d.flatten().any(|e| fs::read_to_string(e.path().join("vendor")).is_ok_and(|v| v.trim() == "0x10de")))
        .unwrap_or(true)
}

fn nvidia_fds(pid: u32) -> usize {
    fs::read_dir(format!("/proc/{pid}/fd"))
        .map(|d| {
            d.flatten()
                .filter(|e| fs::read_link(e.path()).is_ok_and(|t| t.to_string_lossy().starts_with("/dev/nvidia")))
                .count()
        })
        .unwrap_or(0)
}

#[test]
fn the_nvml_process_is_gone_after_a_let_go() {
    let lib =
        ["/usr/lib/libnvidia-ml.so.1", "/usr/lib64/libnvidia-ml.so.1", "/usr/lib/x86_64-linux-gnu/libnvidia-ml.so.1"];
    if !lib.iter().any(|p| fs::metadata(p).is_ok()) || nvidia_on_the_bus() || fs::metadata("/dev/nvidiactl").is_err() {
        eprintln!("SKIP: no libnvidia-ml, no /dev/nvidiactl, or an NVIDIA card on the bus (it would wake)");
        return;
    }
    let mut c = Child::spawn_with(std::path::Path::new(env!("CARGO_BIN_EXE_ltopd"))).expect("the NVML process starts");
    assert!(c.poll_ready(8000), "the NVML process says ready");
    let pid = c.pid();
    assert!(nvidia_fds(pid) > 0, "NVML's process holds no /dev/nvidia* fd: the check below would prove nothing");
    assert!(c.read("0000:99:00.0", true, true).is_none(), "a card that is not there reads as nothing");
    assert!(c.alive());
    drop(c);
    assert!(fs::metadata(format!("/proc/{pid}")).is_err(), "the NVML process outlived the let-go");
}
