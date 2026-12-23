"""Pure, platform-neutral state-to-feedback model.

The single USB reader produces observed state. Frontends call update on each
snapshot and tick periodically. No hardware write or audio playback lives here.
"""
from dataclasses import dataclass
from typing import Literal

@dataclass(frozen=True)
class Event:
    text: str
    cue: Literal["mute", "unmute", "reminder"] | None = None
    priority: int = 1

@dataclass(frozen=True)
class Options:
    speech: bool = True
    mute_tones: bool = True
    reminder_seconds: float = 15.0
    gain_settle_seconds: float = 0.18
    announce_gain: bool = True
    announce_enhance: bool = True
    announce_phantom: bool = True
    announce_autogain: bool = True
    reminder_channel: int = 0

CHANNELS = ("Host", "Guest")
AUTOGAIN_RESULTS = ("successful", "failed: preamp gain", "failed: level out of range",
                    "warning: maximum gain", "warning: minimum gain", "cancelled")

class Feedback:
    def __init__(self, options=Options()):
        self.options = options
        self.state = None
        self.remind_at = None
        self.pending_gain = {}
        self.pending_bluetooth = None
    def update(self, snapshot, now):
        """Return announcements only for confirmed state, never inferred changes."""
        if not snapshot.get("connected"):
            was_connected = self.state is not None
            self.state = None
            self.pending_gain.clear()
            self.pending_bluetooth = None
            self.remind_at = None
            return [Event("Vocaster disconnected. Microphone status unknown.", priority=3)] if was_connected else []
        prev, self.state = self.state, snapshot
        if prev is None:
            self._schedule_reminder(now)
            return [Event(self.status(), priority=3)]
        events = []
        for i, channel in enumerate(CHANNELS):
            if prev["mute"][i] != snapshot["mute"][i]:
                muted = bool(snapshot["mute"][i])
                events.append(Event(f"{channel} microphone {'muted' if muted else 'unmuted'}",
                    ("mute" if muted else "unmute") if self.options.mute_tones else None, 3))
                if i == self.options.reminder_channel:
                    self._schedule_reminder(now)
            if prev["gain"][i] != snapshot["gain"][i] and self.options.announce_gain:
                self.pending_gain[i] = (snapshot["gain"][i], now + self.options.gain_settle_seconds)
            for key, enabled, label in (("enhance", self.options.announce_enhance, "Enhance"),
                                        ("phantom", self.options.announce_phantom, "48 volt phantom power")):
                if enabled and prev[key][i] != snapshot[key][i]:
                    events.append(Event(f"{channel} {label} {'on' if snapshot[key][i] else 'off'}"))
            if self.options.announce_autogain:
                if prev["autoOn"][i] != snapshot["autoOn"][i]:
                    if snapshot["autoOn"][i]:
                        events.append(Event(f"{channel} Auto Gain started"))
                    else:
                        raw = snapshot["autoStatus"][i]
                        result = AUTOGAIN_RESULTS[raw] if 0 <= raw < len(AUTOGAIN_RESULTS) else "finished, result unknown"
                        events.append(Event(f"{channel} Auto Gain {result}"))
        panel=snapshot.get("frontPanel")
        if panel in (0,1) and panel!=prev.get("frontPanel"):
            events.append(Event(f"{CHANNELS[panel]} gain selected"))
        power=snapshot.get("bluetoothPower")
        if power in (0,1) and prev.get("bluetoothPower") in (0,1) and power!=prev["bluetoothPower"]:
            events.append(Event(f"Bluetooth power {'on' if power else 'off'}"))
        volume=snapshot.get("bluetoothVolume")
        if isinstance(volume,int) and 0<=volume<=30 and prev.get("bluetoothVolume") is not None and volume!=prev["bluetoothVolume"]:
            self.pending_bluetooth=(volume, now+self.options.gain_settle_seconds)
        return events
    def _schedule_reminder(self, now):
        self.remind_at = (now + self.options.reminder_seconds
            if self.state and self.state["mute"][self.options.reminder_channel]
            and self.options.reminder_seconds > 0 else None)
    def tick(self, now):
        if not self.state:
            return []
        events = []
        for i, (value, due) in list(self.pending_gain.items()):
            if now >= due:
                del self.pending_gain[i]
                events.append(Event(f"{CHANNELS[i]} gain {value} decibels"))
        if self.pending_bluetooth is not None and now>=self.pending_bluetooth[1]:
            events.append(Event(f"Bluetooth volume {self.pending_bluetooth[0]} of 30"))
            self.pending_bluetooth=None
        if self.remind_at is not None and now >= self.remind_at:
            events.append(Event(f"{CHANNELS[self.options.reminder_channel]} microphone still muted",
                                "reminder", 0))
            self._schedule_reminder(now)
        return events
    def status(self):
        if not self.state:
            return "Vocaster disconnected. Microphone status unknown."
        return ". ".join(f"{name} microphone {'muted' if self.state['mute'][i] else 'unmuted'}, "
                        f"gain {self.state['gain'][i]} decibels"
                        for i, name in enumerate(CHANNELS)) + "."
