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
async function historico(){
 const c=contexto();if(!valido(c))return;const btn=el('auditHistorico'),out=el('auditHistoricoConteudo'),status=el('auditHistoricoStatus');if(btn.disabled)return;btn.disabled=true;out.replaceChildren();status.textContent='Consultando histórico…';
 try{await ensureSession();if(!valido(c))return;const r=await request('/rest/v1/rpc/ew_auditoria_historico',{method:'POST',token:session.access_token,timeoutMs:45000,body:{p_empresa_id:c.empresa}});if(!valido(c))return;
 if(r?.empresa_id!==c.empresa||!Array.isArray(r.historico)||r.historico.length>30||!['empresa','proprio'].includes(r.escopo))throw Error('Histórico inválido.');
 out.append(p((r.escopo==='empresa'?'Histórico da empresa':'Minhas auditorias')+' · Até 30 registros recentes. Somente verificações atualmente autorizadas.'));
 if(!r.historico.length)out.append(p('Nenhuma auditoria registrada e visível.'));
 for(const h of r.historico){if(typeof h.operacao_id!=='string'||typeof h.usuario_id!=='string'||!Array.isArray(h.verificacoes)||!h.verificacoes.every(x=>typeof x.descricao==='string'&&Number.isSafeInteger(x.registros)&&Number.isSafeInteger(x.divergencias)&&x.divergencias>=0&&x.divergencias<=x.registros))throw Error('Registro inválido.');
  const d=document.createElement('details'),s=document.createElement('summary');s.textContent=new Date(h.consultado_em).toLocaleString('pt-BR',{timeZone:'America/Recife'})+' · '+h.verificacoes.filter(x=>x.divergencias>0).length+' verificações com divergências · '+h.verificacoes.length+' visíveis';d.append(s,p('Operação: '+h.operacao_id),p('Responsável: '+(h.usuario_id===c.uid?'Você':h.usuario_id)));
  for(const x of h.verificacoes)d.append(p(x.descricao+' · '+x.registros+' registros/grupos · '+x.divergencias+' divergências'+(x.registros===0?' · Sem registros':'')));out.append(d);}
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
