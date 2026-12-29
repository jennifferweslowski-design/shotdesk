"""Isolated fixture tests of the bundled adapter. No persistent cache or media changes."""
from pathlib import Path
import json, tempfile, subprocess, shutil, sys, os, csv
base=Path(__file__).resolve().parent
pkg=base/'镜头交接台 0.6.app/Contents/Resources'
sys.path.insert(0,str(pkg))
import lookup
with tempfile.TemporaryDirectory() as folder:
    root=Path(folder)
    cache=root/'indexes'
    ref=root/'cut.mp4'
    source=root/'shot.mp4'
    shutil.copyfile(pkg/'CutA.mp4',ref)
    shutil.copyfile(pkg/'Take01.mp4',source)
    count=0
    def run(hit,stored,folder=cache,files=(source,)):
        global count
        count+=1
        out=root/(str(count)+'.csv')
        stats=out.with_suffix('.json')
        args=[sys.executable,'-E','-B',pkg/'lookup.py','--source',*files,'--reference',ref,'--out',out,'--stats',stats]
        if folder:args+=['--cache',folder]
        subprocess.run(args,check=True)
        d=json.loads(stats.read_text())
        assert d==dict(total=len(files),stored=stored,hits=hit,skipped=len(files)-stored-hit),d
        return out.read_bytes()
    old=run(0,0,None)
    assert not cache.exists()
    assert run(0,1)==run(1,0)==old
    f,=cache.glob('*.sdi')
    data=f.read_bytes()
    assert str(root).encode() not in data and f.stat().st_mode&0o077==0
    f.write_bytes(data[:50])
    assert run(0,1)==old
    f.write_bytes(data[:-1]+bytes([data[-1]^1]))
    assert run(0,1)==old
    assert run(0,0,ref)==old
    twin=root/'alternate.mp4'
    shutil.copyfile(pkg/'Take02.mp4',twin)
    assert run(1,1,files=(source,twin))==run(2,0,files=(source,twin))
    shutil.copyfile(pkg/'CutB.mp4',ref)
    assert run(2,0,files=(source,twin))!=old
    # Replace with other content, preserving name, size and mtime.
    extra=max(source.stat().st_size,twin.stat().st_size)+16
    def padded(name):
        v=(pkg/name).read_bytes()
        source.write_bytes(v+bytes(extra-len(v)))
        os.utime(source,ns=(1700000000000000000,)*2)
    padded('Take01.mp4')
    first=run(0,1)
    padded('Take02.mp4')
    second=run(0,1)
    assert first!=second and second==run(1,0)==run(0,0,None)
    other=cache/'unrelated.txt'
    other.write_text('keep')
    lookup.trim(cache,0)
    assert other.read_text()=='keep' and not list(cache.glob('*.sdi'))
print('PASS · disabled, cold, warm, corrupted, read-only fallback, mixed sources, changed cut, changed content, bounded eviction')
