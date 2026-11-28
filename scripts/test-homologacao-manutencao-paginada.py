#!/usr/bin/env python3
"""Benchmark sintético; exclusivamente serviço local descartável do CI."""
import concurrent.futures as cf
import json, os, re, statistics, subprocess, time, threading
ENV=dict(os.environ,PGHOST="127.0.0.1",PGPORT="5432",PGUSER="postgres",PGDATABASE="ewgest_fixture")
A="00000000-0000-0000-0000-000000000001"
B="00000000-0000-0000-0000-000000000002"
UA="00000000-0000-0000-0000-000000000099"
UB="00000000-0000-0000-0000-000000000098"
def psql(sql,check=True):
    p=subprocess.run(["psql","-X","-qAt","-v","ON_ERROR_STOP=1"],input=sql,text=True,capture_output=True,env=ENV,timeout=120)
    if check and p.returncode: raise RuntimeError(p.stderr)
    return p
def ctx(uid):
    return f"SET test.uid='{uid}'; SET test.perm='yes'; SET statement_timeout='30s';\n"
def stmt(empresa,prev=False,paged=False):
    mes="date_trunc('month',now() AT TIME ZONE 'America/Recife')"
    if prev: mes+=" - interval '1 month'"
    call=f"ew_financeiro_interna.manutencao_consultar_pagina('{empresa}',({mes})::date,50,0)" if paged else f"public.ew_manutencao_conciliar_consultar('{empresa}',({mes})::date)"
    return f"""WITH d AS MATERIALIZED(SELECT {call} j)
SELECT jsonb_array_length(j->'ocorrencias'),j->>'total_centavos',j->>'conciliado_centavos',octet_length(j::text) FROM d;\n"""
def check_rows(rows,expected):
    for row in rows:
        vals=tuple(map(int,row.split("|")))
        if vals[:3]!=expected or vals[3]<=0: raise AssertionError((vals,expected))
    return [int(x.split("|")[3]) for x in rows]
assert check_rows(psql(ctx(UA)+stmt(A,True)).stdout.strip().splitlines(),(1000,2000,0))
denied=psql(ctx(UA)+stmt(B),False)
assert denied.returncode and "Sem acesso" in denied.stderr
denied=psql(ctx(UB)+stmt(A),False)
assert denied.returncode and "Sem acesso" in denied.stderr
print("PASS: mês anterior separado e duas tentativas de acesso cruzado recusadas")
def bench(n,rounds,paged):
    barrier=threading.Barrier(n)
    def worker(i):
        empresa,uid,expected=(A,UA,(10000,10799,800)) if i%4!=3 else (B,UB,(1000,1000,0))
        # Uma conexão por cliente, várias chamadas. psql timing por consulta, sem transferir JSON inteiro.
        barrier.wait(timeout=20)
        p=psql(ctx(uid)+"\\timing on\n"+stmt(empresa,paged=paged)*rounds)
        lines=p.stdout.splitlines()
        rows=[s for s in lines if re.fullmatch(r"\d+\|\d+\|\d+\|\d+",s)]
        times=[float(m.group(1)) for s in lines if (m:=re.search(r"Time: ([0-9.]+) ms",s))]
        assert len(rows)==len(times)==rounds,(len(rows),len(times),p.stdout[:200])
        payloads=check_rows(rows,(50,*expected[1:]) if paged else expected)
        return (empresa,times,payloads)
    start=time.monotonic()
    with cf.ThreadPoolExecutor(max_workers=n) as ex: results=list(ex.map(worker,range(n)))
    elapsed=time.monotonic()-start
    for company in (A,B):
        ts=sorted(t for e,times,_ in results if e==company for t in times)
        sizes=[s for e,_,payload in results if e==company for s in payload]
        if not ts: continue
        p95=ts[max(0,__import__('math').ceil(.95*len(ts))-1)]
        print(json.dumps(dict(modo='paginado' if paged else 'integral',clientes=n,empresa="A" if company==A else "B",consultas=len(ts),p50_ms=round(statistics.median(ts),3),p95_ms=round(p95,3),max_ms=max(ts),json_bytes=max(sizes),duracao_lote_s=round(elapsed,3))))
for paged in (False,True):
    bench(1,10,paged)
    bench(8,10,paged)
print("PASS: 180 consultas comparáveis no mesmo banco, totais íntegros, 8 conexões, p50/p95 e bytes")
