import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
// Funções de apresentação reais, com respostas sintéticas: nenhum RPC ou banco.
const src=readFileSync(new URL('../assets/financeiro-empresarial.js',import.meta.url),'utf8');
const linha=prefix=>{const l=src.split('\n').find(x=>x.startsWith(prefix));assert.ok(l,prefix);return l;};
const fn=n=>{const a=src.indexOf('function '+n+'('),b=src.indexOf('\nfunction ',a+1);assert.ok(a>=0&&b>a,n);return src.slice(a,b);};
const {dreCalcular,resultadoObra,conclusaoObra}=new Function([linha('const cents='),linha('const dreClasses='),fn('dreCalcular'),fn('resultadoObra'),fn('conclusaoObra'),'return {dreCalcular,resultadoObra,conclusaoObra};'].join('\n'))();
// R$2.500 faturados: R$2.000 fabricação, R$500 instalação.
const obra={receita_fabricacao:200000,receita_instalacao:50000,material:20000,industrial:45000,custo_instalacao:15000,despesas:10000,pendencias:0,limite_fab:400000,limite_inst:200000,faturado_fab:200000,faturado_inst:50000,previsao:{material:30000,industrial:50000,instalacao:30000,despesas:10000,data_base:'2026-11-28',conclusao:'2027-01-15'}};
const dre={fabricacao_centavos:200000,instalacao_centavos:50000,material_reconhecido_centavos:20000,classes:{CUSTO_MAO_OBRA:30000,CUSTO_INDIRETO:15000,CUSTO_SERVICOS:15000,DESPESA_ADMIN:10000},manuais:[],materiais:[],reconhecimentos:[{valido:true,valor_centavos:20000}],manuais_pendentes:0,manuais_total:4,reconhecimentos_pendentes:0,materiais_disponiveis_total:1};
const r=resultadoObra(obra),d=dreCalcular(dre);
assert.equal(r.receita,250000);
assert.equal(r.resultado,160000);
assert.equal(r.margem,64);
assert.equal(d.parcial,r.resultado,'mesma base de receitas e custos, sem dupla apropriação');
assert.equal(d.custos,80000);
const proj=conclusaoObra(obra,'2026-11-28');
assert.equal(proj.saldo,350000);
assert.equal(proj.restante,120000);
assert.equal(proj.resultado,390000);
assert.equal(proj.margem,65);
assert.equal(conclusaoObra({...obra,pendencias:1},'2026-11-28').resultado,null);
assert.equal(conclusaoObra(obra,'2026-11-29').resultado,null);
assert.equal(conclusaoObra({...obra,faturado_fab:200001},'2026-11-28').resultado,null);
assert.equal(resultadoObra({...obra,receita_fabricacao:0,receita_instalacao:0}).margem,null);
// O reconhecimento de material inconsistente deve impedir o cálculo.
assert.throws(()=>dreCalcular({...dre,material_reconhecido_centavos:20001}),/não conciliam/);
assert.throws(()=>dreCalcular({...dre,classes:{INEXISTENTE:100}}),/Classe desconhecida/);
// Cancelamento simulado na resposta: material e demais custos só são alterados
// quando o servidor informa a reversão. Não presume estorno físico automático.
const estorno={...obra,receita_instalacao:0,faturado_inst:0};
const dreEstorno={...dre,instalacao_centavos:0};
assert.equal(resultadoObra(estorno).resultado,110000);
assert.equal(dreCalcular(dreEstorno).parcial,110000);
console.log('PASS: conciliação rentabilidade/DRE, projeção, pendências, reconhecimento inconsistente e cancelamento simulado. Sem RPC.');
