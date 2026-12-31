"""Generate per-preset mobile assets without bundling desktop engine code."""
import argparse, gzip, json, shutil, sys, tempfile
from pathlib import Path

ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'portable/macos'))
from rules import compile_rules

def prepare(cache,out):
    out.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        res=Path(tmp)
        compile_rules(cache,res)
        obj=json.loads((res/'routing.json').read_bytes())
        extra=json.dumps(obj.pop('enhanced'),ensure_ascii=False,separators=(',',':')).encode()
        (out/'enhanced.json.gz').write_bytes(gzip.compress(extra,mtime=0))
        for name,p in obj['profiles'].items():
            rows=p.pop('rules')
            for row in rows:
                row['values']=obj['sets'][row.pop('key')]
            raw=json.dumps(rows,ensure_ascii=False,separators=(',',':')).encode()
            (out/(name+'.json.gz')).write_bytes(gzip.compress(raw,mtime=0))
        del obj['sets']
        (out/'index.json').write_text(json.dumps(obj,ensure_ascii=False),encoding='utf-8')
        for path in (res/'licenses').iterdir():shutil.copyfile(path,out/path.name)
if __name__=='__main__':
    args=argparse.ArgumentParser()
    args.add_argument('--cache',type=Path,default=ROOT/'build/core-archives/routing')
    args.add_argument('--out',type=Path,default=ROOT/'assets/linkrocket_rules')
    opt=args.parse_args()
    prepare(opt.cache,opt.out)
