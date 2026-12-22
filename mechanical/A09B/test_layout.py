from pathlib import Path
import FreeCAD as App, Mesh
root=Path(__file__).resolve().parent
plate=Mesh.Mesh()
for name,x,y in [('12_hook_test',0,0),('11_lock',23,0),('13_socket_test',52,0),('14_tongue_test',52,21)]:
    m=Mesh.Mesh(str(root/(name+'.stl')))
    assert m.isSolid()
    m.translate(x,y,0)
    plate.addMesh(m)
assert plate.isSolid() and plate.countComponents()==4
print(plate.BoundBox,plate.countComponents(),round(plate.Volume/1000,2))
plate.write(str(root/'TEST_ONLY.stl'))
