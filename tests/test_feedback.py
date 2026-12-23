import sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1] / "src"))
import unittest
from feedback import Feedback, Options

def snapshot(mute=(1,0),gain=(58,27),enhance=(0,0),phantom=(0,0),auto=(0,0),result=(0,5)):
    return dict(connected=True,mute=mute,gain=gain,enhance=enhance,phantom=phantom,autoOn=auto,autoStatus=result)

class TestFeedback(unittest.TestCase):
    def test_physical_host_events(self):
        f=Feedback()
        self.assertIn("Host microphone muted",f.update(snapshot(),0)[0].text)
        self.assertEqual(f.update(snapshot(mute=(0,0)),1)[0].cue,"unmute")
        self.assertEqual(f.update(snapshot(),2)[0].cue,"mute")
        self.assertEqual(f.update(snapshot(),3),[])
    def test_reminder_disconnect_and_reconnect(self):
        f=Feedback()
        f.update(snapshot(),0)
        self.assertEqual(f.tick(14.9),[])
        self.assertEqual(f.tick(15)[0].cue,"reminder")
        self.assertIn("unknown",f.update({"connected":False},16)[0].text)
        self.assertEqual(f.tick(40),[])
        self.assertIn("Host microphone unmuted",f.update(snapshot(mute=(0,0)),41)[0].text)
        self.assertEqual(f.tick(60),[])
    def test_gain_announce_latest_only(self):
        f=Feedback()
        f.update(snapshot(),0)
        f.update(snapshot(gain=(59,27)),1)
        f.update(snapshot(gain=(63,27)),1.2)
        self.assertEqual(f.tick(1.35),[])
        self.assertEqual(f.tick(1.39)[0].text,"Host gain 63 decibels")
    def test_guest_and_processing(self):
        f=Feedback()
        f.update(snapshot(),0)
        events=f.update(snapshot(mute=(1,1),enhance=(1,0),phantom=(0,1),auto=(1,0)),1)
        self.assertEqual({e.text for e in events},{"Guest microphone muted","Host Enhance on","Guest 48 volt phantom power on","Host Auto Gain started"})
        self.assertIn("Host Auto Gain successful",[e.text for e in f.update(snapshot(mute=(1,1),enhance=(1,0),phantom=(0,1),result=(0,5)),2)])
    def test_panel_selection(self):
        f=Feedback()
        f.update(dict(snapshot(),frontPanel=0),0)
        self.assertEqual(f.update(dict(snapshot(),frontPanel=1),1)[0].text,"Guest gain selected")
        self.assertEqual(f.update(dict(snapshot(),frontPanel=3),2),[])
    def test_bluetooth_power_not_connection(self):
        f=Feedback()
        f.update(dict(snapshot(),bluetoothPower=0,bluetoothVolume=10),0)
        ev=f.update(dict(snapshot(),bluetoothPower=1,bluetoothVolume=12),1)
        self.assertEqual(ev[0].text,"Bluetooth power on")
        self.assertEqual(f.tick(1.2)[0].text,"Bluetooth volume 12 of 30")
    def test_optional_tones(self):
        f=Feedback(Options(mute_tones=False,reminder_seconds=0))
        f.update(snapshot(),0)
        self.assertIsNone(f.update(snapshot(mute=(0,0)),2)[0].cue)
        self.assertEqual(f.tick(45),[])
if __name__=="__main__":
    unittest.main()
