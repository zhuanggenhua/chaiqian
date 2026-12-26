"""主街区和修正的旧榕树共用一个资产索引，各自独立重建和重导入。"""
from pathlib import Path
import json

def read_scene(directory):
    directory=Path(directory)
    result={'actors':[],'retire':[],'meshes':{},'materials':{},'views':{},'packages':{}}
    for package in ('Pearl','Ficus'):
        data=json.loads((directory/(package+'.json')).read_text('utf8'))
        result['packages'][package]=set(data['meshes'])
        for key in ('meshes','materials','views'):
            assert set(result[key]).isdisjoint(data[key])
            result[key].update(data[key])
        for key in ('actors','retire'):result[key].extend(data[key])
    edge=json.loads((directory/'Backshore.json').read_text('utf8'))
    result['packages']['Backshore']=set(edge['meshes'])
    result['replace']=set(edge['meshes'])&set(result['meshes'])
    assert result['replace']=={'SM_PR_HaixinPromenade','SM_PR_LiedePearls'}
    result['actors']=[r for r in result['actors'] if r['mesh'] not in result['replace']]+edge['actors']
    for k,m in edge['materials'].items():assert k not in result['materials'] or result['materials'][k]==m,k
    result['materials'].update(edge['materials'])
    result['meshes'].update(edge['meshes'])
    assert len(set(result['retire']))==len(result['retire'])
    assert len({row['name'] for row in result['actors']})==len(result['actors'])
    return result

