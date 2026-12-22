"""Fixed frame and one guided cap. No pad constitutive model."""
from pathlib import Path
import FreeCAD as App,Part,math
root=Path(__file__).resolve().parent
V=App.Vector
def load(n):
    s=Part.Shape()
    s.read(str(root/(n+'.brp')))
    return s
body=load('01_shell')
clamps=[load(n) for n in ('02_cap','Keys','Bands','11_locks','09_left','10_right')]
def check(name,p,b):
    if p.BoundBox.intersect(b.BoundBox):
        vol=p.common(b).Volume
        if abs(vol)>1e-5: print('FAIL',name,round(vol,4),p.common(b).BoundBox,flush=True)
for t in [9+.5*i for i in range(13)]:
    for L,W in [(158,77),(158,78),(160,80),(160,77)]:
        # R15 arc tangent to (0.75,1) at (+9,+12).
        travel=W-78+.75*(L-158)/2+.60*(t-12)
        print('case L W T',L,W,t,'cap dz',round(travel,3),flush=True)
        p=Part.makeBox(t,L,W,V(21-t,-L/2,85+.30*(t-12)))
        p=p.makeFillet(15,[ed for ed in p.Edges if abs(ed.tangentAt(0).x)>.999])
        connector=Part.makeBox(8,52,14,V(21-t/2-4,-L/2-45,85+.30*(t-12)+W/2-7))
        base=85+.30*(t-12)
        # Apple front-view left edge faces down. Keep-out includes case button covers.
        buttons=[Part.makeBox(10,hi-lo,2,V(21-t/2-5,lo,base+W if up else base-2))
                 for lo,hi,up in [(-39,32,True),(3,47,False)]]
        for i,c in enumerate([body]+clamps):
            o=c.copy()
            if i==1:
                o.translate(V(0,0,travel))
                check('tower',o,body)
            if i==1:check('installed key',o,clamps[1])
            check('gauge',o,p)
            check('USB',o,connector)
            for k,b in enumerate(buttons):check('button '+str(k),o,b)
            guard=Part.makeBox(5,48,46,V(21,25,base+W/2-12))
            check('camera surround',o,guard)
            for u,v,ang,r in [(14.17,14.17,124,8.1),(14.17,33.41,86,8.1),(32.16,23.79,25,8.1),(32.16,38.14,68,7.865)]:
                beam=Part.makeCone(r,r+150*math.tan(math.radians(ang/2)),150,V(21-t/2+4.125,74.805-v,85+.30*(t-12)+W/2+35.725-u),V(1,0,0))
                check(str(i)+' FoV '+str(ang),o,beam)
print('finished')
