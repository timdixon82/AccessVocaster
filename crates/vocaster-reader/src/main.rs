//! accessvocaster-reader: reads state from the Vocaster and never changes a
//! setting. It writes JSON lines to standard output and fixed fault codes to
//! standard error. It has no network code and opens no file except the USB
//! device (and, in test builds only, a scenario file named on the command
//! line).

#![forbid(unsafe_code)]

use std::io::Write;
use std::process::ExitCode;
#[cfg(any(feature = "rusb", feature = "sim"))]
use vocaster_reader::Line;
#[cfg(feature = "rusb")]
use vocaster_reader::{Reader, SystemClock};

const HELP: &str = "accessvocaster-reader reads state and never changes a setting.\n\
It reads the Focusrite Vocaster Two over USB and writes one JSON object per line\n\
to standard output (protocol version 1). Faults are also written to standard\n\
error as fixed codes. It is started and stopped by the AccessVocaster app and\n\
is not meant to be run by hand, except by the hardware test script.\n\
\n\
Options:\n  --help      show this text\n  --version   show the version\n";

#[cfg(any(feature = "rusb", feature = "sim"))]
fn print_line(line: &Line) -> bool {
    let mut stdout = std::io::stdout().lock();
    if writeln!(stdout, "{}", line.encode())
        .and_then(|()| stdout.flush())
        .is_err()
    {
        // The parent closed the pipe. Nothing more to do.
        return false;
    }
    if let Line::Fault { code, .. } = line {
        // Fixed codes only, so no identifier can reach the error stream.
        eprintln!("fault: {}", code.code());
    }
    true
}

#[cfg(feature = "sim")]
fn run_scenario(path: &str) -> ExitCode {
    use vocaster_reader::{Reader, SimClock};
    use vocaster_transport::SimTransport;
    let Ok(text) = std::fs::read_to_string(path) else {
        eprintln!("fault: scenario_unreadable");
        return ExitCode::from(2);
    };
    let Ok(transport) = SimTransport::from_scenario(&text) else {
        eprintln!("fault: scenario_invalid");
        return ExitCode::from(2);
    };
    let handle = transport.handle();
    let end = handle.end_ms().unwrap_or(10_000);
    let mut reader = Reader::new(transport, SimClock(handle));
    while vocaster_reader::Clock::now_ms(reader.clock()) < end {
        let mut ok = true;
        reader.step(&mut |line| ok &= print_line(&line));
        if !ok {
            return ExitCode::from(1);
        }
    }
    ExitCode::SUCCESS
}

#[cfg(feature = "rusb")]
fn run_real() -> ExitCode {
    use std::sync::Arc;
    use std::sync::atomic::AtomicBool;
    use vocaster_transport::RusbTransport;
    let mut reader = Reader::new(RusbTransport::new(), SystemClock::new());
    // SIGINT and SIGTERM only set a flag. The reader then finishes the
    // exchange in hand (at most 1 s), releases interface 3, closes the
    // handle and exits 0, instead of dying in the middle of a transfer.
    let stop = Arc::new(AtomicBool::new(false));
    for signal in [signal_hook::consts::SIGINT, signal_hook::consts::SIGTERM] {
        // A second signal exits at once, even if libusb is blocked. The
        // conditional handler must come first: it runs only once the flag is set.
        if signal_hook::flag::register_conditional_shutdown(signal, 1, Arc::clone(&stop)).is_err()
            || signal_hook::flag::register(signal, Arc::clone(&stop)).is_err()
        {
            eprintln!("fault: signal_setup");
            return ExitCode::from(2);
        }
    }
    reader.set_stop_flag(stop);
    while !reader.stopped() {
        let mut ok = true;
        reader.step(&mut |line| ok &= print_line(&line));
        if !ok {
            reader.shutdown();
            return ExitCode::from(1);
        }
    }
    reader.shutdown();
    ExitCode::SUCCESS
}

#[cfg(not(feature = "rusb"))]
fn run_real() -> ExitCode {
    eprintln!("fault: no_usb_support");
    ExitCode::from(2)
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match args.first().map(String::as_str) {
        Some("--help" | "-h") => {
            print!("{HELP}");
            ExitCode::SUCCESS
        }
        Some("--version" | "-V") => {
            println!("accessvocaster-reader {}", env!("CARGO_PKG_VERSION"));
            ExitCode::SUCCESS
        }
        #[cfg(feature = "sim")]
        Some("--scenario") => match args.get(1) {
            Some(path) => run_scenario(path),
            None => ExitCode::from(2),
        },
        None => run_real(),
        Some(_) => {
            eprintln!("fault: bad_arguments");
            ExitCode::from(2)
        }
    }
}
