#!/usr/bin/env python3
# Measures panel/transition motion in a window recording (screencapture -v -l<id> out.mov): prints each run of
# changed frames with its duration, frame count and the longest gap between changed frames (from the video
# timestamps). Usage: python3 scripts/dev/motion-measure.py out.mov   (needs ffmpeg/ffprobe, numpy)
# SPDX-License-Identifier: GPL-3.0-or-later
import numpy as np, subprocess, sys
mov=sys.argv[1]
pts=[float(x.strip().rstrip(',')) for x in subprocess.run(['ffprobe','-v','error','-select_streams','v','-show_entries','frame=pts_time','-of','csv=p=0',mov],capture_output=True,text=True).stdout.split() if x.strip()]
raw=subprocess.run(['ffmpeg','-v','error','-i',mov,'-fps_mode','passthrough','-vf','scale=254:146,format=gray','-f','rawvideo','-'],capture_output=True).stdout
a=np.frombuffer(raw,dtype=np.uint8); w,h=254,146; n=a.size//(w*h); pts=pts[:n]
f=a.reshape(n,h,w).astype(np.int16)
d=[(np.abs(f[i]-f[i-1])>12).mean()*100 for i in range(1,n)]
segs=[];cur=None
for i,v in enumerate(d,1):
    if v>0.15:
        if cur is None: cur=[i,i]
        else: cur[1]=i
    elif cur and i-cur[1]>3: segs.append(cur);cur=None
if cur: segs.append(cur)
out=[]
for a_,b in segs:
    ch=[i for i in range(a_,b+1) if d[i-1]>0.15]; t=[pts[i] for i in ch]
    gap=max(np.diff(t)) if len(t)>1 else 0
    out.append(f"{(pts[b]-pts[a_-1])*1000:.0f}ms/{b-a_+1}f/gap{gap*1000:.0f}")
print(len(segs),"transitions:", ", ".join(out))
