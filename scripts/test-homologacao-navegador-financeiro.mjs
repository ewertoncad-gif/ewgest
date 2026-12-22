import fs from 'node:fs';
import path from 'node:path';
const s=fs.readFileSync('assets/financeiro-empresarial.js','utf8');
function recorte(a,b){const i=s.indexOf(a),j=s.indexOf(b,i+a.length);if(i<0||j<i)throw Error('Recorte não encontrado '+a);return s.slice(i,j);}
const real=recorte('const el=id=>','function parseMoney(')+recorte('function table(','function kpi(')+recorte('function kpi(','function capacidadeDocumental(')+recorte('function capacidadeDocumental(','function validate(')+recorte('const drePermitido=','const dreOpcoes=')+recorte('const comprasFinanceiro=','function renderComprasFinanceiro(')+recorte('function renderManutencao(','function planejamentoObra(');
const harness=String.raw`
const assert=(ok,msg)=>{if(!ok)throw Error(msg);};
const tick=()=>new Promise(r=>setTimeout(r,0));
const todayLocal=()=> '2026-11-28';
let nivel=1,revogada='',scope={n:1,id:'A',uid:'u'},state={manutencao_paginada_versao:1},session={access_token:'fixture'},calls=[],held=null;
const temPermissao=k=>k!==revogada&&({
 'financeiro.consultar':[1,2,5,6],'relatorios.financeiros':[1,2,5,6],
 'financeiro.despesas':[1,2,5],'financeiro.faturar':[1,2,5],
 'compras.consultar':[1,2,5],'compras.consultar_valores':[1,2,5],
 'estoque.consultar':[1,2,3,4,6,7],'financeiro.cancelar_despesas':[1,5]
}[k]||[]).includes(nivel);
const valid=(n,id,uid)=>scope.n===n&&scope.id===id&&scope.uid===uid;
const ensureSession=async()=>{};
const gravar=()=>{throw Error('Nenhuma gravação neste ensaio');};
const fixture=(offset=0,limite=50,total=105)=>({
 total_centavos:10500,conciliado_centavos:4000,pendente_centavos:6500,
 paginacao:{offset,limite,total_ocorrencias:total,historico_da_pagina:true},
 ocorrencias:Array.from({length:Math.min(limite,Math.max(0,total-offset))},(_,i)=>({id:'o'+(offset+i),codigo:'ITEM-'+(offset+i),nome:'Ferramenta',custo_centavos:100,situacao:'PENDENTE'})),titulos:[],historico:[]
});
const request=async(url,args)=>{calls.push({url,body:args.body});let o=args.body.p_offset||0;
 if(held){const h=held;held=null;await h.promise;}
 if(url.endsWith('_pagina'))return fixture(o);
 if(url.endsWith('_consultar')){const r=fixture(0,105);delete r.paginacao;return r;}
 throw Error('Endpoint inesperado');
};
const show=()=>{el('mount').innerHTML=renderManutencao();el('mount').querySelector('details').open=true;bindManutencao();};
const submit=()=>el('corpManutMes').dispatchEvent(new Event('submit',{cancelable:true,bubbles:true}));
const change=(e)=>e.dispatchEvent(new Event('change',{bubbles:true}));
(async()=>{
 for(nivel=1;nivel<=8;nivel++){assert(auth()===[1,2,5,6].includes(nivel),'consulta '+nivel);assert((can('PAGAR')&&comprasFinanceiro())===[1,2,5].includes(nivel),'documento '+nivel);assert(drePermitido()===[1,2].includes(nivel),'manutenção '+nivel);}
 nivel=1;show();submit();await tick();
 assert(el('manutResultado').textContent.includes('1–50 de 105'),'primeira');
 assert(el('manutAnterior').disabled,'anterior inicial');
 const total=el('manutResultado').querySelector('.stats').textContent;
 el('manutProxima').click();await tick();assert(el('manutResultado').textContent.includes('51–100 de 105'),'segunda');
 assert(el('manutResultado').querySelector('.stats').textContent===total,'totais globais');
 el('manutProxima').click();await tick();assert(el('manutResultado').textContent.includes('101–105 de 105')&&el('manutProxima').disabled,'última');
 el('manutAtualizar').click();await tick();assert(el('manutResultado').textContent.includes('1–50 de 105'),'atualizar');
 let liberar;held={promise:new Promise(r=>liberar=r)};el('manutProxima').click();await tick();el('manutMes').value='2026-10';change(el('manutMes'));liberar();await tick();assert(el('manutResultado').textContent==='','competência antiga descartada');
 held={promise:new Promise(r=>liberar=r)};submit();await tick();scope={n:2,id:'B',uid:'u'};liberar();await tick();assert(!el('manutProxima'),'empresa antiga descartada');
 show();state={};submit();await tick();assert(calls.at(-1).url.endsWith('_consultar')&&!el('manutProxima'),'servidor antigo');
 state={manutencao_paginada_versao:1};nivel=6;show();const n=calls.length;submit();await tick();assert(calls.length===n,'consulta indevida');
 nivel=1;const f={id:'70000000-0000-0000-0000-000000000001',nome:'Fornecedor <b>teste</b>'};
 el('doc').innerHTML='<select id="corpOrigem"><option>MANUAL</option><option>NOTA_ESTOQUE</option></select><select id="corpTipo"><option>PAGAR</option><option>RECEBER</option></select>'+renderDocumentoIdentificado({versao:1,nfe:true,fornecedores:[f]});
 atualizarIdentidade();assert(!el('corpIdentFornecedor').querySelector('b'),'nome escapado');
 el('corpIdentAtivar').checked=true;atualizarIdentidade();assert(!el('corpIdentFornecedor').disabled,'form habilitado');
 el('corpTipo').value='RECEBER';atualizarIdentidade();assert(el('corpIdentAtivar').disabled&&!el('corpIdentAtivar').checked,'receber desabilitado');
 el('corpTipo').value='PAGAR';revogada='compras.consultar_valores';atualizarIdentidade();assert(el('corpIdentAtivar').disabled,'flag revogada');
 el('doc').innerHTML=renderDocumentoIdentificado(null);assert(!el('corpIdentAtivar'),'capacidade ausente');
 el('result').textContent='PASS: navegador real, 8 níveis simulados, páginas, totais, troca de empresa/competência, servidor antigo e formulário';
})().catch(e=>{el('result').textContent='FAIL: '+e.message;});
`;
const out=path.resolve(process.argv[2]||'tmp-browser');
fs.mkdirSync(out,{recursive:true});
fs.writeFileSync(path.join(out,'test.js'),real+'\n'+harness);
fs.writeFileSync(path.join(out,'index.html'),'<!doctype html><html lang="pt-BR"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><meta http-equiv="Content-Security-Policy" content="default-src \'none\'; script-src \'self\'; style-src \'unsafe-inline\'"><style>.hidden{display:none}.finTableWrap{overflow:auto} body{font:16px system-ui}</style><div id="mount"></div><div id="doc"></div><pre id="result">PENDENTE</pre><script src="test.js"></script></html>');
