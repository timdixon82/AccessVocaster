"""Bridge one USB reader to the platform-independent feedback model."""
import json, os, queue, signal, subprocess, sys, threading, time
from dataclasses import asdict
from feedback import Feedback

def send(data):
    print(json.dumps(data), flush=True)

def main():
    if len(sys.argv) != 2:
        raise SystemExit("Usage: backend.py path-to-vocaster-usb")
    # nosemgrep: python.lang.compatibility.python36.python36-compatibility-Popen2
    # This project requires Python 3.7+ (dataclasses), so encoding= is safe.
    process = subprocess.Popen([sys.argv[1], "--watch"], stdout=subprocess.PIPE,
                               text=True, encoding="utf-8", bufsize=1)
    received = queue.Queue()
    def read():
        try:
            for line in process.stdout:
                try: received.put(json.loads(line))
                except json.JSONDecodeError: pass
        finally: received.put(None)
    threading.Thread(target=read, daemon=True).start()
    state_model = Feedback()
    def shutdown(signum, frame):
        raise SystemExit(0)
    signal.signal(signal.SIGTERM, shutdown)
    signal.signal(signal.SIGINT, shutdown)
    try:
        while True:
            try: snap = received.get(timeout=0.03)
            except queue.Empty: snap = False
            now = time.monotonic()
            events = []
            if snap is None:
                send({"state": {"connected": False}})
                events = state_model.update({"connected": False}, now)
                for event in events: send({"event": asdict(event)})
                return
            if snap is not False:
                send({"state": snap})
                events = state_model.update(snap, now)
            events += state_model.tick(now)
            for event in events: send({"event": asdict(event)})
            if os.getppid() == 1: return
    finally:
        process.terminate()
        try: process.wait(timeout=3)
        except subprocess.TimeoutExpired: process.kill(); process.wait()

if __name__ == "__main__":
    main()
