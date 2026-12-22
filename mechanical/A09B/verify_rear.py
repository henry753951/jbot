from pathlib import Path
import FreeCAD as A,Part
V=A.Vector
def load(name):
    p=Part.Shape()
    p.read(str(Path(__file__).parent/(name+'.brp')))
    return p
car={k:load(k) for k in 'Deck Boards Fan Antennas OriginalMount OriginalCamera RemainingOEM CameraScrews LowerScrews'.split()}
car['rotation']=Part.makeCompound([Part.makeCylinder(r,t,V(0,y,-19.2),V(0,1,0)) for y,t,r in [(51.55,15.2,33.64),(-66.75,15.2,33.64),(47.65,19.9,26.4),(-67.55,19.9,26.4)]])
shell=load('01_shell')
pins=load('11_locks')
def audit(p,others):
    bad=[]
    for name,c in others.items():
        if not p.BoundBox.intersect(c.BoundBox):continue
        for i,b in enumerate(c.Solids):
            if p.BoundBox.intersect(b.BoundBox):
                v=p.common(b).Volume
                if abs(v)>1e-5:bad.append((name,i,round(v,5)))
    print('overlaps mm3',bad,flush=True)
def gaps(p):
    for name in ['Deck','Boards','Fan','Antennas','rotation']:
        print(name,round(p.distToShape(car[name])[0],3),flush=True)
print('frame')
gaps(shell)
for side,name in [(1,'09_left'),(-1,'10_right')]:
    b=load(name)
    b.check(True)
    print(name)
    gaps(b)
    face=max([f for f in b.Faces if abs(f.CenterOfMass.y-side*62)<.001],key=lambda f:f.Area)
    # Continue the full outer profile past the car. Fill the empty keyway during travel.
    sweep=b.fuse(face.extrude(V(0,55*side,0))).fuse(Part.makeBox(14,20,10,V(-14,42 if side==1 else -62,59))).removeSplitter()
    assert sweep.isValid()
    print('lateral sweep',sweep.BoundBox)
    gaps(sweep)
    audit(sweep,dict(car,shell=shell))
    for dz,dy,stop in [(0,1,pins),(.5,0,car['Deck']),(-.5,0,car['Deck'])]:
        t=b.copy()
        t.translate(V(0,side*dy,dz))
        print('stop probe dy,dz,mm3',dy,dz,round(t.common(stop).Volume,4),flush=True)
print('locked pins')
gaps(pins)
for item in pins.Solids:
    item.check(True)
    y=item.BoundBox.Center.y
    # Cover the shank, head, retracted outside leg, and space for its release below the seat.
    def band(x0,x1,z0,z1):
        return Part.makeBox(x1-x0,5.6,z1-z0,V(x0,y-2.8,z0))
    sweep=band(-10,-4,48,199).multiFuse([band(-24.8,-18.15,49,199),band(-24.8,-2,74,199),band(-24.8,-17,49,53.5)])
    print('retracted insertion envelope',y)
    audit(sweep,dict(car,shell=shell,left=load('09_left'),right=load('10_right'),phone=load('ClearGauge'),cap=load('02_cap')))
    for height in [.4,1]:
        raised=item.copy()
        raised.translate(V(0,0,height))
        v=raised.common(shell).Volume
        print('locked lift probe mm, overlap mm3',height,round(v,4))
        assert (v>1e-5)==(height>.5)
