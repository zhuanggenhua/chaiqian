"""Export the UE street recipe to compact, centimetre-accurate web presets.

From a VS developer prompt, run python tools/export-avenue.py [path/to/MechaMayhem].
No Unreal project, package or asset is changed by this adapter.
"""
from pathlib import Path
from subprocess import run
from hashlib import sha256
import json, sys, tempfile, shutil

root = Path(__file__).resolve().parents[1]
ue = Path(sys.argv[1]) if len(sys.argv)>1 else root.parent/'ue'
source = ue/'Tools/Pearl/FacadeSections.cpp'
header = ue/'Source/MechaMayhem/CantonStreetLots.h'
adapter = source.read_text('utf8').split('int main(){')[0]
code = adapter + r"""
int main(){
    using namespace CantonStreet;
    for(const auto& lot:Lots){
        const double dx=lot.Width()/4.,dy=lot.Depth()/4.;
        std::printf("lot %d %d %d %d %d %d %.0f %.0f\n",
            lot.X,lot.Front,lot.Floors,lot.Facing,int(lot.Use),FacadeCode(lot),dx,dy);
        for(int k=0;k<lot.Floors;k++)for(int j=0;j<4;j++)for(int i=0;i<4;i++){
            if(k>=lot.Height(i,j))continue;
            std::printf("cell %d\n",i+4*j+16*k);
            auto write=[](FVector c,FVector size,FSurface finish,float hp){
                // Web order is x, elevation, depth. Keep real HP and UE slots.
                std::printf("%d %d %g %.10g %.10g %.10g %.10g %.10g %.10g\n",
                    finish.Slot,int(finish.Detail),hp,c.X,c.Z,c.Y,size.X,size.Z,size.Y);
            };
            const bool door=i==1&&j==(lot.Facing<0?0:3);
            write({door?127.:0.,0,163},{69,69,326},0,142);
            const bool top=k+1==lot.Height(i,j);
            write({0,0,343},{dx-2,dy-2,34},{0,top?EDetail::RoofMembrane:EDetail::Plain},105);
            FitOut(lot,i,j,k,dx,dy,write);
        }
    }
}
"""

def export():
    out=Path(tempfile.mkdtemp(prefix='MM_StreetSchema_'))
    (out/'Export.cpp').write_text(code,encoding='utf8')
    if shutil.which('cl'):
        run(['cl','/nologo','/EHsc','/std:c++17','/utf-8','/I'+str(source.parent),'Export.cpp'],cwd=out,check=True)
    else:
        run(['c++','-std=c++17','-I'+str(source.parent),'Export.cpp','-o','Export'],cwd=out,check=True)
    binary = out/('Export.exe' if (out/'Export.exe').exists() else 'Export')
    lines=run([str(binary)],text=True,check=True,capture_output=True).stdout.splitlines()
    lots, types, ids, total=[], [], {},0
    for line in lines:
        if line.startswith('lot '):
            x,front,floors,facing,use,palette,dx,dz=map(int,line.split()[1:])
            cells=[None]*(16*floors)
            lots.append(dict(x=x,front=front,floors=floors,facing=facing,use=use,
                              palette=palette,dx=dx,dz=dz,cells=cells))
        elif line.startswith('cell '):
            idx=int(line.split()[1])
            assert cells[idx] is None
            cells[idx]=[]
        else:
            if line not in ids:
                fields=[int(n) if n.is_integer() else n for n in map(float,line.split())]
                assert len(fields)==9 and 0<=fields[0]<4 and 0<=fields[1]<16
                assert min(fields[2],*fields[6:])>0
                ids[line]=len(types)
                types.append(fields)
            cells[idx].append(ids[line])
            total+=1
    assert len(lots)==12 and all(types[c[0]][2]==142 and types[c[1]][2]==105
                                for lot in lots for c in lot['cells'] if c)
    data=dict(header=sha256(header.read_bytes()).hexdigest(),lots=lots,types=types)
    target=root/'src/avenue-lots.json'
    target.write_text(json.dumps(data,separators=(',',':'))+'\n',encoding='utf8')
    print(len(lots),'parcels,',total,'members,',len(types),'unique shapes and finishes,',target.stat().st_size,'bytes')
if __name__=='__main__':export()
