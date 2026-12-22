from pathlib import Path
from collections import Counter
import sys,re,math
for arg in sys.argv[1:]:
 mass=Counter();bad=Counter();first=Counter();bridge=Counter();x=y=z=0;kind=obj=''
 for l in open(Path(arg)/'out/plate_1.gcode'):
    if l.startswith(';Z:'):z=float(l[3:])
    if l.startswith(';TYPE:'):kind=l[6:].strip()
    if l.startswith('; printing object'):obj=l.split()[3]
    if l.startswith('; stop printing object'):obj=''
    if not l.startswith(('G1 ','G2 ','G3 ')) or not ('X' in l or 'Y' in l):continue
    m={k:float(n) for k,n in re.findall('([XYE])([-0-9.]+)',l)}
    u=m.get('X',x);v=m.get('Y',y);X=(u+x)/2;Y=(v+y)/2;length=math.hypot(u-x,v-y);x=u;y=v
    if not obj or m.get('E',0)<=0:continue
    role=kind if kind in ('Brim','Support','Support interface') else obj
    w=m['E']*math.pi*.875**2*1.26/1000
    mass[role]+=w
    if z<=.21:first[role]+=w
    if kind=="Bridge" and length>30 and length>bridge[obj]: print("long bridge",obj,X,Y,z,length)
    if kind=='Bridge':bridge[obj]=max(bridge[obj],length)
    if obj=='01_shell' and kind.startswith('Support'):
        px=54.5-z+.12;py=Y-116;pz=X-116+61.55
        if 'Flip' in arg:px=1+z-.12;pz=211.55-X
        if -14.25<px<.25 and 41<abs(py)<54 and 58.75<pz<69.25:bad["socket"]+=1
        if -10.25<px<-3.75 and 44.45<abs(py)<50.55 and 54<pz<74:bad["latch"]+=1
        if 151.3<pz<159 and abs(abs(py)-92)<3.65 and 3<px<18:bad["key"]+=1
        if -40.91<pz<-36.9 and (px-38)**2+(abs(py)-24)**2<(3.6 if pz<-38.5 else 1.675)**2:bad['foot']+=1
        if 8<px<22 and -99<py<-75 and 113.5<pz<134.5:bad['USB']+=1
 print(arg,'mass g / first g / max bridge segment mm / support in holes',*[{k:round(v,3) for k,v in d.items()} for d in (mass,first,bridge,bad)],flush=True)
