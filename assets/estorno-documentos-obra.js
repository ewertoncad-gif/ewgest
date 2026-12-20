// Conferência complementar. O servidor continua decidindo se a obra pode ser excluída.
(()=>{
'use strict';
const todas=flags=>flags.every(flag=>temPermissao(flag));
const ref=x=>[x.numero_documento||x.numero||'',String(x.criado_em||'').slice(0,10).split('-').reverse().join('/'),x.id.slice(0,8)].filter(Boolean).join(' · ');
async function consultar(empresa,tabela,select,filtros){
 const rows=[];
 for(;;){
  const lote=await apiGet(tabela,{select,empresa_id:'eq.'+empresa,...filtros,order:'id.asc',limit:'500',offset:String(rows.length)});
  if(!Array.isArray(lote))throw Error('Consulta indisponível');
  rows.push(...lote);
  if(lote.length<500)return rows;
 }
}
async function relacionados(empresa,tabela,select,chave,pais){
 const rows=[];
 for(let i=0;i<pais.length;i+=40){
  const ids=pais.slice(i,i+40).map(x=>x.id);
  const lote=await consultar(empresa,tabela,select,{[chave]:'in.('+ids.join(',')+')'});
  rows.push(...lote.filter(x=>ids.includes(x[chave])));
 }
 return rows;
}
async function compras(empresa,id){
 const flags=['compras.consultar'];
 if(!todas(flags))return {linhas:[['Compras','Sem acesso aos detalhes']]};
 const filtro={obra_id:'eq.'+id};
 const sols=await consultar(empresa,'ew_compras_solicitacoes','id,status,criado_em',filtro);
 const precos=temPermissao('compras.consultar_valores');
 const pedidos=precos?await consultar(empresa,'ew_compras_pedidos','id,numero,solicitacao_id,status,criado_em',filtro):
  (await request('/rest/v1/rpc/ew_compras_pedidos_resumo',{method:'POST',token:session.access_token,body:{p_empresa_id:empresa}}))
   .filter(p=>p.empresa_id===empresa&&p.obra_id===id);
 const [recs,cots]=await Promise.all([
  relacionados(empresa,'ew_compras_recebimentos','id,pedido_id,estornado_em,criado_em,galpao','pedido_id',pedidos),
  precos?relacionados(empresa,'ew_compras_cotacoes','id,solicitacao_id,status,criado_em','solicitacao_id',sols):[]
 ]);
 const abertas=sols.filter(s=>s.status==='ABERTA'),ativos=pedidos.filter(p=>p.status!=='CANCELADO');
 const recebidos=recs.filter(r=>!r.estornado_em);
 const pendentes=cots.filter(c=>c.status==='ABERTA'&&abertas.some(s=>s.id===c.solicitacao_id));
 const linhas=[['Solicitações abertas',abertas.length],['Cotações em aberto',precos?pendentes.length:'Sem acesso aos detalhes'],['Pedidos ativos',ativos.length],['Recebimentos de pedidos sem estorno',recebidos.length]];
 const acoes=[];
 function adicionar(tipo,item,label,perms,aviso,doc=ref(item)){
  const rec=tipo==='recebimento';
  acoes.push({label,doc,flags:[...flags,...perms],aviso,rpc:'ew_compras_'+(rec?'estornar_':'cancelar_')+tipo,args:{['p_'+tipo+'_id']:item.id},operacao:true});
 }
 for(const p of ativos){
  const vinculados=recebidos.filter(r=>r.pedido_id===p.id);
  for(const r of vinculados)adicionar('recebimento',r,'Estornar recebimento',['compras.receber','estoque.estornar'],'O estoque será revertido se não houver saídas posteriores.','Pedido '+p.numero+' · '+r.galpao+' · '+ref(r));
  if(p.status==='ABERTO'&&!vinculados.length)adicionar('pedido',p,'Cancelar pedido',['compras.pedir','compras.aprovar_pedido','compras.consultar_valores'],'O histórico do pedido será preservado.');
 }
 for(const s of abertas){
  if(pedidos.some(p=>p.solicitacao_id===s.id))continue;
  for(const c of pendentes.filter(c=>c.solicitacao_id===s.id))adicionar('cotacao',c,'Cancelar cotação',['compras.cotar','compras.consultar_valores'],'A solicitação continuará aberta.',ref(c)+' · Solicitação '+s.id.slice(0,8));
  adicionar('solicitacao',s,'Cancelar solicitação',['compras.solicitar'],'Também cancela as cotações abertas desta solicitação.');
 }
 return {linhas,acoes};
}
async function financeiro(empresa,id){
 const flags=['financeiro.consultar'];
 if(!todas(flags))return {linhas:[['Financeiro','Sem acesso aos detalhes']]};
 const filtro={obra_id:'eq.'+id};
 const [docs,fats]=await Promise.all(['ew_obra_despesas','ew_obra_faturamentos'].map(t=>consultar(empresa,t,'id,numero_documento,status,criado_em',filtro)));
 const despesas=docs.filter(d=>d.status!=='cancelada'),emitidos=fats.filter(f=>f.status==='emitido');
 const linhas=[['Despesas e notas ativas',despesas.length],['Faturamentos emitidos',emitidos.length]];
 const acoes=[],base={p_empresa_id:empresa};
 for(const f of emitidos)acoes.push({label:'Cancelar faturamento',doc:ref(f),flags:[...flags,'financeiro.cancelar_faturamento'],rpc:'ew_cancelar_faturamento_financeiro',args:{...base,p_faturamento_id:f.id}});
 const aprovadas=despesas.filter(d=>d.status==='aprovada');
 const itens=await relacionados(empresa,'ew_obra_despesas_itens','id,despesa_id','despesa_id',aprovadas);
 const entradas=aprovadas.length?await consultar(empresa,'ew_nfe_recebimentos','id,despesa_item_id',{...filtro,estornado_em:'is.null'}):[];
 const aviso='Operação interna no EWGEST. Não cancela a nota fiscal na SEFAZ.';
 for(const d of despesas){
  const args={...base,p_despesa_id:d.id},doc=ref(d);
  if(d.status==='pendente')acoes.push({label:'Rejeitar nota pendente',doc,flags:[...flags,'financeiro.despesas'],rpc:'ew_revisar_nfe_almox',args:{...args,p_acao:'rejeitar'},aviso});
  if(d.status!=='aprovada')continue;
  const recebimento=entradas.find(r=>itens.some(i=>i.id===r.despesa_item_id&&i.despesa_id===d.id));
  const cancelar=[...flags,'financeiro.cancelar_despesas'];
  if(recebimento)acoes.push({label:'Estornar nota e recebimentos',doc,flags:[...cancelar,'estoque.estornar'],rpc:'ew_estornar_nfe_com_recebimentos',args:{...base,p_recebimento_id:recebimento.id},operacao:true,aviso:'Estorna a nota inteira, incluindo todas as entradas físicas vinculadas. '+aviso});
  else acoes.push({label:'Estornar despesa',doc,flags:cancelar,rpc:'ew_insumos_cancelar_nota',args,aviso:'Também reverte insumos vinculados quando aplicável. '+aviso});
 }
 return {linhas,acoes};
}
async function transferencias(empresa,id){
 const flags=['estoque.consultar'];
 if(!todas(flags))return {linhas:[['Transferências entre locais','Sem acesso aos detalhes']]};
 const [movimentos,lista]=await Promise.all([consultar(empresa,'ew_estoque_obras_movimentos','id,transferencia_id',{obra_id:'eq.'+id,origem:'eq.TRANSFERENCIA'}),
  consultar(empresa,'ew_compras_transferencias','id,origem_galpao,destino_galpao,quantidade,unidade,estornado_em,criado_em',{
  or:'(and(origem_tipo.eq.OBRA,origem_id.eq.'+id+'),and(destino_tipo.eq.OBRA,destino_id.eq.'+id+'))'})]);
 const ativas=lista.filter(t=>!t.estornado_em);
 return {linhas:[['Transferências no histórico do estoque',new Set(movimentos.map(m=>m.transferencia_id||m.id)).size],['Transferências entre locais sem estorno',ativas.length],['Transferências entre locais estornadas',lista.length-ativas.length]],
  acoes:ativas.map(t=>({label:'Estornar transferência',doc:t.origem_galpao+' → '+t.destino_galpao+' · '+t.quantidade+' '+t.unidade+' · '+ref(t),
   flags:[...flags,'estoque.transferir_obras','estoque.estornar'],rpc:'ew_compras_estornar_transferencia',args:{p_transferencia_id:t.id},operacao:true,
   aviso:'A operação reverte origem e destino. Confira a devolução física e os dois locais antes de confirmar.'}))};
}
function exibir(linhas){
 node('workUndoChecks').innerHTML=linhas.map(([nome,n])=>'<div><span>'+escapeHTML(nome)+'</span> <strong>'+escapeHTML(String(n??'Não informado'))+'</strong></div>').join('');
}
window.ewPendenciasObra=async(check,empresa,seq)=>{
 const id=check.obra_id,v=check.resumo||{};
 const atual=()=>currentCompany?.id===empresa&&workDeleteRequestId===seq&&workDeleteInspection===check&&manageWorksUndoMode&&node('manageWorksSelect').value===id&&modoObrasPermitido('workUndo');
 if(!atual())return;
 const linhas=[['Liberações ativas',v.liberacoes],['Liberações canceladas',v.liberacoes_canceladas],['Lotes CEM liberados',v.lotes_cem],['Unidades fabricadas',v.fabricadas],['Saídas para obra ativas',v.saidas_producao],['Saídas já estornadas',v.saidas_canceladas],['Romaneios ativos',v.romaneios],['Movimentos de estoque pendentes',v.movimentos_pendentes],['Saldos não zerados por material e local',v.saldos_nao_zerados],['Saldos de insumos não zerados',v.saldos_insumos_nao_zerados],['Transferências conciliadas',v.transferencias_conciliadas],['Referências de outras obras',v.referencias_externas]];
 exibir([...linhas,['Compras, financeiro e transferências','Consultando…']]);
 const grupos=await Promise.allSettled([transferencias(empresa,id),compras(empresa,id),financeiro(empresa,id)]);
 if(!atual())return;
 const acoes=[];
 grupos.forEach((g,i)=>{
  if(g.status==='rejected'){linhas.push([['Transferências entre locais','Compras','Financeiro'][i],'Não foi possível conferir']);return;}
  linhas.push(...g.value.linhas);
  for(const a of g.value.acoes||[])if(todas(a.flags))acoes.push(a);
 });
 exibir(linhas);
 const box=node('workUndoDocuments'),rows=node('workUndoRows'),notice=node('workUndoNotice');
 rows.replaceChildren();notice.textContent='';
 box.classList.toggle('hidden',!acoes.length);
 for(const a of acoes){
  const linha=document.createElement('div'),btn=document.createElement('button');
  linha.className='manufacturerLine';linha.textContent=a.doc;
  btn.type='button';btn.className='btn secondary';btn.textContent=a.label;
  linha.append(btn);rows.append(linha);
  btn.onclick=async()=>{
   if(!atual()||workDeleteSubmitting||!todas(a.flags)||node('manageWorks').classList.contains('hidden'))return;
   const motivo=window.prompt(a.label+' · '+a.doc+'\nMotivo (5 a 400 caracteres)')?.trim();
   if(motivo===undefined)return;
   if(motivo.length<5||motivo.length>400){notice.textContent='Informe um motivo de 5 a 400 caracteres.';return;}
   if(!window.confirm([a.label+'?',check.nome+' · '+check.codigo,a.doc,a.aviso,'Motivo: '+motivo].filter(Boolean).join('\n')))return;
   const body={...a.args,[a.rpc==='ew_revisar_nfe_almox'?'p_justificativa':'p_motivo']:motivo};
   if(a.operacao)body.p_operacao_id=crypto.randomUUID();
   workDeleteSubmitting=true;node('manageWorksSelect').disabled=true;btn.disabled=true;
   notice.textContent='Registrando operação…';
   try{
    await ensureSession();
    if(!atual()||!todas(a.flags)||node('manageWorks').classList.contains('hidden'))return;
    await request('/rest/v1/rpc/'+a.rpc,{method:'POST',token:session.access_token,body,timeoutMs:60000});
    if(atual()&&!node('manageWorks').classList.contains('hidden'))await atualizarAposEstorno(id,'Operação concluída. Histórico preservado.');
   }catch(e){if(atual())notice.textContent='Confira a obra antes de repetir a operação. '+e.message;}
   finally{workDeleteSubmitting=false;node('manageWorksSelect').disabled=false;btn.disabled=false;atualizarEstadoExclusaoObra();}
  };
 }
};
})();
