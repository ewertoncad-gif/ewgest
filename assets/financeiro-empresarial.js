/* EWGEST — financeiro empresarial, contas programadas e movimentos efetivos. */
(()=>{
'use strict';
const el=id=>document.getElementById(id);
const esc=x=>String(x??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const auth=()=>temPermissao('financeiro.consultar')&&temPermissao('relatorios.financeiros');
const can=(tipo,cancelar=false)=>auth()&&temPermissao(tipo==='PAGAR'?(cancelar?'financeiro.cancelar_despesas':'financeiro.despesas'):(cancelar?'financeiro.cancelar_faturamento':'financeiro.faturar'));
const canOrigin=o=>o!=='NOTA_ESTOQUE'||temPermissao('compras.consultar_valores');
const cents=n=>{const v=Number(n);if(n===null||n===''||!Number.isSafeInteger(v)||v<0)throw Error('Valor financeiro inválido.');return v;};
const money=n=>(cents(n)/100).toLocaleString('pt-BR',{style:'currency',currency:'BRL'});
function parseMoney(v){
 const s=String(v).trim().replace(',','.');
 if(!/^\d{1,12}(?:\.\d{1,2})?$/.test(s))throw Error('Informe o valor com até duas casas decimais.');
 const [a,b='']=s.split('.'),n=Number(a)*100+Number(b.padEnd(2,'0'));
 if(!Number.isSafeInteger(n)||n<=0||n>100000000000000)throw Error('Valor fora do limite permitido.');
 return n;
}
let seq=0,state=null,busy=false,ops=new Map(),scope=null;
const live=()=>auth()&&currentCompany?.id&&session&&!el('financeiroEmpresa').classList.contains('hidden');
const valid=(n,id,uid)=>n===seq&&live()&&currentCompany.id===id&&currentUser?.id===uid;
function limpar(){seq++;state=null;scope=null;el('corpConteudo').replaceChildren();el('corpStatus').textContent='';}
function table(h,rows){return rows.length?'<div class="finTableWrap"><table class="finTable"><thead><tr>'+h.map(x=>'<th>'+esc(x)+'</th>').join('')+'</tr></thead><tbody>'+rows.join('')+'</tbody></table></div>':'<p class="hint">Nenhum registro.</p>';}
const cells=a=>'<tr>'+a.map(x=>'<td>'+esc(x)+'</td>').join('')+'</tr>';
const option=(v,l)=>'<option value="'+esc(v)+'">'+esc(l)+'</option>';
function kpi(l,v){return '<div class="stat"><div class="label">'+esc(l)+'</div><div class="number" style="font-size:clamp(16px,2vw,23px);overflow-wrap:anywhere">'+esc(v)+'</div></div>';}
function capacidadeDocumental(r){
 const d=r?.identidade_documental;
 if(d===undefined)return null;
 if(!d||d.versao!==1||d.nfe!==true||!Array.isArray(d.fornecedores)||d.fornecedores.length>5000)throw Error('Capacidade documental inválida.');
 const ids=new Set();
 for(const f of d.fornecedores){if(!f||typeof f.id!=='string'||!/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(f.id)||typeof f.nome!=='string'||!f.nome.trim()||ids.has(f.id))throw Error('Fornecedor documental inválido.');ids.add(f.id);}
 return d;
}
function identidadeDocumental(d,campos,cap){
 if(!campos.ativar)return null;
 if(!cap||d.tipo!=='PAGAR'||d.origem_tipo!=='MANUAL')throw Error('Identidade documental não disponível para esta operação.');
 const f=cap.fornecedores.find(x=>x.id===campos.fornecedor);
 const parcela=Number(campos.parcela),tipo=campos.tipo,serie=campos.serie.trim(),chave=campos.chave.trim();
 if(!f||!['NF','NFS','BOLETO','OUTRO'].includes(tipo)||!Number.isInteger(parcela)||parcela<1||parcela>9999||!d.numero_documento||serie.length>40||/[\x00-\x1f\x7f]/.test(serie)||d.contraparte.trim().toLowerCase()!==f.nome.trim().toLowerCase()||(chave&&(tipo!=='NF'||!/^\d{44}$/.test(chave))))throw Error('Confira fornecedor, documento, série, parcela e chave NF-e.');
 return {fornecedor_id:f.id,tipo,serie,parcela,...(chave?{chave_nfe:chave}:{})};
}
function renderDocumentoIdentificado(cap){
 if(!cap)return '<p class="hint">Identificação documental protegida ainda indisponível nesta versão do servidor.</p>';
 return '<div id="corpIdentidade" class="section"><label><input type="checkbox" id="corpIdentAtivar"> Identificar documento e parcela</label><div id="corpIdentCampos" class="finFormRows hidden"><label>Fornecedor cadastrado<select id="corpIdentFornecedor">'+option('','Selecione')+cap.fornecedores.map(f=>option(f.id,f.nome)).join('')+'</select></label><label>Tipo<select id="corpIdentTipo">'+['NF','NFS','BOLETO','OUTRO'].map(x=>option(x,x)).join('')+'</select></label><label>Série<input id="corpIdentSerie" maxlength="40"></label><label>Parcela<input id="corpIdentParcela" type="number" min="1" max="9999" step="1" value="1"></label><label>Chave NF-e (opcional)<input id="corpIdentChave" inputmode="numeric" maxlength="44"></label></div><p class="hint">Use o documento existente de compras quando já estiver cadastrado. Identificação não registra pagamento.</p></div>';
}
function atualizarIdentidade(){
 const box=el('corpIdentidade');if(!box)return;
 const permitido=el('corpOrigem').value==='MANUAL'&&el('corpTipo').value==='PAGAR'&&can('PAGAR')&&comprasFinanceiro();
 box.classList.toggle('hidden',!permitido);
 if(!permitido)el('corpIdentAtivar').checked=false;
 el('corpIdentAtivar').disabled=!permitido;
 const ativo=permitido&&el('corpIdentAtivar').checked;
 el('corpIdentCampos').classList.toggle('hidden',!ativo);
 for(const x of el('corpIdentCampos').querySelectorAll('input,select'))x.disabled=!ativo;
}
function validate(r){
 if(!r||!Array.isArray(r.titulos)||!Array.isArray(r.documentos)||!Array.isArray(r.centros)||!Array.isArray(r.caixa_centros)||typeof r.escopo_completo!=='boolean')throw Error('Consulta incompleta.');
 for(const k of ['a_pagar_centavos','a_receber_centavos','vencido_pagar_centavos','vencido_receber_centavos','entradas_centavos','saidas_centavos','origens_pendentes','documentos_sem_programacao','titulos_total'])cents(r[k]);
 for(const t of r.titulos){if(!['PAGAR','RECEBER'].includes(t.tipo)||!Array.isArray(t.baixas)||cents(t.valor_centavos)!==cents(t.baixado_centavos)+cents(t.saldo_centavos)||!canOrigin(t.origem_tipo))throw Error('Título inconsistente.');}
 capacidadeDocumental(r);
 return r;
}
const dreClasses=Object.freeze({RECEITA_OPERACIONAL:'Receita operacional complementar',OUTRAS_RECEITAS:'Outras receitas',DEDUCOES:'Impostos e deduções sobre receita',CUSTO_MAO_OBRA:'Mão de obra reconhecida no resultado',CUSTO_INDIRETO:'Custos indiretos reconhecidos no resultado',CUSTO_SERVICOS:'Serviços e custos diretos reconhecidos',DESPESA_ADMIN:'Despesas administrativas',DESPESA_COMERCIAL:'Despesas comerciais',DESPESA_FINANCEIRA:'Despesas financeiras',IMPOSTO_LUCRO:'Tributos sobre lucro',FORA_RESULTADO:'Fora do resultado (patrimonial, adiantamento etc.)'});
const drePermitido=()=>auth()&&temPermissao('estoque.consultar')&&temPermissao('compras.consultar_valores');
const dreEditar=()=>drePermitido()&&temPermissao('financeiro.despesas')&&temPermissao('financeiro.faturar');
const dreOpcoes=t=>Object.keys(dreClasses).filter(k=>k==='FORA_RESULTADO'||(t==='RECEBER'?['RECEITA_OPERACIONAL','OUTRAS_RECEITAS'].includes(k):!['RECEITA_OPERACIONAL','OUTRAS_RECEITAS'].includes(k)));
function dreCalcular(r){
 if(!r||!r.classes||Array.isArray(r.classes)||!['manuais','materiais','reconhecimentos'].every(k=>Array.isArray(r[k])))throw Error('DRE incompleta.');
 for(const [k,v] of Object.entries(r.classes)){if(!Object.hasOwn(dreClasses,k))throw Error('Classe desconhecida.');cents(v);}
 const v=k=>cents(r.classes[k]??0),fab=cents(r.fabricacao_centavos),inst=cents(r.instalacao_centavos),mat=cents(r.material_reconhecido_centavos);
 const receita=fab+inst+v('RECEITA_OPERACIONAL'),liquida=receita-v('DEDUCOES');
 const custos=mat+v('CUSTO_MAO_OBRA')+v('CUSTO_INDIRETO')+v('CUSTO_SERVICOS'),bruto=liquida-custos;
 const parcial=bruto-v('DESPESA_ADMIN')-v('DESPESA_COMERCIAL')-v('DESPESA_FINANCEIRA')+v('OUTRAS_RECEITAS')-v('IMPOSTO_LUCRO');
 const p=cents(r.manuais_pendentes),total=cents(r.manuais_total),pend=cents(r.reconhecimentos_pendentes),disp=cents(r.materiais_disponiveis_total);
 if(![receita,liquida,custos,bruto,parcial].every(Number.isSafeInteger)||p>total||r.manuais.length>total||r.materiais.length>disp||
 r.reconhecimentos.filter(x=>!x.valido).length!==pend||r.reconhecimentos.filter(x=>x.valido).reduce((a,x)=>a+cents(x.valor_centavos),0)!==mat)throw Error('Totais da DRE não conciliam.');
 return {v,fab,inst,mat,receita,liquida,custos,bruto,parcial,p,total,pend,disp};
}
const signed=n=>(n/100).toLocaleString('pt-BR',{style:'currency',currency:'BRL'});
function renderManutencao(){
 return '<details class="panel section"><summary>Conciliação de manutenção com o financeiro</summary><p class="hint">Vincule o custo informado no almoxarifado a uma conta existente, classificada como custo indireto ou serviço direto, da mesma fábrica e competência. Não cria pagamento, título ou novo custo na DRE.</p><form id="corpManutMes"><label>Competência<input id="manutMes" type="month" value="'+esc(todayLocal().slice(0,7))+'" max="'+esc(todayLocal().slice(0,7))+'" required></label><button type="submit" class="btn secondary">Conferir manutenção</button></form><div id="manutResultado" role="status"></div></details>';
}
function manutencaoPaginacao(r,offset,limite){
 const p=r?.paginacao;
 if(!p||p.offset!==offset||p.limite!==limite||p.historico_da_pagina!==true)throw Error('Resposta paginada incompatível.');
 const total=cents(p.total_ocorrencias);
 if(r.ocorrencias.length!==Math.min(limite,Math.max(0,total-offset)))throw Error('Quantidade da página não confere.');
 const ids=new Set(r.ocorrencias.map(x=>x.id));
 if(ids.size!==r.ocorrencias.length||r.historico.some(x=>!ids.has(x.ocorrencia_id)))throw Error('Histórico ou ocorrências da página inconsistentes.');
 return {total,offset,limite,anterior:Math.max(0,offset-limite),proxima:offset+limite,temAnterior:offset>0,temProxima:offset+limite<total};
}
function manutencaoNavegador(p){
 if(!p)return '';
 return '<div class="topactions"><button type="button" class="btn secondary" id="manutAnterior" '+(p.temAnterior?'':'disabled')+'>Anterior</button><span aria-live="polite">'+(p.total&&p.offset<p.total?String(p.offset+1)+'–'+String(Math.min(p.total,p.offset+p.limite)):'0')+' de '+String(p.total)+'</span><button type="button" class="btn secondary" id="manutProxima" '+(p.temProxima?'':'disabled')+'>Próxima</button><button type="button" class="btn secondary" id="manutAtualizar">Atualizar</button></div><p class="hint">Totais de toda a competência. O histórico abaixo corresponde à página. Alterações de outros usuários podem deslocar registros; atualize para reiniciar a conferência.</p>';
}
function bindManutencao(){
 const form=el('corpManutMes');if(!form)return;
 let solicitacao=0;
 const consultar=async(offset=0)=>{
 if(!drePermitido()||!scope)return;
 const ctx=scope,mes=el('manutMes').value,out=el('manutResultado'),btn=form.querySelector('button[type=submit]'),ticket=++solicitacao,paginado=state?.manutencao_paginada_versao===1,limite=50;
 if(!mes||mes>todayLocal().slice(0,7))return;
 const atual=()=>ticket===solicitacao&&valid(ctx.n,ctx.id,ctx.uid)&&out.isConnected&&el('manutMes').value===mes&&drePermitido();
 btn.disabled=true;out.textContent='Consultando…';
 try{await ensureSession();if(!valid(ctx.n,ctx.id,ctx.uid))return;
 if(!atual())return;
 const r=await request('/rest/v1/rpc/'+(paginado?'ew_manutencao_conciliar_pagina':'ew_manutencao_conciliar_consultar'),{method:'POST',token:session.access_token,timeoutMs:45000,body:{p_empresa_id:ctx.id,p_competencia:mes+'-01',...(paginado?{p_limite:limite,p_offset:offset}:{})}});
 if(!atual())return;if(!r||!['ocorrencias','titulos','historico'].every(k=>Array.isArray(r[k]))||cents(r.total_centavos)!==cents(r.conciliado_centavos)+cents(r.pendente_centavos))throw Error('Resposta de conciliação inválida.');
 const pagina=paginado?manutencaoPaginacao(r,offset,limite):null;
 if(pagina&&offset>0&&offset>=pagina.total){void consultar(0);return;}
 const edit=dreEditar(),estornar=edit&&temPermissao('financeiro.cancelar_despesas');
 out.innerHTML=manutencaoNavegador(pagina)+'<div class="stats" style="grid-template-columns:repeat(auto-fit,minmax(min(100%,180px),1fr))">'+kpi('Manutenção informada',money(r.total_centavos))+kpi('Conciliada com título',money(r.conciliado_centavos))+kpi('A conferir / revisar',money(r.pendente_centavos))+'</div>'+
 table(['Item','Local','Custo','Situação','Título','Ação'],r.ocorrencias.map(x=>'<tr>'+[x.codigo+' · '+x.nome,x.local||'A atribuir',money(x.custo_centavos),x.situacao,x.titulo||'—'].map(v=>'<td>'+esc(v)+'</td>').join('')+'<td>'+(x.conciliacao_id&&estornar?'<button type="button" class="btn secondary" data-manut-estorno="'+esc(x.conciliacao_id)+'">Estornar vínculo</button>':!x.conciliacao_id&&edit?'<button type="button" class="btn secondary" data-manut-vincular="'+esc(x.id)+'">Vincular</button>':'')+'</td></tr>'))+'<div id="manutVinculo"></div><h3>Histórico de vínculos</h3>'+table(['Item','Título','Valor','Justificativa','Situação'],r.historico.map(x=>cells([r.ocorrencias.find(o=>o.id===x.ocorrencia_id)?.codigo||x.ocorrencia_id,r.titulos.find(t=>t.id===x.titulo_id)?.descricao||x.titulo_id,money(x.valor_centavos),x.motivo,x.estornado_em?'Estornado · '+x.estorno_motivo:'Ativo'])));
 if(pagina){el('manutAnterior').onclick=()=>{if(atual()&&pagina.temAnterior)void consultar(pagina.anterior);};el('manutProxima').onclick=()=>{if(atual()&&pagina.temProxima)void consultar(pagina.proxima);};el('manutAtualizar').onclick=()=>{if(atual())void consultar(0);};}
 for(const b of out.querySelectorAll('[data-manut-vincular]'))b.onclick=()=>{if(!valid(ctx.n,ctx.id,ctx.uid)||!dreEditar())return;const o=r.ocorrencias.find(x=>x.id===b.dataset.manutVincular);if(!o)return;const ts=r.titulos.filter(t=>t.local_id===o.local_id&&cents(t.saldo_centavos)>=cents(o.custo_centavos));const p=el('manutVinculo');p.innerHTML=ts.length?'<form id="manutVincularForm"><h3>'+esc(o.codigo+' · '+o.nome)+'</h3><label>Título compatível<select id="manutTitulo" required>'+option('','Selecione')+ts.map(t=>option(t.id,t.descricao+' · saldo '+money(t.saldo_centavos))).join('')+'</select></label><label>Justificativa<input id="manutMotivo" required minlength="5" maxlength="400"></label><button type="submit" class="btn primary">Confirmar vínculo de '+esc(money(o.custo_centavos))+'</button></form>':'<p class="hint">Nenhum título classificado disponível com saldo e fábrica compatíveis. Cadastre/classifique o documento real no financeiro primeiro.</p>';if(el('manutVincularForm'))el('manutVincularForm').onsubmit=e=>{e.preventDefault();if(!valid(ctx.n,ctx.id,ctx.uid)||!dreEditar())return;const tid=el('manutTitulo').value,m=el('manutMotivo').value.trim();if(ts.some(t=>t.id===tid)&&m.length>=5)void gravar('ew_manutencao_conciliar',{p_ocorrencia_id:o.id,p_titulo_id:tid,p_motivo:m},e.currentTarget.querySelector('button'),'Vínculo de manutenção registrado.');};};
 for(const b of out.querySelectorAll('[data-manut-estorno]'))b.onclick=()=>{if(!valid(ctx.n,ctx.id,ctx.uid)||!dreEditar()||!temPermissao('financeiro.cancelar_despesas'))return;const m=window.prompt('Justificativa do estorno do vínculo:')?.trim();if(m&&m.length>=5&&m.length<=400&&window.confirm('Estornar somente o vínculo? O título e a DRE não serão alterados.'))void gravar('ew_manutencao_estornar_conciliacao',{p_conciliacao_id:b.dataset.manutEstorno,p_motivo:m},b,'Vínculo estornado.');};
 }catch(e){if(atual())out.textContent=e.message;}finally{if(ticket===solicitacao&&btn.isConnected)btn.disabled=false;}
 };
 form.onsubmit=ev=>{ev.preventDefault();void consultar(0);};
 el('manutMes').onchange=()=>{solicitacao++;form.querySelector('button[type=submit]').disabled=false;el('manutResultado').replaceChildren();};
}
function planejamentoObra(x){
 const rec=cents(x.real_receita),mat=cents(x.real_material),ind=cents(x.real_industrial),real=rec-mat-ind,tem=Number(x.versao)>0;
 if(!tem)return {rec,mat,ind,real,prev:null,desvio:null,margem:rec>0?100*real/rec:null};
 const pr=cents(x.prev_receita),pm=cents(x.prev_material),pi=cents(x.prev_industrial),prev=pr-pm-pi;
 return {rec,mat,ind,real,pr,pm,pi,prev,desvio:real-prev,margem:rec>0?100*real/rec:null};
}
function renderPlanejamentoObras(){
 return '<details class="panel section"><summary>Previsto x realizado por obra · fabricação</summary><p class="hint">Metas mensais de receita, material e custos industriais são informadas pelo financeiro e têm histórico de versões. Não alteram contrato, compras ou DRE. Realizado parcial considera receita de fabricação, material reconhecido e rateios válidos; não inclui instalação, custos sem atribuição, impostos ou despesas gerais.</p><form id="corpMetasMes"><label>Competência<input id="metaMes" type="month" value="'+esc(todayLocal().slice(0,7))+'" required></label><button type="submit" class="btn secondary">Consultar metas</button></form><div id="metaResultado" role="status"></div></details>';
}
function bindPlanejamentoObras(){
 const form=el('corpMetasMes');if(!form)return;
 form.onsubmit=async ev=>{ev.preventDefault();if(!drePermitido()||!scope)return;const ctx=scope,mes=el('metaMes').value,out=el('metaResultado'),btn=form.querySelector('button[type=submit]');if(!mes)return;btn.disabled=true;out.textContent='Consultando…';
 try{await ensureSession();if(!valid(ctx.n,ctx.id,ctx.uid))return;
 const r=await request('/rest/v1/rpc/ew_meta_custo_obra_consultar',{method:'POST',token:session.access_token,timeoutMs:45000,body:{p_empresa_id:ctx.id,p_competencia:mes+'-01'}});
 if(!valid(ctx.n,ctx.id,ctx.uid)||!out.isConnected||el('metaMes').value!==mes)return;if(!r||!Array.isArray(r.obras))throw Error('Resposta inválida.');
 const edit=dreEditar(),fmt=n=>n==null?'—':signed(n),pct=n=>n==null?'—':n.toLocaleString('pt-BR',{maximumFractionDigits:2})+'%';
 out.innerHTML='<p class="hint">Custos industriais sem rateio: '+esc(money(r.industrial_sem_rateio_centavos))+' · Rateios em revisão: '+esc(String(cents(r.rateios_pendentes)))+'. Sem meta cadastrada, não é calculado desvio.</p>'+table(['Obra','Receita prevista','Receita realizada','Material previsto','Material reconhecido','Industrial previsto','Industrial rateado','Contribuição prevista','Contribuição parcial','Desvio contribuição','Margem parcial','Ação'],r.obras.map(x=>{const d=planejamentoObra(x);return '<tr>'+[x.codigo+' · '+x.obra,fmt(d.pr),fmt(d.rec),fmt(d.pm),fmt(d.mat),fmt(d.pi),fmt(d.ind),fmt(d.prev),fmt(d.real),fmt(d.desvio),pct(d.margem)].map(v=>'<td>'+esc(v)+'</td>').join('')+'<td>'+(edit?'<button type="button" class="btn secondary" data-meta-obra="'+esc(x.id)+'">'+(x.versao?'Revisar meta':'Definir meta')+'</button>':'')+'</td></tr>';}))+'<div id="metaEdicao"></div>';
 for(const b of out.querySelectorAll('[data-meta-obra]'))b.onclick=()=>{if(!valid(ctx.n,ctx.id,ctx.uid)||!dreEditar())return;const x=r.obras.find(o=>o.id===b.dataset.metaObra);if(!x)return;
 const v=n=>n==null?'':(cents(n)/100).toFixed(2),p=el('metaEdicao');p.innerHTML='<form id="metaForm"><h3>'+esc(x.codigo+' · '+x.obra)+' — '+esc(mes)+'</h3><div class="finFormRows"><label>Receita prevista (R$)<input id="metaReceita" type="number" min="0" step="0.01" value="'+v(x.prev_receita)+'" required></label><label>Material previsto (R$)<input id="metaMaterial" type="number" min="0" step="0.01" value="'+v(x.prev_material)+'" required></label><label>Custo industrial previsto (R$)<input id="metaIndustrial" type="number" min="0" step="0.01" value="'+v(x.prev_industrial)+'" required></label><label>Justificativa<input id="metaMotivo" minlength="5" maxlength="400" required></label></div><button type="submit" class="btn primary">Salvar versão da meta</button></form>';
 el('metaForm').onsubmit=e=>{e.preventDefault();if(!valid(ctx.n,ctx.id,ctx.uid)||!dreEditar()||el('metaMes').value!==mes)return;try{const n=id=>{const v=el(id).value;if(/^0+(?:\.0{1,2})?$/.test(v))return 0;return parseMoney(v);},m=el('metaMotivo').value.trim();if(m.length<5)return;void gravar('ew_meta_custo_obra_salvar',{p_obra_id:x.id,p_competencia:mes+'-01',p_versao:Number(x.versao),p_receita_centavos:n('metaReceita'),p_material_centavos:n('metaMaterial'),p_industrial_centavos:n('metaIndustrial'),p_motivo:m},e.currentTarget.querySelector('button'),'Meta mensal registrada.');}catch(err){el('corpStatus').textContent=err.message;}};
 };
 }catch(e){if(out.isConnected)out.textContent=e.message;}finally{if(btn.isConnected)btn.disabled=false;}
 };el('metaMes').onchange=()=>el('metaResultado').replaceChildren();
}
function renderDreMensal(){
 return '<details class="section panel"><summary>DRE gerencial mensal e acumulada</summary><p class="hint">Apuração parcial, por competência, a partir da mesma DRE. Selecione até seis meses completos ou em andamento. O acumulado soma receitas e custos, não médias de margens. Não é fechamento contábil.</p><form id="dreMesForm"><div class="finFormRows"><label>De<input id="dreMesInicio" type="month" value="'+esc(todayLocal().slice(0,7))+'" required></label><label>Até<input id="dreMesFim" type="month" value="'+esc(todayLocal().slice(0,7))+'" max="'+esc(todayLocal().slice(0,7))+'" required></label></div><button type="submit" class="btn secondary">Consultar evolução</button></form><div id="dreMesResultado" role="status"></div></details>';
}
function mesesDre(inicio,fim){
 if(!/^\d{4}-\d{2}$/.test(inicio)||!/^\d{4}-\d{2}$/.test(fim)||inicio>fim)throw Error('Período inválido.');
 const arr=[];let [y,m]=inicio.split('-').map(Number);if(m<1||m>12)throw Error('Mês inválido.');
 while(true){const mes=String(y).padStart(4,'0')+'-'+String(m).padStart(2,'0');if(mes>fim)break;if(arr.length>=6)throw Error('Escolha até seis meses.');const ultimo=new Date(Date.UTC(y,m,0)).getUTCDate();arr.push({mes,inicio:mes+'-01',fim:mes+'-'+String(ultimo).padStart(2,'0')});if(++m>12){m=1;y++;}}
 return arr;
}
function bindDreMensal(){
 const form=el('dreMesForm');if(!form)return;let epoch=0;
 const reset=()=>{epoch++;el('dreMesResultado').replaceChildren();};el('dreMesInicio').onchange=reset;el('dreMesFim').onchange=reset;
 form.onsubmit=async ev=>{ev.preventDefault();if(!scope||!drePermitido())return;const ctx=scope,e=++epoch,out=el('dreMesResultado'),btn=form.querySelector('button[type=submit]');btn.disabled=true;out.textContent='Consultando…';
 try{const fim=el('dreMesFim').value;if(fim>todayLocal().slice(0,7))throw Error('Competência futura.');const meses=mesesDre(el('dreMesInicio').value,fim),linhas=[],total={receita:0,liquida:0,custos:0,bruto:0,parcial:0,p:0,pend:0};await ensureSession();
 for(const mes of meses){if(e!==epoch||!valid(ctx.n,ctx.id,ctx.uid)||!out.isConnected)return;const r=await request('/rest/v1/rpc/ew_dre_consultar',{method:'POST',token:session.access_token,timeoutMs:45000,body:{p_empresa_id:ctx.id,p_inicio:mes.inicio,p_fim:mes.fim}});if(e!==epoch||!valid(ctx.n,ctx.id,ctx.uid)||!out.isConnected)return;const d=dreCalcular(r);linhas.push({mes:mes.mes,...d});for(const k of Object.keys(total))total[k]+=d[k];}
 const row=(label,d)=>cells([label,signed(d.receita),signed(d.liquida),money(d.custos),signed(d.bruto),signed(d.parcial),d.liquida>0?(100*d.parcial/d.liquida).toLocaleString('pt-BR',{maximumFractionDigits:2})+'%':'—',String(d.p),String(d.pend)]);
 out.innerHTML=table(['Competência','Receita bruta','Receita líquida parcial','Custos reconhecidos','Resultado bruto parcial','Resultado classificado parcial','Margem parcial','Títulos a classificar','Reconhecimentos em revisão'],[...linhas.map(d=>row(d.mes,d)),row('Acumulado',total)]);
 }catch(err){if(e===epoch&&out.isConnected)out.textContent=err.message;}finally{if(btn.isConnected)btn.disabled=false;}
 };
}
function resultadoObra(x){
 const fab=cents(x.receita_fabricacao),inst=cents(x.receita_instalacao),mat=cents(x.material),ind=cents(x.industrial),ci=cents(x.custo_instalacao),des=cents(x.despesas),receita=fab+inst,resultado=receita-mat-ind-ci-des;
 return {fab,inst,mat,ind,ci,des,receita,resultado,margem:receita>0?100*resultado/receita:null};
}
function renderRentabilidadeObra(){
 return '<details class="panel section"><summary>Resultado por obra · fabricação e instalação</summary><p class="hint">Aproprie somente títulos manuais já classificados na DRE. Um título usado no rateio de fabricação não poderá ser usado aqui. A atribuição não cria despesas, pagamentos ou alterações na DRE. O resultado por obra permanece parcial enquanto existirem custos sem atribuição.</p><button type="button" id="rentConsultar" class="btn secondary">Consultar no período selecionado</button><div id="rentResultado" role="status"></div></details>';
}
function bindRentabilidadeObra(){
 const btn=el('rentConsultar');if(!btn)return;
 btn.onclick=async()=>{if(!scope||!drePermitido())return;const ctx=scope,out=el('rentResultado'),inicio=el('corpInicio').value,fim=el('corpFim').value;btn.disabled=true;out.textContent='Consultando…';
 const vigente=()=>valid(ctx.n,ctx.id,ctx.uid)&&out.isConnected&&el('corpInicio').value===inicio&&el('corpFim').value===fim;
 try{await ensureSession();if(!vigente())return;const r=await request('/rest/v1/rpc/ew_rentabilidade_obra_consultar',{method:'POST',token:session.access_token,timeoutMs:45000,body:{p_empresa_id:ctx.id,p_inicio:inicio,p_fim:fim}});if(!vigente())return;if(!r||!['obras','titulos','historico'].every(k=>Array.isArray(r[k])))throw Error('Consulta incompleta.');
 const conciliacao=conciliacaoIndustrialEstado(r);const divergencias=new Map();if(conciliacao.completo){if(!Array.isArray(r.divergencias_por_obra))throw Error('Detalhe de divergências indisponível.');for(const x of r.divergencias_por_obra){if(typeof x.obra_id!=='string'||divergencias.has(x.obra_id))throw Error('Obra divergente inválida.');divergencias.set(x.obra_id,cents(x.valor_centavos));}if([...divergencias.values()].reduce((a,b)=>a+b,0)!==conciliacao.divergente)throw Error('Divergências por obra não conciliam.');}
 const edit=dreEditar(),pct=n=>n==null?'—':n.toLocaleString('pt-BR',{maximumFractionDigits:2})+'%',vals=x=>{const d=resultadoObra(x);return [x.codigo+' · '+x.obra,money(d.fab),money(d.inst),money(d.mat),money(d.ind),money(d.ci),money(d.des),signed(d.resultado),pct(d.margem),String(cents(x.pendencias)),conciliacao.completo?money(divergencias.get(x.id)??0):'Não disponível'];};
 const titles=r.titulos.filter(t=>cents(t.valor_centavos)>cents(t.usado));const classeInst=k=>['CUSTO_MAO_OBRA','CUSTO_INDIRETO','CUSTO_SERVICOS'].includes(k);
 out.innerHTML=renderConciliacaoIndustrial(r)+'<p class="hint">Custos industriais sem rateio de fabricação, antes de deduzir instalação: '+esc(money(r.industrial_sem_rateio_bruto))+' · Instalação apropriada: '+esc(money(r.instalacao_apropriada))+' · Rateios em revisão: '+esc(String(cents(r.rateios_pendentes)))+'. Confira custos ainda não atribuídos.</p>'+table(['Obra','Receita fabricação','Receita instalação','Material reconhecido','Fabricação rateada','Custo instalação','Despesas atribuídas','Resultado parcial','Margem parcial','Vínculos em revisão','Rateio de origem divergente'],r.obras.map(x=>cells(vals(x))))+(edit&&titles.length&&r.obras.length?'<form id="rentForm"><h3>Apropriar título existente</h3><label>Título<select id="rentTitulo" required>'+option('','Selecione')+titles.map(t=>option(t.id,t.descricao+' · '+t.competencia+' · saldo '+money(cents(t.valor_centavos)-cents(t.usado)))).join('')+'</select></label><label>Obra<select id="rentObra" required>'+option('','Selecione')+r.obras.map(o=>option(o.id,o.codigo+' · '+o.obra)).join('')+'</select></label><p id="rentDestino" role="status"></p><label>Valor (R$)<input id="rentValor" inputmode="decimal" required></label><label>Justificativa<input id="rentMotivo" minlength="5" maxlength="400" required></label><button type="submit" class="btn primary">Registrar apropriação</button></form>':'')+'<h3>Histórico de apropriações</h3>'+table(['Obra','Título','Destino','Competência','Valor','Situação','Ação'],r.historico.map(x=>'<tr>'+[r.obras.find(o=>o.id===x.obra_id)?.obra||x.obra_id,x.descricao||'Título indisponível',x.destino,x.competencia,money(x.valor_centavos),x.estornado_em?'Estornada · '+x.estorno_motivo:x.valido?'Ativa':'Revisar'].map(v=>'<td>'+esc(v)+'</td>').join('')+'<td>'+(edit&&temPermissao('financeiro.cancelar_despesas')&&!x.estornado_em?'<button type="button" class="btn secondary" data-rent-estorno="'+esc(x.id)+'">Estornar vínculo</button>':'')+'</td></tr>'));
 if(el('rentForm')){el('rentTitulo').onchange=()=>{const t=titles.find(x=>x.id===el('rentTitulo').value);el('rentDestino').textContent=t?'Destino: '+(classeInst(t.classe)?'Instalação':'Despesa da obra'):'Selecione o título.';};el('rentForm').onsubmit=e=>{e.preventDefault();if(!vigente()||!dreEditar())return;try{const t=titles.find(x=>x.id===el('rentTitulo').value),o=r.obras.find(x=>x.id===el('rentObra').value),v=parseMoney(el('rentValor').value),m=el('rentMotivo').value.trim();if(!t||!o||m.length<5||v>cents(t.valor_centavos)-cents(t.usado))throw Error('Informe título, obra, saldo e justificativa válidos.');void gravar('ew_apropriacao_obra_criar',{p_titulo_id:t.id,p_obra_id:o.id,p_versao:t.versao,p_destino:classeInst(t.classe)?'INSTALACAO':'DESPESA_OBRA',p_valor_centavos:v,p_motivo:m},e.currentTarget.querySelector('button'),'Apropriação registrada.');}catch(err){el('corpStatus').textContent=err.message;}};}
 for(const b of out.querySelectorAll('[data-rent-estorno]'))b.onclick=()=>{if(!vigente()||!dreEditar()||!temPermissao('financeiro.cancelar_despesas'))return;const m=prompt('Justificativa do estorno:')?.trim();if(m&&m.length>=5&&m.length<=400&&confirm('Estornar apenas a atribuição à obra? O lançamento financeiro permanece.'))void gravar('ew_apropriacao_obra_estornar',{p_apropriacao_id:b.dataset.rentEstorno,p_motivo:m},b,'Apropriação estornada.');};
 }catch(e){if(vigente())out.textContent=e.message;}finally{if(btn.isConnected)btn.disabled=false;}
 };
}
function indicadoresM2Obra(x){
 const d=resultadoObra(x),area=v=>{const n=Number(v);return v!=null&&Number.isFinite(n)&&n>0?n:null;},fa=area(x.area_fabricacao),ia=area(x.area_instalacao);
 return {fa,ia,receitaFab:fa===null?null:d.fab/fa,custoFab:fa===null?null:(d.mat+d.ind)/fa,receitaInst:ia===null?null:d.inst/ia,custoInst:ia===null?null:d.ci/ia};
}
function renderHistoricoM2Obra(){
 const m=todayLocal().slice(0,7);
 return '<details class="panel section"><summary>Evolução histórica de custos e receitas por m²</summary><p class="hint">Área faturada, não área produzida: somente documentos com itens, valores e áreas conciliados. Fabricação e instalação são apuradas separadamente. Custos são parciais; competências anteriores refletem os lançamentos válidos na data da consulta, inclusive estornos e reclassificações. Não é fotografia imutável de fechamento.</p><form id="historicoM2Form"><div class="finFormRows"><label>De<input type="month" id="m2Inicio" value="'+esc(m)+'" max="'+esc(m)+'" required></label><label>Até<input type="month" id="m2Fim" value="'+esc(m)+'" max="'+esc(m)+'" required></label></div><button type="submit" class="btn secondary">Consultar até seis meses</button></form><div id="m2Resultado" role="status"></div></details>';
}
function bindHistoricoM2Obra(){
 const form=el('historicoM2Form');if(!form)return;let epoch=0;
 const reset=()=>{epoch++;el('m2Resultado').replaceChildren();};el('m2Inicio').onchange=reset;el('m2Fim').onchange=reset;
 form.onsubmit=async ev=>{ev.preventDefault();if(!scope||!drePermitido())return;const ctx=scope,e=++epoch,out=el('m2Resultado'),btn=form.querySelector('button[type=submit]');btn.disabled=true;out.textContent='Consultando…';
 const vigente=()=>e===epoch&&valid(ctx.n,ctx.id,ctx.uid)&&out.isConnected;
 try{if(el('m2Fim').value>todayLocal().slice(0,7))throw Error('Competência futura.');const meses=mesesDre(el('m2Inicio').value,el('m2Fim').value),rows=[];await ensureSession();
 for(const m of meses){if(!vigente())return;const r=await request('/rest/v1/rpc/ew_custo_m2_obra_mes',{method:'POST',token:session.access_token,timeoutMs:45000,body:{p_empresa_id:ctx.id,p_competencia:m.inicio}});if(!vigente())return;if(!r||!Array.isArray(r.obras))throw Error('Resposta incompleta.');for(const x of r.obras)rows.push({...x,mes:m.mes});}
 const obras=[...new Map(rows.map(x=>[x.id,x.codigo+' · '+x.obra])).entries()],area=v=>v==null?'—':v.toLocaleString('pt-BR',{maximumFractionDigits:3}),fmt=v=>v==null?'—':signed(v);
 out.innerHTML='<label>Filtrar obra<select id="m2Obra">'+option('','Todas')+obras.map(([id,n])=>option(id,n)).join('')+'</select></label><div id="m2Tabela"></div>';
 const render=()=>{const id=el('m2Obra').value;el('m2Tabela').innerHTML=table(['Competência','Obra','m² fabricação','Receita fab./m²','Custo fab./m² parcial','m² instalação','Receita inst./m²','Custo inst./m² parcial','Docs fab. pendentes','Docs inst. pendentes'],rows.filter(x=>!id||x.id===id).map(x=>{const d=indicadoresM2Obra(x);return cells([x.mes,x.codigo+' · '+x.obra,area(d.fa),fmt(d.receitaFab),fmt(d.custoFab),area(d.ia),fmt(d.receitaInst),fmt(d.custoInst),String(x.fab_pendencias_area),String(x.inst_pendencias_area)]);}));};el('m2Obra').onchange=render;render();
 }catch(err){if(vigente())out.textContent=err.message;}finally{if(btn.isConnected)btn.disabled=false;}
 };
}
function calcularFluxoProjetado(meses,planos,saldo){
 if(!Array.isArray(meses)||meses.length!==12||!Array.isArray(planos)||!Number.isSafeInteger(saldo))throw Error('Dados de projeção inválidos.');
 const mapa=new Map(planos.map(p=>[p.mes,p]));let acum=saldo,real=0,prev=0,meta=0,n=0;
 const linhas=meses.map(m=>{const er=cents(m.entradas_realizadas),sr=cents(m.saidas_realizadas),ep=cents(m.entradas_previstas),sp=cents(m.saidas_previstas),p=mapa.get(m.mes),r=er-sr,v=ep-sp;real+=r;prev+=v;acum+=r+v;if(p){meta+=cents(p.entradas)-cents(p.saidas);n++;}
 if(![real,prev,acum,meta].every(Number.isSafeInteger))throw Error('Limite de valores excedido.');
 return {...m,p,er,sr,ep,sp,r,v,acum,desvio:p?r+v-(cents(p.entradas)-cents(p.saidas)):null};});
 return {linhas,real,prev,meta,n,acum};
}
function renderFluxoProjetado(){
 return '<details class="panel section"><summary>Fluxo de caixa projetado e planejamento anual</summary><p class="hint">Realizado pelas baixas válidas; previsão pelos saldos a vencer dos títulos ativos. Atrasados e documentos sem programação ficam separados. O saldo de abertura é informado pelo financeiro em 1º de janeiro; não é saldo bancário conciliado. Metas não são somadas à previsão.</p><form id="fluxoForm"><div class="finFormRows"><label>Ano<input id="fluxoAno" type="number" min="2000" max="2100" value="'+esc(todayLocal().slice(0,4))+'" required></label><label>Saldo inicial do ano (R$)<input id="fluxoSaldo" type="number" step="0.01" value="0" required></label></div><button class="btn secondary" type="submit">Consultar projeção</button></form><div id="fluxoResultado" role="status"></div></details>';
}
function bindFluxoProjetado(){
 const form=el('fluxoForm');if(!form)return;let epoch=0;
 const reset=()=>{epoch++;el('fluxoResultado').replaceChildren();};el('fluxoAno').onchange=reset;el('fluxoSaldo').onchange=reset;
 form.onsubmit=async ev=>{ev.preventDefault();if(!scope||!drePermitido())return;const ctx=scope,e=++epoch,out=el('fluxoResultado'),btn=form.querySelector('button[type=submit]'),ano=Number(el('fluxoAno').value);btn.disabled=true;out.textContent='Consultando…';
 const vigente=()=>e===epoch&&valid(ctx.n,ctx.id,ctx.uid)&&out.isConnected;
 try{const raw=el('fluxoSaldo').value;if(!/^-?\d{1,12}(?:\.\d{1,2})?$/.test(raw))throw Error('Saldo inicial inválido.');const saldo=Math.round(Number(raw)*100);await ensureSession();if(!vigente())return;
 const args={method:'POST',token:session.access_token,timeoutMs:45000,body:{p_empresa_id:ctx.id,p_ano:ano}};
 const [r,p]=await Promise.all([request('/rest/v1/rpc/ew_fluxo_projetado',args),request('/rest/v1/rpc/ew_plano_caixa_consultar',args)]);if(!vigente())return;
 const d=calcularFluxoProjetado(r.meses,p,saldo),edit=dreEditar(),fmt=v=>v==null?'—':signed(v);
 out.innerHTML='<p class="hint">Data-base '+esc(r.data_base)+' · Receber em atraso: '+esc(money(r.atrasado_receber))+' · Pagar em atraso: '+esc(money(r.atrasado_pagar))+' · Origens pendentes: '+esc(String(r.origens_pendentes))+' · Documentos sem programação: '+esc(String(r.documentos_sem_programacao))+'</p><p>Movimento líquido realizado: <strong>'+fmt(d.real)+'</strong> · Projetado restante: <strong>'+fmt(d.prev)+'</strong> · Saldo final simulado: <strong>'+fmt(d.acum)+'</strong> · Meta líquida de '+d.n+' mês(es): <strong>'+fmt(d.n?d.meta:null)+'</strong></p>'+
 table(['Mês','Recebido','Pago','A receber','A pagar','Saldo acumulado simulado','Meta entradas','Meta saídas','Desvio líquido projetado','Ação'],d.linhas.map(x=>'<tr>'+[x.mes.slice(0,7),fmt(x.er),fmt(x.sr),fmt(x.ep),fmt(x.sp),fmt(x.acum),fmt(x.p?.entradas),fmt(x.p?.saidas),fmt(x.desvio)].map(v=>'<td>'+esc(v)+'</td>').join('')+'<td>'+(edit?'<button type="button" class="btn secondary" data-fluxo-meta="'+esc(x.mes)+'">'+(x.p?'Revisar':'Definir')+'</button>':'')+'</td></tr>'))+'<div id="fluxoEdicao"></div>';
 for(const b of out.querySelectorAll('[data-fluxo-meta]'))b.onclick=()=>{if(!vigente()||!dreEditar())return;const x=d.linhas.find(y=>y.mes===b.dataset.fluxoMeta);if(!x)return;const val=n=>n==null?'':(cents(n)/100).toFixed(2);el('fluxoEdicao').innerHTML='<form id="fluxoMetaForm"><h3>Meta '+esc(x.mes.slice(0,7))+'</h3><div class="finFormRows"><label>Entradas (R$)<input id="fluxoMetaE" type="number" min="0" step="0.01" required value="'+val(x.p?.entradas)+'"></label><label>Saídas (R$)<input id="fluxoMetaS" type="number" min="0" step="0.01" required value="'+val(x.p?.saidas)+'"></label><label>Justificativa<input id="fluxoMetaM" minlength="5" maxlength="400" required></label></div><button type="submit" class="btn primary">Salvar meta</button></form>';
 el('fluxoMetaForm').onsubmit=e=>{e.preventDefault();if(!vigente()||!dreEditar())return;try{const n=id=>/^0+(?:\.0{1,2})?$/.test(el(id).value)?0:parseMoney(el(id).value);void gravar('ew_plano_caixa_salvar',{p_mes:x.mes,p_versao:x.p?.versao||0,p_entradas:n('fluxoMetaE'),p_saidas:n('fluxoMetaS'),p_motivo:el('fluxoMetaM').value.trim()},e.currentTarget.querySelector('button'),'Meta de caixa registrada.');}catch(err){el('corpStatus').textContent=err.message;}};
 };
 }catch(err){if(vigente())out.textContent=err.message;}finally{if(btn.isConnected)btn.disabled=false;}
 };
}
function pontoEquilibrio(fixo,percentual,meta){
 if(!Number.isSafeInteger(fixo)||fixo<0||!Number.isSafeInteger(meta)||meta<0||!Number.isFinite(percentual)||percentual<=0||percentual>100)throw Error('Informe custo fixo, meta e margem de contribuição positiva até 100%.');
 const ponto=Math.ceil(fixo*100/percentual),alvo=Math.ceil((fixo+meta)*100/percentual);
 if(!Number.isSafeInteger(ponto)||!Number.isSafeInteger(alvo))throw Error('Resultado excede o limite.');
 return {ponto,alvo};
}
function renderFechamentoDre(){
 return '<details class="panel section"><summary>Fechamento mensal gerencial · histórico</summary><p class="hint">Grava uma fotografia versionada dos relatórios de uma competência passada, com pendências. Não bloqueia lançamentos ou estornos posteriores e não constitui fechamento contábil oficial. Uma revisão gera nova versão sem apagar a anterior.</p><form id="fechForm"><label>Competência<input id="fechMes" type="month" required></label><button class="btn secondary" type="submit">Consultar versões e prévia</button></form><div id="fechResultado" role="status"></div></details>'+
 '<details class="panel section"><summary>Simulação de ponto de equilíbrio</summary><p class="hint">Informe os custos fixos e a margem de contribuição percentual após custos e despesas variáveis. A classificação atual da DRE não distingue automaticamente fixos e variáveis; os valores são hipóteses da simulação, não lançamentos.</p><form id="equilibrioForm"><div class="finFormRows"><label>Custos fixos mensais (R$)<input id="eqFixo" type="number" min="0" step="0.01" required></label><label>Margem de contribuição (%)<input id="eqMargem" type="number" min="0.01" max="100" step="0.01" required></label><label>Meta de resultado (R$)<input id="eqMeta" type="number" min="0" step="0.01" value="0" required></label></div><button class="btn secondary" type="submit">Calcular</button></form><div id="eqResultado" role="status"></div></details>';
}
function bindFechamentoDre(){
 const form=el('fechForm');if(!form)return;let epoch=0;const mesEl=el('fechMes'),data=todayLocal(),dt=new Date(Date.UTC(Number(data.slice(0,4)),Number(data.slice(5,7))-2,1));mesEl.max=dt.toISOString().slice(0,7);mesEl.value=mesEl.max;
 mesEl.onchange=()=>{epoch++;el('fechResultado').replaceChildren();};
 form.onsubmit=async ev=>{ev.preventDefault();if(!scope||!drePermitido())return;const ctx=scope,e=++epoch,out=el('fechResultado'),btn=form.querySelector('button[type=submit]'),mes=mesEl.value;btn.disabled=true;out.textContent='Consultando…';
 const vigente=()=>e===epoch&&valid(ctx.n,ctx.id,ctx.uid)&&out.isConnected&&mesEl.value===mes;
 try{if(!mes||mes>mesEl.max)throw Error('Selecione mês encerrado.');const periodo=mesesDre(mes,mes)[0];await ensureSession();if(!vigente())return;
 const args={method:'POST',token:session.access_token,timeoutMs:45000,body:{p_empresa_id:ctx.id,p_mes:periodo.inicio}};
 const [hist,atual]=await Promise.all([request('/rest/v1/rpc/ew_dre_fechamento_consultar',args),request('/rest/v1/rpc/ew_dre_consultar',{...args,body:{p_empresa_id:ctx.id,p_inicio:periodo.inicio,p_fim:periodo.fim}})]);if(!vigente())return;if(!Array.isArray(hist))throw Error('Histórico inválido.');
 const d=dreCalcular(atual),edit=dreEditar()&&temPermissao('financeiro.cancelar_despesas'),versao=hist[0]?.versao||0,rows=hist.map(h=>{const v=dreCalcular(h.dados.dre);return cells([h.versao,h.criado_em,h.motivo,money(v.receita),signed(v.parcial),String(v.p),String(v.pend)]);});
 out.innerHTML='<p>Prévia atual: receita <strong>'+money(d.receita)+'</strong> · resultado parcial <strong>'+signed(d.parcial)+'</strong> · títulos a classificar '+d.p+' · reconhecimentos em revisão '+d.pend+'</p>'+table(['Versão','Data','Justificativa','Receita','Resultado parcial','Títulos a classificar','Reconhecimentos em revisão'],rows)+(hist.length?'<label>Consultar fotografia<select id="fechVersao">'+hist.map(h=>option(String(h.versao),'Versão '+h.versao)).join('')+'</select></label><div id="fechDetalhe"></div>':'')+(edit?'<form id="fechSalvar"><label>Justificativa da '+(versao?'revisão':'consolidação')+'<input id="fechMotivo" minlength="5" maxlength="400" required></label><button type="submit" class="btn primary">Gravar nova versão</button></form>':'');
 if(hist.length){const mostrar=()=>{const h=hist.find(x=>String(x.versao)===el('fechVersao').value);if(!h)return;const v=dreCalcular(h.dados.dre),r=h.dados.rentabilidade;if(!r||!Array.isArray(r.obras))throw Error('Fotografia incompleta.');el('fechDetalhe').innerHTML='<h3>Demonstrativo consolidado</h3>'+table(['Receita bruta','Receita líquida parcial','Custos reconhecidos','Resultado bruto parcial','Resultado classificado parcial'],[cells([money(v.receita),signed(v.liquida),money(v.custos),signed(v.bruto),signed(v.parcial)])])+'<h3>Resultado por obra na versão</h3>'+table(['Obra','Receita','Resultado parcial','Margem parcial','Pendências'],r.obras.map(o=>{const d=resultadoObra(o);return cells([o.codigo+' · '+o.obra,money(d.receita),signed(d.resultado),d.margem==null?'—':d.margem.toLocaleString('pt-BR',{maximumFractionDigits:2})+'%',String(o.pendencias)]);}));};el('fechVersao').onchange=mostrar;mostrar();}
 if(edit)el('fechSalvar').onsubmit=e=>{e.preventDefault();if(!vigente()||!dreEditar()||!temPermissao('financeiro.cancelar_despesas'))return;const m=el('fechMotivo').value.trim();if(m.length<5||m.length>400)return;if(confirm('Gravar fotografia gerencial desta competência, inclusive pendências atuais?'))void gravar('ew_dre_fechamento_salvar',{p_mes:periodo.inicio,p_versao:versao,p_motivo:m},e.currentTarget.querySelector('button'),'Versão de fechamento gravada.');};
 }catch(err){if(vigente())out.textContent=err.message;}finally{if(btn.isConnected)btn.disabled=false;}
 };
 el('equilibrioForm').onsubmit=e=>{e.preventDefault();const out=el('eqResultado');try{const n=id=>/^0+(?:\.0{1,2})?$/.test(el(id).value)?0:parseMoney(el(id).value),d=pontoEquilibrio(n('eqFixo'),Number(el('eqMargem').value),n('eqMeta'));out.innerHTML='<p>Receita necessária para cobrir custos fixos: <strong>'+money(d.ponto)+'</strong></p><p>Receita para a meta de resultado: <strong>'+money(d.alvo)+'</strong></p>';}catch(err){out.textContent=err.message;}};
}
function renderEquilibrioReal(){
 const m=todayLocal().slice(0,7);
 return '<details class="panel section"><summary>Custos fixos, variáveis e ponto de equilíbrio real</summary><p class="hint">Classifique os títulos operacionais da DRE pelo comportamento do custo. É permitido dividir um título em parcela fixa e variável. Material reconhecido é tratado como variável; tributos sobre lucro e despesas financeiras ficam fora do equilíbrio operacional. Se houver pendências ou margem não positiva, o ponto de equilíbrio não é calculado.</p><form id="eqRealForm"><label>Competência<input type="month" id="eqRealMes" value="'+esc(m)+'" max="'+esc(m)+'" required></label><button type="submit" class="btn secondary">Consultar</button></form><div id="eqRealResultado" role="status"></div></details>';
}
function bindEquilibrioReal(){
 const form=el('eqRealForm');if(!form)return;let epoch=0;
 el('eqRealMes').onchange=()=>{epoch++;el('eqRealResultado').replaceChildren();};
 form.onsubmit=async ev=>{ev.preventDefault();if(!scope||!drePermitido())return;const ctx=scope,e=++epoch,out=el('eqRealResultado'),mes=el('eqRealMes').value,btn=form.querySelector('button[type=submit]');btn.disabled=true;out.textContent='Consultando…';
 const vigente=()=>e===epoch&&valid(ctx.n,ctx.id,ctx.uid)&&out.isConnected&&el('eqRealMes').value===mes;
 try{if(!mes||mes>todayLocal().slice(0,7))throw Error('Competência inválida.');await ensureSession();if(!vigente())return;
 const r=await request('/rest/v1/rpc/ew_equilibrio_real_consultar',{method:'POST',token:session.access_token,timeoutMs:45000,body:{p_empresa_id:ctx.id,p_mes:mes+'-01'}});if(!vigente())return;if(!r||!Array.isArray(r.titulos))throw Error('Consulta incompleta.');
 const edit=dreEditar(),margem=cents(r.receita)>0?100*(cents(r.receita)-cents(r.variavel))/cents(r.receita):null;
 out.innerHTML='<p>Receita operacional: <strong>'+money(r.receita)+'</strong> · Fixos classificados: <strong>'+money(r.fixo)+'</strong> · Variáveis reconhecidos: <strong>'+money(r.variavel)+'</strong> · Valor a classificar: <strong>'+money(r.pendente)+'</strong></p><p>Pendências de comportamento: '+esc(String(r.pendencias))+' · Pendências DRE: '+esc(String(r.dre_pendencias))+'</p><p>Ponto de equilíbrio operacional: <strong>'+(r.ponto_centavos==null?'Indisponível — confira cobertura e margem':money(r.ponto_centavos))+'</strong>'+(r.ponto_centavos!=null&&margem!=null?' · Margem de contribuição '+esc(margem.toLocaleString('pt-BR',{maximumFractionDigits:2}))+'%':'')+'</p>'+
 table(['Título','Classe','Valor','Fixo','Variável','Situação','Ação'],r.titulos.map(x=>'<tr>'+[x.descricao,dreClasses[x.classe]||x.classe,money(x.valor_centavos),x.valido?money(x.fixo_centavos):'—',x.valido?money(x.variavel_centavos):'—',x.valido?'Classificado':x.versao?'Revisar':'Pendente'].map(v=>'<td>'+esc(v)+'</td>').join('')+'<td>'+(edit?'<button type="button" class="btn secondary" data-eq-class="'+esc(x.id)+'">Classificar</button>':'')+'</td></tr>'))+'<div id="eqClassEdit"></div>';
 for(const b of out.querySelectorAll('[data-eq-class]'))b.onclick=()=>{if(!vigente()||!dreEditar())return;const x=r.titulos.find(t=>t.id===b.dataset.eqClass);if(!x)return;const n=v=>(cents(v)/100).toFixed(2);el('eqClassEdit').innerHTML='<form id="eqClassForm"><h3>'+esc(x.descricao)+' · '+money(x.valor_centavos)+'</h3><label>Parcela fixa (R$)<input id="eqClassFixo" type="number" min="0" step="0.01" max="'+n(x.valor_centavos)+'" value="'+(x.valido?n(x.fixo_centavos):'')+'" required></label><p id="eqClassVar" role="status"></p><label>Justificativa<input id="eqClassMotivo" minlength="5" maxlength="400" required></label><button class="btn primary" type="submit">Salvar classificação</button></form>';
 const valor=()=>{const raw=el('eqClassFixo').value;if(!/^\d{1,12}(?:\.\d{1,2})?$/.test(raw))throw Error('Valor fixo inválido.');const f=Math.round(Number(raw)*100),v=cents(x.valor_centavos)-f;if(v<0)throw Error('Parcela excede o título.');return {f,v};};const mostrar=()=>{try{el('eqClassVar').textContent='Parcela variável: '+money(valor().v);}catch(err){el('eqClassVar').textContent=err.message;}};el('eqClassFixo').oninput=mostrar;mostrar();
 el('eqClassForm').onsubmit=e=>{e.preventDefault();if(!vigente()||!dreEditar())return;try{const {f,v}=valor();void gravar('ew_comportamento_custo_salvar',{p_titulo_id:x.id,p_classe_versao:x.classe_versao,p_versao:x.versao,p_fixo_centavos:f,p_variavel_centavos:v,p_motivo:el('eqClassMotivo').value.trim()},e.currentTarget.querySelector('button'),'Comportamento de custo registrado.');}catch(err){el('eqClassVar').textContent=err.message;}};
 };
 }catch(err){if(vigente())out.textContent=err.message;}finally{if(btn.isConnected)btn.disabled=false;}
 };
}
function planoAnualObra(x,ano,base){
 const real=resultadoObra(x),m=x.metas||[],futuro=m.filter(y=>y.mes.slice(0,7)>base.slice(0,7)),soma=rows=>{let receita=0,custo=0,completos=0;for(const y of rows){if(y.versao_fab&&y.versao_comp){receita+=cents(y.receita_fab)+cents(y.receita_inst);custo+=cents(y.material)+cents(y.industrial)+cents(y.custo_inst)+cents(y.despesas);completos++;}}return {receita,custo,resultado:receita-custo,completos};};
 const anual=soma(m),restante=soma(futuro),projetado=real.receita+restante.receita,resultado=real.resultado+restante.resultado;
 return {real,anual,restante,projetado,resultado,margem:projetado>0?100*resultado/projetado:null};
}
function renderPainelDiretoria(){
 return '<details class="panel section"><summary>Painel gerencial da diretoria · orçamento anual por obra</summary><p class="hint">Reutiliza metas de fabricação e complementa com instalação e despesas. Somente meses com as duas metas cadastradas entram na soma orçada. A projeção soma o realizado até a data-base e as metas completas dos meses futuros; não inclui o restante do mês corrente nem substitui previsão contratual de conclusão. Resultado parcial, sem custos ainda não atribuídos.</p><form id="diretoriaForm"><label>Ano<input type="number" min="2000" max="2100" id="diretoriaAno" value="'+esc(todayLocal().slice(0,4))+'" required></label><button class="btn secondary" type="submit">Consultar painel</button></form><div id="diretoriaResultado" role="status"></div></details>';
}
function bindPainelDiretoria(){
 const form=el('diretoriaForm');if(!form)return;let epoch=0;
 el('diretoriaAno').onchange=()=>{epoch++;el('diretoriaResultado').replaceChildren();};
 form.onsubmit=async ev=>{ev.preventDefault();if(!scope||!drePermitido())return;const ctx=scope,e=++epoch,out=el('diretoriaResultado'),ano=Number(el('diretoriaAno').value),btn=form.querySelector('button[type=submit]');btn.disabled=true;out.textContent='Consultando…';
 const vigente=()=>e===epoch&&valid(ctx.n,ctx.id,ctx.uid)&&out.isConnected&&Number(el('diretoriaAno').value)===ano;
 try{await ensureSession();if(!vigente())return;const r=await request('/rest/v1/rpc/ew_painel_diretoria',{method:'POST',token:session.access_token,timeoutMs:45000,body:{p_empresa_id:ctx.id,p_ano:ano}});if(!vigente())return;if(!r||!Array.isArray(r.obras))throw Error('Consulta incompleta.');
 const rows=r.obras.map(x=>({x,d:planoAnualObra(x,ano,r.data_base)})),edit=dreEditar(),sum=k=>rows.reduce((v,y)=>v+k(y.d),0),fmt=n=>signed(n),pct=n=>n==null?'—':n.toLocaleString('pt-BR',{maximumFractionDigits:2})+'%',dre=r.dre?dreCalcular(r.dre):null;
 out.innerHTML='<p class="hint">Realizado até '+esc(r.corte_realizado||'—')+' · Projeção inclui somente metas futuras completas.</p><div class="stats" style="grid-template-columns:repeat(auto-fit,minmax(min(100%,180px),1fr))">'+kpi('Receita realizada das obras',fmt(sum(d=>d.real.receita)))+kpi('Resultado parcial das obras',fmt(sum(d=>d.real.resultado)))+kpi('Receita das metas completas futuras',fmt(sum(d=>d.restante.receita)))+kpi('Receita projetada parcial',fmt(sum(d=>d.projetado)))+kpi('Resultado parcial projetado',fmt(sum(d=>d.resultado)))+kpi('Resultado classificado DRE',dre?fmt(dre.parcial):'—')+'</div>'+
 table(['Obra','Meses com orçamento completo','Receita orçada','Resultado orçado','Receita realizada','Resultado realizado parcial','Meses futuros completos','Receita projetada parcial','Resultado projetado parcial','Margem projetada parcial','Ação'],rows.map(({x,d})=>'<tr>'+[x.codigo+' · '+x.obra,d.anual.completos+'/12',d.anual.completos?fmt(d.anual.receita):'—',d.anual.completos?fmt(d.anual.resultado):'—',fmt(d.real.receita),fmt(d.real.resultado),d.restante.completos,fmt(d.projetado),fmt(d.resultado),pct(d.margem)].map(v=>'<td>'+esc(v)+'</td>').join('')+'<td><button class="btn secondary" type="button" data-dir-obra="'+esc(x.id)+'">Detalhar</button></td></tr>'))+'<div id="diretoriaDetalhe"></div>';
 for(const b of out.querySelectorAll('[data-dir-obra]'))b.onclick=()=>{if(!vigente())return;const x=r.obras.find(y=>y.id===b.dataset.dirObra);if(!x)return;const meses=Array.from({length:12},(_,i)=>String(ano)+'-'+String(i+1).padStart(2,'0')+'-01'),get=m=>x.metas.find(z=>z.mes===m)||{mes:m,versao_comp:0};const p=el('diretoriaDetalhe');p.innerHTML='<h3>'+esc(x.codigo+' · '+x.obra)+'</h3>'+table(['Mês','Receita fabricação','Material','Industrial','Receita instalação','Custo instalação','Despesas','Ação'],meses.map(m=>{const y=get(m),v=n=>n==null?'—':fmt(cents(n));return '<tr>'+[m.slice(0,7),v(y.receita_fab),v(y.material),v(y.industrial),v(y.receita_inst),v(y.custo_inst),v(y.despesas)].map(z=>'<td>'+esc(z)+'</td>').join('')+'<td>'+(edit?'<button type="button" class="btn secondary" data-dir-meta="'+m+'">Complementar</button>':'')+'</td></tr>';}))+'<div id="dirMetaEdicao"></div>';
 for(const a of p.querySelectorAll('[data-dir-meta]'))a.onclick=()=>{if(!vigente()||!dreEditar())return;const y=get(a.dataset.dirMeta),v=n=>n==null?'':(cents(n)/100).toFixed(2);el('dirMetaEdicao').innerHTML='<form id="dirMetaForm"><h3>Complemento '+esc(y.mes.slice(0,7))+'</h3><p class="hint">A meta de fabricação é mantida na tela Previsto x realizado por obra.</p><label>Receita instalação (R$)<input type="number" min="0" step="0.01" id="dirRec" required value="'+v(y.receita_inst)+'"></label><label>Custo instalação (R$)<input type="number" min="0" step="0.01" id="dirCusto" required value="'+v(y.custo_inst)+'"></label><label>Despesas atribuídas (R$)<input type="number" min="0" step="0.01" id="dirDesp" required value="'+v(y.despesas)+'"></label><label>Justificativa<input id="dirMotivo" minlength="5" maxlength="400" required></label><button class="btn primary" type="submit">Salvar complemento</button></form>';
 el('dirMetaForm').onsubmit=e=>{e.preventDefault();if(!vigente()||!dreEditar())return;try{const n=id=>/^0+(?:\.0{1,2})?$/.test(el(id).value)?0:parseMoney(el(id).value);void gravar('ew_meta_complementar_salvar',{p_obra_id:x.id,p_mes:y.mes,p_versao:y.versao_comp,p_receita_instalacao:n('dirRec'),p_custo_instalacao:n('dirCusto'),p_despesas:n('dirDesp'),p_motivo:el('dirMotivo').value.trim()},e.currentTarget.querySelector('button'),'Complemento de orçamento registrado.');}catch(err){el('corpStatus').textContent=err.message;}};
 };
 };
 }catch(err){if(vigente())out.textContent=err.message;}finally{if(btn.isConnected)btn.disabled=false;}
 };
}
function conclusaoObra(x,base){
 const real=resultadoObra(x),p=x.previsao,limite=x.limite_fab==null||x.limite_inst==null?null:cents(x.limite_fab)+cents(x.limite_inst),saldoFab=x.limite_fab==null?null:cents(x.limite_fab)-cents(x.faturado_fab),saldoInst=x.limite_inst==null?null:cents(x.limite_inst)-cents(x.faturado_inst),saldo=saldoFab==null||saldoInst==null?null:saldoFab+saldoInst;
 const restante=p?cents(p.material)+cents(p.industrial)+cents(p.instalacao)+cents(p.despesas):null;
 const atualizado=p&&p.data_base===base&&p.conclusao>=base,completo=atualizado&&saldoFab>=0&&saldoInst>=0&&saldo!==null&&real.receita===cents(x.faturado_fab)+cents(x.faturado_inst)&&!cents(x.pendencias);
 const receita=completo?real.receita+saldo:null,resultado=completo?real.resultado+saldo-restante:null;
 return {real,limite,saldoFab,saldoInst,saldo,restante,atualizado,receita,resultado,margem:receita>0?100*resultado/receita:null};
}
function renderConclusaoObras(){
 const m=todayLocal();return '<details class="panel section"><summary>Projeção até a conclusão das obras</summary><p class="hint">Saldo faturável de fabricação e instalação conforme revisão de preço aprovada, níveis faturáveis ou orçamento legado. Informe o início que abrange todo o histórico da obra e revise os custos restantes na data-base da consulta. Não presume que custos ainda não reconhecidos sejam zero. Resultado parcial, não inclui despesas não atribuídas.</p><form id="conclusaoForm"><label>Início do histórico de custos<input id="conclusaoInicio" type="date" value="'+esc(m.slice(0,4)+'-01-01')+'" max="'+esc(m)+'" required></label><button class="btn secondary" type="submit">Consultar obras</button></form><div id="conclusaoResultado" role="status"></div></details>';
}
function bindConclusaoObras(){
 const form=el('conclusaoForm');if(!form)return;let epoch=0;el('conclusaoInicio').onchange=()=>{epoch++;el('conclusaoResultado').replaceChildren();};
 form.onsubmit=async ev=>{ev.preventDefault();if(!scope||!drePermitido())return;const ctx=scope,e=++epoch,out=el('conclusaoResultado'),inicio=el('conclusaoInicio').value,btn=form.querySelector('button[type=submit]');btn.disabled=true;out.textContent='Consultando…';
 const vigente=()=>e===epoch&&valid(ctx.n,ctx.id,ctx.uid)&&out.isConnected&&el('conclusaoInicio').value===inicio;
 try{await ensureSession();if(!vigente())return;const r=await request('/rest/v1/rpc/ew_conclusao_obras_consultar',{method:'POST',token:session.access_token,timeoutMs:45000,body:{p_empresa_id:ctx.id,p_inicio:inicio}});if(!vigente())return;if(!r||!Array.isArray(r.obras))throw Error('Consulta incompleta.');
 const fmt=n=>n==null?'—':signed(n),pct=n=>n==null?'—':n.toLocaleString('pt-BR',{maximumFractionDigits:2})+'%',edit=dreEditar();
 out.innerHTML='<p class="hint">Data-base '+esc(r.data_base)+' · projeção somente quando previsão do dia, faturamento histórico conciliado, saldo válido e sem pendências de apropriação.</p>'+table(['Obra','Limite faturável','Faturado total','Saldo fabricação','Saldo instalação','Custo reconhecido no período','Custo restante estimado','Conclusão prevista','Resultado projetado parcial','Margem parcial','Ação'],r.obras.map(x=>{const d=conclusaoObra(x,r.data_base);return '<tr>'+[x.codigo+' · '+x.obra,fmt(d.limite),fmt(cents(x.faturado_fab)+cents(x.faturado_inst)),fmt(d.saldoFab),fmt(d.saldoInst),fmt(d.real.mat+d.real.ind+d.real.ci+d.real.des),fmt(d.restante),x.previsao?.conclusao||'—',fmt(d.resultado),pct(d.margem)].map(v=>'<td>'+esc(v)+'</td>').join('')+'<td>'+(edit?'<button type="button" class="btn secondary" data-conclusao-obra="'+esc(x.id)+'">Revisar previsão</button>':'')+'</td></tr>';}))+'<div id="conclusaoEdicao"></div>';
 for(const b of out.querySelectorAll('[data-conclusao-obra]'))b.onclick=()=>{if(!vigente()||!dreEditar())return;const x=r.obras.find(y=>y.id===b.dataset.conclusaoObra),p=x.previsao||{},v=n=>n==null?'':(cents(n)/100).toFixed(2);el('conclusaoEdicao').innerHTML='<form id="conclusaoEditForm"><h3>'+esc(x.codigo+' · '+x.obra)+'</h3><label>Conclusão prevista<input type="date" id="conclusaoData" min="'+esc(r.data_base)+'" value="'+esc(p.conclusao||r.data_base)+'" required></label>'+[['Material','Mat','material'],['Fabricação','Ind','industrial'],['Instalação','Inst','instalacao'],['Despesas','Desp','despesas']].map(([t,id,k])=>'<label>'+t+' a reconhecer (R$)<input type="number" min="0" step="0.01" required id="conclusao'+id+'" value="'+v(p[k])+'"></label>').join('')+'<label>Justificativa<input id="conclusaoMotivo" minlength="5" maxlength="400" required></label><button class="btn primary" type="submit">Salvar previsão</button></form>';
 el('conclusaoEditForm').onsubmit=e=>{e.preventDefault();if(!vigente()||!dreEditar())return;try{const n=id=>/^0+(?:\.0{1,2})?$/.test(el(id).value)?0:parseMoney(el(id).value);void gravar('ew_conclusao_obra_salvar',{p_obra_id:x.id,p_versao:p.versao||0,p_conclusao:el('conclusaoData').value,p_material:n('conclusaoMat'),p_industrial:n('conclusaoInd'),p_instalacao:n('conclusaoInst'),p_despesas:n('conclusaoDesp'),p_motivo:el('conclusaoMotivo').value.trim()},e.currentTarget.querySelector('button'),'Previsão registrada.');}catch(err){el('corpStatus').textContent=err.message;}};
 };
 }catch(err){if(vigente())out.textContent=err.message;}finally{if(btn.isConnected)btn.disabled=false;}
 };
}
function renderDre(r){
 if(!r)return '<div class="section panel"><h2>DRE gerencial</h2><p class="hint">Consulta indisponível neste momento. Atualize para tentar novamente.</p></div>';
 const d=dreCalcular(r),v=d.v;
 const rows=[
 ['Faturamento de fabricação',d.fab],['Faturamento de instalação',d.inst],['Receitas operacionais complementares',v('RECEITA_OPERACIONAL')],['Receita bruta registrada',d.receita],
 ['Deduções',-v('DEDUCOES')],['Receita líquida parcial',d.liquida],['Material reconhecido no resultado',-d.mat],['Mão de obra reconhecida',-v('CUSTO_MAO_OBRA')],['Custos indiretos reconhecidos',-v('CUSTO_INDIRETO')],['Serviços / custos diretos reconhecidos',-v('CUSTO_SERVICOS')],['Resultado bruto parcial',d.bruto],
 ['Despesas administrativas',-v('DESPESA_ADMIN')],['Despesas comerciais',-v('DESPESA_COMERCIAL')],['Despesas financeiras',-v('DESPESA_FINANCEIRA')],['Outras receitas',v('OUTRAS_RECEITAS')],['Tributos sobre lucro',-v('IMPOSTO_LUCRO')],['Resultado dos lançamentos classificados (parcial)',d.parcial]];
 const edit=dreEditar();
 const manuais=r.manuais.map(t=>'<tr><td>'+esc(t.descricao)+'<div class="hint">'+esc(t.categoria)+' · '+esc(t.centro_custo)+'</div></td><td>'+esc(t.competencia)+'</td><td>'+esc(money(t.valor_centavos))+'</td><td>'+esc(dreClasses[t.classe]||'A classificar')+(t.motivo?'<div class="hint">'+esc(t.motivo)+'</div>':'')+'</td><td>'+((edit&&(!t.versao||can(t.tipo,true)))?'<button type="button" class="btn secondary" data-dre-class="'+esc(t.id)+'">'+(t.versao?'Revisar':'Classificar')+'</button>':'')+'</td></tr>');
 const reconhecimentos=r.reconhecimentos.map(x=>'<tr><td>'+esc(x.competencia)+'</td><td>'+esc(x.fabrica||'A atribuir')+'</td><td>'+esc(money(x.valor_centavos))+'</td><td>'+esc(x.valido?'Reconhecido':'Origem pendente')+'</td><td>'+esc(x.motivo)+'</td><td>'+(temPermissao('financeiro.cancelar_despesas')?'<button type="button" class="btn secondary" data-dre-reverse="'+esc(x.id)+'">Estornar</button>':'')+'</td></tr>');
 return '<div class="section panel"><h2>DRE gerencial · competência</h2>'+
 '<p class="notice">Apuração parcial. Não é lucro líquido definitivo: ainda depende do encerramento contábil, custos e receitas não registrados, tributos e conciliação. Compras e caixa não entram automaticamente; materiais somente após reconhecimento vinculado ao faturamento. O período considera a competência, não a data de pagamento.</p>'+
 '<div class="stats" style="grid-template-columns:repeat(auto-fit,minmax(min(100%,180px),1fr))">'+kpi('Receita registrada',signed(d.receita))+kpi('Resultado parcial classificado',signed(d.parcial))+kpi('Margem bruta parcial',d.liquida>0?(100*d.bruto/d.liquida).toLocaleString('pt-BR',{maximumFractionDigits:2})+'%':'—')+kpi('Margem do resultado parcial',d.liquida>0?(100*d.parcial/d.liquida).toLocaleString('pt-BR',{maximumFractionDigits:2})+'%':'—')+kpi('Contas a classificar',String(d.p))+kpi('Reconhecimentos em conferência',String(d.pend))+'</div>'+
 table(['Demonstração','Valor (R$)'],rows.map(([l,n])=>cells([l,signed(n)])))+
 '<h3>Classificação de contas manuais</h3><p class="hint">Classifique uma única vez por competência. Use Fora do resultado para valores patrimoniais e adiantamentos. Não inclua novamente documentos de obra ou compras já registrados. Custos de produção entram somente quando reconhecidos no resultado.</p>'+
 (d.total>r.manuais.length?'<p class="hint">Mostrando 500 contas. Reduza o período para localizar outras.</p>':'')+
 table(['Conta','Competência','Valor','Classe','Ação'],manuais)+'<div id="dreClassForm"></div>'+
 '<h3>Reconhecimento de materiais no resultado</h3><p class="hint">Escolha um consumo fiscalmente comprovado e o faturamento de fabricação correspondente. Reconheça apenas a parcela de material efetivamente incorporada ao custo vendido. O saldo é limitado pelo custo comprovado; não gera novo pagamento nem baixa de estoque. Lote sem código exige conferência manual.</p>'+
 '<p class="hint">'+d.disp+' consumo(s) com saldo e faturamento compatível no período.</p>'+
 (edit&&r.materiais.length?'<form id="dreMatForm"><div class="finFormRows"><label>Consumo<select id="dreMat">'+option('','Selecione')+r.materiais.map(m=>option(m.movimento_id,m.obra+' · '+(m.codigo||'Lote / sem código')+' · '+(m.fabrica||'Fábrica a atribuir')+' · '+m.data_consumo+' · saldo '+money(m.saldo_centavos))).join('')+'</select></label><label>Faturamento<select id="dreFatura" required><option value="">Selecione o consumo</option></select></label><label>Valor a reconhecer (R$)<input id="dreValor" inputmode="decimal" required></label><label>Justificativa<input id="dreMotivo" minlength="5" maxlength="400" required></label></div><button id="dreMatSubmit" class="btn primary" type="submit">Reconhecer material</button></form>':'')+
 '<h3>Reconhecimentos do período</h3>'+table(['Competência','Fábrica','Valor','Situação','Justificativa','Ação'],reconhecimentos)+'</div>';
}
function bindDre(){
 if(!state?.dre)return;
 const d=state.dre;
 for(const b of el('corpDre').querySelectorAll('[data-dre-class]'))b.addEventListener('click',()=>{
  const t=d.manuais.find(x=>x.id===b.dataset.dreClass);if(!t||!dreEditar()||(t.versao&&!can(t.tipo,true)))return;
  el('dreClassForm').innerHTML='<form class="section panel" id="dreClasseForm"><h3>'+esc(t.descricao)+'</h3><div class="finFormRows"><label>Classe<select id="dreClasse">'+option('','Selecione')+dreOpcoes(t.tipo).map(k=>option(k,dreClasses[k])).join('')+'</select></label><label>Justificativa<input id="dreClasseMotivo" minlength="5" maxlength="400" required></label></div><button id="dreClasseSubmit" class="btn primary" type="submit">Salvar classificação</button> <button id="dreClasseFechar" class="btn secondary" type="button">Cancelar</button></form>';
  el('dreClasse').value=t.classe||'';el('dreClasseFechar').addEventListener('click',()=>el('dreClassForm').replaceChildren());
  el('dreClasseForm').addEventListener('submit',ev=>{ev.preventDefault();const k=el('dreClasse').value,m=el('dreClasseMotivo').value.trim();if(!dreOpcoes(t.tipo).includes(k)||m.length<5){el('corpStatus').textContent='Informe classe e justificativa.';return;}
   if(window.confirm('Classificar '+money(t.valor_centavos)+' em '+dreClasses[k]+'? A competência do título será mantida.'))void gravar('ew_dre_classificar_titulo',{p_titulo_id:t.id,p_versao:t.versao,p_classe:k,p_motivo:m},el('dreClasseSubmit'),'Classificação registrada.');});
  el('dreClassForm').scrollIntoView({block:'nearest',behavior:'smooth'});
 });
 if(el('dreMatForm')){
  el('dreMat').addEventListener('change',()=>{
   const m=d.materiais.find(x=>x.movimento_id===el('dreMat').value);
   el('dreFatura').innerHTML=option('','Selecione')+(m?m.faturas.map(f=>option(f.id,f.numero+' · '+f.data)).join(''):'');
   el('dreValor').value=m?(cents(m.saldo_centavos)/100).toFixed(2):'';
  });
  el('dreMatForm').addEventListener('submit',ev=>{ev.preventDefault();try{
   const m=d.materiais.find(x=>x.movimento_id===el('dreMat').value),f=el('dreFatura').value,n=parseMoney(el('dreValor').value),motivo=el('dreMotivo').value.trim();
   if(!dreEditar()||!m||!m.faturas.some(x=>x.id===f)||n>cents(m.saldo_centavos)||motivo.length<5)throw Error('Confira consumo, documento, saldo e justificativa.');
   if(window.confirm('Reconhecer '+money(n)+' de material efetivamente vendido no resultado deste faturamento? Não altera o estoque nem o caixa.'))void gravar('ew_dre_reconhecer_material',{p_movimento_id:m.movimento_id,p_faturamento_id:f,p_valor_centavos:n,p_motivo:motivo},el('dreMatSubmit'),'Material reconhecido no resultado.');
  }catch(e){el('corpStatus').textContent=e.message;}});
 }
 for(const b of el('corpDre').querySelectorAll('[data-dre-reverse]'))b.addEventListener('click',()=>{
  if(!temPermissao('financeiro.cancelar_despesas'))return;
  const motivo=window.prompt('Motivo do estorno do reconhecimento (5 a 400 caracteres):');if(motivo===null)return;
  if(motivo.trim().length<5||motivo.length>400){el('corpStatus').textContent='Informe motivo válido.';return;}
  if(window.confirm('Estornar somente o reconhecimento de resultado? Estoque e caixa permanecem inalterados.'))void gravar('ew_dre_estornar_material',{p_id:b.dataset.dreReverse,p_motivo:motivo.trim()},b,'Reconhecimento estornado.');
 });
}
function rateioValidar(r){
 if(!r||!['titulos','liberacoes','rateios','fabrica','obras','itens'].every(k=>Array.isArray(r[k])))throw Error('Rateio incompleto.');
 const receita=cents(r.receita_centavos),material=cents(r.material_centavos),industrial=cents(r.industrial_classificado_centavos),rateado=cents(r.rateado_centavos),pend=cents(r.rateios_pendentes);
 if(rateado>industrial||r.rateios.filter(x=>!x.valido).length!==pend||r.rateios.filter(x=>x.valido).reduce((a,x)=>a+cents(x.valor_centavos),0)!==rateado)throw Error('Rateios não conciliam.');
 for(const lista of [r.fabrica,r.obras]){
  for(const [k,total] of [['receita_centavos',receita],['material_centavos',material],['rateio_centavos',rateado]])if(lista.reduce((a,x)=>a+cents(x[k]),0)!==total)throw Error('Totais de contribuição não conciliam.');
 }
 const itensTotal=cents(r.itens_total),titulosTotal=cents(r.titulos_total);
 if(r.itens.length>itensTotal||r.titulos.length>titulosTotal)throw Error('Quantidade de registros não concilia.');
 const completo=r.itens.length===itensTotal;
 for(const [k,total] of [['receita_centavos',receita],['material_centavos',material],['rateio_centavos',rateado]]){
  const subtotal=r.itens.reduce((a,x)=>a+cents(x[k]),0);
  if(!Number.isSafeInteger(subtotal)||subtotal>total||(completo&&subtotal!==total))throw Error('Totais por código não conciliam.');
 }
 for(const x of r.itens){const a=Number(x.area_faturada);if(x.area_faturada===null||x.area_faturada===''||!Number.isFinite(a)||a<0)throw Error('Área faturada inválida.');}
 const contribuicao=receita-material-rateado;
 if(!Number.isSafeInteger(contribuicao))throw Error('Contribuição fora do limite.');
 return {receita,material,industrial,rateado,pend,saldo:industrial-rateado,contribuicao,itensTotal,titulosTotal};
}
function distribuirRateioPorQuantidade(total,liberacoes){
 const t=cents(total);if(t<=0||!liberacoes.length||new Set(liberacoes.map(l=>l.id)).size!==liberacoes.length)throw Error('Selecione liberações distintas e saldo positivo.');
 const rows=liberacoes.map(l=>{const q=Number(l.quantidade);if(!Number.isSafeInteger(q)||q<=0)throw Error('Quantidade de liberação inválida.');return {id:l.id,q:BigInt(q)};});
 const sum=rows.reduce((a,r)=>a+r.q,0n),value=BigInt(t);
 for(const r of rows){r.centavos=value*r.q/sum;r.resto=value*r.q%sum;}
 let extra=value-rows.reduce((a,r)=>a+r.centavos,0n);
 const rank=[...rows].sort((a,b)=>a.resto>b.resto?-1:a.resto<b.resto?1:String(a.id).localeCompare(String(b.id)));
 for(const r of rank){if(extra===0n)break;r.centavos++;extra--;}
 return rows.map(r=>({id:r.id,centavos:Number(r.centavos)}));
}
function indicadorFabrica(x){
 const receita=cents(x.receita_centavos),material=cents(x.material_centavos),rateio=cents(x.rateio_centavos),custo=material+rateio,contribuicao=receita-custo;
 const area=x.area_m2===null?null:Number(x.area_m2);
 if(!Number.isSafeInteger(custo)||!Number.isSafeInteger(contribuicao)||(area!==null&&(!Number.isFinite(area)||area<=0)))throw Error('Indicadores não conciliados.');
 return {receita,custo,contribuicao,area,custoM2:area?custo/area:null,margem:receita?100*contribuicao/receita:null};
}
function renderIndicadores(r){
 if(!r||!Array.isArray(r.fabrica))return '<div class="panel section"><h2>Indicadores industriais por fábrica</h2><p class="hint">Consulta indisponível.</p></div>';
 try{const fmt=n=>Number(n).toLocaleString('pt-BR',{maximumFractionDigits:3});
 const rows=r.fabrica.map(x=>{const d=indicadorFabrica(x),kg=Number(x.kg_registrado),estimado=Number(x.kg_estimado),historico=Number(x.kg_historico),pend=cents(x.peso_pendente),base=cents(x.peso_com_base);
 if(!Number.isFinite(kg)||kg<0||!Number.isFinite(estimado)||estimado<0||!Number.isFinite(historico)||historico<0)throw Error('Peso inválido.');
 return cells([x.fabrica||'A atribuir',money(d.receita),d.area===null?'—':fmt(d.area),money(d.custo),d.custoM2===null?'—':money(d.custoM2),signed(d.contribuicao),d.margem===null?'—':fmt(d.margem)+'%',base?fmt(kg):'—',base?fmt(historico):'—',base?fmt(estimado):'—',String(pend)]);
 });
 return '<div class="panel section"><h2>Indicadores industriais por fábrica</h2><p class="notice">Custo reconhecido/m² faturado e margem de contribuição são parciais, não custo integral de fabricação nem lucro líquido. A área exige atribuição conciliada à receita da fábrica. Peso em kg registrado refere-se a movimentos em kg; peso histórico congela o peso linear no momento do consumo; estimativa retroativa usa o cadastro atual. Não equivale a pesagem nem a peso líquido da esquadria. Movimentos de lote não são divididos entre itens.</p>'+
 table(['Fábrica','Receita fabricação','Área faturada (m²)','Custo reconhecido','Custo parcial/m²','Contribuição parcial','Margem parcial','Kg registrados','Kg históricos','Kg estimados retroativos','Pendências peso'],rows)+'</div>';
 }catch(e){return '<div class="panel section"><h2>Indicadores industriais por fábrica</h2><p class="hint">Dados não conciliados: '+esc(e.message)+'</p></div>';}
}
function conciliacaoIndustrialEstado(r){
 const tem=Object.hasOwn(r,'origens_divergentes_centavos')||Object.hasOwn(r,'vinculos_divergentes');
 const pend=cents(r.rateios_pendentes),saldo=cents(r.industrial_sem_rateio_bruto??(cents(r.industrial_classificado_centavos)-cents(r.rateado_centavos)));
 if(!tem)return {completo:false,provisorio:true,pend,saldo,divergente:null,vinculos:null};
 const divergente=cents(r.origens_divergentes_centavos),vinculos=cents(r.vinculos_divergentes);
 if(divergente>0&&pend===0)throw Error('Divergências sem rateios pendentes.');
 if(Object.hasOwn(r,'resultado_provisorio')&&(typeof r.resultado_provisorio!=='boolean'||(!r.resultado_provisorio&&(pend>0||saldo>0||vinculos>0||divergente>0))))throw Error('Estado de conciliação incompatível.');
 return {completo:true,provisorio:pend>0||saldo>0||vinculos>0||divergente>0||r.resultado_provisorio===true,pend,saldo,divergente,vinculos};
}
function renderConciliacaoIndustrial(r){
 const d=conciliacaoIndustrialEstado(r);
 return '<div class="panel section" role="status"><h3>Conciliação dos custos industriais</h3><p class="notice">'+(d.completo?(d.provisorio?'Resultado industrial provisório: existem custos ou vínculos a conferir.':'Sem pendências nos indicadores industriais consultados; não equivale a fechamento contábil.'):'Conferência de origens ainda indisponível nesta versão do servidor. Não considere o resultado definitivo.')+' O DRE registrado não deve ser reduzido por falta de atribuição à obra.</p><div class="stats" style="grid-template-columns:repeat(auto-fit,minmax(min(100%,180px),1fr))">'+kpi('Custos ainda não atribuídos',money(d.saldo))+kpi('Rateios em revisão',String(d.pend))+kpi('Rateios com origem divergente',d.divergente===null?'Não disponível':money(d.divergente))+kpi('Vínculos de origem em revisão',d.vinculos===null?'Não disponível':String(d.vinculos))+'</div></div>';
}
function renderRateio(r){
 if(!r)return '<div class="section panel"><h2>Custos industriais e rentabilidade</h2><p class="hint">Consulta indisponível neste momento.</p></div>';
 const d=rateioValidar(r),edit=dreEditar(),titles=r.titulos.filter(t=>cents(t.valor_centavos)>cents(t.usado_centavos));
 const resultado=x=>cents(x.receita_centavos)-cents(x.material_centavos)-cents(x.rateio_centavos);
 const vals=x=>[money(x.receita_centavos),money(x.material_centavos),money(x.rateio_centavos),signed(resultado(x))];
 const headers=['Local','Receita fabricação','Material reconhecido','Custos industriais rateados','Contribuição parcial'];
 const area=x=>{const n=Number(x);if(!Number.isFinite(n)||n<0)throw Error('Área inválida.');return n.toLocaleString('pt-BR',{maximumFractionDigits:6});};
 return '<div class="section panel"><h2>Custos industriais e rentabilidade</h2><p class="notice">Contribuição parcial de fabricação = receita de fabricação menos material reconhecido e custos industriais rateados. Não é lucro definitivo e não inclui instalação, impostos, despesas gerais nem custos sem atribuição. Rateio não cria despesa: o título já está na DRE.</p>'+
 '<div class="stats" style="grid-template-columns:repeat(auto-fit,minmax(min(100%,180px),1fr))">'+kpi('Custos industriais classificados',money(d.industrial))+kpi('Custos industriais rateados',money(d.rateado))+kpi('Custos industriais a atribuir',money(d.saldo))+kpi('Rateios em conferência',String(d.pend))+kpi('Contribuição parcial de fabricação',signed(d.contribuicao))+'</div>'+
 renderConciliacaoIndustrial(r)+
 '<h3>Contribuição por fábrica</h3>'+table(headers,r.fabrica.map(x=>cells([x.fabrica||'A atribuir',...vals(x)])))+
 '<h3>Contribuição por obra</h3>'+table(headers,r.obras.map(x=>cells([x.obra+' · '+x.codigo,...vals(x)])))+
 '<h3>Custo reconhecido por código de esquadria</h3><p class="hint">Material e custos industriais apropriados ao resultado no período. O custo por m² faturado é parcial, não custo completo de uma unidade física. Lotes sem identificação permanecem separados.</p>'+
 (cents(r.itens_total)>r.itens.length?'<p class="hint">Exibindo até 500 códigos; totais abrangem todos.</p>':'')+
 table(['Obra','Código','Área faturada (m²)','Material reconhecido','Custos rateados','Custo reconhecido total','Custo parcial/m²','Contribuição parcial'],r.itens.map(x=>{
  const c=cents(x.material_centavos)+cents(x.rateio_centavos),a=Number(x.area_faturada);
  return cells([x.obra,x.codigo||'Lote / sem código',area(a),money(x.material_centavos),money(x.rateio_centavos),money(c),a>0&&c>0?signed(c/a):'—',signed(resultado(x))]);
 }))+
 '<h3>Ratear mão de obra e despesas industriais</h3><p class="hint">Classifique antes o título na DRE como mão de obra, custo indireto ou serviço. Selecione a liberação completa de uma esquadria e informe somente a parcela efetivamente apropriada. O saldo do título limita a soma dos rateios. A lista apresenta até 500 liberações recentes compatíveis com o mês da competência.</p>'+
 (d.titulosTotal>r.titulos.length?'<p class="hint">Lista de títulos limitada a 500 registros. Reduza o período para localizar outros.</p>':'')+
 (edit&&titles.length?'<form id="rateioForm"><div class="finFormRows"><label>Título de custo<select id="rateioTitulo">'+option('','Selecione')+titles.map(t=>option(t.id,t.descricao+' · '+t.centro_custo+' · '+t.competencia+' · saldo '+money(cents(t.valor_centavos)-cents(t.usado_centavos)))).join('')+'</select></label><label>Liberação<select id="rateioLiberacao" required><option value="">Selecione o título</option></select></label><label>Valor (R$)<input id="rateioValor" inputmode="decimal" required></label><label>Critério / justificativa<input id="rateioMotivo" minlength="5" maxlength="400" required placeholder="Ex.: horas trabalhadas nesta liberação"></label></div><button id="rateioSubmit" class="btn primary" type="submit">Registrar rateio</button></form><details><summary>Rateio proporcional em lote</summary><p class="hint">Escolha até 100 liberações completas. Área = largura × altura × unidades liberadas. Peso informado = kg totais de cada liberação, conferidos pelo operador; não é peso apurado pelo estoque. Peso histórico consumido utiliza registros novos de consumo individual; sem base completa, o lote é recusado. A prévia não grava valores.</p><label>Critério<select id="rateioSimCriterio"><option value="QUANTIDADE">Quantidade de esquadrias</option><option value="AREA">Área liberada (m²)</option><option value="PESO_INFORMADO">Peso informado (kg)</option><option value="PESO_CONSUMO">Peso histórico consumido (kg)</option></select></label><label>Justificativa do lote<input id="rateioSimMotivo" maxlength="300" minlength="5"></label><div id="rateioSimLista"></div><button type="button" id="rateioSimular" class="btn secondary">Calcular prévia do saldo</button><div id="rateioSimResultado" role="status"></div><button type="button" id="rateioSimConfirmar" class="btn primary" disabled>Registrar lote</button></details>':'<p class="hint">Nenhum título com saldo disponível para rateio, ou acesso somente consulta.</p>')+
 '<h3>Histórico de rateios ativos</h3>'+table(['Obra','Esquadria','Fábrica','Competência','Classe','Valor','Situação / critério','Ação'],r.rateios.map(x=>'<tr>'+[x.obra||'Histórico',x.codigo||'Histórico',x.fabrica,x.competencia,dreClasses[x.classe]||x.classe,money(x.valor_centavos),(x.valido?'Apropriado':'Em conferência')+' · '+x.motivo].map(v=>'<td>'+esc(v)+'</td>').join('')+'<td>'+(temPermissao('financeiro.cancelar_despesas')?'<button type="button" class="btn secondary" data-rateio-reverse="'+esc(x.id)+'">Estornar</button>':'')+'</td></tr>'))+'</div>';
}
function bindRateio(){
 if(!state?.rateio||!el('corpRateio'))return;
 const r=state.rateio;
 if(el('rateioForm')){
  let previa=null,previewSeq=0;
  const limparPrevia=()=>{previewSeq++;previa=null;el('rateioSimResultado').replaceChildren();el('rateioSimConfirmar').disabled=true;};
  const elegiveis=t=>r.liberacoes.filter(l=>(!t.galpao_id||t.centro_custo.trim()===l.fabrica.trim())&&l.data_liberacao.slice(0,7)<=t.competencia.slice(0,7));
  el('rateioTitulo').addEventListener('change',()=>{
   const t=r.titulos.find(x=>x.id===el('rateioTitulo').value);
   el('rateioLiberacao').innerHTML=option('','Selecione')+(t?elegiveis(t).map(l=>option(l.id,l.obra+' · '+l.codigo+' · '+l.fabrica+' · '+l.quantidade+' un. · '+l.data_liberacao)).join(''):'');
   el('rateioValor').value='';
   limparPrevia();el('rateioSimLista').innerHTML=t?elegiveis(t).map(l=>'<div style="display:flex;gap:8px;align-items:center;flex-wrap:wrap"><label><input type="checkbox" data-rateio-sim="'+esc(l.id)+'" style="width:16px;height:16px"> '+esc(l.obra+' · '+l.codigo+' · '+l.fabrica+' · '+l.quantidade+' un.')+'</label><label data-peso-label hidden>Peso total (kg)<input type="number" min="0.001" max="1000000" step="0.001" data-rateio-peso="'+esc(l.id)+'"></label></div>').join(''):'Escolha um título acima.';atualizarPeso();
  });
  const atualizarPeso=()=>el('rateioSimLista').querySelectorAll('[data-peso-label]').forEach(x=>x.hidden=el('rateioSimCriterio').value!=='PESO_INFORMADO');
  el('rateioSimCriterio').addEventListener('change',()=>{limparPrevia();atualizarPeso();});
  el('rateioSimMotivo').addEventListener('input',limparPrevia);
  el('rateioSimLista').addEventListener('change',limparPrevia);el('rateioSimLista').addEventListener('input',limparPrevia);
  el('rateioSimular').addEventListener('click',async()=>{
   limparPrevia();const n=previewSeq,btn=el('rateioSimular'),out=el('rateioSimResultado'),ctx=scope;
   try{const t=r.titulos.find(x=>x.id===el('rateioTitulo').value),criterio=el('rateioSimCriterio').value,motivo=el('rateioSimMotivo').value.trim();
    if(!dreEditar()||!t||!ctx||!valid(ctx.n,ctx.id,ctx.uid)||motivo.length<5||motivo.length>300)throw Error('Escolha um título e informe justificativa válida.');
    const ids=new Set([...el('rateioSimLista').querySelectorAll('[data-rateio-sim]:checked')].map(b=>b.dataset.rateioSim));
    const pesos=new Map([...el('rateioSimLista').querySelectorAll('[data-rateio-peso]')].map(b=>[b.dataset.rateioPeso,Number(b.value)]));
    const ls=elegiveis(t).filter(l=>ids.has(l.id));if(!ls.length||ls.length>100)throw Error('Selecione de 1 a 100 liberações.');
    const selecao=ls.map(l=>({id:l.id,peso_kg:criterio==='PESO_INFORMADO'?pesos.get(l.id):null}));
    if(criterio==='PESO_INFORMADO'&&selecao.some(x=>!Number.isFinite(x.peso_kg)||x.peso_kg<=0||x.peso_kg>1000000))throw Error('Informe o peso total de cada liberação.');
    const body={p_titulo_id:t.id,p_versao:t.versao,p_criterio:criterio,p_selecao:selecao,p_motivo:motivo};
    btn.disabled=true;out.textContent='Calculando no servidor…';await ensureSession();if(!valid(ctx.n,ctx.id,ctx.uid)||n!==previewSeq)return;
    const p=await request('/rest/v1/rpc/ew_rateio_industrial_lote',{method:'POST',token:session.access_token,timeoutMs:45000,body:{p_empresa_id:ctx.id,p_operacao_id:crypto.randomUUID(),...body,p_confirmar:false,p_previa:null}});
    if(!valid(ctx.n,ctx.id,ctx.uid)||n!==previewSeq||!out.isConnected)return;
    if(!p||p.criterio!==criterio||!Array.isArray(p.linhas)||p.linhas.length!==ls.length||new Set(p.linhas.map(x=>x.id)).size!==ls.length||p.linhas.some(x=>!ids.has(x.id)||!Number.isFinite(Number(x.peso))||Number(x.peso)<=0)||p.linhas.reduce((sum,x)=>sum+cents(x.centavos),0)!==cents(p.saldo_centavos)||cents(p.saldo_centavos)!==cents(t.valor_centavos)-cents(t.usado_centavos))throw Error('Prévia não conciliada. Atualize o financeiro.');
    previa={...body,p_confirmar:true,p_previa:p.linhas};
    out.innerHTML=table(['Obra','Código','Fábrica','Base do rateio','Valor sugerido'],p.linhas.map(x=>{const l=ls.find(y=>y.id===x.id);return cells([l.obra,l.codigo,l.fabrica,Number(x.peso).toLocaleString('pt-BR',{maximumFractionDigits:6}),money(x.centavos)]);}))+'<p class="hint">Total: '+esc(money(p.saldo_centavos))+'</p>';
    el('rateioSimConfirmar').disabled=false;
   }catch(e){if(n===previewSeq&&out.isConnected)out.textContent=e.message;}finally{if(btn.isConnected)btn.disabled=false;}
  });
  el('rateioSimConfirmar').addEventListener('click',()=>{if(!previa||!dreEditar())return;if(window.confirm('Registrar todos os rateios da prévia em uma única operação? Não cria nova despesa na DRE.'))void gravar('ew_rateio_industrial_lote',previa,el('rateioSimConfirmar'),'Lote registrado.');});
  el('rateioForm').addEventListener('submit',ev=>{ev.preventDefault();try{
   const t=r.titulos.find(x=>x.id===el('rateioTitulo').value),l=el('rateioLiberacao').value,n=parseMoney(el('rateioValor').value),m=el('rateioMotivo').value.trim();
   if(!dreEditar()||!t||!elegiveis(t).some(x=>x.id===l)||n>cents(t.valor_centavos)-cents(t.usado_centavos)||m.length<5)throw Error('Confira título, liberação, saldo e justificativa.');
   if(window.confirm('Atribuir '+money(n)+' à liberação escolhida? Não cria uma nova despesa na DRE.'))void gravar('ew_rateio_industrial_criar',{p_titulo_id:t.id,p_liberacao_id:l,p_versao:t.versao,p_valor_centavos:n,p_motivo:m},el('rateioSubmit'),'Rateio registrado.');
  }catch(e){el('corpStatus').textContent=e.message;}});
 }
 for(const b of el('corpRateio').querySelectorAll('[data-rateio-reverse]'))b.addEventListener('click',()=>{
  if(!temPermissao('financeiro.cancelar_despesas'))return;
  const m=window.prompt('Motivo do estorno do rateio (5 a 400 caracteres):');if(m===null)return;
  if(m.trim().length<5||m.length>400){el('corpStatus').textContent='Informe motivo válido.';return;}
  if(window.confirm('Estornar somente a atribuição de custo? O título e a DRE permanecem inalterados.'))void gravar('ew_rateio_industrial_estornar',{p_id:b.dataset.rateioReverse,p_motivo:m.trim()},b,'Rateio estornado.');
 });
}
function previsaoTitulos(r){
 const map=new Map();let pagar=0,receber=0;
 for(const t of r.titulos){
  if(t.cancelado_em||!t.origem_valida)continue;
  const n=cents(t.saldo_centavos);if(!n)continue;
  const data=String(t.vencimento||'');if(!/^\d{4}-\d{2}-\d{2}$/.test(data))throw Error('Vencimento inválido.');
  const mes=data.slice(0,7),x=map.get(mes)||{mes,pagar:0,receber:0};
  if(t.tipo==='PAGAR'){x.pagar+=n;pagar+=n;}else{x.receber+=n;receber+=n;}map.set(mes,x);
 }
 if(!Number.isSafeInteger(pagar)||!Number.isSafeInteger(receber)||pagar>cents(r.a_pagar_centavos)||receber>cents(r.a_receber_centavos))throw Error('Previsão não conciliada.');
 const completa=r.titulos.length===cents(r.titulos_total);
 if(completa&&(pagar!==cents(r.a_pagar_centavos)||receber!==cents(r.a_receber_centavos)))throw Error('Saldos não conciliados.');
 return {linhas:[...map.values()].sort((a,b)=>a.mes.localeCompare(b.mes)),pagar,receber,completa};
}
function renderPrevisaoTitulos(r){
 try{const p=previsaoTitulos(r);
 return '<div class="section panel"><h2>Previsão de pagamentos e recebimentos</h2><p class="hint">Por vencimento dos títulos programados e ativos, descontadas as baixas. Valores vencidos permanecem no mês original. Não inclui compromissos sem título, frete sem documento ou saldo bancário. '+(p.completa?'':'Lista parcial de títulos; confira os indicadores globais. ') +(!r.escopo_completo?'Visão restrita pelas permissões.':'')+'</p>'+
 table(['Mês de vencimento','A pagar','A receber','Fluxo previsto líquido'],p.linhas.map(x=>cells([x.mes,money(x.pagar),money(x.receber),signed(x.receber-x.pagar)])))+'</div>';
 }catch(e){return '<div class="section panel"><h2>Previsão de pagamentos e recebimentos</h2><p class="hint">Consulta não conciliada: '+esc(e.message)+'</p></div>';}
}
function renderCoberturaIndustrial(r){
 if(!r.dre||!r.rateio)return '';
 try{const dre=dreCalcular(r.dre),d=rateioValidar(r.rateio);
 return '<div class="section panel"><h2>Cobertura dos custos de fabricação</h2><p class="hint">Os custos reconhecidos não são necessariamente integrais. Antes de considerar o resultado definitivo, confira as pendências e os custos sem atribuição, inclusive frete não incluído no preço dos materiais. Não somar novamente despesas já reconhecidas na DRE.</p>'+
 table(['Verificação','Posição'],[cells(['Custos industriais classificados',money(d.industrial)]),cells(['Custos industriais rateados',money(d.rateado)]),cells(['Custos industriais ainda sem rateio',money(d.saldo)]),cells(['Títulos manuais sem classificação',String(dre.p)]),cells(['Reconhecimentos de material pendentes',String(dre.pend)]),cells(['Rateios industriais em conferência',String(d.pend)])])+'</div>';
 }catch(e){return '<p class="hint">Cobertura de custos não conciliada.</p>';}
}
const comprasFinanceiro=()=>auth()&&temPermissao('compras.consultar')&&temPermissao('compras.consultar_valores');
function renderComprasFinanceiro(r){
 if(!r||!['linhas','pedidos','fretes_disponiveis'].every(k=>Array.isArray(r[k])))return '<div class="section panel"><h2>Previsão financeira de compras</h2><p class="hint">Consulta indisponível.</p></div>';
 try{
 const total=cents(r.total),saldo=cents(r.saldo_programado_centavos),sem=cents(r.sem_programacao_centavos),pend=cents(r.pendencias);
 const ids=new Set();let s=0,n=0,p=0;
 for(const x of r.linhas){const key=x.origem_tipo+'|'+x.origem_id;if(ids.has(key)||!Array.isArray(x.pedidos))throw Error('Documento duplicado ou inválido.');ids.add(key);
 if(x.situacao==='PROGRAMADO')s+=cents(x.saldo_centavos);else if(x.situacao==='SEM_PROGRAMACAO')n+=cents(x.valor_centavos);else p++;}
 if(r.linhas.length>total||s>saldo||n>sem||p>pend||(r.linhas.length===total&&(s!==saldo||n!==sem||p!==pend)))throw Error('Previsão não conciliada.');
 const form=can('PAGAR')&&r.pedidos.length&&r.fretes_disponiveis.length?'<h3>Vincular frete externo já programado</h3><form id="corpFreteForm"><div class="finFormRows"><label>Conta de frete existente<select id="corpFreteTitulo" required>'+option('','Selecione')+r.fretes_disponiveis.map(t=>option(t.id,t.descricao+' · '+t.numero_documento+' · '+money(t.valor_centavos))).join('')+'</select></label><label>Pedido<select id="corpFretePedido" required>'+option('','Selecione')+r.pedidos.map(t=>option(t.id,'Pedido #'+t.numero)).join('')+'</select></label></div><label>Justificativa<input id="corpFreteMotivo" required minlength="5" maxlength="300"></label><p class="hint">Vincule somente frete cobrado em documento separado, não incluído no preço da nota de materiais. Não cria conta ou baixa adicional, nem altera a valorização do estoque. Vínculo único por título.</p><button type="submit" class="btn primary">Vincular frete</button></form>':'';
 return '<div class="section panel"><h2>Previsão financeira de compras</h2><p class="hint">Documentos fiscais já ligados aos pedidos e fretes externos vinculados. Documento compartilhado aparece uma única vez. Valores são parte das contas empresariais, não somar novamente. Pedido sem documento não gera vencimento automaticamente. '+(r.linhas.length<total?'Lista limitada aos primeiros 500 documentos.':'')+'</p><p><strong>Saldo programado: '+money(saldo)+' · Documentos sem programação: '+money(sem)+' · Pendências: '+pend+'</strong></p>'+
 table(['Pedido(s)','Natureza','Documento','Fornecedor','Vencimento','Saldo','Situação'],r.linhas.map(x=>cells([x.pedidos.map(n=>'#'+n).join(', '),x.natureza==='FRETE_EXTERNO'?'Frete externo':'Documento de compra',x.numero_documento||'—',x.contraparte||'—',x.vencimento||'—',x.saldo_centavos===null?'—':money(x.saldo_centavos),x.situacao])))+form+'</div>';
 }catch(e){return '<div class="section panel"><h2>Previsão financeira de compras</h2><p class="hint">Dados não conciliados: '+esc(e.message)+'</p></div>';}
}
function bindFrete(){
 const form=el('corpFreteForm');if(!form)return;
 form.onsubmit=ev=>{ev.preventDefault();const r=state?.comprasFinanceiro,t=el('corpFreteTitulo').value,p=el('corpFretePedido').value,m=el('corpFreteMotivo').value.trim();if(!comprasFinanceiro()||!can('PAGAR')||!r?.fretes_disponiveis.some(x=>x.id===t)||!r.pedidos.some(x=>x.id===p)||m.length<5||m.length>300)return;
 if(window.confirm('Vincular o título de frete existente ao pedido? Confirme que o frete não está incluído na nota dos materiais. Não será criada outra conta a pagar.'))void gravar('ew_fin_vincular_frete',{p_titulo_id:t,p_pedido_id:p,p_motivo:m},form.querySelector('button[type=submit]'),'Frete vinculado ao pedido.');};
}
function renderProdutividade(r){
 if(!r||!Array.isArray(r.fabrica))return '<div class="section panel"><h2>Produtividade industrial</h2><p class="hint">Consulta indisponível.</p></div>';
 try{const dias=cents(r.dias);if(!dias||dias>367)throw Error('Período inválido.');
 const fmt=x=>{const n=Number(x);if(x==null||!Number.isFinite(n)||n<0)throw Error('Área inválida.');return n.toLocaleString('pt-BR',{maximumFractionDigits:3});};
 return '<div class="section panel"><h2>Produtividade industrial</h2><p class="hint">Liberações completas e expedições ativas no período. São etapas distintas; a expedição pode corresponder a liberações de outros meses. Área expedida/dia corrido não representa horas trabalhadas nem produção concluída.</p>'+table(['Fábrica','Un. liberadas','m² liberados','m² expedidos','m² expedidos/dia corrido','Pendências de área'],r.fabrica.map(x=>cells([x.fabrica||'A atribuir',String(cents(x.unidades_liberadas)),fmt(x.area_liberada),fmt(x.area_expedida),fmt(Number(x.area_expedida)/dias),String(cents(x.pendencias_liberacao)+cents(x.pendencias_expedicao))])))+'</div>';
 }catch(e){return '<div class="section panel"><h2>Produtividade industrial</h2><p class="hint">Dados inválidos: '+esc(e.message)+'</p></div>';}
}
function renderFretesHistorico(r){
 if(!Array.isArray(r))return '<p class="hint">Histórico de fretes indisponível.</p>';
 return '<div class="section panel"><h2>Histórico de vínculos de frete</h2><p class="hint">Estornar desvincula o pedido, mas não cancela o título nem suas baixas. Até 500 registros.</p>'+table(['Pedido','Documento','Valor','Justificativa','Situação','Ação'],r.map(x=>'<tr>'+[x.numero,x.numero_documento,money(x.valor_centavos),x.justificativa,x.estornado_em?'Estornado: '+x.estorno_motivo:'Ativo'].map(v=>'<td>'+esc(v)+'</td>').join('')+'<td>'+(!x.estornado_em?'<button type="button" class="btn secondary" data-frete-previa="'+esc(x.operacao_id)+'">Simular rateio</button> '+(drePermitido()?'<button type="button" class="btn secondary" data-frete-fiscal="'+esc(x.operacao_id)+'">Conferir base fiscal</button> ':''):'')+(!x.estornado_em&&can('PAGAR',true)?'<button type="button" class="btn secondary" data-frete-estorno="'+esc(x.operacao_id)+'">Estornar vínculo</button>':'')+'</td></tr>'))+'</div>';
}
function bindEstornos(){
 for(const b of el('corpConteudo').querySelectorAll('[data-frete-previa],[data-frete-fiscal]'))b.onclick=async()=>{const fiscal=!!b.dataset.freteFiscal,ctx=scope,x=state?.fretesHistorico?.find(v=>v.operacao_id===(b.dataset.freteFiscal||b.dataset.fretePrevia)&&!v.estornado_em);if(!x||!ctx||!comprasFinanceiro()||(fiscal&&!drePermitido()))return;const row=b.closest('tr');const old=row.nextElementSibling;if(old?.dataset.freteResultado==='1')old.remove();const tr=document.createElement('tr');tr.dataset.freteResultado='1';const td=document.createElement('td');td.colSpan=6;td.textContent='Calculando…';tr.append(td);row.after(tr);b.disabled=true;
 try{await ensureSession();if(!valid(ctx.n,ctx.id,ctx.uid))return;const r=await request('/rest/v1/rpc/'+(fiscal?'ew_fin_frete_previa_fiscal':'ew_fin_frete_previa'),{method:'POST',token:session.access_token,timeoutMs:45000,body:{p_empresa_id:ctx.id,p_vinculo_id:x.operacao_id}});if(!valid(ctx.n,ctx.id,ctx.uid)||!td.isConnected)return;if(!r?.consultivo||!Array.isArray(r.itens)||r.itens.reduce((a,i)=>a+cents(i.frete_centavos),0)!==cents(r.frete_centavos)||r.itens.reduce((a,i)=>a+cents(i.material_centavos),0)!==cents(r.material_centavos))throw Error('Prévia não conciliada.');td.innerHTML='<p class="hint">'+(fiscal?'Base fiscal conciliada: rateio sugerido pelos lotes de aquisição ativos.':'Simulação pelo valor contratado de cada item.')+' Não altera estoque, DRE, nota ou título.</p>'+table(['Item do pedido','Quantidade','Material','Frete sugerido','Total simulado'],r.itens.map(i=>cells([i.chave,i.quantidade,money(i.material_centavos),money(i.frete_centavos),money(cents(i.material_centavos)+cents(i.frete_centavos))])));}catch(e){if(td.isConnected)td.textContent=e.message;}finally{if(b.isConnected)b.disabled=false;}};

 for(const b of el('corpConteudo').querySelectorAll('[data-frete-estorno]'))b.onclick=()=>{const x=state?.fretesHistorico?.find(v=>v.operacao_id===b.dataset.freteEstorno&&!v.estornado_em);if(!x||!comprasFinanceiro()||!can('PAGAR',true))return;const m=window.prompt('Justificativa do estorno do vínculo (a conta e suas baixas serão preservadas):')?.trim();if(m&&m.length>=5&&m.length<=300)void gravar('ew_fin_estornar_vinculo_frete',{p_titulo_id:x.titulo_id,p_vinculo_id:x.operacao_id,p_motivo:m},b,'Vínculo estornado.');};
}
function renderHoras(r,prod,centros){
 if(!r||!Array.isArray(r.registros)||!Array.isArray(r.totais))return '<div class="section panel"><h2>Horas de mão de obra industrial</h2><p class="hint">Consulta indisponível.</p></div>';
 const fmt=n=>Number(n).toLocaleString('pt-BR',{maximumFractionDigits:3});
 return '<div class="section panel"><h2>Horas de mão de obra industrial</h2><p class="hint">Consulta dos registros do RH. Cadastro e estorno exclusivamente na tela RH. Total diário agregado por local (soma de horas dos trabalhadores, não duração do turno). Um registro ativo por dia. Informe zero quando não houve trabalho. Não cria folha ou despesa. A relação área expedida/hora só é exibida se houver registro para todos os dias do período; não é produtividade individual.</p>'+
 table(['Local','Horas-homem','Dias informados','m² expedidos/hora-homem'],r.totais.map(x=>{const p=prod?.fabrica?.filter(v=>v.fabrica===x.nome)||[],h=cents(x.minutos)/60,d=cents(x.dias_informados);return cells([x.nome||'Local histórico',fmt(h),String(d),p.length===1&&d===prod.dias&&h>0&&cents(p[0].pendencias_expedicao)===0&&cents(p[0].pendencias_liberacao)===0?fmt(Number(p[0].area_expedida)/h):'—']);}))+
 (r.registros.length<cents(r.total)?'<p class="hint">Histórico limitado a 500 registros.</p>':'')+
 table(['Local','Data','Horas-homem','Fonte','Situação'],r.registros.map(x=>cells([x.nome,x.data_trabalho,fmt(cents(x.minutos)/60),x.motivo,x.estornado_em?'Estornado: '+x.estorno_motivo:'Ativo'])))+'</div>';
}
function simularCustoIntegral(d){
 const vals=['materiais','folha','encargos','beneficios','energia','manutencao','frete','outros','ativo','residual'].map(k=>cents(d[k]));
 const [materiais,folha,encargos,beneficios,energia,manutencao,frete,outros,ativo,residual]=vals,vida=Number(d.vida),area=Number(d.area),horas=Number(d.horas);
 if(residual>ativo||!Number.isSafeInteger(vida)||vida<1||vida>1200||!Number.isFinite(area)||area<=0||!Number.isFinite(horas)||horas<0)throw Error('Confira área, horas, vida útil e valor residual.');
 const depreciacao=Math.round((ativo-residual)/vida),pessoal=folha+encargos+beneficios,total=materiais+pessoal+energia+manutencao+frete+outros+depreciacao;
 if(!Number.isSafeInteger(total)||!Number.isSafeInteger(pessoal))throw Error('Total fora do limite.');
 return {depreciacao,pessoal,total,porM2:Math.round(total/area),porHora:horas>0?Math.round(total/horas):null};
}
function renderSimCusto(){
 const campos=[['materiais','Materiais consumidos'],['folha','Salários brutos'],['encargos','Encargos e provisões'],['beneficios','Benefícios'],['energia','Água e energia'],['manutencao','Manutenção'],['frete','Frete ainda não incluído nos materiais'],['outros','Outros custos industriais'],['ativo','Valor de aquisição do ativo'],['residual','Valor residual']];
 return '<div class="section panel"><h2>Simulação mensal de custo integral</h2><p class="notice">Simulação não persistida de uma fábrica e um mês, com valores informados pelo operador. Não é folha de pagamento, cálculo trabalhista ou escrituração contábil. Não incluir novamente frete ou custos já considerados em outra linha. Depreciação linear gerencial, sem lançamento financeiro.</p><form id="corpSimCusto"><div class="finFormRows">'+campos.map(([id,l])=>'<label>'+esc(l)+' (R$)<input id="simCusto_'+id+'" type="number" min="0" step="0.01" value="0" required></label>').join('')+
 '<label>Vida útil restante da base (meses)<input id="simCusto_vida" type="number" min="1" max="1200" step="1" value="60" required></label><label>Área de referência (m²)<input id="simCusto_area" type="number" min="0.001" step="0.001" required></label><label>Horas-homem<input id="simCusto_horas" type="number" min="0" step="0.01" value="0" required></label></div><button type="submit" class="btn secondary">Simular custo</button></form><div id="corpSimResultado" role="status"></div></div>';
}
function bindSimCusto(){
 const f=el('corpSimCusto');if(!f)return;
 f.addEventListener('input',()=>el('corpSimResultado').replaceChildren());
 f.onsubmit=e=>{e.preventDefault();if(!drePermitido())return;try{const d={};for(const k of ['materiais','folha','encargos','beneficios','energia','manutencao','frete','outros','ativo','residual']){const v=el('simCusto_'+k).value;if(!/^\d{1,12}(?:\.\d{1,2})?$/.test(v))throw Error('Valor inválido.');const [a,b='']=v.split('.');d[k]=Number(a)*100+Number(b.padEnd(2,'0'));}for(const k of ['vida','area','horas'])d[k]=Number(el('simCusto_'+k).value);
 const r=simularCustoIntegral(d);el('corpSimResultado').innerHTML=table(['Componente','Simulação'],[cells(['Mão de obra total',money(r.pessoal)]),cells(['Depreciação mensal',money(r.depreciacao)]),cells(['Custo mensal simulado',money(r.total)]),cells(['Custo/m²',money(r.porM2)]),cells(['Custo/hora-homem',r.porHora===null?'—':money(r.porHora)])]);}catch(e){el('corpSimResultado').textContent=e.message;}};
}
const pessoalPermitido=()=>drePermitido()&&temPermissao('usuarios.gerenciar');
function industrialValor(id){const v=el(id).value;if(!/^\d{1,12}(?:\.\d{1,2})?$/.test(v))throw Error('Valor inválido.');const [a,b='']=v.split('.');return cents(Number(a)*100+Number(b.padEnd(2,'0')));}
function renderCadIndustrial(r,centros){
 if(!r||!['funcionarios','folhas','ativos','depreciacoes'].every(k=>Array.isArray(r[k])))return '<div class="panel section"><h2>Pessoal e patrimônio industrial</h2><p class="hint">Consulta indisponível.</p></div>';
 const locais=option('','Selecione')+centros.map(c=>option(c.id,c.nome)).join(''),local=id=>'<label>Fábrica / local<select id="'+id+'" required>'+locais+'</select></label>',input=(id,l,type='text',extra='')=>'<label>'+esc(l)+'<input id="'+id+'" type="'+type+'" '+extra+' required></label>',valor=(id,l)=>input(id,l,'number','min="0" step="0.01" value="0"');
 const mes=todayLocal().slice(0,7),edit=dreEditar();
 const pessoal=pessoalPermitido()&&r.pessoal_permitido?'<details class="panel section"><summary>Funcionários e folha gerencial por fábrica</summary><p class="hint">Consulta gerencial. Cadastro, folha e estornos são realizados no RH. Cadastro mínimo, sem CPF ou dados bancários. Folha agregada por competência, não gera contas a pagar, folha legal, eSocial ou DRE. Não some estes valores aos títulos já classificados.</p>'+
 table(['Matrícula','Nome','Função','Local','Admissão','Situação'],r.funcionarios.map(x=>cells([x.matricula,x.nome,x.funcao,x.local||'Local histórico',x.admissao,x.desligado_em?'Desligado em '+x.desligado_em:'Ativo'])))+
 table(['Competência','Local','Salários','Encargos','Benefícios','Total','Referência','Situação'],r.folhas.map(x=>cells([x.competencia,x.local,money(x.salarios),money(x.encargos),money(x.beneficios),money(cents(x.salarios)+cents(x.encargos)+cents(x.beneficios)),x.referencia,x.estornado_em?'Estornada: '+x.estorno_motivo:'Ativa'])))+'</details>':'';
 return pessoal+'<details class="panel section"><summary>Máquinas, patrimônio e depreciação gerencial</summary><p class="hint">Cadastro inicial de ativos com base congelada e depreciação linear mensal. Não gera despesa, pagamento ou escrituração. Registre as competências em sequência; transferências são registradas separadamente por competência. Não há alteração da base nem baixa patrimonial nesta etapa.</p>'+
 (edit?'<form id="corpAtivo"><div class="finFormRows">'+local('indAtivoLocal')+input('indAtivoCodigo','Código patrimonial','text','maxlength="50"')+input('indAtivoNome','Descrição','text','maxlength="150"')+input('indAtivoMes','Início da depreciação','month','max="'+esc(mes)+'"')+valor('indAtivoValor','Base de aquisição (R$)')+valor('indAtivoResidual','Residual (R$)')+input('indAtivoVida','Vida útil (meses)','number','min="1" max="1200" step="1"')+'</div><button class="btn primary" type="submit">Cadastrar ativo</button></form>':'')+
 table(['Código','Descrição','Local','Base','Residual','Vida (meses)','Depreciado acumulado','Saldo gerencial','Meses registrados'],r.ativos.map(x=>cells([x.codigo,x.descricao,x.local,money(x.valor_centavos),money(x.residual_centavos),String(cents(x.vida_meses)),money(x.depreciado_centavos),money(cents(x.valor_centavos)-cents(x.depreciado_centavos)),String(cents(x.meses))])))+
 (edit&&r.ativos.length?'<form id="corpDepreciar"><div class="finFormRows"><label>Ativo<select id="indDepAtivo" required>'+option('','Selecione')+r.ativos.map(x=>option(x.id,x.codigo+' · '+x.descricao)).join('')+'</select></label>'+input('indDepMes','Competência','month','max="'+esc(mes)+'" value="'+esc(mes)+'"')+'</div><button class="btn primary" type="submit">Registrar depreciação mensal</button></form>':'')+
 table(['Competência','Ativo','Local','Depreciação'],r.depreciacoes.map(x=>cells([x.competencia,x.codigo,x.local,money(x.valor_centavos)])))+'</details>';
}
function bindCadIndustrial(){
 const val=id=>el(id).value.trim(),mes=id=>val(id)+'-01';
 const bind=(id,tipo,fn)=>{const form=el(id);if(!form)return;form.onsubmit=ev=>{ev.preventDefault();if(!dreEditar()||tipo!=='ATIVO')return;try{const d=fn();if(!state.centros.some(x=>x.id===d.galpao_id))throw Error('Local inválido.');void gravar('ew_industrial_cadastrar',{p_tipo:tipo,p_dados:d},form.querySelector('button[type=submit]'),'Cadastro registrado.');}catch(e){el('corpStatus').textContent=e.message;}};};
 bind('corpAtivo','ATIVO',()=>({galpao_id:val('indAtivoLocal'),codigo:val('indAtivoCodigo'),nome:val('indAtivoNome'),data:mes('indAtivoMes'),valor:industrialValor('indAtivoValor'),residual:industrialValor('indAtivoResidual'),vida:Number(val('indAtivoVida'))}));
 const f=el('corpDepreciar');if(f)f.onsubmit=ev=>{ev.preventDefault();if(!dreEditar()||!state?.cadIndustrial?.ativos.some(x=>x.id===val('indDepAtivo')))return;void gravar('ew_industrial_depreciar',{p_ativo_id:val('indDepAtivo'),p_competencia:mes('indDepMes')},f.querySelector('button[type=submit]'),'Depreciação histórica registrada.');};
}
function renderMovIndustrial(r,m,centros){
 if(!r||!Array.isArray(m))return '<p class="hint">Histórico de movimentações indisponível.</p>';
 const rh=pessoalPermitido()&&r.pessoal_permitido,edit=dreEditar(),locais=option('','Selecione')+centros.map(c=>option(c.id,c.nome)).join('');
 const ent=r.ativos.map(x=>({key:'ATIVO|'+x.id,label:'Ativo · '+x.codigo+' · '+x.descricao}));
 return '<details class="panel section"><summary>Transferências e desligamentos</summary><p class="hint">Movimentações não alteram a base original do cadastro. Transferência de ativo somente no primeiro dia da competência e antes da depreciação correspondente. Transferências e desligamentos de funcionários são efetuados no RH; histórico disponível conforme permissão.</p>'+
 (edit&&ent.length?'<form id="corpMovIndustrial"><div class="finFormRows"><label>Cadastro<select id="indMovEnt" required>'+option('','Selecione')+ent.map(x=>option(x.key,x.label)).join('')+'</select></label><label>Movimentação<select id="indMovEvento"><option value="TRANSFERENCIA">Transferência</option></select></label><label>Data<input id="indMovData" type="date" max="'+esc(todayLocal())+'" required></label><label>Destino<select id="indMovDestino">'+locais+'</select></label><label>Justificativa<input id="indMovMotivo" minlength="5" maxlength="300" required></label></div><button class="btn primary" type="submit">Registrar movimentação</button></form>':'')+
 table(['Data','Cadastro','Movimentação','Origem','Destino','Motivo'],m.filter(x=>x.tipo==='ATIVO'||rh).map(x=>{const a=x.tipo==='ATIVO'?r.ativos.find(v=>v.id===x.entidade_id):r.funcionarios.find(v=>v.id===x.entidade_id);return cells([x.data,a?(a.codigo||a.matricula)+' · '+(a.descricao||a.nome):'Cadastro histórico',x.evento,x.origem||'Local histórico',x.destino||'—',x.motivo]);}))+'</details>';
}
function bindMovIndustrial(){
 const f=el('corpMovIndustrial');if(!f)return;
 const evento=el('indMovEvento'),destino=el('indMovDestino');
 evento.onchange=()=>{destino.disabled=evento.value==='DESLIGAMENTO';if(destino.disabled)destino.value='';};evento.onchange();
 f.onsubmit=ev=>{ev.preventDefault();if(!dreEditar())return;const [tipo,id]=el('indMovEnt').value.split('|'),e=evento.value,d=el('indMovData').value,m=el('indMovMotivo').value.trim(),g=destino.value;
 if(!id||!d||d>todayLocal()||m.length<5||m.length>300||tipo!=='ATIVO'||e!=='TRANSFERENCIA'||!d.endsWith('-01')||(e==='TRANSFERENCIA'&&!state.centros.some(x=>x.id===g)))return;
 if(window.confirm('Registrar movimentação histórica? A base original será preservada.'))void gravar('ew_industrial_movimentar',{p_tipo:tipo,p_entidade_id:id,p_evento:e,p_data:d,p_destino_id:e==='TRANSFERENCIA'?g:null,p_motivo:m},f.querySelector('button[type=submit]'),'Movimentação registrada.');};
}
function renderConferenciaMes(){
 if(!pessoalPermitido())return '';
 return '<details class="panel section"><summary>Conferência mensal de custos por fábrica</summary><p class="hint">Compara folha e mão de obra rateada. Depreciação e manutenção informada são mostradas separadamente; não se somam automaticamente aos custos reconhecidos. Não fecha nem bloqueia a competência.</p><form id="corpConferenciaMes"><label>Competência<input id="indConfMes" type="month" value="'+esc(todayLocal().slice(0,7))+'" max="'+esc(todayLocal().slice(0,7))+'" required></label><button type="submit" class="btn secondary">Conferir mês</button></form><div id="indConfResultado" role="status"></div></details>';
}
function bindConferenciaMes(){
 const f=el('corpConferenciaMes');if(!f)return;
 f.onsubmit=async ev=>{ev.preventDefault();if(!pessoalPermitido()||!scope)return;const ctx=scope,mes=el('indConfMes').value,out=el('indConfResultado'),btn=f.querySelector('button[type=submit]');if(!mes||mes>todayLocal().slice(0,7))return;
 btn.disabled=true;out.textContent='Consultando…';
 try{await ensureSession();if(!valid(ctx.n,ctx.id,ctx.uid))return;
 const r=await request('/rest/v1/rpc/ew_industrial_conferencia_mes',{method:'POST',token:session.access_token,timeoutMs:45000,body:{p_empresa_id:ctx.id,p_competencia:mes+'-01'}});
 if(!valid(ctx.n,ctx.id,ctx.uid)||!out.isConnected||el('indConfMes').value!==mes)return;if(!r||!Array.isArray(r.fabrica))throw Error('Resposta inválida.');
 out.innerHTML='<p class="hint">'+(r.mes_encerrado?'Mês calendário encerrado.':'Mês ainda em andamento.')+' Rateio não atribuído: '+esc(money(r.rateio_pendente_centavos))+' · Rateios pendentes: '+esc(String(cents(r.rateios_pendentes)))+'. Diferença de folha é indicativa, não comprova conciliação documental.</p>'+table(['Fábrica','Receita fabricação','Material reconhecido','Rateios reconhecidos','Custo parcial','Folha registrada','Mão de obra rateada','Diferença folha','Depreciação registrada','Ativos sem depreciação','Manutenção informada (não conciliada)'],r.fabrica.map(x=>cells([x.fabrica||'A atribuir',money(x.receita_centavos),money(x.material_centavos),money(x.rateio_centavos),money(cents(x.material_centavos)+cents(x.rateio_centavos)),x.folha_centavos===null?'Sem folha':money(x.folha_centavos),money(x.mao_obra_rateada_centavos),x.diferenca_folha_centavos===null?'—':signed(Number(x.diferenca_folha_centavos)),money(x.depreciacao_centavos),String(cents(x.depreciacoes_pendentes)),money(x.manutencao_informada_centavos)])));
 }catch(e){if(out.isConnected)out.textContent=e.message;}finally{if(btn.isConnected)btn.disabled=false;}
 };el('indConfMes').onchange=()=>el('indConfResultado').replaceChildren();
}
function necessidadeCaixa(meses,saldo,reserva,atrasadoPagar,atrasadoReceber){
 if(!Number.isSafeInteger(saldo)||![reserva,atrasadoPagar,atrasadoReceber].every(v=>Number.isSafeInteger(v)&&v>=0))throw Error('Valores inválidos.');
 let acum=saldo-atrasadoPagar+atrasadoReceber,min=acum,mes=null;
 for(const m of meses){acum+=cents(m.entradas_previstas)-cents(m.saidas_previstas);if(!Number.isSafeInteger(acum))throw Error('Limite de valores excedido.');if(acum<min){min=acum;mes=m.mes;}}
 return {min,mes,aporte:Math.max(0,reserva-min),final:acum};
}
function renderCapitalGiro(){
 return '<details class="panel section"><summary>Necessidade de caixa e capital de giro</summary><p class="hint">Simulação do caixa futuro com saldo disponível hoje, títulos programados a vencer, pagamento imediato dos atrasados e reserva mínima. Não é cálculo contábil de capital circulante líquido. Não considera compras sem título nem receitas sem programação. A agregação mensal não identifica déficits dentro do mês.</p><form id="giroForm"><div class="finFormRows"><label>Caixa disponível hoje (R$)<input id="giroSaldo" type="number" step="0.01" required></label><label>Reserva mínima (R$)<input id="giroReserva" type="number" min="0" step="0.01" value="0" required></label><label><input id="giroAtrasados" type="checkbox"> Simular recebimento imediato dos atrasados</label></div><button class="btn secondary" type="submit">Simular próximos 12 meses</button></form><div id="giroResultado" role="status"></div></details>';
}
function bindCapitalGiro(){
 const form=el('giroForm');if(!form)return;let epoch=0;
 form.oninput=()=>{epoch++;el('giroResultado').replaceChildren();};
 form.onsubmit=async ev=>{ev.preventDefault();if(!scope||!drePermitido())return;const ctx=scope,e=++epoch,out=el('giroResultado'),btn=form.querySelector('button[type=submit]'),hoje=todayLocal(),ano=Number(hoje.slice(0,4));btn.disabled=true;out.textContent='Consultando…';
 const vigente=()=>e===epoch&&valid(ctx.n,ctx.id,ctx.uid)&&out.isConnected;
 try{const parse=id=>{const raw=el(id).value;if(!/^-?\d{1,12}(?:\.\d{1,2})?$/.test(raw))throw Error('Valor inválido.');return Math.round(Number(raw)*100);},saldo=parse('giroSaldo'),reserva=parse('giroReserva'),incluir=el('giroAtrasados').checked;await ensureSession();if(!vigente())return;
 const args=a=>({method:'POST',token:session.access_token,timeoutMs:45000,body:{p_empresa_id:ctx.id,p_ano:a}});
 const [r,r2]=await Promise.all([request('/rest/v1/rpc/ew_fluxo_projetado',args(ano)),request('/rest/v1/rpc/ew_fluxo_projetado',args(ano+1))]);if(!vigente())return;if(r.data_base!==r2.data_base||!Array.isArray(r.meses)||!Array.isArray(r2.meses))throw Error('Projeção não conciliada.');
 const meses=[...r.meses,...r2.meses].filter(m=>m.mes.slice(0,7)>=r.data_base.slice(0,7)).slice(0,12),d=necessidadeCaixa(meses,saldo,reserva,cents(r.atrasado_pagar),incluir?cents(r.atrasado_receber):0);
 out.innerHTML='<div class="stats" style="grid-template-columns:repeat(auto-fit,minmax(min(100%,180px),1fr))">'+kpi('Aporte necessário na simulação',money(d.aporte))+kpi('Menor saldo projetado',signed(d.min))+kpi('Saldo final projetado',signed(d.final))+'</div><p>Momento de menor saldo: '+esc(d.mes?.slice(0,7)||'Imediato')+' · Origens pendentes: '+esc(String(r.origens_pendentes))+' · Documentos sem programação: '+esc(String(r.documentos_sem_programacao))+'</p>';
 }catch(err){if(vigente())out.textContent=err.message;}finally{if(btn.isConnected)btn.disabled=false;}
 };
}
function produtividadeConferida(p,h,ind,dias){
 const pend=cents(p.pendencias_liberacao)+cents(p.pendencias_expedicao),area=Number(p.area_expedida),horas=h?cents(h.minutos)/60:null,d=h?cents(h.dias_informados):0;
 const valida=pend===0&&Number.isFinite(area)&&area>=0,completa=valida&&h&&d===dias&&horas>0;
 const peso=ind&&cents(ind.peso_pendente)===0?Number(ind.kg_registrado)+Number(ind.kg_estimado)+Number(ind.kg_historico):null;
 return {pend,area,horas,d,porHora:completa?area/horas:null,kgM2:valida&&area>0&&peso!==null&&Number.isFinite(peso)&&peso>0?peso/area:null};
}
function renderProdutividadeConferida(r){
 const p=r.produtividade,h=r.horas,i=r.indicadores;if(!p||!Array.isArray(p.fabrica)||!h||!Array.isArray(h.totais)||!i||!Array.isArray(i.fabrica))return '<p class="hint">Indicadores cruzados de produtividade indisponíveis.</p>';
 try{const fmt=n=>n==null?'—':Number(n).toLocaleString('pt-BR',{maximumFractionDigits:3});return '<div class="section panel"><h2>Produtividade conferida por fábrica</h2><p class="hint">Área expedida por hora-homem exige cobertura de todos os dias e áreas válidas. Kg consumidos por m² expedido é relação de volumes do período, não consumo exato da mesma esquadria; inclui pesos estimados quando disponíveis. Não substitui medição de produção concluída.</p>'+table(['Fábrica','m² expedidos','Horas-homem','Dias informados','m²/hora-homem','kg consumidos/m² expedido','Pendências de área'],p.fabrica.map(x=>{const hs=h.totais.filter(y=>y.nome===x.fabrica),is=i.fabrica.filter(y=>y.fabrica===x.fabrica),d=produtividadeConferida(x,hs.length===1?hs[0]:null,is.length===1?is[0]:null,cents(p.dias));return cells([x.fabrica||'A atribuir',fmt(d.area),fmt(d.horas),String(d.d)+'/'+p.dias,fmt(d.porHora),fmt(d.kgM2),String(d.pend)]);}))+'</div>';}catch(err){return '<p class="hint">Indicadores de produtividade não conciliados.</p>';}
}
function abasFinanceiras(compras,dre){
 return [['contas','Contas a pagar e receber'],['caixa','Caixa e planejamento'],...(compras?[['compras','Compras e fretes']]:[]),...(dre?[['dre','DRE e equilíbrio'],['industrial','Custos e produtividade'],['obras','Rentabilidade e obras'],['diretoria','Diretoria']]:[])];
}
function consultasFinanceiras(aba){
 const dre=['dre','ew_dre_consultar',false];
 if(aba==='dre')return [dre];
 if(aba==='compras')return [['comprasFinanceiro','ew_fin_compras_previsao',true],['fretesHistorico','ew_fin_fretes_historico',true]];
 if(aba==='industrial')return [dre,['rateio','ew_rateio_industrial_consultar',false],['indicadores','ew_indicadores_industriais',false],['produtividade','ew_industrial_produtividade',false],['horas','ew_industrial_horas_consultar',false],['cadIndustrial','ew_industrial_cadastros_consultar',false],['movIndustrial','ew_industrial_movimentos_consultar',true]];
 return [];
}
function abaAutorizada(key){return abasFinanceiras(comprasFinanceiro(),drePermitido()).some(x=>x[0]===key);}
function htmlAbaFinanceira(key,r){
 if(key==='compras')return renderComprasFinanceiro(r.comprasFinanceiro)+renderFretesHistorico(r.fretesHistorico);
 if(key==='dre')return '<div id="corpDre">'+renderDre(r.dre)+'</div>'+renderDreMensal()+renderFechamentoDre()+renderEquilibrioReal();
 if(key==='industrial')return '<div id="corpRateio">'+renderRateio(r.rateio)+'</div>'+renderIndicadores(r.indicadores)+renderCoberturaIndustrial(r)+renderProdutividade(r.produtividade)+renderProdutividadeConferida(r)+renderHoras(r.horas,r.produtividade,r.centros)+renderSimCusto()+renderCadIndustrial(r.cadIndustrial,r.centros)+renderMovIndustrial(r.cadIndustrial,r.movIndustrial,r.centros)+renderConferenciaMes()+renderManutencao();
 return '';
}
async function carregarAbaFinanceira(key,pane){
 if(!pane||!scope||!state||!abaAutorizada(key)||!consultasFinanceiras(key).length||pane.dataset.carregamento==='pronto'||pane.dataset.carregamento==='carregando')return;
 const ctx=scope,r=state;const vigente=()=>valid(ctx.n,ctx.id,ctx.uid)&&state===r&&pane.isConnected&&abaAutorizada(key);
 pane.dataset.carregamento='carregando';pane.textContent='Carregando seção…';
 try{
 await ensureSession();if(!vigente())return;
 const consultar=([k,rpc,semPeriodo])=>{
 if(!ctx.consultas.has(k)){const body=semPeriodo?{p_empresa_id:ctx.id}:{p_empresa_id:ctx.id,p_inicio:ctx.inicio,p_fim:ctx.fim};const promise=request('/rest/v1/rpc/'+rpc,{method:'POST',token:session.access_token,timeoutMs:45000,body}).then(v=>{if(k==='dre')dreCalcular(v);if(k==='rateio')rateioValidar(v);if(v==null)throw Error('Consulta indisponível.');return v;}).catch(()=>{ctx.consultas.delete(k);return null;});ctx.consultas.set(k,promise);}return ctx.consultas.get(k).then(v=>[k,v]);};
 const resultados=await Promise.all(consultasFinanceiras(key).map(consultar));if(!vigente())return;for(const [k,v] of resultados)r[k]=v;
 pane.innerHTML=htmlAbaFinanceira(key,r);
 if(key==='compras'){bindFrete();bindEstornos();}
 if(key==='dre'){bindDre();bindDreMensal();bindFechamentoDre();bindEquilibrioReal();}
 if(key==='industrial'){bindRateio();bindSimCusto();bindCadIndustrial();bindMovIndustrial();bindConferenciaMes();bindManutencao();}
 pane.dataset.carregamento='pronto';
 if(resultados.some(([,v])=>v===null)){const b=document.createElement('button');b.type='button';b.className='btn secondary';b.textContent='Recarregar consultas indisponíveis';b.onclick=()=>{if(vigente()){pane.dataset.carregamento='';void carregarAbaFinanceira(key,pane);}};pane.prepend(b);}
 }catch(err){if(vigente()){pane.dataset.carregamento='';pane.textContent='Falha ao carregar a seção. Selecione a aba novamente para tentar.';}}
}
function bindAbasFinanceiras(){
 const root=el('corpConteudo'),tabs=[...root.querySelectorAll('[data-corp-aba]')],panes=[...root.querySelectorAll('[data-corp-painel]')];
 const abrir=key=>{if(!tabs.some(t=>t.dataset.corpAba===key)||!abaAutorizada(key))key='contas';for(const t of tabs){const ativo=t.dataset.corpAba===key;t.setAttribute('aria-pressed',String(ativo));t.classList.toggle('primary',ativo);t.classList.toggle('secondary',!ativo);}for(const p of panes)p.style.display=p.dataset.corpPainel===key?'':'none';if(scope)abaFinanceira={id:scope.id,uid:scope.uid,key};void carregarAbaFinanceira(key,panes.find(p=>p.dataset.corpPainel===key));};
 for(const t of tabs)t.onclick=()=>abrir(t.dataset.corpAba);abrir(abaFinanceira&&scope&&abaFinanceira.id===scope.id&&abaFinanceira.uid===scope.uid?abaFinanceira.key:'contas');
}
let abaFinanceira=null;
function render(){
 const r=state,entradas=cents(r.entradas_centavos),saidas=cents(r.saidas_centavos);
 const tipos=['PAGAR','RECEBER'].filter(t=>can(t));
 const fonte=r.documentos.filter(d=>can(d.tipo)&&canOrigin(d.origem_tipo));
 const abas=abasFinanceiras(comprasFinanceiro(),drePermitido()),painel=(id,html)=>'<div data-corp-painel="'+id+'">'+html+'</div>';
 el('corpConteudo').innerHTML='<nav aria-label="Seções financeiras" style="display:flex;flex-wrap:wrap;gap:8px;margin-bottom:16px">'+abas.map(([id,n])=>'<button type="button" class="btn secondary" data-corp-aba="'+id+'" aria-pressed="false">'+n+'</button>').join('')+'</nav>'+painel('contas',
 '<div class="stats" style="grid-template-columns:repeat(auto-fit,minmax(min(100%,180px),1fr))">'+
 kpi('Contas a pagar · saldo atual',money(r.a_pagar_centavos))+kpi('Contas a receber · saldo atual',money(r.a_receber_centavos))+
 kpi('A pagar vencido',money(r.vencido_pagar_centavos))+kpi('A receber vencido',money(r.vencido_receber_centavos))+
 kpi('Recebimentos no período',money(entradas))+kpi('Pagamentos no período',money(saidas))+
 kpi('Movimento líquido de caixa',((entradas-saidas)/100).toLocaleString('pt-BR',{style:'currency',currency:'BRL'}))+
 kpi('Documentos sem programação',String(r.documentos_sem_programacao))+'</div>'+
 '<p class="hint">Saldos dos títulos programados, não saldo bancário nem lucro. O período acima filtra as baixas efetivas; contas abertas incluem vencimentos de outros períodos. '+(r.escopo_completo?'':'Visão parcial: valores de notas do estoque próprio restritos pelo nível de acesso. ')+'Documentos ainda não programados não entram nas contas a pagar/receber.</p>'+
 (r.origens_pendentes?'<p class="error">'+r.origens_pendentes+' título(s) com origem cancelada ou divergente. Saldos desses títulos não entram no aberto; baixas reais continuam no caixa até conferência.</p>':'')+
 (tipos.length?'<div class="section panel"><h2>Programar conta</h2><form id="corpForm"><div class="finFormRows">'+
 '<label>Origem<select id="corpOrigem">'+option('MANUAL','Lançamento manual — sem documento cadastrado')+fonte.map(d=>option(d.origem_tipo+'|'+d.origem_id,(d.tipo==='PAGAR'?'Pagar':'Receber')+' · '+d.descricao+' · '+d.numero_documento+' · '+money(d.valor_centavos))).join('')+'</select></label>'+
 '<label>Vencimento<input id="corpVenc" type="date" required value="'+esc(todayLocal())+'"></label></div>'+
 '<div id="corpManual" class="finFormRows"><label>Tipo<select id="corpTipo">'+tipos.map(t=>option(t,t==='PAGAR'?'Conta a pagar':'Conta a receber')).join('')+'</select></label>'+
 '<label>Descrição<input id="corpDesc" minlength="3" maxlength="200" required placeholder="Ex.: Energia elétrica"></label>'+
 '<label>Fornecedor / cliente<input id="corpContra" maxlength="200" required></label><label>Documento<input id="corpDoc" maxlength="120"></label>'+
 '<label>Categoria<input id="corpCat" maxlength="80" required list="corpCats" placeholder="Selecione ou digite"><datalist id="corpCats">'+['Folha de pagamento','Energia elétrica','Água','Aluguel','Combustível','Impostos','Manutenção','Serviços','Frete','Outras despesas','Outras receitas'].map(v=>option(v,v)).join('')+'</datalist></label>'+
 '<label>Centro de custo<select id="corpCentro">'+option('GERAL','Geral')+option('ADMINISTRATIVO','Administrativo')+r.centros.map(g=>option(g.id,g.nome)).join('')+'</select></label>'+
 '<label>Competência<input id="corpComp" type="date" required value="'+esc(todayLocal())+'"></label></div>'+
 (tipos.includes('PAGAR')&&comprasFinanceiro()?renderDocumentoIdentificado(capacidadeDocumental(r)):'')+
 '<label>Valor (R$)<input id="corpValor" inputmode="decimal" required placeholder="0,00"></label><p id="corpOrigemHint" class="hint">Use lançamento manual somente para uma conta sem documento já registrado no EWGEST.</p>'+
 '<button id="corpCriar" type="submit" class="btn primary">Programar conta</button></form></div>':'')+
 '<div class="section panel"><h2>Contas programadas</h2><div class="finFormRows"><label>Tipo<select id="corpFiltroTipo">'+option('','Todas')+option('PAGAR','A pagar')+option('RECEBER','A receber')+'</select></label><label>Situação<select id="corpFiltroSituacao">'+option('ativas','Abertas, parciais e pendentes')+option('','Todas')+option('LIQUIDADO','Liquidadas')+option('CANCELADO','Canceladas')+'</select></label></div>'+
 (r.titulos_total>r.titulos.length?'<p class="hint">Lista limitada aos primeiros 500 registros; indicadores consideram todos os registros autorizados.</p>':'')+
 '<div id="corpTabela"></div><div id="corpBaixaForm"></div></div>')+
 painel('caixa',renderPrevisaoTitulos(r)+
 '<div class="section panel"><h2>Movimentos de caixa por centro de custo</h2>'+table(['Centro','Recebimentos','Pagamentos'],r.caixa_centros.map(c=>cells([c.centro_custo,money(c.entradas_centavos),money(c.saidas_centavos)])))+
 '<p class="hint">Movimentos pagos/recebidos, não rentabilidade nem custo industrial. Documentos de obra são inicialmente classificados no centro Geral.</p></div>'+
 (drePermitido()?renderFluxoProjetado()+renderCapitalGiro():''))+
 (comprasFinanceiro()?painel('compras',''):'')+
 (drePermitido()?painel('dre','')+painel('industrial','')+painel('obras',renderPlanejamentoObras()+renderRentabilidadeObra()+renderInstalacaoPiloto()+renderHistoricoM2Obra()+renderConclusaoObras())+painel('diretoria',renderPainelDiretoria()):'');
 if(el('corpForm')){
  el('corpOrigem').addEventListener('change',mudarOrigem);
  el('corpForm').addEventListener('submit',criar);
  if(el('corpIdentidade')){el('corpTipo').addEventListener('change',atualizarIdentidade);el('corpIdentAtivar').addEventListener('change',atualizarIdentidade);el('corpIdentFornecedor').addEventListener('change',()=>{const f=capacidadeDocumental(state)?.fornecedores.find(x=>x.id===el('corpIdentFornecedor').value);if(f)el('corpContra').value=f.nome;});atualizarIdentidade();}
 }
 for(const id of ['corpFiltroTipo','corpFiltroSituacao'])el(id).addEventListener('change',renderTitulos);
 renderTitulos();if(drePermitido()){bindPlanejamentoObras();bindRentabilidadeObra();bindInstalacaoPiloto();bindHistoricoM2Obra();bindFluxoProjetado();bindPainelDiretoria();bindConclusaoObras();bindCapitalGiro();}bindAbasFinanceiras();
}
// Candidate UI is explicitly enabled only on the isolated pilot DOM.
const instalacaoPiloto=()=>el('financeiroEmpresa')?.dataset.endpointPiloto==='1'&&el('financeiroEmpresa')?.dataset.instalacaoPiloto==='1'&&drePermitido();
function renderInstalacaoPiloto(){
 if(!instalacaoPiloto())return '';
 return '<details class="panel section"><summary>Instalação e rentabilidade — homologação</summary><p class="hint">Consulta de contribuição parcial, não lucro líquido. Selecione uma obra cadastrada.</p><form id="corpInstConsulta"><button type="button" id="corpInstCarregar" class="btn secondary">Carregar obras e títulos</button><label>Obra<select id="corpInstObra" required disabled><option value="">Carregue as obras</option></select></label><button type="submit" class="btn secondary">Consultar rentabilidade</button></form><div id="corpInstResultado" role="status"></div><div id="corpInstOperacoes"></div></details>';
}
function bindInstalacaoPiloto(){
 const form=el('corpInstConsulta');if(!form)return;
 let ticket=0;
 const carregar=el('corpInstCarregar');
 carregar.onclick=async()=>{
 if(!instalacaoPiloto()||!scope)return;
 const ctx=scope,sel=el('corpInstObra'),out=el('corpInstOperacoes'),status=el('corpInstResultado');
 const atual=()=>valid(ctx.n,ctx.id,ctx.uid)&&instalacaoPiloto()&&out.isConnected;
 const rpc=async(name,body)=>{await ensureSession();if(!atual())throw Error('Sessão ou tela alterada.');return request('/rest/v1/rpc/'+name,{method:'POST',token:session.access_token,timeoutMs:45000,body:{p_empresa:ctx.id,...body}});};
 carregar.disabled=true;sel.disabled=true;out.replaceChildren();
 try{
 const c=await rpc('ew_instalacao_catalogo_piloto',{});if(!atual())return;
 if(!c||!['obras','titulos','lotes','individuais'].every(k=>Array.isArray(c[k])))throw Error('Catálogo inválido.');
 const opts=c.obras.map(o=>option(o.id,o.codigo+' · '+o.nome)).join('');
 sel.innerHTML=option('','Selecione')+opts;sel.disabled=false;
 if(!dreEditar())return;
 out.innerHTML='<h3>Apropriação de serviços</h3><label>Título<select id="instTitulo">'+option('','Selecione')+c.titulos.map(t=>option(t.id,t.descricao+' · '+money(t.centavos))).join('')+'</select></label><label>Obras (selecione uma ou várias)<select id="instObras" multiple size="5">'+opts+'</select></label><label>Justificativa<input id="instMotivo" maxlength="400"></label><button type="button" id="instPrevia">Gerar prévia por m²</button><button type="button" id="instConfirmar">Confirmar apropriação</button><div id="instPreviaOut"></div><h3>Estornos</h3><select id="instEstorno">'+option('','Selecione')+c.lotes.map(l=>option('lote:'+l.id,'Lote · '+l.id)).join('')+c.individuais.map(a=>option('individual:'+a.id,'Individual · '+money(a.centavos)+' · '+(c.obras.find(o=>o.id===a.obra)?.nome||a.obra))).join('')+'</select><button type="button" id="instEstornar">Estornar vínculo</button>';
 let previa=null,pendente=null,emCurso=false;
 const campos=()=>({p_titulo:el('instTitulo').value,p_obras:[...el('instObras').selectedOptions].map(x=>x.value).sort(),p_inicio:ctx.inicio,p_fim:ctx.fim});
 const motivo=()=>{const m=el('instMotivo').value.trim();if(m.length<5||m.length>400)throw Error('Informe justificativa válida.');return m;};
 const executar=async fn=>{if(emCurso||!atual()||!dreEditar())return;emCurso=true;try{await fn();}catch(e){if(atual())status.textContent=e.message;}finally{emCurso=false;}};
 el('instPrevia').onclick=()=>executar(async()=>{const d=campos();if(!d.p_titulo||d.p_obras.length<2)throw Error('Selecione título e pelo menos duas obras.');const r=await rpc('ew_instalacao_previa_area',d);if(!atual())return;previa={d,r};el('instPreviaOut').innerHTML=table(['Obra','Valor'],r.linhas.map(x=>cells([c.obras.find(o=>o.id===x.obra_id)?.nome||x.obra_id,money(x.centavos)])));});
 const gravarPiloto=async(name,body)=>{const chave=JSON.stringify([name,body]);if(pendente&&pendente.chave!==chave)throw Error('Há operação não confirmada. Confira o histórico antes de alterar os dados.');pendente=pendente||{chave,op:crypto.randomUUID()};status.textContent='Registrando operação…';await rpc(name,{...body,p_op:pendente.op});pendente=null;if(atual()){await carregar.onclick();status.textContent='Operação confirmada; histórico preservado.';}};
 el('instConfirmar').onclick=()=>executar(async()=>{const d=campos(),m=motivo();if(!d.p_titulo||!d.p_obras.length)throw Error('Selecione título e obras.');if(d.p_obras.length>1&&(!previa||JSON.stringify(previa.d)!==JSON.stringify(d)))throw Error('Gere a prévia atualizada.');if(!confirm('Confirmar apropriação sem gerar nova despesa?'))return;if(d.p_obras.length===1)await gravarPiloto('ew_instalacao_apropriar',{p_titulo:d.p_titulo,p_obra:d.p_obras[0],p_motivo:m});else await gravarPiloto('ew_instalacao_ratear_area',{...d,p_previa:previa.r,p_motivo:m});});
 el('instEstornar').onclick=()=>executar(async()=>{if(!temPermissao('financeiro.cancelar_despesas'))throw Error('Sem permissão.');const [tipo,id]=el('instEstorno').value.split(':');if(!id)throw Error('Selecione vínculo.');const m=motivo();if(confirm('Estornar somente a apropriação? A despesa original permanece.'))await gravarPiloto(tipo==='lote'?'ew_instalacao_estornar_lote':'ew_instalacao_estornar',{p_id:id,p_motivo:m});});
 }catch(e){if(atual())status.textContent=e.message;}finally{if(carregar.isConnected)carregar.disabled=false;}
 };
 form.addEventListener('submit',async ev=>{
 ev.preventDefault();if(!instalacaoPiloto()||!scope)return;
 const ctx=scope,n=++ticket,obra=el('corpInstObra').value.trim(),out=el('corpInstResultado'),btn=form.querySelector('button');
 if(!/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(obra)){out.textContent='Informe UUID válido da obra.';return;}
 const atual=()=>n===ticket&&valid(ctx.n,ctx.id,ctx.uid)&&instalacaoPiloto()&&out.isConnected&&el('corpInstObra').value.trim()===obra;
 btn.disabled=true;out.textContent='Consultando…';
 try{await ensureSession();if(!atual())return;
 const r=await request('/rest/v1/rpc/ew_rentabilidade_obra_piloto',{method:'POST',token:session.access_token,timeoutMs:45000,body:{p_empresa:ctx.id,p_obra:obra,p_inicio:ctx.inicio,p_fim:ctx.fim}});
 if(!atual())return;
 if(r?.obra_id!==obra||r.resultado_parcial!==true)throw Error('Resposta incompatível com a obra.');
 const campos=[['Fabricação','fabricacao_centavos'],['Instalação','instalacao_centavos'],['Material','material_centavos'],['Industrial','industrial_centavos'],['Serviços de instalação','servicos_instalacao_centavos']];
 const vals=campos.map(([label,k])=>[label,cents(r[k])]);
 const duplicados=cents(r.duplicidades),pend=cents(r.instalacao_pendentes);
 const resultado=vals[0][1]+vals[1][1]-vals[2][1]-vals[3][1]-vals[4][1];
 if(!Number.isSafeInteger(resultado)||(!duplicados&&r.resultado_parcial_centavos!==resultado)||(duplicados&&r.resultado_parcial_centavos!==null))throw Error('Resultado não conciliado.');
 out.innerHTML=table(['Componente','Valor'],vals.map(([label,v])=>cells([label,money(v)])))+(duplicados?'<p>Resultado bloqueado: custos duplicados.</p>':kpi('Resultado parcial',signed(resultado)))+'<p class="hint">'+esc('Apropriações pendentes: '+pend+' · resultado parcial sujeito à conciliação.')+'</p>';
 }catch(e){if(atual())out.textContent='Consulta não concluída: '+e.message;}
 finally{if(btn.isConnected)btn.disabled=false;}
 });
}

function mudarOrigem(){
 const f=el('corpOrigem').value,manual=f==='MANUAL',d=state.documentos.find(x=>x.origem_tipo+'|'+x.origem_id===f);
 el('corpManual').classList.toggle('hidden',!manual);
 for(const x of el('corpManual').querySelectorAll('input,select'))x.disabled=!manual;
 el('corpValor').readOnly=!manual;
 atualizarIdentidade();
 el('corpValor').value=manual?'':(cents(d.valor_centavos)/100).toFixed(2);
 el('corpOrigemHint').textContent=manual?'Use lançamento manual somente para uma conta sem documento já registrado no EWGEST.':d.descricao+' · documento '+d.numero_documento+' · competência '+d.competencia+'. Vínculo e valor serão validados no servidor.';
}
function renderTitulos(){
 const tipo=el('corpFiltroTipo').value,sit=el('corpFiltroSituacao').value;
 el('corpBaixaForm').replaceChildren();
 const lista=state.titulos.filter(t=>(!tipo||t.tipo===tipo)&&(!sit||(sit==='ativas'?['ABERTO','PARCIAL','ORIGEM PENDENTE'].includes(t.situacao):t.situacao===sit)));
 const rows=lista.map(t=>{
  const pode=can(t.tipo)&&canOrigin(t.origem_tipo)&&t.origem_valida&&!t.cancelado_em&&cents(t.saldo_centavos)>0;
  const cancelar=can(t.tipo,true)&&canOrigin(t.origem_tipo)&&!t.cancelado_em&&cents(t.baixado_centavos)===0;
  const hist=t.baixas.length?'<details><summary>'+t.baixas.length+' baixa(s)</summary>'+t.baixas.map(b=>'<div class="hint">'+esc(b.data_baixa)+' · '+esc(money(b.valor_centavos))+' · '+esc(b.meio||'')+(b.estornado_em?' · ESTORNADA: '+esc(b.estorno_motivo):can(t.tipo,true)&&canOrigin(t.origem_tipo)?' <button class="btn secondary" type="button" data-corp-reverse="'+esc(b.id)+'">Estornar baixa</button>':'')+'</div>').join('')+'</details>':'';
  return '<tr><td>'+esc(t.tipo==='PAGAR'?'A pagar':'A receber')+'</td><td><strong>'+esc(t.descricao)+'</strong><div class="hint">'+esc(t.contraparte)+' · '+esc(t.numero_documento)+' · '+esc(t.centro_custo)+'</div></td><td>'+esc(t.vencimento)+'</td><td>'+esc(money(t.valor_centavos))+'</td><td>'+esc(money(t.baixado_centavos))+'</td><td>'+esc(money(t.saldo_centavos))+'</td><td>'+esc(t.situacao)+(t.cancelado_em?'<div class="hint">'+esc(t.cancelamento_motivo)+'</div>':'')+'</td><td>'+
   (pode?'<button type="button" class="btn primary" data-corp-pay="'+esc(t.id)+'">'+(t.tipo==='PAGAR'?'Registrar pagamento':'Registrar recebimento')+'</button>':'')+
   (cancelar?'<button type="button" class="btn secondary" data-corp-cancel="'+esc(t.id)+'">Cancelar título</button>':'')+hist+'</td></tr>';
 });
 el('corpTabela').innerHTML=table(['Tipo','Conta / documento','Vencimento','Valor','Baixado','Saldo','Situação','Ações'],rows);
 for(const b of el('corpTabela').querySelectorAll('[data-corp-pay]'))b.addEventListener('click',()=>abrirBaixa(b.dataset.corpPay));
 for(const b of el('corpTabela').querySelectorAll('[data-corp-cancel]'))b.addEventListener('click',()=>cancelar(b.dataset.corpCancel,b));
 for(const b of el('corpTabela').querySelectorAll('[data-corp-reverse]'))b.addEventListener('click',()=>estornar(b.dataset.corpReverse,b));
}
async function abrir(){
 limpar();
 if(!live())return;
 const i=el('corpInicio'),f=el('corpFim');if(!f.value)f.value=todayLocal();if(!i.value)i.value=f.value.slice(0,7)+'-01';
 if(!i.value||!f.value||i.value>f.value){el('corpStatus').textContent='Informe um período válido.';return;}
 const n=++seq,id=currentCompany.id,uid=currentUser?.id;
 scope={id,uid,n,inicio:i.value,fim:f.value,consultas:new Map()};el('corpStatus').textContent='Consultando títulos e baixas…';
 try{await ensureSession();if(!valid(n,id,uid))return;
  const body={p_empresa_id:id,p_inicio:i.value,p_fim:f.value},args={method:'POST',token:session.access_token,timeoutMs:45000,body};
  const piloto=el('financeiroEmpresa').dataset.endpointPiloto==='1';
  const r=await request('/rest/v1/rpc/'+(piloto?'ew_fin_empresa_consultar_piloto':'ew_fin_empresa_consultar'),args);
  if(!valid(n,id,uid))return;state=validate(r);
  render();el('corpStatus').textContent='Consulta concluída.';
 }catch(e){if(valid(n,id,uid)){state=null;el('corpConteudo').replaceChildren();el('corpStatus').textContent='Não foi possível carregar o financeiro: '+e.message;}}
}
async function gravar(rpc,body,btn,msg){
 if(busy||!scope||!valid(scope.n,scope.id,scope.uid))return;
 const {id,uid,n}=scope,key=JSON.stringify([id,uid,rpc,body]),op=ops.get(key)||crypto.randomUUID();
 ops.set(key,op);if(ops.size>100)ops.delete(ops.keys().next().value);
 busy=true;if(btn)btn.disabled=true;el('corpStatus').textContent='Registrando operação…';
 try{
  await ensureSession();if(!valid(n,id,uid))throw Error('Empresa, sessão ou tela alterada.');
  await request('/rest/v1/rpc/'+rpc,{method:'POST',token:session.access_token,timeoutMs:45000,body:{p_empresa_id:id,p_operacao_id:op,...body}});
  ops.delete(key);
  if(valid(n,id,uid)){await abrir();if(live()&&currentCompany.id===id&&currentUser?.id===uid)el('corpStatus').textContent=msg;}
 }catch(e){if(valid(n,id,uid))el('corpStatus').textContent='Operação não confirmada: '+e.message+'. Confira o histórico antes de tentar novamente.';}
 finally{busy=false;if(btn)btn.disabled=false;}
}
function criar(ev){
 ev.preventDefault();if(!state||busy)return;
 try{
  const src=el('corpOrigem').value,d=state.documentos.find(x=>x.origem_tipo+'|'+x.origem_id===src),manual=src==='MANUAL',tipo=manual?el('corpTipo').value:d?.tipo;
  if(!tipo||!can(tipo)||(!manual&&(!d||!canOrigin(d.origem_tipo))))throw Error('Sem permissão ou documento disponível.');
  const dados=manual?{tipo,origem_tipo:'MANUAL',descricao:el('corpDesc').value.trim(),contraparte:el('corpContra').value.trim(),numero_documento:el('corpDoc').value.trim(),categoria:el('corpCat').value.trim(),centro:el('corpCentro').value,competencia:el('corpComp').value,vencimento:el('corpVenc').value,valor_centavos:parseMoney(el('corpValor').value)}:{tipo,origem_tipo:d.origem_tipo,origem_id:d.origem_id,vencimento:el('corpVenc').value,valor_centavos:cents(d.valor_centavos)};
  let rpc='ew_fin_empresa_criar_titulo';
  if(el('corpIdentAtivar')?.checked){
   if(!comprasFinanceiro())throw Error('Sem permissão para identificar fornecedor.');
   dados.identidade_documental=identidadeDocumental(dados,{ativar:true,fornecedor:el('corpIdentFornecedor').value,tipo:el('corpIdentTipo').value,serie:el('corpIdentSerie').value,parcela:el('corpIdentParcela').value,chave:el('corpIdentChave').value},capacidadeDocumental(state));
   rpc='ew_fin_empresa_criar_titulo_documental';
  }
  if(!window.confirm('Programar '+money(dados.valor_centavos)+' para '+dados.vencimento+'? Nenhum pagamento ou recebimento será registrado agora.'))return;
  void gravar(rpc,{p_dados:dados},el('corpCriar'),'Conta programada com sucesso.');
 }catch(e){el('corpStatus').textContent=e.message;}
}
function abrirBaixa(id){
 const t=state.titulos.find(x=>x.id===id);if(!t||!can(t.tipo)||!canOrigin(t.origem_tipo)||!t.origem_valida||t.cancelado_em||cents(t.saldo_centavos)<=0)return;
 const p=el('corpBaixaForm');p.innerHTML='<div class="panel section"><h3>'+esc(t.tipo==='PAGAR'?'Pagamento':'Recebimento')+' · '+esc(t.descricao)+'</h3><p class="hint">Saldo '+esc(money(t.saldo_centavos))+'</p><form id="corpBaixar"><div class="finFormRows"><label>Valor (R$)<input id="corpBaixaValor" inputmode="decimal" value="'+(cents(t.saldo_centavos)/100).toFixed(2)+'" required></label><label>Data efetiva<input id="corpBaixaData" type="date" max="'+esc(todayLocal())+'" value="'+esc(todayLocal())+'" required></label><label>Meio<select id="corpBaixaMeio">'+['Pix','Transferência','Boleto','Dinheiro','Cartão','Outro'].map(x=>option(x,x)).join('')+'</select></label><label>Observações<input id="corpBaixaObs" maxlength="400"></label></div><div class="topactions"><button id="corpBaixarBtn" class="btn primary" type="submit">Confirmar baixa</button><button id="corpBaixarFechar" class="btn secondary" type="button">Cancelar</button></div></form></div>';
 el('corpBaixarFechar').addEventListener('click',()=>p.replaceChildren());
 el('corpBaixar').addEventListener('submit',ev=>{ev.preventDefault();try{
  const v=parseMoney(el('corpBaixaValor').value);if(v>cents(t.saldo_centavos))throw Error('Valor supera o saldo.');
  if(!window.confirm('Confirma que '+money(v)+' foi efetivamente '+(t.tipo==='PAGAR'?'pago':'recebido')+'?'))return;
  void gravar('ew_fin_empresa_baixar',{p_titulo_id:t.id,p_valor_centavos:v,p_data:el('corpBaixaData').value,p_meio:el('corpBaixaMeio').value,p_observacoes:el('corpBaixaObs').value.trim()},el('corpBaixarBtn'),'Baixa registrada.');
 }catch(e){el('corpStatus').textContent=e.message;}});
 p.scrollIntoView({block:'nearest',behavior:'smooth'});
}
function cancelar(id,btn){
 const t=state.titulos.find(x=>x.id===id);if(!t||!can(t.tipo,true)||!canOrigin(t.origem_tipo)||t.cancelado_em||cents(t.baixado_centavos)!==0)return;
 const m=window.prompt('Motivo do cancelamento (5 a 400 caracteres):');if(m===null)return;if(m.trim().length<5||m.length>400){el('corpStatus').textContent='Informe motivo válido.';return;}
 if(window.confirm('Cancelar definitivamente o título? O histórico será preservado.'))void gravar('ew_fin_empresa_cancelar_titulo',{p_titulo_id:id,p_motivo:m.trim()},btn,'Título cancelado.');
}
function estornar(id,btn){
 const t=state.titulos.find(x=>x.baixas.some(b=>b.id===id&&!b.estornado_em));if(!t||!can(t.tipo,true)||!canOrigin(t.origem_tipo))return;
 const m=window.prompt('Motivo do estorno da baixa incorreta (5 a 400 caracteres):');if(m===null)return;if(m.trim().length<5||m.length>400){el('corpStatus').textContent='Informe motivo válido.';return;}
 if(window.confirm('Estornar o registro incorreto da baixa? Não use esta operação para ocultar um pagamento ou recebimento efetivo.'))void gravar('ew_fin_empresa_estornar_baixa',{p_baixa_id:id,p_motivo:m.trim()},btn,'Baixa estornada; histórico preservado.');
}
el('corpRefresh').addEventListener('click',abrir);
for(const id of ['corpInicio','corpFim'])el(id).addEventListener('change',abrir);
window.ewFinanceiroEmpresa=Object.freeze({abrir,limpar});
})();
