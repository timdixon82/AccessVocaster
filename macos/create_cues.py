"""Generate original feedback tones instead of shipping third-party audio."""
import wave, math, struct, sys
from pathlib import Path
d=Path(sys.argv[1])
for name, tones in {'mute':(660,440),'unmute':(440,660),'reminder':(440,)}.items():
    data=[]
    for hz in tones:
        n=1323
        data.extend(int(32767*.17*min(i/100,(n-i)/100,1)*math.sin(2*math.pi*hz*i/22050)) for i in range(n))
        data.extend([0]*220)
    with wave.open(str(d/(name+'.wav')),'wb') as f:
        f.setnchannels(1);f.setsampwidth(2);f.setframerate(22050)
        f.writeframes(struct.pack('<'+'h'*len(data),*data))
