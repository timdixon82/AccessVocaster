//! Property-style tests with a small fixed-seed generator and simulated
//! bytes only. No device data, no extra dependencies. These live inside the
//! crate because they use the crate-private `Request::read_data`.

use crate::{Command, HEADER_LEN, MAX_READ_LENGTH, Request, validate_reply};

struct Rng(u64);

impl Rng {
    fn next(&mut self) -> u64 {
        // xorshift64
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        self.0
    }
    fn bytes(&mut self, n: usize) -> Vec<u8> {
        (0..n).map(|_| self.next().to_le_bytes()[0]).collect()
    }
}

/// Build a well-formed reply for a request.
fn good_reply(req: &Request, payload: &[u8]) -> Vec<u8> {
    let mut v = Vec::new();
    v.extend_from_slice(&req.command().wire_value().to_le_bytes());
    v.extend_from_slice(&req.reply_payload_len().to_le_bytes());
    v.extend_from_slice(&req.sequence().to_le_bytes());
    v.extend_from_slice(&[0; 8]);
    v.extend_from_slice(payload);
    v
}

#[test]
fn arbitrary_bytes_never_panic() {
    let mut rng = Rng(0x9E37_79B9_7F4A_7C15);
    let req = Request::read_data(1, 0x9C, 27).unwrap();
    for _ in 0..20_000 {
        let n = (rng.next() % 200) as usize;
        let bytes = rng.bytes(n);
        let _ = validate_reply(&req, &bytes);
    }
}

#[test]
fn well_formed_replies_always_validate_and_round_trip_payload() {
    let mut rng = Rng(42);
    for _ in 0..2_000 {
        let seq = (rng.next() % 65_536) as u16;
        let offset = (rng.next() & 0xFFFF_FFFF) as u32;
        let len = (rng.next() % u64::from(MAX_READ_LENGTH)) as u16 + 1;
        let req = Request::read_data(seq, offset, len).unwrap();
        let payload = rng.bytes(usize::from(len));
        let reply = good_reply(&req, &payload);
        assert_eq!(validate_reply(&req, &reply), Ok(payload.as_slice()));
    }
}

#[test]
fn any_single_corrupted_header_byte_in_checked_fields_is_refused_or_still_valid_by_rule() {
    // Flip each byte of the command, size and error fields: always refused.
    // Sequence bytes are refused unless the "sent 1 may return 0" rule applies.
    let mut rng = Rng(7);
    for _ in 0..500 {
        let seq = (rng.next() % 65_535) as u16 + 2; // never 1, so no zero rule
        let req = Request::read_data(seq, 0x1BE, 8).unwrap();
        let payload = rng.bytes(8);
        let good = good_reply(&req, &payload);
        for i in 0..12 {
            let mut bad = good.clone();
            bad[i] ^= (rng.next() as u8) | 1; // guaranteed change
            assert!(validate_reply(&req, &bad).is_err(), "byte {i} accepted");
        }
    }
}

#[test]
fn any_length_other_than_declared_is_refused() {
    let mut rng = Rng(99);
    let req = Request::read_data(1, 0x9C, 27).unwrap();
    let good = good_reply(&req, &rng.bytes(27));
    for cut in 0..good.len() {
        assert!(validate_reply(&req, &good[..cut]).is_err());
    }
    for extra in 1..64 {
        let mut long = good.clone();
        long.extend(rng.bytes(extra));
        assert!(validate_reply(&req, &long).is_err());
    }
}

#[test]
fn encoded_requests_always_carry_an_allowed_command_and_right_size() {
    let mut rng = Rng(5);
    let allowed: Vec<u32> = Command::ALL.iter().map(|c| c.wire_value()).collect();
    for _ in 0..2_000 {
        let seq = (rng.next() % 65_536) as u16;
        let reqs = [
            Request::session_start_1(seq),
            Request::session_start_2(seq),
            Request::read_data(
                seq,
                rng.next() as u32,
                (rng.next() % u64::from(MAX_READ_LENGTH)) as u16 + 1,
            )
            .unwrap(),
        ];
        for r in reqs {
            let b = r.encode();
            let cmd = u32::from_le_bytes([b[0], b[1], b[2], b[3]]);
            let size = usize::from(u16::from_le_bytes([b[4], b[5]]));
            assert!(allowed.contains(&cmd));
            assert_eq!(b.len(), HEADER_LEN + size);
            assert_eq!(&b[8..16], &[0u8; 8]);
        }
    }
}

#[test]
fn out_of_range_read_lengths_are_always_refused() {
    let mut rng = Rng(11);
    for _ in 0..2_000 {
        let len = (rng.next() % 65_536) as u16;
        let r = Request::read_data(1, 0, len);
        assert_eq!(r.is_ok(), (1..=MAX_READ_LENGTH).contains(&len));
    }
}

#[test]
fn arbitrary_register_data_and_firmware_text_never_panic_and_untested_stays_confirmed_only() {
    use crate::{FirmwareId, RegisterId, RegisterReads, Snapshot};
    let mut rng = Rng(0xDEAD_BEEF);
    for _ in 0..20_000 {
        let take = |rng: &mut Rng, r: RegisterId| {
            let n = if rng.next().is_multiple_of(3) {
                (rng.next() % 40) as usize
            } else {
                usize::from(r.length())
            };
            rng.bytes(n)
        };
        let (i, p, b) = (
            take(&mut rng, RegisterId::Inputs),
            take(&mut rng, RegisterId::Panel),
            take(&mut rng, RegisterId::Bluetooth),
        );
        let reads = RegisterReads {
            inputs: Some(&i),
            panel: Some(&p),
            bluetooth: Some(&b),
        };
        let n = (rng.next() % 40) as usize;
        let Ok(fw) = FirmwareId::parse(&rng.bytes(n)) else {
            continue;
        };
        let s = Snapshot::parse(&fw, &reads);
        if !fw.is_tested() {
            // Fields without hardware confirmation are never reported.
            assert_eq!(s.mics[1].mute, crate::Field::Unknown);
            assert_eq!(s.bluetooth_power, crate::Field::Unknown);
            assert_eq!(s.mics[0].phantom, crate::Field::Unknown);
        }
    }
}
