use std::{env, path::PathBuf, process::Command};

fn main() {
    println!("cargo::rustc-check-cfg=cfg(embedded_ptx)");
    println!("cargo::rerun-if-env-changed=CLIQUEFOX_NVCC");
    println!("cargo::rerun-if-changed=src/groups/search.cu");
    if env::var_os("CARGO_FEATURE_CUDA").is_none() {
        return;
    }
    let Some(nvcc) = env::var_os("CLIQUEFOX_NVCC") else {
        return;
    };
    let out = PathBuf::from(env::var_os("OUT_DIR").unwrap()).join("search.ptx");
    let status = Command::new(nvcc)
        .args([
            "--ptx",
            "-std=c++17",
            "-arch=compute_80",
            "src/groups/search.cu",
            "-o",
        ])
        .arg(out)
        .status()
        .expect("cannot run CLIQUEFOX_NVCC");
    assert!(status.success(), "CUDA compilation failed");
    println!("cargo::rustc-cfg=embedded_ptx");
}
