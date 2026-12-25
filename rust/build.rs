// Embeds assets/logo.ico as the exe icon on Windows targets.
// Uses windres from mingw-w64 / llvm-mingw when available; without it the
// build still succeeds, just without an icon.
use std::env;
use std::path::PathBuf;
use std::process::Command;

fn main() {
    let target = env::var("TARGET").unwrap_or_default();
    if !target.contains("windows") {
        return;
    }
    let manifest = PathBuf::from(env::var("CARGO_MANIFEST_DIR").unwrap());
    let ico = manifest.join("../assets/logo.ico");
    println!("cargo:rerun-if-changed={}", ico.display());
    if !ico.exists() {
        println!("cargo:warning=assets/logo.ico not found, building without icon");
        return;
    }
    let out = PathBuf::from(env::var("OUT_DIR").unwrap());
    let rc = out.join("icon.rc");
    let ico_path = ico.canonicalize().unwrap_or(ico);
    std::fs::write(
        &rc,
        format!("1 ICON \"{}\"\n", ico_path.display().to_string().replace('\\', "/")),
    )
    .expect("write icon.rc");
    let obj = out.join("icon.o");
    let windres = env::var("WINDRES").unwrap_or_else(|_| {
        if target.starts_with("x86_64") {
            "x86_64-w64-mingw32-windres".to_string()
        } else {
            "windres".to_string()
        }
    });
    match Command::new(&windres)
        .arg(&rc)
        .arg("-O")
        .arg("coff")
        .arg("-o")
        .arg(&obj)
        .status()
    {
        Ok(s) if s.success() => {
            println!("cargo:rustc-link-arg={}", obj.display());
        }
        _ => {
            println!("cargo:warning={windres} failed or not found, building without icon");
        }
    }
}
