import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import vm from 'node:vm';
import {webcrypto} from 'node:crypto';
const read=path=>readFileSync(new URL('../'+path,import.meta.url),'utf8');
const html=read('app.html');
const fn=html.slice(html.indexOf('async function atualizarAposEstorno('),html.indexOf('async function confirmReleaseCancelAll('));
const element=()=>({value:'',children:[],append(x){this.children.push(x)},replaceChildren(){this.children=[]},
 classList:{hidden:false,contains(){return this.hidden},add(){this.hidden=true},toggle(_,v){this.hidden=v}}});
const nodes={},node=id=>nodes[id]??=element(),views=[],calls=[];
const check={obra_id:'A',nome:'Teste',codigo:'01',resumo:{liberacoes:2,saidas_producao:0}};
const ctx=vm.createContext({node,document:{createElement:element},window:{confirm:()=>true,prompt:()=>'Teste'},crypto:webcrypto,
 manageWorksUndoMode:true,workDeleteSubmitting:false,workDeleteRequestId:0,workDeleteInspection:check,workDeleteOperationId:null,
 currentCompany:{id:'E'},retornoSaidaObra:null,modoObrasPermitido:()=>true,temPermissao:()=>true,escapeHTML:String,
 session:{access_token:'mock'},ensureSession:async()=>{},atualizarEstadoExclusaoObra(){},
 setView:view=>{views.push(view);node('manageWorks').classList.hidden=view!=='manageWorks'},
 loadPanel:async options=>views.push(options?.manterTela?'refresh':'normal'),
 abrirGerenciamentoObras:()=>views.push('lista'),inspecionarExclusaoObra:async id=>{views.push(id);ctx.workDeleteInspection=check},
 request:async (url,opt)=>calls.push([url,opt.body])});
vm.runInContext(fn+read('assets/estorno-documentos-obra.js'),ctx);
node('manageWorksSelect').value='A';
for(const origem of ['manageWorks','detail','romaneiosPage']){
 node('manageWorks').classList.hidden=origem!=='manageWorks';
 ctx.retornoSaidaObra=origem==='manageWorks'?null:'A';
 assert.equal(await ctx.atualizarAposEstorno('A','Feito'),true);
 assert.deepEqual(views.splice(0),['manageWorks','refresh','lista','A']);
}
node('manageWorks').classList.hidden=true;
ctx.retornoSaidaObra=null;
assert.equal(await ctx.atualizarAposEstorno('A','Feito'),false);
assert.deepEqual(views.splice(0),['normal']);
node('manageWorks').classList.hidden=false;
const data={
 ew_compras_solicitacoes:[{id:'s',status:'ABERTA'}],
 ew_compras_cotacoes:[{id:'q',solicitacao_id:'s',status:'ABERTA'}],
 ew_compras_pedidos:[{id:'p',numero:1,status:'ABERTO'}],
 ew_compras_transferencias:[{id:'t',estornado_em:null}],
 ew_obra_despesas:[{id:'d',status:'aprovada'}],
 ew_obra_faturamentos:[{id:'f',status:'emitido'}]
};
ctx.apiGet=async(t,p)=>{assert.equal(p.empresa_id,'eq.E');return data[t]||[]};
const refresh=()=>ctx.window.ewPendenciasObra(check,'E',ctx.workDeleteRequestId);
const actions=()=>node('workUndoRows').children.map(x=>x.children[0]);
await refresh();
assert.equal(actions().length,6);
assert.match(node('workUndoChecks').innerHTML,/Liberações ativas.*<strong>2/);
const pedido=actions().find(b=>b.textContent==='Cancelar pedido');
node('manageWorksSelect').value='B';await pedido.onclick();assert.equal(calls.length,0);
node('manageWorksSelect').value='A';await pedido.onclick();
assert.equal(calls[0][1].p_pedido_id,'p');assert.equal(views.pop(),'A');
data.ew_compras_recebimentos=[{id:'r',pedido_id:'p'}];await refresh();
assert.ok(actions().some(b=>b.textContent==='Estornar recebimento'));
assert.ok(!actions().some(b=>b.textContent==='Cancelar pedido'));
ctx.apiGet=async()=>[];await refresh();
assert.equal(actions().length,0);assert.ok(node('workUndoDocuments').classList.hidden);
ctx.temPermissao=()=>false;await refresh();assert.match(node('workUndoChecks').innerHTML,/Sem acesso/);
ctx.temPermissao=()=>true;ctx.apiGet=async()=>{throw Error('offline')};await refresh();
assert.match(node('workUndoChecks').innerHTML,/Não foi possível conferir/);
console.log('OK: estorno na mesma obra, origem, autorizações, documentos e falha de consulta.');
