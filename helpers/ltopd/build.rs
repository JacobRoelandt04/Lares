// Builds the eBPF program (bpf/ltop_net.bpf.c) with clang when clang and libbpf's headers are there; without
// them ltopd is built with no per-process network (the column reads "—") and says so in its hello.
use std::path::PathBuf;
use std::process::Command;

fn main() {
    println!("cargo::rustc-check-cfg=cfg(has_bpf)");
    println!("cargo::rerun-if-changed=bpf/ltop_net.bpf.c");
    println!("cargo::rerun-if-env-changed=LTOPD_NO_BPF");
    let out = PathBuf::from(std::env::var("OUT_DIR").unwrap()).join("ltop_net.bpf.o");
    let arch = match std::env::var("CARGO_CFG_TARGET_ARCH").unwrap_or_default().as_str() {
        "x86_64" => "x86",
        "aarch64" => "arm64",
        "riscv64" => "riscv",
        "powerpc64" => "powerpc",
        "s390x" => "s390",
        "loongarch64" => "loongarch",
        _ => "",
    };
    let triple = std::env::var("TARGET").unwrap_or_default();
    let multiarch = format!("/usr/include/{}", triple.replace("-unknown-", "-"));
    let ok = std::env::var_os("LTOPD_NO_BPF").is_none()
        && !arch.is_empty()
        && std::path::Path::new("/usr/include/bpf/bpf_helpers.h").exists()
        && Command::new("clang")
            .args(["-O2", "-g", "-target", "bpf", &format!("-D__TARGET_ARCH_{arch}"), "-I", &multiarch, "-c", "bpf/ltop_net.bpf.c", "-o"])
            .arg(&out)
            .status()
            .map(|s| s.success())
            .unwrap_or(false);
    if ok {
        println!("cargo::rustc-cfg=has_bpf");
        println!("cargo::rustc-link-lib=bpf");
    } else {
        println!("cargo::warning=ltopd: the eBPF program was not built (no clang or libbpf headers): no per-process network");
        std::fs::write(&out, b"").unwrap();
    }
}
