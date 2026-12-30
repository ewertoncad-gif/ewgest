// Importação exclusivamente cadastral, sem dados operacionais da obra.
(()=>{
'use strict';
const $=node,esc=escapeHTML,norm=cemNome,desc=cemNormalizarDescricao;
const tipos={tipologia:'Esquadrias',perfil:'Perfis',acessorio:'Acessórios'};
const ativo=()=>$('cemModoCatalogo').checked;
const autorizado=()=>canAdministrate()&&['obras.importar','cadastros.consultar','cadastros.editar'].every(f=>temPermissao(f));
const intro=$('cemPageIntro').textContent;
let linhas=[],empresa=null,banco=null,pagina=0,geracao=0,gravando=false,operacao=null,concluido=false;
const porPagina=20;
const chave=x=>JSON.stringify([x.tipo,x.tipo==='tipologia'?'':norm(x.fabricante),norm(x.codigo)]);
const similar=x=>JSON.stringify([x.tipo,x.tipo==='tipologia'?'':norm(x.fabricante),desc(x.descricao)]);
function preparar(r){
 const lista=[],unicos=new Map();
 function incluir(d,origem){
  const k=JSON.stringify(d);
  if(!unicos.has(k)){
   const row={d,origens:new Set(),marcado:false,revisado:false,idx:lista.length};
   lista.push(row);unicos.set(k,row);
  }
  if(origem)unicos.get(k).origens.add(origem);
 }
 for(const x of r.valid){
  const m=String(x.VARDEFS||'').match(/(?:^|÷ø)MODULOS=([0-9]+)(?=÷ø|$)/);
  incluir({tipo:'tipologia',codigo:norm(x.CODESQD),descricao:String(x.DESCRICAO||'').trim(),fabricante:'',modulos:m?m[1]:''},norm(x.TIPO));
 }
 // Lê apenas atributos técnicos. Não validar nem enviar planos de corte, preços ou saldos.
 const mat=cemMontarPayload({...r,profMovs:[],aceMovs:[],barrasAproveitamento:[]});
 for(const tipo of ['perfil','acessorio']){
  const perfil=tipo==='perfil',cores=new Map();
  for(const x of perfil?r.profMovs:r.aceMovs){
   const k=norm(perfil?x.CODPERF:x.CODACES),v=perfil?cemVarPerfil(x):cemVarAcessorio(x);
   if(!cores.has(k))cores.set(k,new Map());
   cores.get(k).set(JSON.stringify(v),v);
  }
  const materiais=perfil?mat.perfis:mat.acessorios;
  const presentes=new Set(materiais.map(x=>x.codigo));
  for(const cod of perfil?r.perfCodes:r.acesCodes)if(!presentes.has(norm(cod)))materiais.push({codigo:norm(cod)});
  for(const x of materiais){
   const d={tipo,codigo:x.codigo,descricao:x.descricao||'',fabricante:x.fabricante||'',linha:x.linha||'',
    variacoes:[...(cores.get(x.codigo)?.values()||[])]};
   if(perfil)Object.assign(d,{peso:x.peso_kg_m??'',prenativo:x.prenativo||''});
   else Object.assign(d,{unidade:x.unidade||'',embalagem:x.embalagem||'',fator:x.quantidade_por_embalagem??''});
   incluir(d);
  }
 }
 return lista;
}
function validar(d){
 const tip=d.tipo==='tipologia';
 if(!norm(d.codigo)||d.codigo.trim().length>90)return 'Confira o código técnico';
 if(d.descricao.trim().length<(tip?5:2)||d.descricao.trim().length>500)return 'Ajuste a descrição';
 if(tip){
  if(d.modulos!==''&&(!/^\d+$/.test(d.modulos)||+d.modulos<1||+d.modulos>100))return 'Módulos de 1 a 100';
  return '';
 }
 if(!norm(d.fabricante)||d.fabricante.trim().length>150)return 'Informe o fabricante ou referência';
 if(d.linha.length>150||(d.prenativo||'').length>150)return 'Revise a linha ou o prenativo';
 if(d.tipo==='perfil'){
  if(d.peso!==''&&(!/^\d+([.,]\d{1,5})?$/.test(d.peso)||Number(String(d.peso).replace(',','.'))>=1e7))return 'Peso inválido em kg/m';
 }else{
  if(!/^[A-Z0-9._/-]{1,15}$/.test(norm(d.unidade))||d.embalagem&&!/^[A-Z0-9._/-]{1,30}$/.test(norm(d.embalagem)))return 'Confira a unidade e a embalagem';
  const n=Number(String(d.fator).replace(',','.'));
  if(d.fator!==''&&(!norm(d.embalagem)||!/^\d+([.,]\d{1,3})?$/.test(d.fator)||n<=0||n>1000000))return 'Confira a quantidade por embalagem';
 }
 return '';
}
function conferir(){
 const usados=new Set(),repetidos=new Map();
 for(const r of linhas){
  const k=chave(r.d);
  repetidos.set(k,(repetidos.get(k)||0)+1);
 }
 for(const r of linhas){
  const k=chave(r.d),cad=banco.codigos.get(k),parecido=banco.descricoes.get(similar(r.d));
  const erro=validar(r.d);
  r.alerta=repetidos.get(k)>1?'Código repetido no ZIP. Escolha apenas uma versão.':
    parecido?'Descrição semelhante a '+parecido.codigo+'. Confira antes de criar outro código.':'';
  r.estado=cad?'existing':erro||r.alerta&&!r.revisado?'review':'new';
  r.info=cad?'Já cadastrado · '+cad.codigo+' · '+cad.descricao:erro||r.alerta||'Novo cadastro';
  if(r.estado!=='new')r.marcado=false;
  if(r.marcado){
   if(usados.has(k)){r.marcado=false;r.revisado=false;r.estado='review';}
   else usados.add(k);
  }
  r.erro=erro;
 }
}
function grupos(){
 $('cemCatalogGroups').innerHTML=Object.entries(tipos).map(([t,n])=>
  '<label class="cemFlag"><input type="checkbox" id="cemCat-'+t+'" checked><span><strong>'+n+'</strong><small id="cemCount-'+t+'">'+
  (t==='tipologia'?'Tipologias e modulação inicial':t==='perfil'?'Peso, linha e acabamentos':'Unidades, embalagem e cores')+'</small></span></label>').join('');
}
const habilitada=r=>$('cemCat-'+r.d.tipo).checked;
const selecionadas=()=>linhas.filter(r=>habilitada(r)&&r.marcado&&r.estado==='new');
function filtrar(){
 const busca=desc($('cemCatSearch').value),f=$('cemCatFilter').value;
 return linhas.filter(r=>habilitada(r)&&(!f||(f==='selected'?r.marcado:r.estado===f))&&
  (!busca||desc([r.d.codigo,r.d.descricao,r.d.fabricante,...r.origens].join(' ')).includes(busca)));
}
function resumo(){
 const lista=linhas.filter(habilitada),n=selecionadas().length;
 for(const t in tipos){
  const rows=linhas.filter(r=>r.d.tipo===t);
  $('cemCount-'+t).textContent=rows.length+' no arquivo · '+rows.filter(r=>r.marcado&&habilitada(r)).length+' selecionados';
 }
 $('cemCatSummary').textContent=n+' selecionados · '+lista.filter(r=>r.estado==='new').length+' disponíveis · '+
  lista.filter(r=>r.estado==='review').length+' para revisar · '+lista.filter(r=>r.estado==='existing').length+' já cadastrados';
 $('cemCatSave').textContent='Confirmar cadastros ('+n+')';
 $('cemCatSave').disabled=gravando||concluido||!n||n>5000||!autorizado();
 if(n>5000)$('cemCatSummary').textContent+=' · Selecione até 5.000 por vez.';
}
function linha(r){
 const d=r.d,tip=d.tipo==='tipologia',perfil=d.tipo==='perfil';
 const campos={codigo:tip?'Código da tipologia':'Código',descricao:'Descrição',...(tip?{modulos:'Módulos (opcional)'}:{fabricante:perfil?'Fabricante':'Referência',linha:'Linha',...(perfil?{peso:'Peso (kg/m)',prenativo:'Prenativo'}:{unidade:'Unidade',embalagem:'Embalagem',fator:'Qtd. por embalagem'})})};
 const fabricantes=tip?'<label>Fabricante<select data-campo="fabricante"><option value="">Não informado</option>'+banco.fabricantes.map(f=>'<option '+(f===d.fabricante?'selected':'')+'>'+esc(f)+'</option>').join('')+'</select></label>':'';
 return '<article data-idx="'+r.idx+'" data-state="'+r.estado+'"><div class="topactions"><label><input type="checkbox" data-marcar '+(r.marcado?'checked ':'')+(r.estado==='new'?'':'disabled')+'> '+tipos[d.tipo]+' · '+esc(d.codigo||'Sem referência')+'</label><strong class="catState">'+esc(r.info)+'</strong></div>'+
  '<p>'+esc(d.descricao||'Sem descrição')+'</p><p class="hint">'+esc(tip?'Peças no CEM · '+([...r.origens].join(', ')||'Sem código')+' · Módulos '+(d.modulos||'não informados'):[d.fabricante,d.linha,perfil?(d.peso!==''?d.peso+' kg/m':''):d.unidade,...d.variacoes.map(v=>v.cor)].filter(Boolean).join(' · '))+'</p>'+
  '<details><summary>Conferir e ajustar</summary><div class="catFields">'+Object.entries(campos).map(([k,n])=>'<label>'+n+'<input data-campo="'+k+'" value="'+esc(d[k])+'"></label>').join('')+fabricantes+'</div>'+
  '<button type="button" class="btn secondary" data-ajustar>Aplicar ajustes</button></details>'+
  (r.alerta&&!r.erro&&r.estado==='review'?'<button class="btn secondary" type="button" data-revisar>Usar este registro como novo</button>':'')+'</article>';
}
function render(){
 conferir();resumo();
 const lista=filtrar(),total=Math.max(1,Math.ceil(lista.length/porPagina));
 pagina=Math.max(0,Math.min(total-1,pagina));
 $('cemCatRows').innerHTML=lista.slice(pagina*porPagina,(pagina+1)*porPagina).map(linha).join('')||'<p class="hint">Nenhum item nesta seleção.</p>';
 $('cemCatPage').textContent='Página '+(pagina+1)+' de '+total+' · '+lista.length+' registros';
 $('cemCatPrev').disabled=pagina===0;$('cemCatNext').disabled=pagina+1>=total;
}
async function ler(tab,select){
 const rows=[],id=empresa;
 for(;;){
  const lote=await apiGet(tab,{empresa_id:'eq.'+id,select,order:'id.asc',limit:'500',offset:String(rows.length)});
  rows.push(...lote);
  if(lote.length<500)return rows;
 }
}
async function comparar(){
 const [tips,perfis,aces,aliases,fabs,origens]=await Promise.all([
  ler('tipologias','id,codigo,descricao,fabricante'),ler('ew_perfis','id,codigo,descricao,fabricante'),
  ler('ew_acessorios','id,codigo,descricao,fabricante'),ler('ew_materiais_alias','id,tipo,fabricante,codigo_alternativo,perfil_id,acessorio_id'),ler('fabricantes','id,nome'),ler('tipologias_origens','id,tipologia_id,codigo_origem,ativo,tipo_chave_origem')]);
 const codigos=new Map(),descricoes=new Map(),ids=new Map();
 for(const [tipo,lista] of [['tipologia',tips],['perfil',perfis],['acessorio',aces]])for(const x of lista){
  const d={...x,tipo};codigos.set(chave(d),d);descricoes.set(similar(d),d);ids.set(d.id,d);
 }
 for(const o of origens)if(o.ativo&&o.tipo_chave_origem==='codigo_tipologia_relatorio'){
  const k=chave({tipo:'tipologia',codigo:o.codigo_origem});
  if(!codigos.has(k))codigos.set(k,ids.get(o.tipologia_id)||{codigo:o.codigo_origem,descricao:'Referência vinculada'});
 }
 for(const a of aliases)codigos.set(chave({...a,codigo:a.codigo_alternativo}),ids.get(a.perfil_id||a.acessorio_id)||{codigo:a.codigo_alternativo,descricao:'Código alternativo'});
 return {codigos,descricoes,fabricantes:fabs.map(x=>x.nome).sort()};
}
function travar(b){
 gravando=b;
 for(const id of ['cemModoCatalogo','cemModoObra','matCemConferir','matCemLimpar','matCemEscolher','matCemArquivo','cemCatSave'])$(id).disabled=b;
 $('cemCatalogReview').inert=b;
}
function limpar(preservar=false){
 const anteriores=preservar?Object.keys(tipos).filter(t=>!$('cemCat-'+t).checked):[];
 geracao++;linhas=[];banco=null;empresa=null;pagina=0;operacao=null;concluido=false;
 travar(false);$('cemCatSave').disabled=true;
 $('cemCatRows').replaceChildren();$('cemCatalogReview').classList.add('hidden');
 $('cemCatFilter').value='';$('cemCatSearch').value='';$('cemCatResult').textContent='';
 $('cemCatalogStatus').textContent='Selecione o ZIP e clique em Analisar arquivo.';
 grupos();for(const t of anteriores)$('cemCat-'+t).checked=false;
}
async function analisar(){
 const arquivo=$('matCemArquivo').files?.[0],out=$('cemCatalogStatus');
 if(gravando||!ativo())return;
 if(!autorizado()){out.textContent='É necessário ter permissão de importação e edição dos cadastros.';return;}
 if(!arquivo||!/[.]zip$/i.test(arquivo.name)){out.textContent='Selecione um ZIP exportado pelo CEM.';return;}
 limpar(true);
 const seq=geracao,id=currentCompany.id;empresa=id;
 $('matCemConferir').disabled=true;out.textContent='Analisando o ZIP e conferindo o catálogo da empresa…';
 const run=async()=>{
  try{
   const xml=await cemExtrairXML(arquivo);
   if(seq!==geracao)return;
   const r=cemLerExportacao(xml,true),lista=preparar(r);
   await ensureSession();
   if(seq!==geracao||currentCompany?.id!==id)return;
   const index=await comparar();
   if(seq!==geracao||currentCompany?.id!==id||!session||!ativo())return;
   linhas=lista;banco=index;
   out.textContent=lista.length?'Análise concluída · '+r.other+' itens fora do cálculo ignorados. Marque os registros que deseja adicionar.':'Nenhum cadastro técnico encontrado.';
   $('cemCatalogReview').classList.toggle('hidden',!lista.length);render();
  }catch(e){if(seq===geracao)out.textContent='Não foi possível analisar o arquivo. '+e.message;}
  finally{if(seq===geracao)$('matCemConferir').disabled=false;}
 };
 if(window.ewLoading)await window.ewLoading.wrap('#cemCatalogPanel',run,{trigger:$('matCemConferir'),timeoutMs:60000});
 else await run();
}
function destino(){
 const cat=ativo(),file=$('matCemArquivo');
 cemAnaliseGeracao++;cemParsed=null;cemOperacaoId=null;limpar();
 $('cemObraChoices').classList.toggle('hidden',cat);$('cemObraReview').classList.toggle('hidden',cat);
 $('cemCatalogPanel').classList.toggle('hidden',!cat);
 $('cemPageTitle').textContent=cat?'Importar cadastros do CEM':'Importar obra do CEM';
 $('cemPageIntro').textContent=cat?'Confira os itens antes de gravar no catálogo da empresa. Nenhuma obra será criada ou alterada.':intro;
 $('matCemEscolher').textContent=cat?'Escolher ZIP':'Importar obra';
 $('cemCommit').disabled=true;$('cemImportResult').textContent='';
 $('cemFlagEsquadrias').checked=true;
 cemRenderPreview();
 $('matCemResposta').textContent=file.files?.length?'Clique em Analisar arquivo para conferir a obra.':'Selecione o ZIP e clique em Analisar arquivo.';
 if(cat&&file.files?.length)void analisar();
}
async function salvar(){
 if(!ativo()||gravando||concluido||!autorizado()||empresa!==currentCompany?.id||!session)return;
 const itens=selecionadas().map(({d})=>{
  const x={...d};for(const k of ['peso','fator'])if(k in x)x[k]=String(x[k]).replace(',','.');
  return x;
 });
 if(!itens.length||itens.length>5000)return;
 const msg=$('cemCatResult'),seq=geracao;
 const contagem=Object.keys(tipos).map(t=>tipos[t]+': '+itens.filter(x=>x.tipo===t).length).join(' · ');
 if(!window.confirm('Adicionar ao catálogo de '+currentCompany.nome+'?\n'+contagem+'\nCadastros existentes serão mantidos. Nenhuma obra será criada.'))return;
 const assinatura=JSON.stringify(itens);
 if(operacao?.assinatura!==assinatura)operacao={assinatura,id:crypto.randomUUID()};
 travar(true);msg.textContent='Gravando cadastros…';
 try{
  await ensureSession();
  if(seq!==geracao||empresa!==currentCompany?.id||!autorizado()||!ativo())return;
  const resp=await request('/rest/v1/rpc/ew_cem_cadastrar_catalogo',{method:'POST',token:session.access_token,timeoutMs:120000,
   body:{p_empresa_id:empresa,p_operacao_id:operacao.id,p_itens:itens}});
  if(seq!==geracao||empresa!==currentCompany?.id)return;
  if(resp?.operacao_id!==operacao.id||resp.tipologias+resp.perfis+resp.acessorios+resp.existentes!==itens.length)throw Error('Retorno da gravação não confirmado.');
  concluido=true;
  for(const r of selecionadas())banco.codigos.set(chave(r.d),r.d);
  msg.textContent='Concluído · '+resp.tipologias+' tipologias · '+resp.perfis+' perfis · '+resp.acessorios+' acessórios · '+resp.variacoes+' variações · '+resp.existentes+' já existentes. Nenhuma obra criada.';
  $('cemCatalogStatus').textContent='Importação concluída. Analise novamente para outra seleção.';
  try{await loadPanel({manterTela:true});}catch{msg.textContent+=' Atualize a página para visualizar os novos cadastros.';}
 }catch(e){if(seq===geracao)msg.textContent='Confira o catálogo antes de repetir. '+e.message;}
 finally{if(seq===geracao){travar(false);render();if(concluido)$('cemCatSave').disabled=true;}}
}
$('cemCatRows').addEventListener('input',e=>{
 const input=e.target;
 if(!input.hasAttribute('data-campo'))return;
 const el=input.closest('article'),r=linhas[Number(el.dataset.idx)];
 r.d[input.dataset.campo]=input.value.trim();r.revisado=false;r.marcado=false;
 el.querySelector('[data-marcar]').checked=false;
 el.querySelector('[data-marcar]').disabled=true;
 el.querySelector('.catState').textContent='Aplique os ajustes e confira novamente antes de marcar.';
 const revisao=el.querySelector('[data-revisar]');if(revisao)revisao.disabled=true;
 conferir();resumo();
});
$('cemCatRows').addEventListener('click',e=>{
 const el=e.target.closest('article');if(!el)return;
 const r=linhas[Number(el.dataset.idx)],b=e.target;
 if(b.hasAttribute('data-marcar')){r.marcado=b.checked;conferir();b.checked=r.marcado;resumo();return;}
 if(b.hasAttribute('data-ajustar')){
  for(const input of el.querySelectorAll('[data-campo]'))r.d[input.dataset.campo]=input.value.trim();
  r.revisado=false;r.marcado=false;
 }else if(b.hasAttribute('data-revisar')){
  for(const x of linhas)if(chave(x.d)===chave(r.d)){x.marcado=false;x.revisado=false;}
  r.revisado=true;r.marcado=true;
 }else return;
 render();
});
$('cemCatAll').onclick=()=>{for(const r of filtrar())if(r.estado==='new')r.marcado=true;render();};
$('cemCatNone').onclick=()=>{for(const r of filtrar())r.marcado=false;render();};
$('cemCatPrev').onclick=()=>{pagina--;render();};$('cemCatNext').onclick=()=>{pagina++;render();};
for(const id of ['cemCatSearch','cemCatFilter','cemCatalogGroups'])$(id).addEventListener(id==='cemCatSearch'?'input':'change',()=>{pagina=0;render();});
for(const id of ['cemModoCatalogo','cemModoObra'])$(id).addEventListener('change',destino);
$('matCemArquivo').addEventListener('change',()=>{if(ativo())limpar(true);});
$('cemCatSave').onclick=salvar;
window.ewCemCatalogo={ativo,analisar,limpar};
grupos();$('cemPurpose').classList.remove('hidden');
})();
