"""Cache short, common spoken feedback so no speech process starts on a button press."""
import concurrent.futures, subprocess, sys
from pathlib import Path

destination = Path(sys.argv[1])
destination.mkdir(parents=True, exist_ok=True)
phrases = []
for ch in ("Host", "Guest"):
    phrases.extend(f"{ch} microphone {word}" for word in ("muted", "unmuted"))
    phrases.extend(f"{ch} Enhance {word}" for word in ("on", "off"))
    phrases.extend(f"{ch} gain {n} decibels" for n in range(71))
    phrases.append(f"{ch} gain selected")
    phrases.extend(f"{ch} 48 volt phantom power {word}" for word in ("on", "off"))
    phrases.extend(f"{ch} Auto Gain {word}" for word in (
        "started", "successful", "failed: preamp gain", "failed: level out of range",
        "warning: maximum gain", "warning: minimum gain", "cancelled", "finished, result unknown"))
phrases += ["Bluetooth power on", "Bluetooth power off", "Vocaster feedback test",
            "Vocaster feedback output selected", "Vocaster disconnected. Microphone status unknown."]
phrases.extend(f"Bluetooth volume {n} of 30" for n in range(31))
# Prioritize mute and other button announcements before the longer gain list.
phrases.sort(key=lambda p: (" gain " in p or " volume " in p, p))
def generate(phrase):
    # URL-safe filename exactly as Swift's base64 encoding.
    import base64
    name = base64.urlsafe_b64encode(phrase.encode()).decode() + ".aiff"
    path = destination / name
    if path.exists() and path.stat().st_size > 100: return
    temp = path.with_suffix(".tmp.aiff")
    try:
        subprocess.run(["/usr/bin/say", "-r", "220", "-o", str(temp), phrase],
                       check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=30)
        temp.replace(path)
    finally:
        temp.unlink(missing_ok=True)
with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
    for _ in pool.map(generate, phrases): pass
print(f"Cached {len(phrases)} short speech phrases.")
