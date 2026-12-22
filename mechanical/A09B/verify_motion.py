"""Sample the front slide path against the saved factory solids, with screws out."""
import FreeCAD as App, Part
from pathlib import Path
root=Path(__file__).resolve().parent
def load(n):
    s=Part.Shape()
    s.read(str(root/(n+'.brp')))
    return s
solids=[(name,b) for name in ('Deck','OriginalMount','OriginalCamera','CameraScrews','Boards','Antennas','Wheels','Fan','RemainingOEM') for b in load(name).Solids]
shell=load('01_shell')
for dx in [65,55,45,40,35,30,25,20,15,10,5,2,1,0]:
    p=shell.copy()
    p.translate(App.Vector(dx,0,0))
    bad=[]
    for name,b in solids:
        if p.BoundBox.intersect(b.BoundBox):
            v=p.common(b).Volume
            if abs(v)>1e-5:bad.append((name,round(v,5)))
    print('offset mm',dx,'overlap mm3',bad,flush=True)
