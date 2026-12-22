import json,zipfile,xml.etree.ElementTree as E
for src,out in [('Snug','A09B_ARCO_OnePlate'),('Test','A09B_ARCO_Test')]:
 with zipfile.ZipFile(src+'.3mf') as z:d={k:z.read(k) for k in z.namelist()}
 if src=='Test':
    with zipfile.ZipFile('Snug.3mf') as z:d['Metadata/project_settings.config']=z.read('Metadata/project_settings.config')
    k='Metadata/model_settings.config'
    m=E.fromstring(d[k])
    for o in m.findall('object'):
        num=int(o.find('metadata[@key="name"]').get('value')[:2])
        if num in [13,14]:o.find('metadata[@key="layer_height"]').set('value','0.24')
        if num==13:
            o.find('metadata[@key="wall_loops"]').set('value','5')
            o.find('metadata[@key="sparse_infill_density"]').set('value','18%')
    d[k]=E.tostring(m)
 with zipfile.ZipFile(out+'.3mf','w',8) as z:
    for k,v in d.items():z.writestr(k,v)
