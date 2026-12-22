"""FreeCAD Python. mm. X forward, Y left, Z above folded deck."""
from pathlib import Path
import hashlib, math, os
import FreeCAD as App, Part, MeshPart
from FreeCAD import Vector as V

# Clear is a test gauge only. Measure fitted case including raised screen rim,
# excluding the camera island. Measure buttons and corner radii separately.
L,W,T,R = 158.,78.,12.,15.
PHONE_X, SEAT = 15.,85.
WEB, TOE_X, SHELF = 6., 54.5, 6.5
PORT_X, PORT_Z, PORT_R = 14., 21., 1.8
BRIDGE, SLEEVE_Z = 5., 58.5
SHOULDER = 39+PORT_Z/2+BRIDGE
assert SLEEVE_Z-2.8-SHOULDER >= 1
ENTRY, RAIL_H = .65, 7.
KEY_W, KEY_H, KEY_Z = 6.4, 6., 153.
PLAY, BUMP, DROP = .45, 1., 1.35
SLOT_LO, SLOT_HI = 146.65, 163.4
BAND_R, TRACK = .68, 5.
LIP_X, LIP_HEIGHT, HOOK_DROP = 4.2, 4.4, 3.2
PITCH, FOOT, BORE = 48.,1.60,3.35
DEPTH, GAP = 36.90,.20
PIN_GAP, SLIDE_GAP = .25,.25
HOOK_X, HOOK_GAP = -62., .25
KX,KY=.30,.75
ROOT=Path(__file__).resolve().parent
os.chdir(ROOT)
a=L/2
x=PHONE_X
z=SEAT
e=85

q=z+79
assert 158<=L<=160 and 77<=W<=80 and T==12 and R<=16
def box(x0,x1,y0,y1,z0,z1):
    return Part.makeBox(x1-x0,y1-y0,z1-z0,V(x0,y0,z0))
def pin(r,h,u,v,w):
    return Part.makeCylinder(r,h,V(u,v,w))
def union(items):
    return items[0].multiFuse(items[1:]).removeSplitter()
def prism(points,y,width):
    pts=[V(u,y,w) for u,w in points]
    return Part.Face(Part.makePolygon(pts+[pts[0]])).extrude(V(0,width,0))
def rounded(b,axis,r):
    return b.makeFillet(r,[i for i in b.Edges if abs(i.tangentAt(0).dot(axis))>.999])
def mirrored(b):
    return [b,b.mirror(V(),V(0,1,0))]
# Each bridge foot bears directly under the handset, on the narrow deck margin.
def yz(points,u,depth):
    path=[V(u,v,w) for v,w in points]
    return Part.Face(Part.makePolygon(path+[path[0]])).extrude(V(depth,0,0))
frame=[box(3,25,-e-14,e+14,z-8.25,z-3.75),
       box(45.15,TOE_X,-47,47,-22,-10)]
for solid in [
    prism([(46.9,-DEPTH-4),(51,-DEPTH-4),(51,4),(45.15,4),(45.15,-28),(46.9,-32)],18,29),
    box(36.5,51,21.5,47,GAP,5),
    box(27,51,17,47,-DEPTH-4,-DEPTH),
    # Front flange carries the pitch moment into the underside of the deck.
    prism([(50,-DEPTH-4),(TOE_X,-DEPTH-4),(TOE_X,11),(51,26),(50,26)],29,18),
    # Close the flange into the pillar instead of leaving two unsupported fins.
    yz([(18,-DEPTH-4),(29,-DEPTH-4),(29,11),(25,11),(18,4)],50,TOE_X-50),
    box(39,51,29,47,2,z-10),
    box(x-9,51,27,47,z-12,z-6),
    box(x-9,42,41,41+WEB,GAP,6),
    box(x-9,x+9,41,41+WEB,0,6),
    box(x-7,x+7,41,41+WEB,5,z-9),
    prism([(x-6,z-11),(x+3,z-11),(46,4),(34,4)],41,WEB),
    yz([(39,z-6-SHELF),(94,z-6-SHELF),(99,z-8.25),(99,z-6),(39,z-6)],3,22),
    prism([(39,59),(39,74),(27,74)],29,12),

    yz([(42,z-11),(78,z-11),(50,z-26),(42,z-26)],x-6,12),

    ]:
    frame+=mirrored(solid)
# Direct seats contact the rim of a fitted protective case only.
for sign in [-1,1]:
    y0=sign*56.5
    lip=prism([(1,z-5),(16,z-5),(16,z-7*KX),
               (LIP_X,z+(9-LIP_X)*KX),
               (LIP_X,z+LIP_HEIGHT-.7),(LIP_X-.7,z+LIP_HEIGHT),
               (1.7,z+LIP_HEIGHT),(1,z+LIP_HEIGHT-.7)],y0-7,14)
    frame.append(lip)
# Clear the lower button zone by relieving the inboard face.
frame.append(box(21,25,-85,85,z-4,z+11.5))
for sign in [-1,1]:
    def end(x0,x1,y0,y1,z0,z1):
        l,h=sorted([sign*y0,sign*y1])
        return box(x0,x1,l,h,z0,z1)
    cy=sign*92
    tower=end(3,18,85,99,z-5,z+79)
    hw=KEY_W/2+PLAY
    tower=tower.cut(box(2,19,cy-hw,cy+hw,KEY_Z-DROP-.35,KEY_Z+KEY_H))
    tower=tower.cut(box(7.5,13.5,cy-hw,cy+hw,KEY_Z+KEY_H-.1,KEY_Z+KEY_H+BUMP+.3))
    # One U-shaped outer face. Inboard pads and two hard stops define phone depth.
    outside=yz([(sign*u,v) for u,v in [(75,z-5),(99,z-5),(99,z+SHOULDER),
                         (85,z+SHOULDER),(75,z+44)]],21,4)
    frame.extend([tower, outside, end(3,25,85,99,z-5,z+SHOULDER),
                  end(21,25,75,85,z+11.5,z+15),
                  end(21,25,75,85,z+26,z+28)])
window=rounded(box(x-PORT_X/2,x+PORT_X/2,-101,-74,
                   z+39-PORT_Z/2,z+39+PORT_Z/2),V(0,1,0),PORT_R)
# A lead-in at the exposed end leaves the full five-mm roof across the bore.
# Keep the internal depth stops and the mouth of the case clear.
port_side=union(frame).cut(window).removeSplitter()
mouth=[edge for edge in port_side.Edges if abs(edge.CenterOfMass.y+99)<.0001
       and abs(edge.CenterOfMass.x-x)<=PORT_X/2+.01 and abs(edge.CenterOfMass.z-z-39)<=PORT_Z/2+.01]
assert len(mouth)==8,len(mouth)
body=port_side.makeChamfer(.75,mouth).cut(box(8,21.75,-48,48,z-3.75,z+.5)).removeSplitter()
# Internal corner radii at the load-bearing returns.
for axisname,value,height,radius in [('x',46.9,-DEPTH,1.6)]:
    edges=[ed for ed in body.Edges if abs(ed.CenterOfMass.x-value)<.001 and abs(ed.CenterOfMass.z-height)<.001 and abs(ed.tangentAt(0).y)>.999 and ed.Length>6]
    if edges:body=body.makeFillet(radius,edges)
for y in [-PITCH/2,PITCH/2]:
    body=body.cut(pin(BORE/2,8,38,y,-DEPTH-6)).cut(pin(3.6,6,38,y,-DEPTH-FOOT-6))
for y0,h,r in [(47,z-26,2),(e+14,z-7,2.5),(e+14,q,2)]:
    edges=[ed for ed in body.Edges if abs(abs(ed.CenterOfMass.y)-y0)<.001 and abs(ed.CenterOfMass.z-h)<.001 and abs(ed.tangentAt(0).x)>.999 and ed.Length>4]
    if edges:body=body.makeFillet(r,edges)
# Symmetric straight relief instead of a cone scallop.
body=body.cut(prism([(44,z-2),(55,z-21),(55,z+1),(44,z+1)],-48,96)).removeSplitter()
# The oblique face is tangent to the rounded screen-side corner.
# Round the internal V notches on both sides. Preserve the datum faces.
for u,h,r in [(22,37.6,1.6),(39,21.5,1.6),(22,64,1.25),(22,6,1.25),(33.285714,6,1.25)]:
    pair=[ed for ed in body.Edges if abs(ed.CenterOfMass.x-u)<.001 and
          abs(ed.CenterOfMass.z-h)<.001 and abs(ed.CenterOfMass.y)>40 and abs(ed.tangentAt(0).y)>.999]
    assert len(pair)==2,(u,h,len(pair))
    body=body.makeFillet(r,pair)
def contact(u,v):
    return z+75+KX*(u-9)-KY*(v-73)
def plane_strip(u0,u1,v0,v1,low,high):
    path=[V(u,v,contact(u,v)+low) for u,v in [(u0,v0),(u1,v0),(u1,v1),(u0,v1)]]
    return Part.Face(Part.makePolygon(path+[path[0]])).extrude(V(0,0,high-low))
# The core is a plane cut with an inset for a replaceable strip; the
# screen-side lip is outside the thickest reference case, not a flexure.
shell=rounded(box(-.6,21.6,81.4,102.6,z+SLEEVE_Z,z+90),V(0,0,1),2)
ramp=box(0,17,64,84,z+52,z+90).cut(plane_strip(-1,18,63,85,-45,0))
hook=plane_strip(.4,LIP_X,65,82.7,-HOOK_DROP,2)
hook=hook.makeFillet(.75,[edge for edge in hook.Edges if edge.Length>16 and edge.CenterOfMass.z<z+75])
def make_end():
    # A flared socket mouth guides both ends. Both guides have identical clearance.
    lo,hi=84.65,99.35
    def rect(h,d):
        pts=[V(u,v,h) for u,v in [(2.65-d,lo-d),(18.35+d,lo-d),(18.35+d,hi+d),(2.65-d,hi+d)]]
        return Part.makePolygon(pts+[pts[0]])
    lead=Part.makeLoft([rect(z+SLEEVE_Z-.1,ENTRY+.1),rect(z+SLEEVE_Z+ENTRY,0)],True,True)
    slot=rounded(box(-2,23,92-KEY_W/2-PLAY,92+KEY_W/2+PLAY,SLOT_LO,SLOT_HI),V(1,0,0),.55)
    endpiece=union([shell,ramp,hook]).cut(box(2.65,18.35,lo,hi,z+50,z+84)).cut(lead).cut(slot)
    for dy in (-TRACK,TRACK):
        endpiece=endpiece.cut(box(-2,23,92+dy-1.45,92+dy+1.45,174.15,176))
    # Round each channel where the elastic changes direction.
    edges=[ed for ed in endpiece.Edges if abs(ed.CenterOfMass.z-174.15)<.001 and
           abs(abs(ed.CenterOfMass.x-10.5)-11.1)<.001 and abs(ed.Length-2.9)<.001]
    assert len(edges)==4
    return endpiece.makeFillet(1.25,edges).removeSplitter()
rail=rounded(box(2,16,-71,71,z+90-RAIL_H,z+90),V(0,1,0),1.3)
cap=union(mirrored(make_end())+[rail])
gusset=yz([(60,z+90-RAIL_H+.5),(65,z+90-RAIL_H+.5),(65,z+90-RAIL_H-2.75)],3.5,11)
cap=union([cap]+mirrored(gusset))
# Lift the key to put its central lug into the post recess. A stretched
# rubber band pulls up on both ends while it presses down on the cap.
key=prism([(-6.4,153),(-5,153),(-4.55,154.55),(-1.9,154.55),(-1.45,153),
           (22.45,153),(22.9,154.55),(25.55,154.55),(26,153),(27.4,153),
           (27.4,159),(12.9,159),(12.9,160),(8.1,160),(8.1,159),(-6.4,159)],92-KEY_W/2,KEY_W)
key=key.makeFillet(.42,[ed for ed in key.Edges if abs(ed.tangentAt(0).y)>.999])
keys=Part.makeCompound(mirrored(key))
# Centreline preview of a round-section elastic. The user supplies two bands.
def band(dz=0):
    hi=174.15+dz+BAND_R
    lo=154.55-BAND_R
    p=[V(-3.23,92-TRACK,lo),V(-1.30,92-TRACK,hi),V(22.30,92-TRACK,hi),V(24.23,92-TRACK,lo),
       V(24.23,92+TRACK,lo),V(22.30,92+TRACK,hi),V(-1.30,92+TRACK,hi),V(-3.23,92+TRACK,lo)]
    spine=Part.Wire(Part.makePolygon(p+[p[0]]).Edges)
    profile=Part.Wire([Part.makeCircle(BAND_R,p[0],p[1]-p[0])])
    return spine.makePipeShell([profile],True,False,1)
loop=band()
assert loop.isValid()
hardware={'Keys':keys,'Bands':Part.makeCompound(mirrored(loop))}
case=rounded(box(x-T/2,x+T/2,-a,a,z,z+W),V(1,0,0),R)
zc=z+W/2
# Rear view rotated clockwise. Apple drawing sheets 1 and 3.
centres=[(149.61/2-v,zc+71.45/2-u) for u,v in [(14.17,14.17),(14.17,33.41),(32.16,23.79),(32.16,38.14)]]
# Only the mechanical checks use the bounding gauge and keep-out diameters.
# Surface finishes, small optical apertures and edge radii are illustrative.
axis=V(1,0,0)
def panel(u,v,l,r,b,h,rad):
    return rounded(box(u,v,l,r,b,h),axis,rad)
def disc(u,v,y,h,r):
    return Part.makeCylinder(r,v-u,V(u,y,h),axis)
def emblem():
    result=[]
    for line in Path('emblem.dat').read_text().splitlines():
        k,*nums=map(float,line.split())
        pts=[V(x+4.125,nums[i+1],zc-nums[i]) for i in range(0,len(nums),2)]
        if k==0:
            start=last=pts[0]
            edges=[]
        elif k==4:
            if (last-start).Length>1e-6:edges.append(Part.makeLine(last,start))
            result.append(Part.Face(Part.Wire(edges)).extrude(V(.025,0,0)))
        else:
            c=Part.BezierCurve()
            c.setPoles([last]+pts)
            edges.append(c.toShape())
            last=pts[-1]
    return result
back=x+4.125
glass=panel(x-4.125,back,-74.805,74.805,zc-35.725,zc+35.725,12.0)
glass=glass.makeFillet(.8,[edge for edge in glass.Edges if abs(edge.CenterOfMass.x-back)<.001])
screen=panel(x-4.18,x-4.125,-73.8,73.8,zc-34.7,zc+34.7,11.5)
rim=case.cut(panel(x-10,x+10,-74.805,74.805,zc-35.725,zc+35.725,12))
rim=rim.cut(box(x-4.4,x+4.4,-a-1,-73,zc-8,zc+8))
deck=panel(back,back+2.05,31.925,70.105,zc-5.835,zc+31.025,10.0)
deck=deck.makeFillet(.85,[ed for ed in deck.Edges if abs(ed.CenterOfMass.x-back-2.05)<.001])
metal=[];black=[];iris=[]
for y,h in centres[:3]:
    ring=disc(back+2.05,back+4.12,y,h,8.10)
    metal.append(ring.makeFillet(.22,[ed for ed in ring.Edges if ed.Length>40]))
    black.append(disc(back+4.12,back+4.17,y,h,7.24))
    iris.append(disc(back+4.17,back+4.19,y,h,3.75))
    black.append(disc(back+4.19,back+4.20,y,h,2.42))
black.extend([disc(back+2.05,back+2.11,*centres[3],3.45),
              disc(back+2.05,back+2.12,74.805-34.14,zc+35.725-38,.375)])
flash=disc(back+2.05,back+2.12,74.805-10.22,zc+35.725-32.16,3.46)
light={'Titanium':glass,'ClearRim':rim,'Plateau':deck,'Rings':Part.makeCompound(metal),'Flash':flash}
dark={'Glass':Part.makeCompound(black),'Optics':Part.makeCompound(iris),'Display':screen,'Emblem':Part.makeCompound(emblem())}
phone=dict(ClearGauge=Part.makeCompound(list(light.values())),SensorEnvelope=Part.makeCompound(list(dark.values())))
assert all(b.isValid() for b in phone.values())
if os.getenv('RENDER'):
    for label,b in {**light,**dark}.items():
        MeshPart.meshFromShape(Shape=b,LinearDeflection=.025,AngularDeflection=.10,Relative=False).write(os.environ['RENDER']+'/'+label+'.stl')
# Case island represented as a keep-out block only.
island=box(x+T/2,x+10,25,73,zc-12,zc+34)
# Keep the main feet clear of the full hub rotation, including axial play.
for tool in mirrored(Part.makeCylinder(28.3,24,V(0,46.05,-19.2),V(0,1,0))):
    body=body.cut(tool).removeSplitter()
# Side-loading C shoes and keyed tongue. Nothing clips to electronic components.
# Y positive is vehicle left. Mirror the finished components, not the clearances.
back=HOOK_X
seat=box(-18,14,41,54,54,74)
# The socket continues into the earlier gusset under the tray.
body=union([body]+mirrored(seat))
throat=box(-14-SLIDE_GAP,SLIDE_GAP,40,55,59-SLIDE_GAP,69+SLIDE_GAP)
hole=box(-10-PIN_GAP,-4+PIN_GAP,44.7-PIN_GAP,50.3+PIN_GAP,50,75)
for side in mirrored(throat)+mirrored(hole):
    body=body.cut(side)
body=body.removeSplitter()
# The leg is unloaded when seated. Its shoulder catches the underside of the socket.
blade=prism([(-10,49),(-9,48),(-5,48),(-4,49),(-4,74),(-2,74),(-2,84),
             (-20.15,84),(-20.15,53),(-23,51),(-23,49),(-20.15,49),
             (-18.55,49),(-17,51.8),(-17,53.5),(-18.55,53.5),
             (-18.55,80),(-13,80),(-13,74),(-10,74)],44.7,5.6).removeSplitter()
for xx,zz,rr in [(-18.55,80,1.8),(-13,80,1.6),(-20.15,84,1.8),(-2,84,1.8),(-20.15,53,.7)]:
    ed=[e for e in blade.Edges if abs(e.CenterOfMass.x-xx)<.001 and abs(e.CenterOfMass.z-zz)<.001 and abs(e.tangentAt(0).y)>.99]
    assert len(ed)==1
    blade=blade.makeFillet(rr,ed)
# The outside face sits flat on the print bed. Both lips project inwards.
brace=prism([(back-7,-DEPTH-HOOK_GAP-5),(back+7,-DEPTH-HOOK_GAP-5),
             (back+7,2),(0,59),(0,69),(-14,69),(back-7,10)],54.6,7.4)
tongue=box(-14,0,42,58,59,69)
upper=box(back-7,back+7,42,62,HOOK_GAP,7.5)
bottom=-DEPTH-HOOK_GAP
under=yz([(37,bottom),(37,bottom-4),(38,bottom-5),(45,bottom-5),
          (50,bottom-6.5),(62,bottom-6.5),(62,bottom)],back-7,14)
brace=union([brace,box(back-7,back+7,48.6,56,-DEPTH-HOOK_GAP,7.5),upper,under,tongue]).cut(hole).removeSplitter()
for yy,zz,rr in [(48.6,-DEPTH-HOOK_GAP,0.55),(48.6,HOOK_GAP,.6)]:
    es=[ed for ed in brace.Edges if abs(ed.CenterOfMass.y-yy)<.001 and abs(ed.CenterOfMass.z-zz)<.001 and ed.Length>10]
    if es:brace=brace.makeFillet(rr,es)
# Tangent transition into the vertical portion of the shoe.
edges=[ed for ed in brace.Edges if abs(ed.CenterOfMass.x-back-7)<.001 and abs(ed.CenterOfMass.z-2)<.001 and abs(ed.tangentAt(0).y)>.99]
if edges:brace=brace.makeFillet(4,edges)
left,right=mirrored(brace)
pins=Part.makeCompound(mirrored(blade))

parts={'01_shell':body,'02_cap':cap,'09_left':left,'10_right':right,'11_locks':pins,**hardware}
report=[]
def note(*args):
    report.append(' '.join(map(str,args)))
    print(report[-1],flush=True)
def mesh(b,dev=.075):
    return MeshPart.meshFromShape(Shape=b,LinearDeflection=dev,AngularDeflection=.16,Relative=False)
def export(name,b,axis,angle):
    note(name,len(b.Solids),b.isValid(),round(b.Volume/1000,3),'cm3')
    assert b.isValid() and len(b.Solids)==1
    b.exportStep(name+'.step')
    p=b.copy()
    p.rotate(V(),V(*axis),angle)
    bb=p.BoundBox
    p.translate(V(-bb.XMin,-bb.YMin,-bb.ZMin))
    m=mesh(p)
    note('print',name,m.BoundBox,'closed',m.isSolid())
    m.write(name+'.stl')
export('09_left',left,(1,0,0),-90)
export('10_right',right,(1,0,0),90)
export('11_lock',blade,(1,0,0),-90)
export('13_socket_test',body.common(box(-20,2,40,54,53,74)),(0,1,0),90)
export('14_tongue_test',left.common(box(-14,0,41,62,59,69)),(1,0,0),-90)
export("12_hook_test",left.common(box(-80,-54,30,65,-50,10)),(1,0,0),-90)
export('01_shell',body,(0,1,0),90)
export('02_cap',cap,(1,0,0),180)
export('07_key',key,(1,0,0),90)
export('03_port_test',body.common(box(-5,30,-100,-85,z+17,z+SHOULDER+3)),(0,1,0),90)
gauge=body.common(box(-10,60,48,104,z-10,q+12))
export('04_fit_test',gauge,(0,1,0),90)
export('08_end_test',cap.common(box(-10,35,67,106,130,192)),(1,0,0),180)
shoe=body.common(box(0,60,15,49,-50,7))
export('05_shoe_test',shoe,(0,1,0),90)
# Bench-only double guide check. Same pitch and outer shape at the sliding ends.
coupon=union([box(12,18,-99,99,133.5,z+SHOULDER)]+[body.common(box(3,18,y-7,y+7,136,165)) for y in (-92,92)])
export('06_pitch_test',coupon,(0,1,0),90)
for i,(name,b) in enumerate(parts.items()):
    for label,c in list(parts.items())[i+1:]+[('case',case),('camera_guard',island)]:
        note(name,label,'overlap mm3',round(b.common(c).Volume,5))
for name,b in parts.items():
    for label,c in phone.items():
        v=b.common(c).Volume
        note(name,label,'visual overlap mm3',round(v,6))
        assert abs(v)<1e-5
for label,shape in dict(parts,**phone).items():
    shape.exportBrep(label+'.brp')
    if os.getenv('RENDER') and label in parts:mesh(shape,.06).write(os.environ['RENDER']+'/'+label+'.stl')
Path('preview.ready').touch()
if os.getenv('QUICK'):quit()
stock=ROOT/'jetbot.STEP'
if not stock.exists():stock=ROOT.parent/'A01'/'jetbot.STEP'
assert hashlib.sha256(stock.read_bytes()).hexdigest()=='032ea73d5614889edee452ed7918df90cd6d16483d97df3f3598d903516bcdfb'
src=Part.read(str(stock))
src.rotate(V(),V(0,1,1),180)
src.translate(V(-22,0,0))
sol=src.Solids
assert len(sol)==835 and abs(sol[77].BoundBox.Center.x-36)<.01
removed=set()
for idx in (78,81):
    sol[idx].translate(V(0,0,-FOOT))
vehicle=[(i,b) for i,b in enumerate(sol) if i not in removed]
note('stock',len(sol),'retained',len(vehicle),'removed',sorted(removed))
def check(label,p,targets):
    bad=[]
    for i,b in targets:
        if p.BoundBox.intersect(b.BoundBox):
            v=p.common(b).Volume
            if abs(v)>1e-5:bad.append((i,round(v,5)))
    note(label,'overlaps mm3',bad)
for name,b in list(parts.items())+[('case',case),('guard',island)]:
    check(name,b,vehicle)
for i,((y,h),angle,r) in enumerate(zip(centres,[124,86,25,68],[8.1,8.1,8.1,7.865])):
    cone=Part.makeCone(r,r+150*math.tan(math.radians(angle/2)),150,V(x+4.125,y,h),V(1,0,0))
    check('keepout '+str(i+1),cone,vehicle+list(parts.items()))
for y in [-PITCH/2,PITCH/2]:
    check('bottom driver',pin(3.3,50,38,y,-DEPTH-FOOT-50),[(i,b) for i,b in vehicle if i not in [78,81]]+[('shell',body)])
check('phone insertion',box(x-T/2,x+T/2,-a,a,z+.01,z+W+100),[('shell',body)])
check('USB plug',box(x-4,x+4,-a-45,-a+.1,zc-7,zc+7),[('shell',body)])
doc=App.newDocument('A09B')
groups={'OriginalMount':[50],'OriginalCamera':[0,1,2,3,4,5,6,55,91,92,93,94,95],'LowerScrews':[78,81],'Deck':[48,49],'Wheels':[7,8,15,16],'CameraScrews':[77,79],'Antennas':[44,47],'Boards':[23,96],'Fan':[60,821]}
groups['RemainingOEM']=[i for i,b in vehicle if not any(i in ids for ids in groups.values())]
assembly={name:Part.makeCompound([sol[i] for i in ids]) for name,ids in groups.items()}
assembly.update(parts)
assembly.update(**phone)
for name,b in assembly.items():
    b.exportBrep(name+'.brp')
    obj=doc.addObject('Part::Feature','Part_'+name)
    obj.Label=name
    obj.Shape=b
    if os.getenv('RENDER') and name not in phone and name not in parts:mesh(b,.15).write(os.environ['RENDER']+'/'+name+'.stl')
doc.recompute()
doc.saveAs(str(ROOT/'A09B.FCStd'))
Part.makeCompound([b for _,b in vehicle]+list(parts.values())).exportStep('A09B_installed.step')
Path('checks.txt').write_text('\n'.join(report)+'\n')
