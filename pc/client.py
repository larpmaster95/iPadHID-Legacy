"""iPadHID Legacy: focused Windows Tk control pad. Python 3, standard library only."""
import socket
import select
import tkinter as tk
from tkinter import ttk
import time
from gaming import GameInput, load_profiles

PORT = 49321
# Windows virtual key -> USB HID usage. Keyboard layout is set on the iPad.
KEYS = {**{65+i: 4+i for i in range(26)}, **{49+i: 30+i for i in range(9)},
        48:39, 13:40, 27:41, 8:42, 9:43, 32:44, 189:45, 187:46,
        219:47, 221:48, 220:49, 186:51, 222:52, 192:53, 188:54, 190:55,
        191:56, 20:57, **{112+i:58+i for i in range(12)}, 44:70, 145:71,
        19:72, 45:73, 36:74, 33:75, 46:76, 35:77, 34:78, 39:79,
        37:80, 40:81, 38:82, 144:83, 111:84, 106:85, 109:86, 107:87,
        **{97+i:89+i for i in range(9)},96:98,110:99,
        17:224,16:225,18:226,91:227,92:231,162:224,163:228,
        160:225,161:229,164:226,165:230}
MODIFIERS = {'Shift_L':225,'Shift_R':229,'Control_L':224,'Control_R':228,
             'Alt_L':226,'Alt_R':230,'Super_L':227,'Super_R':231,
             'Win_L':227,'Win_R':231}

def usage(event):
    return MODIFIERS.get(event.keysym, KEYS.get(event.keycode))

class Bridge:
    def __init__(self, root):
        self.root = root
        self.sock = None
        self.ready = False
        self.rx = b''
        self.keys = set()
        self.pressed = False
        self.gesture = 0
        self.busy = False
        self.pending = None
        self.last_ping = 0
        self.profiles = load_profiles()
        self.mode = tk.StringVar(value='Desktop')
        self.orientation = tk.StringVar(value='Portrait')
        self.profile = tk.StringVar(value=next(iter(self.profiles)))
        self.game = GameInput(self.send,self.profiles[self.profile.get()])
        self.capture = False
        self.camera_at = 0
        self.sensitivity = tk.DoubleVar(value=.0015)
        self.deadline = 0
        root.title('iPadHID Legacy V2.2 • iOS 12')
        root.resizable(False, False)
        frm = ttk.Frame(root, padding=12)
        frm.pack(fill='both', expand=True)
        ttk.Label(frm, text='iPadHID Legacy', font=('Segoe UI', 18, 'bold')).pack(anchor='w')
        self.status = tk.StringVar(value='Open the SSH tunnel, then connect.')
        ttk.Label(frm, textvariable=self.status, wraplength=400).pack(anchor='w', pady=(4,8))
        buttons = ttk.Frame(frm); buttons.pack(fill='x')
        ttk.Button(buttons,text='Connect',command=self.connect).pack(side='left')
        ttk.Button(buttons,text='Disconnect / F12',command=self.disconnect).pack(side='left',padx=6)
        ttk.Button(frm,text='Input diagnostics',command=lambda:self.send('STATUS')).pack(anchor='w',pady=3)
        opts=ttk.Frame(frm);opts.pack(fill='x',pady=5)
        for col,(var,values) in enumerate([(self.mode,['Desktop','Gaming']), (self.orientation,['Portrait','Home right','Home left']), (self.profile,list(self.profiles))]):
            widget=ttk.Combobox(opts,textvariable=var,values=values,state='readonly',width=18)
            widget.grid(row=0,column=col,padx=2);widget.bind('<<ComboboxSelected>>',self.configure_mode)
        ttk.Label(frm,text='Camera sensitivity').pack(anchor='w')
        ttk.Scale(frm,from_=.0004,to=.004,variable=self.sensitivity).pack(fill='x')
        self.pad = tk.Canvas(frm, width=360, height=480, bg='#172334', highlightthickness=1,highlightbackground='#64748b',takefocus=True)
        self.pad.pack(pady=10)
        self.pad.create_text(180,225,text='iPad control surface',fill='white',font=('Segoe UI',15,'bold'))
        self.pad.create_text(180,252,text='Click here to send keyboard input',fill='#cbd5e1')
        self.dot = self.pad.create_oval(174,234,186,246,outline='#93c5fd',width=2,state='hidden')
        ttk.Label(frm,text='Left: tap / drag • Right: long press • Wheel: swipe\nGaming: click pad to capture • F10: release mouse • F12: disconnect',justify='left').pack(anchor='w')
        self.pad.bind('<Motion>',self.motion)
        self.pad.bind('<ButtonPress-1>',self.down)
        self.pad.bind('<ButtonRelease-1>',self.up)
        self.pad.bind('<ButtonPress-3>',self.right)
        self.pad.bind('<ButtonRelease-3>',lambda e:self.game.key('mouse3',False) if self.mode.get()=='Gaming' else None)
        self.pad.bind('<MouseWheel>',self.wheel)
        self.pad.bind('<KeyPress>',lambda e:self.onkey(e,True))
        self.pad.bind('<KeyRelease>',lambda e:self.onkey(e,False))
        self.pad.bind('<FocusOut>',lambda e:self.reset())
        self.pad.bind('<Leave>',lambda e:self.reset() if self.pressed and not self.capture else None)
        root.bind('<F12>',lambda e:self.disconnect())
        root.bind('<F10>',lambda e:self.reset())
        root.protocol('WM_DELETE_WINDOW',self.close)
        root.after(16,self.tick)

    def connect(self):
        if self.sock: return
        try:
            self.sock = socket.create_connection(('127.0.0.1',PORT),timeout=1)
            self.sock.settimeout(.25)
            self.sock.setsockopt(socket.IPPROTO_TCP,socket.TCP_NODELAY,1)
            self.ready=False; self.rx=b''; self.deadline=time.monotonic()+35
            self.status.set('Connected to tunnel. Waiting for iPad approval…')
        except OSError as e:
            self.status.set(f'Connection failed: {e}. Is the SSH tunnel open?')

    def send(self, msg):
        if not self.ready or not self.sock: return False
        try:
            self.sock.sendall((msg+'\n').encode('ascii'))
            return True
        except OSError:
            self.disconnect('Connection lost.', notify=False)
            return False

    def disconnect(self, reason='Disconnected.', notify=True):
        s,self.sock=self.sock,None
        if s:
            if notify and self.ready:
                try: s.sendall(b'RESET\nQUIT\n')
                except OSError: pass
            try: s.close()
            except OSError: pass
        self.ready=False; self.keys.clear(); self.pressed=False; self.pending=None
        self.gesture+=1; self.busy=False
        self.game.clear(); self.uncapture()
        self.pad.itemconfigure(self.dot,state='hidden')
        self.status.set(reason)
        return 'break'

    def reset(self):
        self.gesture+=1; self.busy=False; self.pending=None; self.keys.clear(); self.pressed=False
        self.game.clear(); self.uncapture()
        self.send('RESET')

    def uncapture(self):
        self.capture=False
        self.pad.configure(cursor='')

    def configure_mode(self,event=None):
        self.reset()
        self.game=GameInput(self.send,self.profiles[self.profile.get()])
        if self.mode.get()=='Gaming' and self.orientation.get()=='Portrait':
            self.orientation.set('Home right')
        landscape=self.orientation.get()!='Portrait'
        self.pad.configure(width=520 if landscape else 360,height=390 if landscape else 480)
        self.pad.coords(1,260 if landscape else 180,180 if landscape else 225)
        self.pad.coords(2,260 if landscape else 180,210 if landscape else 252)
        self.send('ORIENT '+str(['Portrait','Home right','Home left'].index(self.orientation.get())))
        self.send('MODE '+str(int(self.mode.get()=='Gaming')))
        if self.ready:self.status.set('Active • '+self.mode.get()+' • '+self.orientation.get())

    def center_mouse(self):
        x=self.pad.winfo_width()//2;y=self.pad.winfo_height()//2
        self.pad.event_generate('<Motion>',warp=True,x=x,y=y)

    def coords(self,event):
        return (max(.005,min(.995,event.x/max(1,self.pad.winfo_width()-1))),
                max(.005,min(.995,event.y/max(1,self.pad.winfo_height()-1))))

    def position(self,x,y):
        self.pending=None
        if not self.send(f'M {x:.5f} {y:.5f}'): return
        cx=x*self.pad.winfo_width();cy=y*self.pad.winfo_height()
        self.pad.coords(self.dot,cx-6,cy-6,cx+6,cy+6)
        self.pad.itemconfigure(self.dot,state='normal')

    def motion(self,event):
        if self.mode.get()=='Gaming':
            if self.capture and self.ready and self.pad.focus_get()==self.pad:
                dx=event.x-self.pad.winfo_width()//2;dy=event.y-self.pad.winfo_height()//2
                if dx or dy:
                    self.game.camera(dx,dy,self.sensitivity.get());self.camera_at=time.monotonic()
                    self.center_mouse()
            return
        if self.ready and not self.busy and self.pad.focus_get()==self.pad:
            self.pending=self.coords(event)

    def down(self,event):
        self.pad.focus_set()
        if self.mode.get()=='Gaming':
            if self.ready:
                if not self.capture:
                    self.capture=True;self.pad.configure(cursor='none');self.center_mouse()
                else:self.game.key('mouse1',True)
            return 'break'
        if self.ready and not self.busy:
            self.position(*self.coords(event))
            if self.send('B 1'): self.pressed=True
        return 'break'

    def up(self,event):
        if self.mode.get()=='Gaming':
            self.game.key('mouse1',False);return 'break'
        if self.pressed:
            self.position(*self.coords(event));self.send('B 0');self.pressed=False
        return 'break'

    def onkey(self,event,down):
        if event.keysym=='F10':
            if down:self.reset()
            return 'break'
        if event.keysym=='F12':
            if down: self.disconnect()
            return 'break'
        if not self.ready:return 'break'
        if self.mode.get()=='Gaming' and self.game.key(event.keysym,down):return 'break'
        code=usage(event)
        if code is None:return 'break'
        if down and code not in self.keys:
            if self.send(f'K {code} 1'):self.keys.add(code)
        elif not down and code in self.keys:
            self.keys.discard(code);self.send(f'K {code} 0')
        return 'break'

    def start_gesture(self,points,delay,hold):
        if not self.ready or self.busy or self.pressed:return
        self.busy=True;self.gesture+=1;g=self.gesture
        self.position(*points[0])
        if not self.send('B 1'):return
        def step(i):
            if g!=self.gesture or not self.ready:return
            if i<len(points):
                self.position(*points[i]);self.root.after(delay,lambda:step(i+1))
            else:
                self.send('B 0');self.busy=False
        self.root.after(hold,lambda:step(1))

    def right(self,event):
        self.pad.focus_set()
        if self.mode.get()=='Gaming':
            self.game.key('mouse3',True);return 'break'
        self.start_gesture([self.coords(event)],0,650)
        return 'break'

    def wheel(self,event):
        if self.mode.get()=='Gaming':return 'break'
        if not event.delta:return 'break'
        self.pad.focus_set();x,y=self.coords(event)
        # Wheel down -> swipe upwards. Keep swipe inside the screen.
        dy=-.22 if event.delta<0 else .22
        start=max(.08,min(.92,y));end=max(.025,min(.975,start+dy))
        if abs(end-start)<.08:
            start=.65 if dy<0 else .35;end=start+dy
        pts=[(x,start+(end-start)*i/10) for i in range(11)]
        self.start_gesture(pts,16,16)
        return 'break'

    def tick(self):
        now=time.monotonic()
        if self.sock:
            try:
                if select.select([self.sock],[],[],0)[0]:
                    chunk=self.sock.recv(512)
                    if not chunk: self.disconnect('iPad ended the session.',notify=False)
                    else:
                        self.rx+=chunk
                        if len(self.rx)>1024: self.disconnect('Invalid response.',notify=False)
                        while self.sock and b'\n' in self.rx:
                            line,self.rx=self.rx.split(b'\n',1)
                            if line==b'READY':
                                self.ready=True;self.last_ping=now;self.pad.focus_set()
                                self.configure_mode()
                            elif line.startswith(b'STATUS '):
                                self.status.set(line.decode('ascii',errors='replace')+' (submitted, not confirmed by iOS)')
                            elif line==b'DENIED': self.disconnect('iPad denied the session.',notify=False)
                if self.sock and not self.ready and now>self.deadline:
                    self.disconnect('Approval timed out.',notify=False)
            except OSError: self.disconnect('Connection lost.',notify=False)
        if self.ready:
            if self.mode.get()=='Gaming' and now-self.camera_at>.14:self.game.release_camera()
            if self.pending:self.position(*self.pending)
            if now-self.last_ping>2:
                self.last_ping=now;self.send('PING')
        self.root.after(16,self.tick)

    def close(self):
        self.disconnect();self.root.destroy()

if __name__=='__main__':
    import sys
    if sys.platform!='win32':
        print('Note: keyboard mapping is designed for Windows virtual keycodes.')
    root=tk.Tk();Bridge(root);root.mainloop()
