"""Draw Tom's symbolic icons and write them to shell/models/Glyphs.js.

Every icon is one solid shape on a 16 x 16 grid: parts are joined and cut here, so
that the shell only fills outlines (odd-even, which keeps holes open). The Tom mark
is not drawn here; it stays as it is in the file.

Usage: python3 shell/tools/draw_glyphs.py      (needs PySide6)
"""
import json
import math
import re
from pathlib import Path

from PySide6.QtCore import Qt, QPointF, QRectF
from PySide6.QtGui import QPainterPath as P, QPainterPathStroker, QTransform, QPolygonF
K=64
def rr(x,y,w,h,r=0):
    x,y,w,h,r=[v*K for v in(x,y,w,h,r)]; p=P(); p.addRoundedRect(QRectF(x,y,w,h),r,r) if r else p.addRect(QRectF(x,y,w,h)); return p
def disc(x,y,r,ry=None):
    p=P(); p.addEllipse(QPointF(x*K,y*K),r*K,(ry or r)*K); return p
def poly(*pts,r=0):
    p=P(); p.addPolygon(QPolygonF([QPointF(a[0]*K,a[1]*K) for a in pts])); p.closeSubpath()
    return u(p,stroke(p,2*r)) if r else p
def stroke(p,w,cap=Qt.RoundCap,join=Qt.RoundJoin):
    s=QPainterPathStroker(); s.setWidth(w*K); s.setCapStyle(cap); s.setJoinStyle(join); s.setCurveThreshold(0.25); return s.createStroke(p).simplified()
def line(*pts,w=2,flat=False):
    p=P(QPointF(pts[0][0]*K,pts[0][1]*K)); [p.lineTo(a[0]*K,a[1]*K) for a in pts[1:]]; return stroke(p,w,Qt.FlatCap if flat else Qt.RoundCap)
def arc(x,y,r,a,b,w=2,flat=False):   # degrees, counter-clockwise from the right
    q=QRectF((x-r)*K,(y-r)*K,2*r*K,2*r*K); p=P(); p.arcMoveTo(q,a); p.arcTo(q,a,b-a); return stroke(p,w,Qt.FlatCap if flat else Qt.RoundCap)
def ring(x,y,r,w): return disc(x,y,r+w/2).subtracted(disc(x,y,r-w/2))
def u(*ps):
    r=ps[0]
    for p in ps[1:]: r=r.united(p)
    return r
def cut(a,*bs):
    for b in bs: a=a.subtracted(b)
    return a
def rot(p,deg,x=8*K,y=8*K):
    t=QTransform(); t.translate(x,y); t.rotate(deg); t.translate(-x,-y); return t.map(p)
def curve(d):
    p=P(); t=re.findall(r'[MLCZ]|-?\d+\.?\d*',d); i=0; c=None
    while i<len(t):
        if t[i] in 'MLCZ': c=t[i]; i+=1
        if c=='Z': p.closeSubpath(); continue
        n=6 if c=='C' else 2; v=[float(a)*K for a in t[i:i+n]]; i+=n
        {'M':p.moveTo,'L':p.lineTo,'C':p.cubicTo}[c](*v)
    return p
def rdp(a,e):
    if len(a)<3: return a
    (x0,y0),(x1,y1)=a[0],a[-1]; L=math.hypot(x1-x0,y1-y0); m=0;k=0
    for i in range(1,len(a)-1):
        x,y=a[i]; d=abs((x1-x0)*(y0-y)-(x0-x)*(y1-y0))/L if L>1e-9 else math.hypot(x-x0,y-y0)
        if d>m: m,k=d,i
    return rdp(a[:k+1],e)[:-1]+rdp(a[k:],e) if m>e else [a[0],a[-1]]
def svg(p):
    f=lambda v:(('%.2f'%v).rstrip('0').rstrip('.').replace('-0.','-.') or '0')
    out=''
    for q in p.toSubpathPolygons():
        a=[(v.x()/K,v.y()/K) for v in q]
        if a[0]==a[-1]: a=a[:-1]
        if len(a)<3: continue
        # Start at an extreme point, and split in halves so that a closed shape has two ends.
        s=min(range(len(a)),key=lambda i:a[i]); a=a[s:]+a[:s]; far=max(range(len(a)),key=lambda i:math.dist(a[0],a[i]))
        b=rdp(a[:far+1],.025)[:-1]+rdp(a[far:]+a[:1],.025)[:-1]
        area=abs(sum(b[i-1][0]*b[i][1]-b[i][0]*b[i-1][1] for i in range(len(b))))/2
        if area<.02: continue
        w=[f(x)+' '+f(y) for x,y in b]; out+='M'+'L'.join(v for i,v in enumerate(w) if v!=w[i-1])+'Z'
    return out
SL=(2.2,2.2),(13.8,13.8)
def slashed(p): return u(cut(p,line((3.9,1.9),(15.5,13.5),w=1.9)),line(*SL,w=1.7))
G={}
G['search']=u(ring(6.8,6.8,4.4,2.1),line((10.4,10.4),(13.6,13.6),w=2.4))
G['grid']=u(*[rr(x,y,5.4,5.4,1.4) for x in(2,8.6) for y in(2,8.6)])
G['sliders']=u(cut(u(rr(1.5,4,13,2,1),rr(1.5,10,13,2,1)),disc(10.3,5,3.3),disc(5.7,11,3.3)),disc(10.3,5,2.4),disc(5.7,11,2.4))
G['minimize']=line((3.2,8),(12.8,8),w=2.2)
G['maximize']=rr(3,3,10,10,1.8)
G['unmaximize']=u(cut(rr(5.6,2,8.4,8.4,1.6),rr(1,4.6,10.4,10.4,2.4)),rr(2,5.6,8.4,8.4,1.6))
G['layout']=u(cut(rr(1.5,2.5,13,11,2),rr(0,5.6,16,1.2)))
G['calculator']=cut(rr(2.8,1.4,10.4,13.2,2),rr(4.7,3.3,6.6,2.6,.6),*[disc(x,y,.85) for x in(5.5,8,10.5) for y in(8.4,11.6)])
dot=disc(8,12.2,1.7)
G['wifi']=u(dot,arc(8,12.4,4.9,45,135,2),arc(8,12.4,8.6,45,135,2))
G['wifi-weak']=u(dot,arc(8,12.4,4.9,45,135,2))
G['offline']=slashed(G['wifi'])
G['wired']=u(rr(5,1.5,6,5,1.2),rr(7.1,6,1.8,4),rr(2.6,8.2,10.8,1.8,.9),rr(2.6,9,1.8,2.5),rr(11.6,9,1.8,2.5),rr(1.3,10.8,4.4,3.7,1),rr(10.3,10.8,4.4,3.7,1))
spk=poly((1.9,6.3),(4.1,6.3),(7.5,3.3),(7.5,12.7),(4.1,9.7),(1.9,9.7),r=.8)
G['volume']=u(spk,arc(8.2,8,3,-42,42,1.7),arc(8.2,8,6,-45,45,1.7))
G['volume-low']=u(spk,arc(8.2,8,3,-42,42,1.7))
G['volume-off']=u(spk,line((10.7,6),(14.5,10),w=1.7),line((14.5,6),(10.7,10),w=1.7))
G['microphone']=u(rr(5.3,1,5.4,9,2.7),arc(8,7.4,4.6,180,360,1.6),rr(7.2,11.5,1.6,3),rr(5,13.4,6,1.6,.8))
G['microphone-off']=slashed(G['microphone'])
bell=u(curve('M8 1.2C5 1.2 3.5 3.4 3.5 6.2L3.5 8.8L2 11C1.7 11.5 2 12 2.5 12L13.5 12C14 12 14.3 11.5 14 11L12.5 8.8L12.5 6.2C12.5 3.4 11 1.2 8 1.2Z'),cut(disc(8,12.8,2.1),rr(0,0,16,12.9)))
G['bell']=bell; G['bell-off']=slashed(bell)
G['sun']=u(disc(8,8,3.2),*[rot(rr(7.1,.8,1.8,2.6,.9),a) for a in range(0,360,45)])
G['moon']=cut(disc(7.6,8.4,6.3),disc(10.7,5.3,5.2))
G['lock']=cut(u(rr(2.8,6.8,10.4,7.9,1.8),arc(8,5,2.9,0,180,1.9,True),rr(4.15,4.95,1.9,2.2),rr(9.95,4.95,1.9,2.2)),disc(8,10.1,1.15),rr(7.45,10.4,1.1,2.1,.5))
G['power']=u(arc(8,8.6,5.3,128,412,2),line((8,2),(8,7.4),w=2))
def flip(p):
    t=QTransform(); t.translate(16*K,0); t.scale(-1,1); return t.map(p)
G['reset']=u(arc(8,8.6,5,95,-190,2) ,poly((8,1.1),(8,6.1),(4.4,3.6),r=.4))
G['restart']=flip(G['reset'])
G['logout']=u(cut(rr(1.8,1.8,7.6,12.4,1.8),rr(5.2,5.6,6,4.8,1)),rr(6.4,7.1,5,1.8),poly((10.9,4.9),(14.3,8),(10.9,11.1),r=.4))
G['gauge']=cut(u(cut(disc(8,8.8,6.7),rr(0,12.6,16,6))),line((8,9.4),(11,5.4),w=1.5),disc(8,9.5,1.6),disc(4,8.9,.8),disc(5.4,5.6,.8))
G['battery']=u(rr(.8,4,12.8,8,2.2),rr(14.2,6.4,1.4,3.2,.7))
G['headphones']=u(arc(8,8.2,5.8,0,180,1.8),rr(1.3,8.2,3.9,6,1.5),rr(10.8,8.2,3.9,6,1.5))
G['phone']=cut(rr(3.9,.9,8.2,14.2,2),rr(6.4,12.2,3.2,1.2,.6))
G['gamepad']=cut(curve('M5 3.8C2.6 3.8 1.6 6 1.1 9C0.7 11.6 1.2 13 2.6 13C4 13 4.6 11 5.6 11L10.4 11C11.4 11 12 13 13.4 13C14.8 13 15.3 11.6 14.9 9C14.4 6 13.4 3.8 11 3.8Z'),u(rr(4.6,5.4,1.2,3.8,.4),rr(3.3,6.7,3.8,1.2,.4)),disc(10,8.3,.85),disc(11.8,6.4,.85))
G['play']=poly((4.6,3.2),(12.4,8),(4.6,12.8),r=.9)
G['pause']=u(rr(3.4,2.4,3.4,11.2,1.1),rr(9.2,2.4,3.4,11.2,1.1))
G['next']=u(poly((3.2,3.8),(9.4,8),(3.2,12.2),r=.8),rr(11.2,2.9,2.3,10.2,.9))
G['previous']=flip(G['next'])
G['camera']=cut(u(rr(1.2,3.8,13.6,9.8,2),poly((5.6,2.8),(10.4,2.8),(11.6,5),(4.4,5),r=.6)),ring(8,8.7,2.65,1.3))
G['crop']=u(rr(3.6,1,2,11.4,.8),rr(3.6,10.4,11.4,2,.8),rr(1,3.6,11.4,2,.8),rr(10.4,3.6,2,11.4,.8))
G['record']=cut(disc(8,8,6.8),ring(8,8,4.2,1.3))
G['stop']=rr(3.2,3.2,9.6,9.6,1.8)
z=lambda x,y,s:line((x,y),(x+s,y),(x,y+s*1.1),(x+s,y+s*1.1),w=1.7)
G['sleep']=u(z(2.4,6.9,5.4),z(10.2,2.2,3.4))
G['eye']=u(cut(curve('M0.7 8C2.8 4.6 5.2 3 8 3C10.8 3 13.2 4.6 15.3 8C13.2 11.4 10.8 13 8 13C5.2 13 2.8 11.4 0.7 8Z'),disc(8,8,3.1)),disc(8,8,1.8))
G['plus']=u(line((8,2.9),(8,13.1),w=2.2),line((2.9,8),(13.1,8),w=2.2))
G['calendar']=cut(u(rr(1.6,2.6,12.8,11.8,2),rr(4.1,1.1,1.8,3,.8),rr(10.1,1.1,1.8,3,.8)),rr(3.2,6,9.6,1),*[rr(x,y,1.8,1.6,.4) for x,y in((7.1,8.4),(10.2,8.4),(4,11),(7.1,11))])
G['update']=u(rr(6.9,1.4,2.2,6),poly((4.1,6.8),(11.9,6.8),(8,10.8),r=.5),rr(2.2,12.5,11.6,2.1,1))
G['trash']=u(rr(1.9,2.7,12.2,1.9,.9),cut(rr(5.3,1,5.4,3,1),rr(6.6,2.1,2.8,1)),cut(poly((3.7,6),(12.3,6),(11.6,14.3),(4.4,14.3),r=.6),rr(5.9,7.5,1.2,5.2,.6),rr(8.9,7.5,1.2,5.2,.6)))
G['trash-full']=curve('M4.7 14.4C4.2 14.4 3.8 14.1 3.7 13.6L2.9 6.1C2.8 5.5 3.2 5.1 3.8 5.1C3.9 4 4.5 3 5.4 2.7C5.8 2.6 6.2 2.7 6.5 3C6.6 3.6 6.6 4.4 6.5 5.1C6.8 3.4 7.5 1.2 9.1 1.2C10.7 1.2 11.4 3.4 11 5.1C11.4 3.8 12.2 2.4 13.1 2.5C13.9 2.6 14.3 3.9 13.8 5.1C14.3 5.1 14.6 5.5 14.5 6L13.3 13.6C13.2 14.1 12.8 14.4 12.3 14.4ZM5.9 8.1L5.94 7.88L6.05 7.7L6.24 7.56L6.45 7.5L6.67 7.52L6.86 7.62L7.02 7.8L7.09 8L7.1 12.18L7.04 12.36L6.93 12.52L6.78 12.63L6.6 12.69L6.38 12.69L6.16 12.59L5.99 12.42L5.91 12.2ZM8.9 8.1L8.94 7.88L9.05 7.7L9.24 7.56L9.45 7.5L9.67 7.52L9.86 7.62L10.02 7.8L10.09 8L10.1 12.18L10.04 12.36L9.93 12.52L9.78 12.63L9.6 12.69L9.38 12.69L9.16 12.59L8.99 12.42L8.91 12.2Z')
gear=u(disc(8,8,5.2),*[rot(poly((6.7,3.4),(7.05,1.3),(8.95,1.3),(9.3,3.4),r=.4),a) for a in range(0,360,45)])
G['settings']=cut(gear,disc(8,8,2.2))
G['palette']=cut(curve('M8 1.4C4.2 1.4 1.4 4.3 1.4 8C1.4 11.7 4.3 14.6 7.8 14.6C9.4 14.6 10 13.4 9.5 12.3C9 11.2 9.6 10.2 10.9 10.2L12.2 10.2C13.8 10.2 14.6 9.2 14.6 7.6C14.6 4 11.7 1.4 8 1.4Z'),disc(4.5,8.6,1.15),disc(5.8,5.2,1.15),disc(9.3,4.2,1.15),disc(12,6.6,1.15))
G['display']=u(rr(1.1,2.2,13.8,9.2,1.8),rr(6.8,11,2.4,2.4),rr(4.6,12.8,6.8,1.7,.8))
G['keyboard']=cut(rr(.8,3.2,14.4,9.6,2),*[rr(x,5.3,1.4,1.4,.4) for x in(2.7,5.45,8.2,10.95+.9)],*[rr(x,7.5,1.4,1.2,.4) for x in(3.6,6.3,9,11.7)],rr(4.6,9.6,6.8,1.3,.6))
G['shortcut']=cut(rr(1.5,1.5,13,13,2.8),rr(7.1,4.6,1.8,6.8,.6),rr(4.6,7.1,6.8,1.8,.6))
G['mouse']=cut(rr(3.6,1.2,8.8,13.6,4.4),rr(7.2,3.4,1.6,3.6,.8))
G['bluetooth']=line((4.4,4.9),(11.4,11),(8,13.9),(8,2.1),(11.4,5),(4.4,11.1),w=1.8)
G['user']=u(disc(8,4.7,3.4),curve('M1.9 13.4C1.9 10.8 4.6 9 8 9C11.4 9 14.1 10.8 14.1 13.4C14.1 14.3 13.6 14.7 12.8 14.7L3.2 14.7C2.4 14.7 1.9 14.3 1.9 13.4Z'))
D=disc(8,8,6.8)
G['clock']=cut(D,line((8,4),(8,8.2),(10.7,9.8),w=1.5))
mer=cut(disc(8,8,3.6,7.6),disc(8,8,2.5,6.9))
G['globe']=cut(D,mer,rr(0,5.1,16,1.1),rr(0,9.8,16,1.1))
G['info']=cut(D,disc(8,4.9,1.15),rr(7.1,7,1.8,4.9,.6))
G['help']=cut(D,u(arc(8,6.2,2,-50,180,1.6),line((9.1,7.85),(8,9.1),w=1.6)),disc(8,11.8,1.05))
G['close']=u(line((3.8,3.8),(12.2,12.2),w=2.2),line((12.2,3.8),(3.8,12.2),w=2.2))
G['store']=cut(u(poly((2.9,5.8),(13.1,5.8),(13.7,13.8),(2.3,13.8),r=.8),arc(8,4.6,2.5,0,180,1.6),rr(4.7,4.5,1.6,2),rr(9.7,4.5,1.6,2)),arc(8,7.7,2.5,180,360,1.3))
G['document']=cut(curve('M4.6 1.2L9 1.2L13.2 5.4L13.2 13C13.2 14.1 12.5 14.8 11.4 14.8L4.6 14.8C3.5 14.8 2.8 14.1 2.8 13L2.8 3C2.8 1.9 3.5 1.2 4.6 1.2Z'),curve('M8.6 1L9.8 1L9.8 4.8L13.4 4.8L13.4 6L8.6 6Z'),rr(5,8.2,6,1.2,.5),rr(5,10.9,4,1.2,.5))
G['code']=u(line((4.8,4.5),(1.6,8),(4.8,11.5),w=1.9),line((11.2,4.5),(14.4,8),(11.2,11.5),w=1.9),line((9.2,3),(6.8,13),w=1.8))
G['check']=line((3,8.6),(6.5,12),(13,4.4),w=2.4)
G['forward']=line((6,3.6),(10.4,8),(6,12.4),w=2.3)
G['back']=flip(G['forward'])
G['expand']=u(line((4.6,6.2),(8,3.1),(11.4,6.2),w=1.9),line((4.6,9.8),(8,12.9),(11.4,9.8),w=1.9))
G['terminal']=curve('M3.101 2.8C2.48 2.8 1.941 3.28 1.941 3.901C1.941 4.221 2.08 4.52 2.32 4.741L5.8 7.901L2.32 11.059C2.08 11.28 1.941 11.581 1.941 11.901C1.941 12.52 2.48 13 3.101 13C3.44 13 3.76 12.859 4 12.619L9.101 8.6C9.501 8.301 9.72 7.84 9.72 7.341C9.72 6.84 9.501 6.379 9.101 6.08L4 3.179C3.76 2.941 3.44 2.8 3.101 2.8ZM11.2 10.4L14.2 10.4C14.752 10.4 15.2 10.848 15.2 11.4C15.2 11.952 14.752 12.4 14.2 12.4L11.2 12.4C10.648 12.4 10.2 11.952 10.2 11.4C10.2 10.848 10.648 10.4 11.2 10.4Z')
G['folder']=curve('M0.912 3.95C0.912 2.92 1.739 2.094 2.769 2.094L6.616 2.094C7.206 2.094 7.764 2.38 8.119 2.854L8.81 3.781L13.231 3.781C14.26 3.781 15.088 4.607 15.088 5.637L15.088 11.544C15.088 12.572 14.26 13.4 13.231 13.4L2.769 13.4C1.739 13.4 0.912 12.572 0.912 11.544L0.912 3.95Z')

# Extra status and system glyphs added for the neutral desktop shell.
G['airplane']=u(poly((1.2,8.5),(4.5,7.5),(11.4,3.6),(12.9,3.9),(10.0,7.5),(14.6,8.1),(14.6,9.0),(10.0,9.0),(12.5,12.6),(11.3,12.9),(7.4,9.2),(4.4,9.5),r=.25))
G['folder-download']=cut(G['folder'],line((8,4.6),(8,9.8),w=1.8),poly((5.0,8.4),(11.0,8.4),(8,11.7),r=.35))
_batt_body=rr(1.1,3.9,12.2,8.2,2.2)
_batt_cap=rr(13.6,6.2,1.7,3.6,.8)
_batt_inner=rr(2.35,5.15,9.7,5.7,1.2)
_batt_outline=u(cut(_batt_body,_batt_inner),_batt_cap)
G['battery-0']=_batt_outline
def _batt_fill(w): return u(_batt_outline,rr(2.75,5.55,w,4.9,.5))
G['battery-25']=_batt_fill(2.3)
G['battery-50']=_batt_fill(4.6)
G['battery-75']=_batt_fill(7.0)
G['battery-100']=_batt_fill(9.0)
_bolt=poly((8.7,3.6),(5.3,8.2),(7.4,8.2),(6.8,12.4),(10.7,7.4),(8.5,7.4),r=.25)
G['battery-charging']=u(cut(_batt_body,_batt_inner),_batt_cap,_bolt)
G['input-source']=G['globe']

TARGET=Path(__file__).resolve().parents[1]/"models/Glyphs.js"
text=TARGET.read_text()
mark=re.search(r'  "tom": \{.*\},\n',text).group(0)
start,end=text.index(mark)+len(mark),text.index("}\n\nfunction glyph")
rows=",\n".join(f'  {json.dumps(name)}: {{ fill: "{svg(shape)}" }}' for name,shape in G.items())
TARGET.write_text(text[:start]+rows+"\n"+text[end:])
