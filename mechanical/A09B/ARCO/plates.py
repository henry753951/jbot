from pathlib import Path
import zipfile,struct,re,json,xml.etree.ElementTree as E
D=Path(__file__).resolve().parent
def plate(name,items,fill=30,gap=5,brim=5,flip=False,walls=6,xy=.36,angle=35,space=.55):
    with zipfile.ZipFile(D.parent.parent/'A06/ARCO/A06_Mono_SIM.3mf') as z:d={k:z.read(k) for k in z.namelist()}
    key='Metadata/project_settings.config'
    c=json.loads(d[key])
    cfg=dict(support_base_pattern_spacing=str(gap),brim_width=str(brim),brim_object_gap='0.12',print_sequence='by layer',sparse_infill_density=f'{fill}%',wall_loops=str(walls),support_style='snug',support_type='normal(auto)',support_threshold_angle=str(angle),support_object_xy_distance=str(xy),support_interface_spacing=str(space),support_interface_top_layers='2',support_on_build_plate_only='1',enable_support='1')
    c.update(cfg)
    c['different_settings_to_system'][0]=';'.join(sorted(set(c['different_settings_to_system'][0].split(';'))|set(cfg)))
    if items[0][0]==2:c['filament_colour']=['#FF942B']
    d[key]=json.dumps(c,indent=2).encode()
    main=d['3D/3dmodel.model'].decode()
    rel=d['3D/_rels/3dmodel.model.rels'].decode()
    m=E.fromstring(d['Metadata/model_settings.config'])
    from copy import deepcopy
    pl=m.find('plate')
    pl.find('metadata[@key="filament_maps"]').set('value','1')
    for j in range(4,len(items)+1):
        i=2*j
        o=deepcopy(m.find('object[@id="2"]'));o.set('id',str(i));o.find('part').set('id',str(i-1));m.insert(0,o)
        inst=deepcopy(pl.find('model_instance'))
        for k,v in [('object_id',i),('identify_id',150+j)]:inst.find(f'metadata[@key="{k}"]').set('value',str(v))
        pl.append(inst)
        asm=deepcopy(m.find('assemble/assemble_item[@object_id="2"]'));asm.set('object_id',str(i))
        tr=asm.get('transform');asm.set('transform',tr+'.'+'0'*j);m.find('assemble').append(asm)
        src='3D/Objects/01_shell_1.model';path=f'3D/Objects/temp{j}.model'
        d[path]=d[src].replace(b'object id="1"',f'object id="{i-1}"'.encode()).replace(b'00010000-81cb',f'{j:04}0000-81cb'.encode())
        ob=re.search(r'<object id="2".*?</object>',main,re.S)[0].replace(src,path).replace('object id="2"',f'object id="{i}"').replace('objectid="1"',f'objectid="{i-1}"').replace('00000001-61cb',f'{j:08}-61cb').replace('00010000-b206',f'{j:04}0000-b206')
        it=re.search(r'<item objectid="2".*?/>',main)[0].replace('objectid="2"',f'objectid="{i}"').replace('00000002-b1ec',f'{i:08}-b1ec').replace(tr,asm.get('transform'))
        main=main.replace('</resources>',ob+'</resources>').replace('</build>',it+'</build>')
        rr=re.search(r'<Relationship Target="/3D/Objects/01_shell_1.model".*?/>',rel)[0].replace(src,path).replace('rel-1',f'rel-{j}')
        rel=rel.replace('</Relationships>',rr+'</Relationships>')
    for idx,i in enumerate(range(2,2*max(3,len(items))+1,2)):
        obj=m.find(f'object[@id="{i}"]')
        asm=m.find(f'assemble/assemble_item[@object_id="{i}"]')
        path=re.search(f'<object id="{i}".*?p:path="/([^"]+)',main,re.S)[1]
        sub=d.pop(path)
        if idx>=len(items):
            main=re.sub(f'<object id="{i}".*?</object>','',main,flags=re.S)
            main=re.sub(f'<item objectid="{i}"[^>]+/>','',main)
            rel=re.sub('<Relationship Target="/'+re.escape(path)+'"[^>]+/>','',rel)
            m.remove(obj);m.find('assemble').remove(asm)
            plate=m.find('plate')
            for item in plate.findall('model_instance'):
                if item.find('metadata[@key="object_id"]').get('value')==str(i):plate.remove(item)
            continue
        num,x,y=items[idx]
        src=next(D.parent.glob(f'{num:02}_*.stl'))
        label=src.stem
        ids={};fs=[]
        for row in struct.iter_unpack('<12fH',src.read_bytes()[84:]):
            fs.append([ids.setdefault(row[j:j+3],len(ids)) for j in (3,6,9)])
        center=[max(p[j] for p in ids)/2 for j in range(3)]
        mesh=E.Element('mesh')
        vs=E.SubElement(mesh,'vertices');ts=E.SubElement(mesh,'triangles')
        for p in ids:E.SubElement(vs,'vertex',**{k:str(v-a) for k,v,a in zip('xyz',p,center)})
        for f in fs:E.SubElement(ts,'triangle',**{k:str(v) for k,v in zip(('v1','v2','v3'),f)})
        newpath=f'3D/Objects/{label}_{idx+1}.model'
        d[newpath]=re.sub(b'<mesh.*?</mesh>',E.tostring(mesh),sub,flags=re.S)
        main=main.replace(path,newpath);rel=rel.replace(path,newpath)
        for e in obj.findall('.//metadata'):
            k=e.get('key')
            if k=='name':e.set('value',label)
            if k=='source_file':e.set('value',src.name)
            if k=='source_object_id':e.set('value','0')
            if k.startswith('source_offset_'):e.set('value',str(center['xyz'.index(k[-1])]))
        lh='0.2' if num in (2,7,11,13,14) else '0.24'
        for k,v in dict(layer_height=lh,support_top_z_distance=lh,support_bottom_z_distance=lh,brim_type='outer_only',enable_support='1' if num==1 else '0',wall_loops=str(6 if num in (9,10,11,7,12,13,14) else walls),brim_width=str(brim if num==1 else 3),sparse_infill_density=str(fill if num==1 else 30)+'%').items():
            e=obj.find(f'metadata[@key="{k}"]')
            if e is None:e=E.Element('metadata',key=k);obj.insert(2,e)
            e.set('value',v)
        rot='0 1 0 -1 0 0 0 0 1' if num in (9,10) else '1 0 0 0 1 0 0 0 1'
        new=f'{rot} {x} {y} {center[2]}'
        main=main.replace('transform="'+asm.get('transform')+'"','transform="'+new+'"');asm.set('transform',new)
    d['3D/3dmodel.model']=main.replace('JetBot A06','JetBot A09B').encode()
    d['3D/_rels/3dmodel.model.rels']=rel.encode()
    d['Metadata/model_settings.config']=E.tostring(m)
    with zipfile.ZipFile(D/(name+'.3mf'),'w',8) as out:
        for k,v in d.items():out.writestr(k,v)

full=[(1,116,116),(2,242,116),(7,273,170),(7,273,190),(9,74,258),(10,202,258),(11,273,75),(11,273,124)]
plate('Test',[(12,118,150),(11,145,150),(13,174,139),(14,174,162)],30,5,brim=3)
plate('Base',full,25,5.5,xy=.45)
plate('Balance',full,20,6,brim=4,walls=5,xy=.45)
plate('Lean',full,16,7,brim=4,walls=4,xy=.45,angle=30)
