import json,zipfile,xml.etree.ElementTree as E
def tune(name,style='snug',gap=5.5,pattern='rectilinear',**extra):
 with zipfile.ZipFile('Balance.3mf') as z:d={k:z.read(k) for k in z.namelist()}
 pk='Metadata/project_settings.config'
 c=json.loads(d[pk])
 cfg=dict(support_style=style,support_base_pattern_spacing=str(gap),support_base_pattern=pattern,sparse_infill_pattern='cubic',inner_wall_speed='90',sparse_infill_speed='115',support_speed='115',top_shell_layers='5',bottom_shell_layers='4',**extra)
 c.update(cfg);c['different_settings_to_system'][0]=';'.join(sorted(set(c['different_settings_to_system'][0].split(';'))|set(cfg)))
 d[pk]=json.dumps(c,indent=2).encode()
 mk='Metadata/model_settings.config'
 m=E.fromstring(d[mk])
 for o in m.findall('object'):
    num=int(o.find('metadata[@key="name"]').get('value')[:2])
    if num==1:o.find('metadata[@key="sparse_infill_density"]').set('value','18%')
    if num==2:o.find('metadata[@key="wall_loops"]').set('value','6')
 d[mk]=E.tostring(m)
 with zipfile.ZipFile(name+'.3mf','w',8) as z:
    for k,v in d.items():z.writestr(k,v)
tune('Snug')
tune('Tree','tree_slim',4,'default',support_type='tree(auto)')
tune('Grid','grid',5)
tune('Fine',gap=4.5,support_threshold_angle='40',support_interface_spacing='0.45')
tune('Quick',gap=6.5)
tune('Stable',gap=6.5,support_interface_spacing='0.45')
