"""Local ShotDesk adapter. Only descriptors of explicitly supplied sources can be cached."""
import argparse
import csv
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tempfile

try:
    import binquery_engine as engine
    import numpy as np
except ImportError as exc:
    sys.exit('本机 Python 需要 NumPy。' + str(exc))

BUDGET = 512 * 1024**2
ENTRY_LIMIT = 128 * 1024**2
VIEWS = ('full', 'center80')
ROW_BYTES = 2 * 144 * 4
HEADER = ('source','reference','in_s','out_s','status','source_in_s','source_out_s','rate_hint','view','similarity')


def identity(path):
    s = path.stat()
    if not stat.S_ISREG(s.st_mode):
        raise ValueError('请选择普通视频文件。')
    return s.st_dev, s.st_ino, s.st_size, s.st_mtime_ns, s.st_ctime_ns


def namespace():
    ff = Path(shutil.which('ffmpeg') or 'ffmpeg').resolve()
    h = hashlib.sha256(b'ShotDesk-luma-v1\0')
    h.update(Path(engine.__file__).read_bytes())
    h.update(repr((np.__version__, identity(ff))).encode())
    return h


def source_key(path, version):
    h = version.copy()
    h.update(path.suffix.lower().encode() + b'\0')
    with path.open('rb') as source:
        for block in iter(lambda: source.read(1024*1024), b''):
            h.update(block)
    return h.hexdigest()


def load(file, key):
    # Fixed-width little-endian arrays. No object deserialization or compression.
    try:
        s = file.lstat()
        if not stat.S_ISREG(s.st_mode) or not 32+10*ROW_BYTES <= s.st_size <= ENTRY_LIMIT:
            return None
        if (s.st_size-32) % ROW_BYTES:
            return None
        with file.open('rb') as f:
            expected = f.read(32)
            payload = f.read(s.st_size-32)
        h = hashlib.sha256(key.encode())
        h.update(payload)
        if len(payload)!=s.st_size-32 or h.digest()!=expected:
            return None
        arrays = np.frombuffer(payload,dtype='<f4').reshape(2,-1,144)
        if not np.isfinite(arrays).all():
            return None
        os.utime(file, follow_symlinks=False)
        return dict(zip(VIEWS,arrays))
    except (OSError, ValueError):
        return None


def store(file, key, index):
    if sum(index[k].nbytes for k in VIEWS)+32 > ENTRY_LIMIT:
        return False
    h = hashlib.sha256(key.encode())
    parts = [memoryview(np.ascontiguousarray(index[k],dtype='<f4')).cast('B') for k in VIEWS]
    for part in parts:
        h.update(part)
    tmp = None
    try:
        with tempfile.NamedTemporaryFile(dir=file.parent, prefix='.building-', delete=False) as f:
            tmp = Path(f.name)
            f.write(h.digest())
            for part in parts:
                f.write(part)
        os.replace(tmp,file)
        return True
    finally:
        if tmp:
            tmp.unlink(missing_ok=True)


def trim(folder, budget=BUDGET):
    entries = []
    for file in folder.iterdir():
        if not re.fullmatch(r'[a-f0-9]{64}\.sdi',file.name):
            continue
        s = file.lstat()
        if stat.S_ISREG(s.st_mode):
            entries.append((s.st_mtime_ns,s.st_size,file))
    used = sum(s for _,s,_ in entries)
    for _,size,file in sorted(entries):
        if used <= budget:
            break
        file.unlink(missing_ok=True)
        used -= size


def trace(args):
    refs = [p.resolve() for p in args.reference]
    paths = list(engine.sources(args.source))
    if set(refs).intersection(paths):
        raise ValueError('粗剪不能同时作为原片。')
    before = {p:identity(p) for p in refs+paths}
    stats = dict(hits=0,stored=0,skipped=0,total=len(paths))
    cache = args.cache
    if cache:
        try:
            cache.mkdir(parents=True,exist_ok=True,mode=0o700)
            if cache.is_symlink() or not cache.is_dir():
                cache=None
            version=namespace()
        except OSError:
            cache=None
    library={}
    for path in paths:
        index=None
        if cache:
            key=source_key(path,version)
            file=cache/(key+'.sdi')
            index=load(file,key)
        if index is not None:
            stats['hits']+=1
        else:
            index=engine.build(engine.decode(path))
            if identity(path)!=before[path]:
                raise ValueError('分析期间原片发生变化，请重新反查。')
            saved=False
            if cache:
                try:
                    saved=store(file,key,index)
                    trim(cache)
                except OSError:
                    pass
            stats['stored' if saved else 'skipped']+=1
        library[path]=index
    with args.out.open('x',encoding='utf-8-sig',newline='') as f:
        writer=csv.writer(f)
        writer.writerow(HEADER)
        for ref in refs:
            for source,*record in engine.search(library,engine.decode(ref)):
                writer.writerow((source,ref,*record))
    if any(identity(p)!=s for p,s in before.items()):
        args.out.unlink(missing_ok=True)
        raise ValueError('分析期间有文件发生变化，请重新反查。')
    if args.stats:
        with args.stats.open('x') as f:
            json.dump(stats,f)


if __name__=='__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('--source',nargs='+',required=True)
    parser.add_argument('--reference',nargs='+',required=True,type=Path)
    parser.add_argument('--out',required=True,type=Path)
    parser.add_argument('--cache',type=Path)
    parser.add_argument('--stats',type=Path)
    try:
        trace(parser.parse_args())
    except (ValueError,OSError,subprocess.CalledProcessError) as exc:
        sys.exit(str(exc))
