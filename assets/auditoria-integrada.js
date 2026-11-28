/* Central de auditoria integrada, somente leitura. */
(()=>{
'use strict';
const el=id=>document.getElementById(id);
const grupos={obras:'Obras',compras:'Compras',estoque:'Estoque',producao:'Produção',expedicao:'Expedição',rh:'RH',ferramentas:'Ferramentas e máquinas',financeiro:'Financeiro',integracao:'Integração entre setores'};
let seq=0,pendente=null;
function limpar(){seq++;el('auditConteudo').replaceChildren();el('auditHistoricoConteudo').replaceChildren();el('auditStatus').textContent='';el('auditHistoricoStatus').textContent='';for(const k of ['auditRefresh','auditRegistrar','auditHistorico'])el(k).disabled=false; if(pendente&&(pendente.empresa!==currentCompany?.id||pendente.uid!==currentUser?.id||!session))pendente=null;}
function valido(c){return c.seq===seq&&currentCompany?.id===c.empresa&&currentUser?.id===c.uid&&!!session&&temPermissao('auditoria.consultar')&&!el('auditoriaPage').classList.contains('hidden');}
function render(r,c){
 if(!r||r.empresa_id!==c.empresa||!Array.isArray(r.verificacoes)||!Number.isSafeInteger(r.total_previsto)||r.total_previsto<r.verificacoes.length)throw Error('Resposta de auditoria incompleta.');
 const dados=r.verificacoes,ids=new Set();
 for(const x of dados){if(!Object.hasOwn(grupos,x.grupo)||typeof x.chave!=='string'||ids.has(x.chave)||typeof x.descricao!=='string'||!Number.isSafeInteger(x.registros)||!Number.isSafeInteger(x.divergencias)||x.registros<0||x.divergencias<0||x.divergencias>x.registros)throw Error('Dados de auditoria inválidos.');ids.add(x.chave);}
 const root=el('auditConteudo');root.replaceChildren();
 const make=(tag,text,cls)=>{const n=document.createElement(tag);if(text!==undefined)n.textContent=text;if(cls)n.className=cls;return n;};
 const diverg=dados.filter(x=>x.divergencias>0).length,sem=dados.filter(x=>x.registros===0).length,ok=dados.length-diverg-sem;
 root.append(make('p','Verificações autorizadas: '+dados.length+' de '+r.total_previsto+' · Com divergências: '+diverg+' · Sem divergências: '+ok+' · Sem registros: '+sem,'hint'));
 if(dados.length<r.total_previsto)root.append(make('p','Algumas verificações não estão disponíveis para seu nível de acesso. O resultado não representa os setores omitidos.','hint'));
 if(!dados.length){root.append(make('p','Nenhuma verificação setorial autorizada.','hint'));return;}
 for(const [g,nome] of Object.entries(grupos)){
  const rows=dados.filter(x=>x.grupo===g);if(!rows.length)continue;
  const box=make('div',undefined,'section panel'),wrap=make('div',undefined,'finTableWrap'),table=make('table',undefined,'finTable'),head=make('thead'),hr=make('tr'),body=make('tbody');
  box.append(make('h2',nome));for(const h of ['Verificação','Registros / grupos','Divergências','Situação'])hr.append(make('th',h));head.append(hr);
  for(const x of rows){const tr=make('tr');for(const t of [x.descricao,String(x.registros),String(x.divergencias),x.divergencias?'Requer conferência':x.registros?'Sem divergências':'Sem registros'])tr.append(make('td',t));body.append(tr);
   if(x.divergencias){const button=make('button','Ver detalhes','btn secondary');button.type='button';button.setAttribute('aria-expanded','false');tr.lastElementChild.append(document.createTextNode(' '),button);
    const dr=make('tr'),cell=make('td'),out=make('div');cell.colSpan=4;cell.append(out);dr.append(cell);dr.hidden=true;body.append(dr);
    button.onclick=async()=>{if(!valido(c))return;if(!dr.hidden){dr.hidden=true;button.setAttribute('aria-expanded','false');return;}dr.hidden=false;button.setAttribute('aria-expanded','true');button.disabled=true;out.textContent='Consultando referências…';
     try{await ensureSession();if(!valido(c))return;const d=await request('/rest/v1/rpc/ew_auditoria_detalhar',{method:'POST',token:session.access_token,timeoutMs:45000,body:{p_empresa_id:c.empresa,p_chave:x.chave}});if(!valido(c)||!out.isConnected)return;
      if(d?.empresa_id!==c.empresa||d.chave!==x.chave||!Array.isArray(d.itens)||d.itens.length>50||typeof d.limitado!=='boolean'||!d.itens.every(i=>typeof i.referencia==='string'&&typeof i.contexto==='string'))throw Error('Resposta de detalhe inválida.');
      out.replaceChildren();out.append(make('p',d.itens.length?'Referências dos registros divergentes (grupos usam uma referência representativa).':'Nenhuma divergência na nova consulta. Atualize a conferência.','hint'));
      if(d.limitado)out.append(make('p','Exibindo os primeiros 50 resultados.','hint'));
      for(const i of d.itens){const line=make('p',undefined,'hint');line.append(make('strong',i.referencia),document.createTextNode(' · '+i.contexto));out.append(line);}
      out.append(make('p','Consulta de '+new Date(d.consultado_em).toLocaleString('pt-BR',{timeZone:'America/Recife'})+'.','hint'));
     }catch(e){if(valido(c)&&out.isConnected)out.textContent='Detalhes indisponíveis. '+(e?.message||'Tente novamente.');}finally{if(valido(c)&&button.isConnected)button.disabled=false;}
    };
   }
  }
  table.append(head,body);wrap.append(table);box.append(wrap);root.append(box);
 }
 root.append(make('p','Consulta de '+new Date(r.consultado_em).toLocaleString('pt-BR',{timeZone:'America/Recife'})+'. Nenhum dado foi alterado. As verificações cobrem apenas as regras listadas.','hint'));
}
async function abrir(){
 limpar();const c={seq,empresa:currentCompany?.id,uid:currentUser?.id};if(!valido(c))return;
 const btn=el('auditRefresh');btn.disabled=true;el('auditStatus').textContent='Conferindo vínculos entre os setores…';
 try{await ensureSession();if(!valido(c))return;const r=await request('/rest/v1/rpc/ew_auditoria_integrada',{method:'POST',token:session.access_token,timeoutMs:45000,body:{p_empresa_id:c.empresa}});if(!valido(c))return;render(r,c);el('auditStatus').textContent='';}catch(e){if(valido(c)){el('auditConteudo').replaceChildren();el('auditStatus').textContent='Auditoria indisponível. '+(e?.message||'Tente novamente.');}}finally{if(valido(c))btn.disabled=false;}
}
const contexto=()=>({seq,empresa:currentCompany?.id,uid:currentUser?.id});
function p(text,cls='hint'){const n=document.createElement('p');n.className=cls;n.textContent=text;return n;}
function painelComparacao(out,historico){
 if(historico.length<2)return;
 const box=document.createElement('div');box.className='section panel';
 const titulo=document.createElement('h2');titulo.textContent='Comparar auditorias registradas';
 const form=document.createElement('div');form.className='finFormRows';
 const select=(texto,indice)=>{const label=document.createElement('label'),s=document.createElement('select');label.append(document.createTextNode(texto+' '),s);for(const [i,h] of historico.entries()){const o=document.createElement('option');o.value=String(i);o.textContent=new Date(h.consultado_em).toLocaleString('pt-BR',{timeZone:'America/Recife'})+' · '+h.operacao_id.slice(0,8);s.append(o);}s.value=String(indice);form.append(label);return s;};
 const anterior=select('Auditoria anterior',1),atual=select('Auditoria mais recente',0),resultado=document.createElement('div');
 const labels={nova:'Regra passou a apresentar divergências',zerada:'Contagem zerada',aumentou:'Aumentou',reduziu:'Reduziu',permanece:'Contagem mantida com divergências',estavel:'Sem divergências',sem_base:'Sem registros em uma das conferências',nao_comparavel:'Regra ausente em uma conferência',regra_alterada:'Regra alterada'};
 function renderComparacao(){
  resultado.replaceChildren();
  const a=historico[Number(anterior.value)],b=historico[Number(atual.value)];
  if(!a||!b||Date.parse(a.consultado_em)>=Date.parse(b.consultado_em)){resultado.append(p('Escolha uma auditoria anterior e outra posterior.'));return;}
  try{
   const linhas=window.ewCompararAuditorias(a.verificacoes,b.verificacoes);
   const resumo=Object.keys(labels).map(k=>[k,linhas.filter(x=>x.situacao===k).length]).filter(x=>x[1]>0);
   resultado.append(p(resumo.map(([k,n])=>labels[k]+': '+n).join(' · ')));
   resultado.append(p('Comparação por contagem de cada regra. Contagens iguais não comprovam que os mesmos registros continuam divergentes. Regra ausente ou sem registros não comprova correção.'));
   const wrap=document.createElement('div'),table=document.createElement('table'),head=document.createElement('thead'),body=document.createElement('tbody');wrap.className='finTableWrap';table.className='finTable';
   const hr=document.createElement('tr');for(const h of ['Setor / verificação','Anterior (divergências / registros)','Atual (divergências / registros)','Variação','Situação']){const th=document.createElement('th');th.textContent=h;hr.append(th);}head.append(hr);
   for(const x of linhas){const tr=document.createElement('tr');for(const v of [(grupos[x.grupo]||x.grupo)+' · '+x.descricao,x.anterior?x.anterior.divergencias+' / '+x.anterior.registros:'—',x.atual?x.atual.divergencias+' / '+x.atual.registros:'—',x.delta===null?'—':(x.delta>0?'+':'')+x.delta,labels[x.situacao]]){const td=document.createElement('td');td.textContent=v;tr.append(td);}body.append(tr);}
   table.append(head,body);wrap.append(table);resultado.append(wrap);
   const individual=document.createElement('details'),tituloIndividual=document.createElement('summary');tituloIndividual.textContent='Rastreamento individual das divergências';individual.append(tituloIndividual,p('Apenas regras com referências estáveis e completas nas duas conferências. A ausência posterior indica que a referência não consta mais como divergente; não prova o motivo da mudança.'));
   let comparaveis=0;
   for(const x of linhas){const e=window.ewCompararReferenciasAuditoria(x.anterior,x.atual);if(!e)continue;comparaveis++;if(!e.novas.length&&!e.persistentes.length&&!e.nao_constam.length)continue;
    const d=document.createElement('details'),s=document.createElement('summary');s.textContent=x.descricao+' · Novas: '+e.novas.length+' · Persistentes: '+e.persistentes.length+' · Não constam: '+e.nao_constam.length;d.append(s);
    for(const [label,refs] of [['Novas referências',e.novas],['Referências persistentes',e.persistentes],['Não constam na auditoria posterior',e.nao_constam]]){if(!refs.length)continue;d.append(p(label));for(const ref of refs)d.append(p(ref));}individual.append(d);
   }
   individual.append(p('Regras com evidência individual comparável: '+comparaveis+' de '+linhas.length+'. Conferências antigas, truncadas ou sem cobertura não permitem essa comparação.'));resultado.append(individual);

  }catch(e){resultado.replaceChildren(p('Comparação indisponível. '+(e?.message||'')));}
 }
 anterior.addEventListener('change',renderComparacao);atual.addEventListener('change',renderComparacao);box.append(titulo,form,resultado);out.append(box);renderComparacao();
}
async function painelPendencias(out,c){
 const box=document.createElement('details'),s=document.createElement('summary'),content=document.createElement('div');s.textContent='Painel de pendências por setor';box.append(s,content);out.prepend(box);
 let carregando=false;
 box.addEventListener('toggle',async()=>{if(!box.open||carregando||!valido(c)||!box.isConnected)return;carregando=true;content.replaceChildren(p('Consultando pendências…'));
 try{await ensureSession();if(!valido(c)||!box.isConnected)return;const r=await request('/rest/v1/rpc/ew_auditoria_pendencias',{method:'POST',token:session.access_token,timeoutMs:45000,body:{p_empresa_id:c.empresa}});if(!valido(c)||!box.isConnected||!box.open)return;
 if(r?.empresa_id!==c.empresa||!Array.isArray(r.pendencias)||r.pendencias.length>100||typeof r.limitado!=='boolean')throw Error('Painel inválido.');
 const labels={SEM_TRATAMENTO:'Sem tratamento',EM_ANALISE:'Em análise',ENCAMINHADA:'Encaminhada',CORRECAO_INFORMADA:'Correção informada — verificar'};
 if(!r.pendencias.every(x=>Object.hasOwn(grupos,x.setor)&&Object.hasOwn(labels,x.situacao)&&typeof x.descricao==='string'&&Number.isSafeInteger(x.divergencias)&&x.divergencias>0))throw Error('Pendência inválida.');
 content.replaceChildren(p('Pendências por auditoria e regra: ocorrências de auditorias diferentes podem se repetir. Correção informada não encerra automaticamente uma pendência.'));
 if(r.limitado)content.append(p('Exibindo até 100 registros, priorizando prazos vencidos. Os totais abaixo se referem aos registros exibidos.'));
 const sel=document.createElement('select'),area=document.createElement('div');sel.setAttribute('aria-label','Filtrar setor de pendências');for(const [k,v] of [['','Todos os setores'],...Object.entries(grupos)]){const o=document.createElement('option');o.value=k;o.textContent=v;sel.append(o);}content.append(sel,area);
 function render(){area.replaceChildren();const rows=r.pendencias.filter(x=>!sel.value||x.setor===sel.value);area.append(p('Registros: '+rows.length+' · Sem responsável: '+rows.filter(x=>!x.responsavel_id).length+' · Prazo vencido: '+rows.filter(x=>x.atrasada===true).length));
 for(const x of rows){const d=document.createElement('div');d.className='section panel';d.append(p(grupos[x.setor]+' · '+x.descricao),p('Auditoria: '+new Date(x.consultado_em).toLocaleString('pt-BR',{timeZone:'America/Recife'})+' · '+x.divergencias+' divergência(s)'),p(labels[x.situacao]+' · '+(x.responsavel_id?(x.responsavel_nome||x.responsavel_id):'Sem responsável')+(x.responsavel_elegivel===false?' (acesso alterado)':'')+' · '+(x.prazo?'Prazo: '+x.prazo:'Sem prazo')+(x.atrasada===true?' · Vencido':'')));area.append(d);}if(!rows.length)area.append(p('Nenhuma pendência visível neste filtro.'));}
 sel.addEventListener('change',render);render();
 }catch(e){if(valido(c)&&box.isConnected)content.replaceChildren(p('Painel indisponível. '+(e?.message||'')));}finally{carregando=false;}
 });
}
async function painelDesignacao(out,base,c,active){
 const btn=document.createElement('button'),area=document.createElement('div');btn.type='button';btn.className='btn secondary';btn.textContent='Definir responsável e prazo';out.append(btn,area);let pend=null;
 btn.onclick=async()=>{if(!active()||btn.disabled)return;btn.disabled=true;area.replaceChildren(p('Consultando responsáveis elegíveis…'));
 try{await ensureSession();if(!active())return;const r=await request('/rest/v1/rpc/ew_auditoria_opcoes_designacao',{method:'POST',token:session.access_token,timeoutMs:45000,body:base});if(!active())return;
 if(r?.empresa_id!==c.empresa||r.auditoria_id!==base.p_auditoria_id||r.chave!==base.p_chave||!Array.isArray(r.usuarios)||!r.usuarios.every(u=>typeof u.id==='string'&&typeof u.nome==='string'))throw Error('Responsáveis inválidos.');
 area.replaceChildren();if(!r.usuarios.length){area.append(p('Nenhum usuário possui as permissões necessárias.'));return;}
 const sel=document.createElement('select'),data=document.createElement('input'),save=document.createElement('button'),status=p('');sel.setAttribute('aria-label','Responsável');data.type='date';data.setAttribute('aria-label','Prazo');save.type='button';save.className='btn primary';save.textContent='Salvar designação';const blank=document.createElement('option');blank.value='';blank.textContent='Selecione o responsável';sel.append(blank);
 for(const u of r.usuarios){const o=document.createElement('option');o.value=u.id;o.textContent=u.nome;sel.append(o);}if(pend){sel.value=pend.responsavel;data.value=pend.prazo;}
 save.onclick=async()=>{if(!active()||save.disabled)return;const responsavel=sel.value,prazo=data.value;if(!r.usuarios.some(u=>u.id===responsavel)||!prazo){status.textContent='Selecione responsável e prazo.';return;}if(!pend||pend.responsavel!==responsavel||pend.prazo!==prazo)pend={id:crypto.randomUUID(),responsavel,prazo};const op=pend.id;save.disabled=true;
 try{await ensureSession();if(!active())return;const v=await request('/rest/v1/rpc/ew_auditoria_designar',{method:'POST',token:session.access_token,timeoutMs:45000,body:{...base,p_operacao_id:op,p_responsavel_id:responsavel,p_prazo:prazo}});if(!active())return;if(v?.empresa_id!==c.empresa||v.auditoria_id!==base.p_auditoria_id||v.chave!==base.p_chave||v.operacao_id!==op)throw Error('Designação não confirmada.');pend=null;status.textContent='Designação registrada. Reabra o painel de pendências para atualizar.';}
 catch(e){if(active())status.textContent='Não confirmado. '+(e?.message||'');}finally{if(active())save.disabled=false;}};
 area.append(sel,data,save,status);
 }catch(e){if(active())area.replaceChildren(p('Responsáveis indisponíveis. '+(e?.message||'')));}finally{if(active())btn.disabled=false;}};
}
function painelTratamento(d,h,x,c){
 const details=document.createElement('details'),s=document.createElement('summary'),out=document.createElement('div');s.textContent='Acompanhar tratamento · '+x.descricao;details.append(s,out);d.append(details);
 const labels={EM_ANALISE:'Em análise',ENCAMINHADA:'Encaminhada ao setor',CORRECAO_INFORMADA:'Correção informada — requer nova auditoria'};
 let busy=false,pend=null;
 const active=()=>valido(c)&&out.isConnected&&details.open;
 async function carregar(){
  if(busy||!active())return;busy=true;out.replaceChildren(p('Consultando tratamento…'));
  const base={p_empresa_id:c.empresa,p_auditoria_id:h.operacao_id,p_chave:x.chave};
  try{await ensureSession();if(!active())return;const r=await request('/rest/v1/rpc/ew_auditoria_tratamentos',{method:'POST',token:session.access_token,timeoutMs:45000,body:base});if(!active())return;
   if(r?.empresa_id!==c.empresa||r.auditoria_id!==h.operacao_id||r.chave!==x.chave||!Object.hasOwn(grupos,r.setor)||!Array.isArray(r.eventos)||r.eventos.length>50||typeof r.pode_registrar!=='boolean')throw Error('Resposta inválida.');
   out.replaceChildren(p('Setor responsável: '+grupos[r.setor]),p('Acompanhamento consultivo; não altera estoque, custos ou faturamento. A confirmação exige nova auditoria.'));
   if(!r.eventos.length)out.append(p('Nenhum tratamento registrado.'));
   for(const e of r.eventos){if(!Object.hasOwn(labels,e.situacao)||typeof e.observacao!=='string'||typeof e.usuario_id!=='string')throw Error('Evento inválido.');out.append(p(new Date(e.criado_em).toLocaleString('pt-BR',{timeZone:'America/Recife'})+' · '+labels[e.situacao]+' · '+(e.usuario_id===c.uid?'Você':e.usuario_id)),p(e.observacao));}
   if(r.pode_registrar){
    void painelDesignacao(out,base,c,active);
    const select=document.createElement('select'),nota=document.createElement('textarea'),btn=document.createElement('button'),status=p('');
    for(const [k,v] of Object.entries(labels)){const o=document.createElement('option');o.value=k;o.textContent=v;select.append(o);}
    nota.maxLength=1000;nota.placeholder='Descreva a providência (não inclua dados pessoais desnecessários)';nota.setAttribute('aria-label','Observação do tratamento');select.setAttribute('aria-label','Situação do tratamento');btn.type='button';btn.className='btn secondary';btn.textContent='Registrar providência';
    if(pend){select.value=pend.situacao;nota.value=pend.nota;}
    btn.onclick=async()=>{if(!active()||btn.disabled)return;const texto=nota.value.trim(),situacao=select.value;if(texto.length<3||texto.length>1000||!Object.hasOwn(labels,situacao)){status.textContent='Informe uma observação de 3 a 1000 caracteres.';return;}
     if(!pend||pend.nota!==texto||pend.situacao!==situacao)pend={id:crypto.randomUUID(),nota:texto,situacao};const op=pend.id;btn.disabled=true;status.textContent='Registrando…';
     try{await ensureSession();if(!active())return;const v=await request('/rest/v1/rpc/ew_auditoria_tratar',{method:'POST',token:session.access_token,timeoutMs:45000,body:{...base,p_operacao_id:op,p_situacao:situacao,p_observacao:texto}});if(!active())return;if(v?.empresa_id!==c.empresa||v.auditoria_id!==h.operacao_id||v.chave!==x.chave||v.operacao_id!==op)throw Error('Registro não confirmado.');pend=null;await carregar();}
     catch(e){if(active())status.textContent='Não confirmado. Repita a mesma providência para conferir. '+(e?.message||'');}finally{if(active())btn.disabled=false;}
    };out.append(select,nota,btn,status);
   }else out.append(p('Somente gestores autorizados podem registrar providências.'));
  }catch(e){if(active())out.replaceChildren(p('Tratamento indisponível. '+(e?.message||'')));}finally{busy=false;}
 }
 details.addEventListener('toggle',()=>{if(details.open)void carregar();else out.replaceChildren();});
}
async function historico(){
 const c=contexto();if(!valido(c))return;const btn=el('auditHistorico'),out=el('auditHistoricoConteudo'),status=el('auditHistoricoStatus');if(btn.disabled)return;btn.disabled=true;out.replaceChildren();status.textContent='Consultando histórico…';
 try{await ensureSession();if(!valido(c))return;const r=await request('/rest/v1/rpc/ew_auditoria_historico',{method:'POST',token:session.access_token,timeoutMs:45000,body:{p_empresa_id:c.empresa}});if(!valido(c))return;
 if(r?.empresa_id!==c.empresa||!Array.isArray(r.historico)||r.historico.length>30||!['empresa','proprio'].includes(r.escopo))throw Error('Histórico inválido.');
 out.append(p((r.escopo==='empresa'?'Histórico da empresa':'Minhas auditorias')+' · Até 30 registros recentes. Somente verificações atualmente autorizadas.'));
 if(!r.historico.length)out.append(p('Nenhuma auditoria registrada e visível.'));
 for(const h of r.historico){if(typeof h.operacao_id!=='string'||typeof h.usuario_id!=='string'||!Array.isArray(h.verificacoes)||!h.verificacoes.every(x=>typeof x.descricao==='string'&&Number.isSafeInteger(x.registros)&&Number.isSafeInteger(x.divergencias)&&x.divergencias>=0&&x.divergencias<=x.registros))throw Error('Registro inválido.');
  const d=document.createElement('details'),s=document.createElement('summary');s.textContent=new Date(h.consultado_em).toLocaleString('pt-BR',{timeZone:'America/Recife'})+' · '+h.verificacoes.filter(x=>x.divergencias>0).length+' verificações com divergências · '+h.verificacoes.length+' visíveis';d.append(s,p('Operação: '+h.operacao_id),p('Responsável: '+(h.usuario_id===c.uid?'Você':h.usuario_id)));
  for(const x of h.verificacoes){d.append(p(x.descricao+' · '+x.registros+' registros/grupos · '+x.divergencias+' divergências'+(x.registros===0?' · Sem registros':'')));if(x.divergencias>0)painelTratamento(d,h,x,c);}out.append(d);}
 painelComparacao(out,r.historico);
 void painelPendencias(out,c);
 status.textContent='';
 }catch(e){if(valido(c)){out.replaceChildren();status.textContent='Histórico indisponível. '+(e?.message||'Tente novamente.');}}finally{if(valido(c))btn.disabled=false;}
}
async function registrar(){
 const c=contexto(),btn=el('auditRegistrar'),status=el('auditHistoricoStatus');if(!valido(c)||btn.disabled)return;btn.disabled=true;status.textContent='Registrando nova conferência no banco…';
 if(!pendente||pendente.empresa!==c.empresa||pendente.uid!==c.uid)pendente={empresa:c.empresa,uid:c.uid,id:crypto.randomUUID()};const id=pendente.id;
 try{await ensureSession();if(!valido(c))return;const r=await request('/rest/v1/rpc/ew_auditoria_registrar',{method:'POST',token:session.access_token,timeoutMs:45000,body:{p_empresa_id:c.empresa,p_operacao_id:id}});if(!valido(c))return;if(r?.empresa_id!==c.empresa||r.operacao_id!==id)throw Error('Registro não confirmado.');
 pendente=null;status.textContent='Auditoria registrada. Consulte o histórico.';await historico();
 }catch(e){if(valido(c))status.textContent='Registro não confirmado. Repita para conferir a mesma operação. '+(e?.message||'');}finally{if(valido(c))btn.disabled=false;}
}
el('auditRegistrar').addEventListener('click',()=>void registrar());
el('auditHistorico').addEventListener('click',()=>void historico());
el('auditRefresh').addEventListener('click',()=>void abrir());
window.ewAuditoriaIntegrada={abrir,limpar};
})();
