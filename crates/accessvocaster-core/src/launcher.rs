//! The real reader launcher (Mac and other Unix systems).
//!
//! Security rules (security-review.md sections 2 and 4):
//! - the path is derived here from the running executable, one fixed place
//!   in the same bundle; nothing from settings, the environment or the
//!   caller can change it in a release build;
//! - absolute path only, so no PATH lookup; empty environment; no
//!   arguments; no shell; standard input is null;
//! - standard output and standard error are read in bounded pieces, and
//!   standard error is accepted only when it is one of the fixed fault codes.

use crate::reader_line::MAX_LINE_LEN;
use crate::supervisor::{LaunchError, ProcessEvent, ReaderLauncher, ReaderProcess};
use std::io::Read;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::mpsc::{Receiver, SyncSender, TryRecvError, sync_channel};
use std::time::{Duration, Instant};

/// Events held between the pipe threads and the supervisor.
const CHANNEL_SLOTS: usize = 256;

/// The helper's place under `Contents/`.
const HELPER: [&str; 2] = ["Helpers", "accessvocaster-reader"];

/// Stderr lines that are accepted: the fixed fault codes the reader writes.
const STDERR_CODES: [&str; 8] = [
    "not_found",
    "busy",
    "untested",
    "invalid_reply",
    "transfer_error",
    "timeout",
    "no_usb_support",
    "bad_arguments",
];

/// Launches the reader that sits in the same app bundle as the running
/// executable: `Contents/Helpers/accessvocaster-reader`.
#[derive(Clone, Copy, Debug, Default)]
pub struct BundleLauncher;

impl BundleLauncher {
    /// A launcher. The path is derived and checked at each launch.
    #[must_use]
    pub fn new() -> Self {
        Self
    }
}

impl ReaderLauncher for BundleLauncher {
    fn launch(&mut self) -> Result<Box<dyn ReaderProcess>, LaunchError> {
        let exe = std::env::current_exe().map_err(|_| LaunchError)?;
        let path = reader_path_for(&exe)?;
        spawn(&path, &[]).map(|(process, _pid)| process)
    }
}

/// The checked reader path for an app executable at
/// `<bundle>/Contents/MacOS/<name>`.
///
/// # Errors
/// [`LaunchError`] unless the helper exists at `Contents/Helpers`, is a
/// regular file and not a symbolic link, is executable, has an absolute
/// canonical path, and lies inside the same `Contents` folder. The executable
/// itself must sit in `Contents/MacOS`.
pub fn reader_path_for(exe: &Path) -> Result<PathBuf, LaunchError> {
    let exe = exe.canonicalize().map_err(|_| LaunchError)?;
    let macos = exe.parent().ok_or(LaunchError)?;
    let contents = macos.parent().ok_or(LaunchError)?.to_path_buf();
    // The executable must sit in a folder named MacOS under one named Contents.
    if macos.file_name() != Some("MacOS".as_ref())
        || contents.file_name() != Some("Contents".as_ref())
    {
        return Err(LaunchError);
    }
    let candidate = contents.join(HELPER[0]).join(HELPER[1]);
    let meta = std::fs::symlink_metadata(&candidate).map_err(|_| LaunchError)?;
    if !meta.file_type().is_file() || meta.permissions().mode() & 0o111 == 0 {
        return Err(LaunchError);
    }
    // A symbolic link in a folder of the path would show here as a
    // difference between the path and its canonical form.
    let canonical = candidate.canonicalize().map_err(|_| LaunchError)?;
    if canonical != candidate || !canonical.is_absolute() || !canonical.starts_with(&contents) {
        return Err(LaunchError);
    }
    Ok(canonical)
}

/// Start `path` with an empty environment and wire up the pipes.
fn spawn(path: &Path, args: &[String]) -> Result<(Box<dyn ReaderProcess>, u32), LaunchError> {
    if !path.is_absolute() {
        return Err(LaunchError);
    }
    let mut child = Command::new(path)
        .args(args)
        .env_clear()
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|_| LaunchError)?;
    let (tx, rx) = sync_channel(CHANNEL_SLOTS);
    // Both pipes must reach their end before the process counts as exited,
    // so a last line of standard error is not lost behind the exit event.
    let open_pipes = Arc::new(AtomicUsize::new(2));
    let finish = move |tx: &SyncSender<ProcessEvent>, open: &AtomicUsize| {
        if open.fetch_sub(1, Ordering::SeqCst) == 1 {
            let _ = tx.send(ProcessEvent::Exited);
        }
    };
    if let Some(out) = child.stdout.take() {
        let (tx, open) = (tx.clone(), open_pipes.clone());
        std::thread::spawn(move || {
            if read_lines(out, |line| tx.send(ProcessEvent::Line(line)).is_ok()) {
                finish(&tx, &open);
            }
        });
    } else {
        open_pipes.fetch_sub(1, Ordering::SeqCst);
    }
    if let Some(err) = child.stderr.take() {
        let open = open_pipes.clone();
        let tx = tx.clone();
        std::thread::spawn(move || {
            let ended = read_lines(err, |line| {
                // A fixed fault code is accepted quietly. Anything else is
                // dropped (never stored) and counted as one malformed line
                // by the supervisor's parser.
                is_fixed_fault(&line) || tx.send(ProcessEvent::Line(b"stderr".to_vec())).is_ok()
            });
            if ended {
                finish(&tx, &open);
            }
        });
    } else {
        open_pipes.fetch_sub(1, Ordering::SeqCst);
    }
    let pid = child.id();
    let process = ChildProcess {
        child,
        rx,
        exited: false,
    };
    Ok((Box::new(process), pid))
}

fn is_fixed_fault(line: &[u8]) -> bool {
    line.strip_prefix(b"fault: ")
        .is_some_and(|code| STDERR_CODES.iter().any(|c| c.as_bytes() == code))
}

/// Split a pipe into lines of at most [`MAX_LINE_LEN`] bytes plus one. A
/// longer line is cut at that length, so the parser refuses it, and the rest
/// is skipped up to the line end. `each` returns false to stop. Returns true
/// when the pipe ended (end of file or an error), false when `each` stopped.
fn read_lines(mut pipe: impl Read, mut each: impl FnMut(Vec<u8>) -> bool) -> bool {
    let mut chunk = [0_u8; 1024];
    let mut line: Vec<u8> = Vec::new();
    loop {
        let n = match pipe.read(&mut chunk) {
            Ok(0) | Err(_) => return true,
            Ok(n) => n,
        };
        for &b in &chunk[..n] {
            if b == b'\n' {
                if !each(std::mem::take(&mut line)) {
                    return false;
                }
            } else if line.len() <= MAX_LINE_LEN {
                line.push(b);
            }
        }
    }
}

/// A running reader.
struct ChildProcess {
    child: Child,
    rx: Receiver<ProcessEvent>,
    exited: bool,
}

impl ReaderProcess for ChildProcess {
    fn try_next(&mut self) -> Option<ProcessEvent> {
        if self.exited {
            return None;
        }
        match self.rx.try_recv() {
            Ok(ProcessEvent::Exited) | Err(TryRecvError::Disconnected) => {
                self.exited = true;
                Some(ProcessEvent::Exited)
            }
            Ok(event) => Some(event),
            Err(TryRecvError::Empty) => None,
        }
    }

    fn kill(&mut self) {
        // Ask the reader to stop first, so it can release the USB interface
        // between transfers. Only a reader that does not exit within the
        // grace period is killed. The reader also exits by itself when its
        // output pipe breaks.
        if !matches!(self.child.try_wait(), Ok(Some(_))) {
            terminate(&self.child);
            let deadline = Instant::now() + STOP_GRACE;
            while Instant::now() < deadline && matches!(self.child.try_wait(), Ok(None)) {
                std::thread::sleep(STOP_POLL);
            }
        }
        // No-op if it has already exited. Always waits, so no zombie is left.
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

/// How long a reader gets to exit after SIGTERM before it is killed.
const STOP_GRACE: Duration = Duration::from_millis(1500);
const STOP_POLL: Duration = Duration::from_millis(20);

/// Send SIGTERM without unsafe code, using the system `kill` program (fixed
/// absolute path, no shell, empty environment). The child has not been waited
/// for, so its process id cannot have been reused.
fn terminate(child: &Child) {
    let _ = Command::new("/bin/kill")
        .args(["-TERM", &child.id().to_string()])
        .env_clear()
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status();
}

impl Drop for ChildProcess {
    fn drop(&mut self) {
        self.kill();
    }
}

/// For tests only: starts a program the test names. Compiled only with the
/// `test-launcher` feature, which no release build turns on. A symbol and
/// string check on the release app proves that (scripts/check-app-release.sh).
#[cfg(feature = "test-launcher")]
pub mod test_launcher {
    use super::{LaunchError, ReaderLauncher, ReaderProcess, spawn};
    use std::path::PathBuf;
    use std::sync::{Arc, Mutex};

    /// Marker text the release check looks for. It must never be in a
    /// release build.
    pub const MARKER: &str = "accessvocaster-test-launcher-is-compiled-in";

    /// Starts `path` with `args`. The path must be absolute.
    #[derive(Clone, Debug)]
    pub struct TestLauncher {
        path: PathBuf,
        args: Vec<String>,
        /// Process ids of every program started, for tests.
        pub started: Arc<Mutex<Vec<u32>>>,
    }

    impl TestLauncher {
        /// A launcher for `path` and `args`.
        #[must_use]
        pub fn new(path: PathBuf, args: Vec<String>) -> Self {
            std::hint::black_box(MARKER);
            Self {
                path,
                args,
                started: Arc::default(),
            }
        }
    }

    impl ReaderLauncher for TestLauncher {
        fn launch(&mut self) -> Result<Box<dyn ReaderProcess>, LaunchError> {
            let (process, pid) = spawn(&self.path, &self.args)?;
            if let Ok(mut ids) = self.started.lock() {
                ids.push(pid);
            }
            Ok(process)
        }
    }
}
