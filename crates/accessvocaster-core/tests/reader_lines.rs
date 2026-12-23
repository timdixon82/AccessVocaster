//! The reader-line parser against the shared golden fixtures.

use accessvocaster_core::{FaultCode, LineError, MAX_LINE_LEN, ReaderMessage, parse_reader_line};
use std::fs;
use std::path::PathBuf;
use vocaster_protocol::{Field, Mic};

fn dir() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/reader-lines")
}

fn read(name: &str) -> Vec<u8> {
    fs::read(dir().join(name)).unwrap()
}

fn names(prefix: &str) -> Vec<String> {
    let mut v: Vec<String> = fs::read_dir(dir())
        .unwrap()
        .map(|e| e.unwrap().file_name().into_string().unwrap())
        .filter(|n| n.starts_with(prefix) && n.ends_with(".json"))
        .collect();
    v.sort();
    v
}

#[test]
fn every_valid_fixture_parses() {
    let valid = names("valid_");
    assert!(valid.len() >= 10);
    for n in valid {
        assert!(parse_reader_line(&read(&n)).is_ok(), "{n}");
    }
}

#[test]
fn every_invalid_fixture_is_refused() {
    let invalid = names("invalid_");
    assert!(invalid.len() >= 25);
    for n in invalid {
        assert!(parse_reader_line(&read(&n)).is_err(), "{n} was accepted");
    }
}

#[test]
fn specific_refusals_name_the_reason() {
    let err = |n: &str| parse_reader_line(&read(n)).unwrap_err();
    assert_eq!(err("invalid_too_long.json"), LineError::TooLong);
    assert_eq!(
        err("invalid_unknown_version.json"),
        LineError::UnknownVersion
    );
    assert_eq!(err("invalid_unknown_kind.json"), LineError::UnknownKind);
    assert_eq!(err("invalid_unknown_field.json"), LineError::UnknownField);
    assert_eq!(err("invalid_tested_field.json"), LineError::UnknownField);
    assert_eq!(err("invalid_missing_field.json"), LineError::MissingField);
    assert_eq!(err("invalid_not_utf8.json"), LineError::NotText);
    assert_eq!(err("invalid_gain_out_of_range.json"), LineError::BadValue);
    assert_eq!(err("invalid_empty_firmware.json"), LineError::BadFirmware);
}

#[test]
fn the_line_cap_is_four_kib() {
    assert_eq!(MAX_LINE_LEN, 4096);
    let at_cap = format!(
        "{{\"v\":1,\"t\":1,\"kind\":\"heartbeat\"{}}}",
        " ".repeat(MAX_LINE_LEN - 33)
    );
    // Padding is not allowed by the schema, so even at the cap it is a syntax refusal, not TooLong.
    assert_ne!(
        parse_reader_line(at_cap.as_bytes()).unwrap_err(),
        LineError::TooLong
    );
    let over = vec![b' '; MAX_LINE_LEN + 1];
    assert_eq!(parse_reader_line(&over).unwrap_err(), LineError::TooLong);
}

#[test]
fn a_tested_snapshot_decodes_every_field() {
    let ReaderMessage::Snapshot {
        firmware, snapshot, ..
    } = parse_reader_line(&read("valid_snapshot_tested.json")).unwrap()
    else {
        panic!("not a snapshot");
    };
    assert!(firmware.is_tested());
    assert_eq!(snapshot.mics[0].mute, Field::Known(true));
    assert_eq!(snapshot.mics[1].gain_db, Field::Known(27));
    assert_eq!(snapshot.selection, Field::Known(Mic::Host));
    assert_eq!(snapshot.bluetooth_volume, Field::Known(12));
}

#[test]
fn unknown_stays_unknown_and_faults_map() {
    let ReaderMessage::Snapshot { snapshot, .. } =
        parse_reader_line(&read("valid_snapshot_all_unknown.json")).unwrap()
    else {
        panic!("not a snapshot");
    };
    assert_eq!(snapshot.mics[0].mute, Field::Unknown);
    assert_eq!(snapshot.selection, Field::Unknown);
    assert_eq!(
        parse_reader_line(&read("valid_fault_busy.json")).unwrap(),
        ReaderMessage::Fault(FaultCode::Busy)
    );
    assert_eq!(
        parse_reader_line(&read("valid_heartbeat.json")).unwrap(),
        ReaderMessage::Heartbeat
    );
}

#[test]
fn untested_firmware_cannot_widen_what_is_reported() {
    // The reader claims a confirmed-nowhere field on untested firmware: dropped to unknown.
    let line = String::from_utf8(read("valid_snapshot_tested.json"))
        .unwrap()
        .replace("\"1769\"", "\"1770\"");
    let ReaderMessage::Snapshot { snapshot, .. } = parse_reader_line(line.as_bytes()).unwrap()
    else {
        panic!("not a snapshot");
    };
    assert_eq!(
        snapshot.mics[0].mute,
        Field::Known(true),
        "confirmed field kept"
    );
    assert_eq!(
        snapshot.mics[1].mute,
        Field::Unknown,
        "unconfirmed field dropped"
    );
    assert_eq!(snapshot.bluetooth_power, Field::Unknown);
}

#[test]
fn arbitrary_bytes_never_panic() {
    // A small deterministic sweep; the fuzz target covers the rest.
    const ALPHABET: &[u8] = b"{}[]\":,0123456789truefalsev\\ \n\xff";
    let mut x: u32 = 12345;
    for len in 0..300usize {
        let bytes: Vec<u8> = (0..len)
            .map(|_| {
                x = x.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
                ALPHABET[(x >> 24) as usize % ALPHABET.len()]
            })
            .collect();
        let _ = parse_reader_line(&bytes);
    }
}
