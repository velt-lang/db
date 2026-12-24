"""count.py <outdir> <backend> [workload...]: Ir per op = (Ir of a run with N ops - with 0) / N, client process only.
Every run uses the same ROWS, so for insert_tx the two runs differ in ROWS instead."""
import subprocess,sys,re,os,json,collections
ROOT=os.path.abspath(os.path.dirname(os.path.abspath(__file__))+"/../.."); out=sys.argv[1]; b=sys.argv[2]; only=sys.argv[3:]
os.makedirs(out,exist_ok=True)
W={
 # name: (index of argument, base args, n)
 'sqlite':{'args':[20000,0,0,0],'w':{'insert_tx':(0,20000),'point_select':(1,20000),'range_select':(2,1000),'insert_autocommit':(3,2000)}},
 'postgres':{'args':[2000,0,0,0,0],'w':{'insert_tx':(0,2000),'point_select':(1,4000),'range_select':(2,1000),'pool_select_8':(3,4000),'pool_select_64':(4,4000)}},
 'redis':{'args':[1000,0,0,0,0,0],'w':{'set_seq':(1,4000),'get_seq':(2,4000),'pipeline_set':(3,40000),'pipeline_get':(4,40000),'concurrent_get':(5,8000)}},
}[b]
impls={'Velt':[f'{ROOT}/target/bench-counts/{b}'],'Rust':[f'{ROOT}/target/bench-counts/rust/release/{b}']}
if b!='sqlite': impls['Rust ct']=[f'{ROOT}/target/bench-counts/rust/release/{b}','CT']
def run(cmd,args,tag):
    f=f'{out}/{b}-{tag}.cg'
    ct=cmd[1:]==['CT']
    c=['valgrind','--tool=callgrind','--fair-sched=yes',f'--callgrind-out-file={f}']+cmd[:1]+[str(a) for a in args]+(['current'] if ct else [])
    p=subprocess.run(c,capture_output=True,text=True)
    if p.returncode: raise SystemExit((tag,p.returncode,p.stderr[-2000:]))
    ir=int(re.search(r'Collected : (\d+)',p.stderr).group(1))
    t=subprocess.run(['callgrind_annotate','--threshold=100','--auto=no','--show-percs=no',f],capture_output=True,text=True).stdout
    fn=collections.Counter()
    for l in t.splitlines():
        m=re.match(r'\s*([\d,]+)\s+(\S.*)$',l)
        if m and 'PROGRAM TOTALS' not in l:
            name=re.sub(r' \[.*\]$','',m.group(2)); name=re.sub(r'^[^ ]*?:(?=[^:])','',name,count=1)
            fn[name]+=int(m.group(1).replace(',',''))
    checks={l.split()[1]:l.split()[2:4] for l in p.stdout.splitlines() if l.startswith('RESULT')}
    return ir,fn,checks
# The counts don't depend on load; the clients of servers run one at a time all the same.
from concurrent.futures import ThreadPoolExecutor
jobs=[]
for impl,cmd in impls.items():
    for w,(i,n) in W['w'].items():
        if only and w not in only: continue
        a=list(W['args']); z=list(a)
        if w=='insert_tx': a[0]=n; z[0]=2*n
        else: z[i]=n
        for x in (a,z):
            if (impl,cmd,tuple(x)) not in jobs: jobs.append((impl,cmd,tuple(x)))
with ThreadPoolExecutor(4 if b=='sqlite' else 1) as ex:
    done=dict(zip([(j[0],j[2]) for j in jobs],ex.map(lambda j: run(j[1],j[2],j[0].replace(' ','')+'-'+'_'.join(map(str,j[2]))),jobs)))
res={}
for impl,cmd in impls.items():
    base={}
    def go(args,impl=impl,cmd=cmd,base=base):
        return done[impl,tuple(args)]
    for w,(i,n) in W['w'].items():
        if only and w not in only: continue
        a=list(W['args']); z=list(a)
        if w=='insert_tx': a[0]=n; z[0]=2*n   # N rows against 2N rows, so that the table exists in both
        else: z[i]=n
        x,y=go(a),go(z)
        d=y[1].copy(); d.subtract(x[1])
        res.setdefault(w,{})[impl]=dict(ir=(y[0]-x[0])/n,fn={k:v/n for k,v in d.most_common(60)},check=y[2][f'{b}.{w}'])
json.dump(res,open(f'{out}/{b}.json','w'),indent=1)
for w,r in res.items():
    assert len({tuple(v['check']) for v in r.values()})==1,(w,{k:v['check'] for k,v in r.items()})
    print(w,' '.join(f"{k}={v['ir']:,.0f}" for k,v in r.items()),f"ratio={r['Velt']['ir']/r['Rust']['ir']:.2f}",flush=True)
