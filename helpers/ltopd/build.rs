// Builds the eBPF program (bpf/ltop.bpf.c) with clang when clang and libbpf's headers are there; without
// them ltopd is built with no per-process network (the column reads "—", its hello says so) and reads its processes from /proc.
use std::path::PathBuf;
use std::process::Command;

fn main() {
    println!("cargo::rustc-check-cfg=cfg(has_bpf)");
    println!("cargo::rerun-if-changed=bpf/ltop.bpf.c");
    println!("cargo::rerun-if-env-changed=LTOPD_NO_BPF");
    let out = PathBuf::from(std::env::var("OUT_DIR").unwrap()).join("ltop.bpf.o");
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
            .args([
                "-O2",
                "-g",
                "-target",
                "bpf",
                &format!("-D__TARGET_ARCH_{arch}"),
                "-I",
                &multiarch,
                "-c",
                "bpf/ltop.bpf.c",
                "-o",
            ])
            .arg(&out)
            .status()
            .map(|s| s.success())
            .unwrap_or(false);
    if ok {
        println!("cargo::rustc-cfg=has_bpf");
        println!("cargo::rustc-link-lib=bpf");
    } else {
        // cargo runs this again at the next build while a file named here is missing, and this one always is: clang or the headers
        // installed later are found. (Their own paths would not do: a package keeps its files' old dates, and those read as unchanged.)
        println!("cargo::rerun-if-changed=no-ebpf-program-yet");
        println!("cargo::warning=ltopd: the eBPF program was not built (no clang or libbpf headers): no per-process network, and an open ltop costs more");
        std::fs::write(&out, b"").unwrap();
    }
}
