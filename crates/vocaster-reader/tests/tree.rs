//! The reader's dependency tree: no network crate, and rusb in
//! system-library mode (no vendored or static libusb).

use std::path::PathBuf;
use std::process::Command;

fn cargo_tree(extra: &[&str]) -> String {
    let cargo = std::env::var("CARGO").unwrap_or_else(|_| "cargo".to_owned());
    let out = Command::new(cargo)
        .args([
            "tree",
            "--locked",
            "--offline",
            "-p",
            "vocaster-reader",
            "--prefix",
            "none",
        ])
        .args(extra)
        .current_dir(env!("CARGO_MANIFEST_DIR"))
        .output()
        .expect("cargo tree runs");
    assert!(
        out.status.success(),
        "{}",
        String::from_utf8_lossy(&out.stderr)
    );
    String::from_utf8(out.stdout).unwrap()
}

/// The names banned in `deny.toml`, so there is one list.
fn banned() -> Vec<String> {
    let path = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../deny.toml");
    let text = std::fs::read_to_string(path).unwrap();
    let names: Vec<String> = text
        .lines()
        .filter_map(|l| {
            let l = l.trim();
            l.strip_prefix("{ name = \"")?
                .split('"')
                .next()
                .map(str::to_owned)
        })
        .collect();
    assert!(names.len() >= 10, "deny.toml ban list not found");
    names
}

#[test]
fn the_reader_tree_has_no_network_crate() {
    let tree = cargo_tree(&["-e", "normal", "--features", "rusb,sim"]);
    let crates: Vec<&str> = tree
        .lines()
        .filter_map(|l| l.split_whitespace().next())
        .collect();
    for name in banned() {
        assert!(
            !crates.contains(&name.as_str()),
            "network crate {name} is in the reader tree"
        );
    }
    assert!(crates.contains(&"rusb"), "the real transport uses rusb");
}

#[test]
fn rusb_is_in_system_library_mode() {
    let features = cargo_tree(&["-e", "features", "--features", "rusb"]);
    assert!(!features.contains("vendored"), "a vendored feature is on");
    assert!(!features.contains("static"), "a static feature is on");
}

#[test]
fn the_core_tree_has_no_usb_or_audio_crate() {
    let cargo = std::env::var("CARGO").unwrap_or_else(|_| "cargo".to_owned());
    let out = Command::new(cargo)
        .args([
            "tree",
            "--locked",
            "--offline",
            "-p",
            "accessvocaster-core",
            "-e",
            "normal",
            "--prefix",
            "none",
        ])
        .current_dir(env!("CARGO_MANIFEST_DIR"))
        .output()
        .unwrap();
    let tree = String::from_utf8(out.stdout).unwrap();
    for bad in [
        "rusb",
        "libusb1-sys",
        "cpal",
        "coreaudio-rs",
        "coreaudio-sys",
        "rodio",
        "alsa",
    ] {
        assert!(!tree.contains(bad), "{bad} is in the core tree");
    }
}
