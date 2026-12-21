import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const app=readFileSync(new URL('../app.html',import.meta.url),'utf8');
const sql=readFileSync(new URL('../database/proposals/20261126_reconhecimento_cem_descricao_exata.sql',import.meta.url),'utf8');
const extract=(a,b)=>app.slice(app.indexOf(a),app.indexOf(b,app.indexOf(a)));
assert.ok(app.includes('id="recognitionScopeWork" checked'));
assert.ok(app.includes('id="recognitionScopeFuture"'));
assert.ok(app.includes("node('recognitionScopeFuture').checked=false"));
assert.ok(app.includes("p_reconhecer_futuras:node('recognitionScopeFuture').checked"));
assert.ok(app.includes('ew_desativar_regra_cem'));
const make=new Function(extract('function validarReconhecimento(){','function fecharConferenciaTipologia(){')+
extract('async function confirmarReconhecimentoTipologia(){','function renderModulacoesCadastradas(){')+
"\n const nodes=new Map();\n const node=id=>{if(!nodes.has(id))nodes.set(id,{value:'',checked:false,disabled:false,textContent:''});return nodes.get(id);};\n let recognitionPendingItem={id:'e'},typologyCatalog=[{id:'t',codigo:'T'}],modulationCatalog=[{id:'m'}],divergence=true,calls=[];\n const diferencaNoReconhecimento=()=>divergence,ensureSession=async()=>{},session={access_token:'fake'};\n const request=async(url,opts)=>{calls.push([url,opts.body]);return {numero_variacao:2,codigo_interno:'MOD2',esquadrias_classificadas:1,regra_autorizada:opts.body.p_reconhecer_futuras};};\n const fecharConferenciaTipologia=()=>{},loadPanel=async()=>{},renderTypologiesAdmin=()=>{},setView=()=>{},abrirPendenciasObra=()=>{},avisoConflitoReconhecimento=()=>'';\n return {node,validarReconhecimento,confirmarReconhecimentoTipologia,calls,div:v=>divergence=v};\n")();
make.node('recognitionTarget').value='t';
make.node('recognitionModulation').value='__CRIAR__';
make.node('recognitionModDescription').value='Descrição exata';
make.validarReconhecimento();
assert.equal(make.node('recognitionConfirm').disabled,true);
make.node('recognitionApproval').checked=true;
make.validarReconhecimento();
assert.equal(make.node('recognitionConfirm').disabled,true,'exige aceitar divergência');
make.node('recognitionDivergence').checked=true;
make.validarReconhecimento();
assert.equal(make.node('recognitionConfirm').disabled,false,'quantidade de módulos é opcional');
await make.confirmarReconhecimentoTipologia();
assert.equal(make.calls[0][1].p_reconhecer_futuras,false);
make.node('recognitionScopeFuture').checked=true;
await make.confirmarReconhecimentoTipologia();
assert.equal(make.calls[1][1].p_reconhecer_futuras,true);
assert.equal(make.calls[1][1].p_confirmar_divergencia,true);
make.node('recognitionModCount').value='1.5';
make.validarReconhecimento();assert.equal(make.node('recognitionConfirm').disabled,true);
make.node('recognitionModulation').value='m';
make.validarReconhecimento();assert.equal(make.node('recognitionConfirm').disabled,false);
for(const token of ["CREATE UNIQUE INDEX regras_cem_uma_ativa","r.empresa_id=p_empresa_id","COLLATE \"C\"","a.modulacao_id<>r.modulacao_id","e.modulacao_id<>r.modulacao_id","AND r.ativo","ew_pode(v_item.empresa_id,'cadastros.editar')","ew_pode(p_empresa_id,'obras.importar')","NEW.reconhecimento_regra_cem_id IS DISTINCT FROM OLD.reconhecimento_regra_cem_id","INSERT INTO ew_tipologias_interna.aplicacoes_cem","REVOKE ALL ON SCHEMA ew_tipologias_interna","ENABLE ROW LEVEL SECURITY","ew_buscar_regra_cem(p_empresa_id,v_descricao,v_modulos)"]){
 assert.ok(sql.includes(token),'Contrato SQL ausente: '+token);
}
console.log('Reconhecimento CEM: autorização, divergência, escopo e contratos SQL aprovados.');

const conflito=new Function('elements','modulationCatalog','typologyCatalog','codigoVariacaoTecnica',extract('function variacoesJaAssociadas(item){','function atualizarOpcoesModulacao(){')+'return {variacoesJaAssociadas,avisoConflitoReconhecimento};')([{descricao:'MÓDULO JANELA',modulacao_id:'m1'},{descricao:'MÓDULO JANELA',modulacao_id:null},{descricao:'módulo janela',modulacao_id:'m2'}],[{id:'m1',tipologia_principal_id:'t1'}],[{id:'t1',codigo:'WINFAC-JCR203'}],()=> 'WINFAC-JCR203-01');
assert.deepEqual(conflito.variacoesJaAssociadas({descricao:'MÓDULO JANELA'}),['m1']);
assert.ok(conflito.avisoConflitoReconhecimento({descricao:'MÓDULO JANELA'},'m2').includes('WINFAC-JCR203-01'));
assert.equal(conflito.avisoConflitoReconhecimento({descricao:'MÓDULO JANELA'},'m1'),'');

// Executa o seletor real com opções simuladas, verificando ordem e padrão seguro.
const montarSeletor=new Function('typologyCatalog','modulationCatalog','recognitionPendingItem','elements','node','document','normalizarReconhecimento','codigoVariacaoTecnica','proximoSufixoVisual','renderizarCamposModulacao','renderListaDescritiva',extract('function linhasConfiguracoes(t,mods,item){','let recognitionTargetRows=[];')+extract('function modulacoesDaTipologia(t){','function renderizarCamposModulacao(){')+'return atualizarOpcoesModulacao;');
function simularSeletor(mods,descricao,anteriores=[]){
 const ns=new Map(),doc={createElement:()=>({value:'',textContent:''})};
 const n=id=>{if(!ns.has(id))ns.set(id,{value:'',children:[],replaceChildren(){this.children=[];},append(o){this.children.push(o);}});return ns.get(id);};
 n('recognitionTarget').value='t';
 montarSeletor([{id:'t',codigo:'WINFAC-JCR203'}],mods,{descricao},anteriores,n,doc,v=>String(v||'').toUpperCase(),(t,m)=>t.codigo+'-'+String(m.numero_variacao).padStart(2,'0'),()=> 'WINFAC-JCR203-03',()=>{},(id,rows)=>{n(id).rows=rows;})();
 return n('recognitionModulation');
}
const m1={id:'m1',tipologia_principal_id:'t',numero_variacao:1,descricao:'DIFERENTE'};
const m2={id:'m2',tipologia_principal_id:'t',numero_variacao:2,descricao:'OUTRA'};
const unico=simularSeletor([m1],'CEM');assert.equal(unico.value,'m1');assert.equal(unico.rows[0].code,'Usar existente: WINFAC-JCR203-01');assert.equal(unico.rows[0].description,'DIFERENTE');assert.equal(unico.rows[1].value,'__CRIAR__');
assert.equal(simularSeletor([m1,m2],'CEM').value,'');
assert.equal(simularSeletor([m1,m2],'OUTRA').value,'m2');
assert.equal(simularSeletor([m1,m2],'CEM',[{descricao:'CEM',modulacao_id:'m1'}]).value,'m1');
assert.equal(simularSeletor([],'CEM').value,'__CRIAR__');

const duas=simularSeletor([m1,m2],'OUTRA');
assert.equal(duas.rows[0].value,'m2');assert.ok(duas.rows[0].meta.includes('Descrição exata'));
assert.equal(duas.rows.at(-1).value,'__CRIAR__');
assert.equal(simularSeletor([m1,m2],'OUTRA',[{descricao:'OUTRA',modulacao_id:'m1'}]).value,'','Conflito histórico exige escolha');
const nodes=new Map();
const el=()=>({children:[],append(...els){this.children.push(...els);},replaceChildren(){this.children=[];},addEventListener(type,fn){this.listener=fn;}});
const node=id=>{if(!nodes.has(id))nodes.set(id,el());return nodes.get(id);};
const render=new Function('node','document','normalizarReconhecimento','Event',extract("function renderListaDescritiva(selectId,rows,query=''){",'function linhasConfiguracoes(t,mods,item){')+'return renderListaDescritiva;')(node,{createElement:el},v=>String(v||'').toUpperCase(),class{});
node('sel').value='a';node('sel').dispatchEvent=()=>{};
const long='GRADIL 6 MÓDULO(S) - COM VIDRO - UNIVERSAL - HYDRO '.repeat(6);
render('sel',[{value:'a',code:'A-01',description:long},{value:'b',code:'B-02',description:'OUTRA'}]);
assert.equal(node('selChoices').children[0].children[1].children[1].textContent,long,'Descrição integral, sem truncamento');
assert.equal(node('selChoices').children[0].children[0].checked,true);
const radio=node('selChoices').children[1].children[0];radio.checked=true;radio.listener();assert.equal(node('sel').value,'b');
render('sel',[{value:'a',code:'A-01',description:long},{value:'b',code:'B-02',description:'OUTRA'}],'GRADIL');assert.equal(node('selChoices').children.length,2,'Busca preserva seleção');

{
 const simples=new Function('typologyCatalog','modulationCatalog',
  'const modulacoesDaTipologia=()=>modulationCatalog,avisoConflitoReconhecimento=()=>"",classificarTipoTipologia=()=>"janela",descricaoAdaptadaModulos=()=>null,quantidadeModulosExpressa=()=>null;'+
  extract('function associacaoSimples(', 'function mostrarResumoAssociacao(')+'return associacaoSimples;');
 const item={descricao:'JANELA DE CORRER',codigo:'EA2',rotulo_tipologia_relatorio:'GOLS-JCR200'};
 const t={id:'t',codigo:item.rotulo_tipologia_relatorio,descricao:item.descricao};
 const m={id:'m',tipologia_principal_id:t.id,descricao:item.descricao};
 assert.ok(simples([t],[m])(item,t,m));
 assert.ok(!simples([t],[m,{...m,id:'outro'}])(item,t,m));
 assert.ok(!simples([t],[m])({...item,descricao:'JANELA'},t,m));
 assert.ok(!simples([t],[m])({...item,quantidade_modulos:2},t,{...m,quantidade_modulos:3}));
}

// Casos específicos: SPLITNATV02, EA2 e EA5 da ESSENCE, famílias com múltiplas modulações e prevenção de duplicidade.
{
 const engine=new Function('typologyCatalog','modulationCatalog','elements',
  'const classificarTipoTipologia=x=>/SPLIT/i.test(x.descricao)?"SPLIT":/GRADIL/i.test(x.descricao)?"GRADIL":"JANELA";'+
  'const codigoVariacaoTecnica=(t,m)=>t.codigo+"-"+String(m.numero_variacao).padStart(2,"0");'+
  extract('function normalizarReconhecimento(s){','function sugerirPorDescricao(')+
  extract('function quantidadeModulosExpressa(descricao){','function atualizarTelaDiferenca(){')+
  extract('function modulacoesDaTipologia(t){','function atualizarOpcoesModulacao(){')+
  extract('function descricaoAdaptadaModulos(descricao,quantidade){','function estadoAdaptacaoReconhecimento(){')+
  extract('function associacaoSimples(item,t,m){','function mostrarResumoAssociacao(')+
  'return {normalizarDescricaoEquivalente,encontrarModulacaoEquivalente,identificarCorrespondenciaAutomatica,decidirAdaptacaoModulos,associacaoSimples};');

 const tSplit={id:'t-split',codigo:'SPLITNATV02',descricao:'SPLIT NATURAL 2 MÓDULO(S) - VENEZIANA'};
 const mSplit2={id:'m-split-2',tipologia_principal_id:'t-split',numero_variacao:1,descricao:'SPLIT NATURAL 2 MÓDULO(S) - VENEZIANA',quantidade_modulos:2};
 const mSplit3={id:'m-split-3',tipologia_principal_id:'t-split',numero_variacao:2,descricao:'SPLIT NATURAL 3 MÓDULO(S) - VENEZIANA',quantidade_modulos:3};
 const tEss={id:'t-ess',codigo:'ESS-GRD01',descricao:'GRADIL ESSENCE 2 MÓDULO(S) - LINHA GOLD'};
 const mEss2={id:'m-ess-2',tipologia_principal_id:'t-ess',numero_variacao:1,descricao:'GRADIL ESSENCE 2 MÓDULO(S) - LINHA GOLD',quantidade_modulos:2};
 const mEss5={id:'m-ess-5',tipologia_principal_id:'t-ess',numero_variacao:2,descricao:'GRADIL ESSENCE 5 MÓDULO(S) - LINHA GOLD',quantidade_modulos:5};

 const api=engine([tSplit,tEss],[mSplit2,mSplit3,mEss2,mEss5],[]);

 // SPLITNATV02: equivalência de caixa/acento/plural encontra mSplit2 mesmo com 2 variações na família
 const splitMatch=api.identificarCorrespondenciaAutomatica({codigo:'ESQ1',rotulo_tipologia_relatorio:'splitnatv02',descricao:'Split Natural 2 Modulos - Veneziana'});
 assert.equal(splitMatch?.tipologia.id,'t-split','SPLITNATV02 deve casar por código+descrição equivalentes');
 assert.equal(splitMatch?.modulacao.id,'m-split-2','SPLITNATV02 deve selecionar a modulação de 2 módulos sem duplicar');

 // ESSENCE EA2 e EA5: código local EA isolado NUNCA casa; com código técnico real ou tipologia_id já vinculada casa na modulação certa
 assert.equal(api.identificarCorrespondenciaAutomatica({codigo:'EA2',rotulo_tipologia_relatorio:'EA2',descricao:'GRADIL ESSENCE 2 MODULOS - LINHA GOLD'}),null,'EA2 local nunca pode casar sozinho');
 assert.equal(api.identificarCorrespondenciaAutomatica({codigo:'EA5',rotulo_tipologia_relatorio:'EA5',descricao:'GRADIL ESSENCE 5 MODULO(S) - LINHA GOLD'}),null,'EA5 local nunca pode casar sozinho');

 const ea2Auto=api.identificarCorrespondenciaAutomatica({codigo:'EA2',rotulo_tipologia_relatorio:'ESS-GRD01',descricao:'GRADIL ESSENCE 2 MODULOS - LINHA GOLD'});
 assert.equal(ea2Auto?.modulacao.id,'m-ess-2','EA2 ESSENCE com código técnico equivalente vincula a m-ess-2');

 const ea5ComTip=api.identificarCorrespondenciaAutomatica({codigo:'EA5',tipologia_id:'t-ess',descricao:'GRADIL ESSENCE 5 MODULOS - LINHA GOLD'});
 assert.equal(ea5ComTip?.modulacao.id,'m-ess-5','EA5 ESSENCE já ligada à tipologia vincula automaticamente a m-ess-5');

 // Quantidade de módulos diferente não casa nem duplica
 assert.equal(api.identificarCorrespondenciaAutomatica({codigo:'ESQ9',rotulo_tipologia_relatorio:'SPLITNATV02',descricao:'SPLIT NATURAL 4 MÓDULO(S) - VENEZIANA'}),null);

 // Decidir adaptação reutiliza existente equivalente sem criar duplicidade
 const adapt=api.decidirAdaptacaoModulos(tEss.descricao,5,[mEss2,mEss5],'GRADIL ESSENCE 5 MODULOS - LINHA GOLD');
 assert.equal(adapt.existente?.id,'m-ess-5','Adaptação de modulação deve reutilizar m-ess-5 existente');
 assert.equal(adapt.ambiguo,false);

 // Ambiguidade real (duas modulações equivalentes na família) bloqueia vínculo automático
 const apiDup=engine([tSplit],[mSplit2,{...mSplit2,id:'m-split-dup',numero_variacao:3,descricao:'SPLIT NATURAL 2 MODULOS - VENEZIANA'}],[]);
 assert.equal(apiDup.identificarCorrespondenciaAutomatica({codigo:'ESQ1',rotulo_tipologia_relatorio:'SPLITNATV02',descricao:'SPLIT NATURAL 2 MÓDULO(S) - VENEZIANA'}),null,'Duplicidade na família deve bloquear vínculo automático');
 console.log('OK CEM equivalência: SPLITNATV02, EA2/EA5 ESSENCE, famílias múltiplas e bloqueio de duplicidade aprovados.');
}
