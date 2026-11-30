"""Input mapping for landscape touch games; no screen mirroring."""
import math
import json
from pathlib import Path


def clamp(v):
    return max(.005, min(.995, v))


def joystick_point(keys, config):
    x, y, rx, ry = config
    dx = int('d' in keys) - int('a' in keys)
    dy = int('s' in keys) - int('w' in keys)
    if not (dx or dy):
        return None
    mag = math.hypot(dx, dy)
    return clamp(x + rx*dx/mag), clamp(y + ry*dy/mag)


def load_profiles(path=None):
    path = path or Path(__file__).with_name('profiles.json')
    data = json.loads(Path(path).read_text(encoding='utf-8'))
    if not isinstance(data, dict) or not data:
        raise ValueError('Expected at least one profile')
    for name,p in data.items():
        if len(p['joystick']) != 4 or len(p['camera']) != 2 or len(p['buttons']) > 6:
            raise ValueError(f'Invalid profile: {name}')
        for arr in [p['joystick'],p['camera'],*p['buttons'].values()]:
            if any(not isinstance(v,(int,float)) or not math.isfinite(v) or not 0<=v<=1 for v in arr):
                raise ValueError(f'Invalid coordinate: {name}')
        if any(len(arr)!=2 for arr in p['buttons'].values()):
            raise ValueError(f'Invalid button: {name}')
    return data


class GameInput:
    def __init__(self, send, profile):
        self.send=send; self.profile=profile; self.keys=set(); self.active={}
        self.buttons={k:(i+2,xy) for i,(k,xy) in enumerate(profile['buttons'].items())}

    def touch(self, slot, point):
        if point is None:
            if slot not in self.active:return
            x,y=self.active.pop(slot); self.send(f'T {slot} 0 {x:.5f} {y:.5f}')
        else:
            x,y=map(clamp,point)
            if self.active.get(slot)==(x,y):return
            if self.send(f'T {slot} 1 {x:.5f} {y:.5f}'):
                self.active[slot]=(x,y)

    def key(self,k,down):
        k=k.lower()
        if k in ('w','a','s','d'):
            if down:self.keys.add(k)
            else:self.keys.discard(k)
            point=joystick_point(self.keys,self.profile['joystick'])
            if point is not None and 0 not in self.active:
                self.touch(0,self.profile['joystick'][:2])
            self.touch(0,point)
        elif k in self.buttons:
            slot,xy=self.buttons[k]; self.touch(slot,xy if down else None)
        else:return False
        return True

    def camera(self,dx,dy,sensitivity):
        if not dx and not dy:return
        anchor=self.profile['camera']
        if 1 not in self.active:self.touch(1,anchor)
        if 1 not in self.active:return
        x,y=self.active[1]; nx=x+dx*sensitivity; ny=y+dy*sensitivity
        if not (.52<=nx<=.98 and .05<=ny<=.95):
            self.touch(1,None);self.touch(1,anchor)
            nx=anchor[0]+dx*sensitivity;ny=anchor[1]+dy*sensitivity
        self.touch(1,(max(.52,min(.98,nx)),clamp(ny)))

    def release_camera(self):self.touch(1,None)
    def clear(self):self.keys.clear();self.active.clear()
