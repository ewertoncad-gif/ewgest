import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {fileURLToPath} from 'node:url';
import vm from 'node:vm';

const html=readFileSync(fileURLToPath(new URL('../app.html',import.meta.url)),'utf8');
const start=html.indexOf('function renderGerenciamentoObras(){');
const end=html.indexOf('function abrirGerenciamentoObras(){',start);
assert.ok(start>0&&end>start,'Localizar renderizador de gerenciamento de obras');
const helperStart=html.indexOf('function obrasParaGerenciamento(){');
const helperEnd=html.indexOf('function abrirEstornoObra(){',helperStart);
assert.ok(helperStart>0&&helperEnd>helperStart);
const render=html.slice(helperStart,helperEnd)+html.slice(start,end);

assert.match(html,/cancelado_em:'is.null'/,'O histórico é carregado somente com liberações ativas');
assert.match(render,/const liberacoesAtivas=releaseHistory\.filter\(h=>ids\.has\(h\.esquadria_id\)\)\.length/);
assert.match(render,/const podeCancelarLiberacoes=liberacoesAtivas>0/);
assert.match(render,/disabled title="Esta obra não possui liberações ativas para cancelar/);

const root={
 innerHTML:'',value:'',
 querySelectorAll:()=>[],
};
const context={
 manageWorksUndoMode:false,workDeleteSubmitting:false,
 shipmentHistory:[{esquadria_id:'ea-uma'}],dispatchReady:true,romaneioLoadError:'',
 romaneios:[{obra_id:'obra-uma',status:'emitido'}],modoObrasPermitido:()=>true,
 renderDetail:w=>{context.opened=w.id;},
 works:[
  {id:'obra-zero',nome:'OBRA SEM LIBERAÇÕES',codigo:'CEM-ZERO'},
  {id:'obra-uma',nome:'OBRA UMA LIBERAÇÃO',codigo:'CEM-UM'},
  {id:'obra-duas',nome:'OBRA DUAS LIBERAÇÕES',codigo:'CEM-DOIS'},
 ],
 elements:[
  {id:'ea-zero',obra_id:'obra-zero'},
  {id:'ea-uma',obra_id:'obra-uma'},
  {id:'ea-duas-a',obra_id:'obra-duas'},
  {id:'ea-duas-b',obra_id:'obra-duas'},
 ],
 releaseHistory:[
  {esquadria_id:'ea-uma',quantidade:1},
  {esquadria_id:'ea-duas-a',quantidade:2},
  {esquadria_id:'ea-duas-b',quantidade:1},
 ],
 node:()=>root,
 temPermissao:()=>true,canAdministrate:()=>true,
 escapeHTML:x=>String(x),
};
vm.createContext(context);
vm.runInContext(render,context);
context.renderGerenciamentoObras();

function inspect(nome){
 const parts=root.innerHTML.split('<div class="manufacturerLine" style="gap:14px">').slice(1);
 assert.equal(parts.length,3,'Cada obra deve ocupar uma linha');
 const row=parts.find(x=>x.includes('<strong>'+nome+'</strong>'));
 assert.ok(row,'Obra não encontrada: '+nome);
 const btn=row.match(/<button type="button" class="btn secondary releaseCancellationButton" data-work-cancel-releases="([^"]+)"([^>]*)>([^<]+)<\/button>/);
 assert.ok(btn,'Botão não encontrado: '+nome);
 assert.match(row,/data-work-review="[^"]+"/,'Verificar exclusão deve continuar disponível');
 return {html:row,id:btn[1],attrs:btn[2],label:btn[3]};
}

let zero=inspect('OBRA SEM LIBERAÇÕES');
assert.equal(zero.id,'obra-zero');
assert.match(zero.html,/Liberações ativas: 0/);
assert.equal(zero.label,'Cancelar liberações (0)');
assert.match(zero.attrs,/\bdisabled\b/);
assert.match(zero.attrs,/não possui liberações ativas/);

let uma=inspect('OBRA UMA LIBERAÇÃO');
assert.equal(uma.id,'obra-uma');
assert.match(uma.html,/Liberações ativas: 1/);
assert.equal(uma.label,'Cancelar liberações (1)');
assert.doesNotMatch(uma.attrs,/\bdisabled\b/);

let duas=inspect('OBRA DUAS LIBERAÇÕES');
assert.equal(duas.id,'obra-duas');
assert.match(duas.html,/Liberações ativas: 2/);
assert.equal(duas.label,'Cancelar liberações (2)');
assert.doesNotMatch(duas.attrs,/\bdisabled\b/);

// Ao cancelar ou criar uma liberação e recarregar o painel, o botão
// precisa refletir a contagem atual, sem exigir mudança de tela.
context.releaseHistory=[];
context.renderGerenciamentoObras();
for(const nome of context.works.map(w=>w.nome)){
 const b=inspect(nome);
 assert.equal(b.label,'Cancelar liberações (0)');
 assert.match(b.attrs,/\bdisabled\b/);
}
context.releaseHistory=[{esquadria_id:'ea-zero',quantidade:1}];
context.renderGerenciamentoObras();
zero=inspect('OBRA SEM LIBERAÇÕES');
assert.equal(zero.label,'Cancelar liberações (1)');
assert.doesNotMatch(zero.attrs,/\bdisabled\b/);
assert.equal(inspect('OBRA UMA LIBERAÇÃO').label,'Cancelar liberações (0)');

console.log('OK v46.12: contador 0/1/2 por obra, disabled somente com zero e recálculo após refresh.');

// O modo de estorno restringe o renderizador à obra explicitamente selecionada.
context.manageWorksUndoMode=true;
root.value='obra-uma';context.renderGerenciamentoObras();
assert.equal(root.innerHTML.split('<div class="manufacturerLine" style="gap:14px">').length-1,1);
assert.ok(root.innerHTML.includes('OBRA UMA LIBERAÇÃO'));
assert.ok(!root.innerHTML.includes('OBRA SEM LIBERAÇÕES'));
root.value='';context.renderGerenciamentoObras();assert.ok(root.innerHTML.includes('Selecione a obra'));

context.releaseHistory=[{esquadria_id:'ea-uma',quantidade:1}];
let click;
root.querySelectorAll=selector=>selector==='[data-work-undo-shipments]'?
 [{dataset:{workUndoShipments:'obra-uma'},addEventListener:(_,fn)=>{click=fn;}}]:[];
root.value='obra-uma';
context.renderGerenciamentoObras();
assert.match(root.innerHTML,/data-work-undo-shipments="obra-uma">Estornar saída para obra \(1\)[\s\S]*data-work-cancel-releases/);
click();
assert.equal(context.opened,'obra-uma');
assert.equal(context.retornoSaidaObra,'obra-uma');
assert.equal(context.detailMode,'shipmentUndo');
context.temPermissao=p=>p!=='romaneios.cancelar';
context.renderGerenciamentoObras();
assert.match(root.innerHTML,/data-work-undo-shipments="obra-uma" disabled/);
context.romaneios[0].status='cancelado';
context.renderGerenciamentoObras();
assert.match(root.innerHTML,/data-work-undo-shipments="obra-uma">/);
root.value='obra-zero';
context.renderGerenciamentoObras();
assert.doesNotMatch(root.innerHTML,/data-work-undo-shipments/);
root.value='obra-uma';
context.shipmentHistory=[];
context.releaseHistory=[{esquadria_id:'ea-uma'},{esquadria_id:'ea-uma'}];
context.renderGerenciamentoObras();
assert.doesNotMatch(root.innerHTML,/data-work-undo-shipments/);
assert.match(root.innerHTML,/Cancelar liberações \(2\)[\s\S]*Verificar exclusão/);
context.temPermissao=()=>true;
context.romaneios[0].status='emitido';
context.renderGerenciamentoObras();
assert.match(root.innerHTML,/data-work-undo-shipments="obra-uma">Estornar saída para obra<\/button>/);
context.romaneios[0].status='cancelado';
context.dispatchReady=false;
context.renderGerenciamentoObras();
assert.match(root.innerHTML,/data-work-undo-shipments="obra-uma" disabled/);
context.dispatchReady=true;
context.shipmentHistory=[{esquadria_id:'ea-uma'}];
context.renderGerenciamentoObras();
assert.match(root.innerHTML,/data-work-undo-shipments="obra-uma">Estornar saída para obra \(1\)/);

context.shipmentHistory=[];
context.releaseHistory=[];
context.renderGerenciamentoObras();
assert.doesNotMatch(root.innerHTML,/data-work-cancel-releases|data-work-undo-shipments/);
assert.match(root.innerHTML,/Verificar exclusão/);
