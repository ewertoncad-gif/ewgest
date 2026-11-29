/* Fiscal preparation only: no government calls and no certificates. */
(()=>{
'use strict';
const el=id=>document.getElementById(id);
const esc=x=>String(x??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const read=()=>temPermissao('cadastros.consultar')&&temPermissao('financeiro.consultar')&&temPermissao('relatorios.financeiros');
const write=()=>read()&&temPermissao('cadastros.editar')&&temPermissao('financeiro.faturar');
const fields={EMISSOR:{documento:'CNPJ',razao:'Razão social',ie:'Inscrição estadual',im:'Inscrição municipal',regime:'Regime tributário (confirmar com contador)',uf:'UF',municipio:'Município',endereco:'Endereço fiscal',cep:'CEP'},OBRA:{documento:'CPF / CNPJ do destinatário',razao:'Nome ou razão social do destinatário',ie:'Inscrição estadual',uf:'UF',municipio:'Município',endereco:'Endereço fiscal do destinatário',cep:'CEP',entrega:'Endereço de entrega / prestação na obra'}};
let seq=0,ctx=null,busy=false,ops=new Map();
const valid=c=>c&&ctx===c&&c.seq===seq&&session&&currentCompany?.id===c.e&&currentUser?.id===c.u&&read()&&!el('fiscalCadPage').classList.contains('hidden');
const status=(c,t)=>{if(valid(c))el('fiscalCadStatus').textContent=t;};
function limpar(){seq++;ctx=null;el('fiscalCadConteudo')?.replaceChildren();if(el('fiscalCadStatus'))el('fiscalCadStatus').textContent='';}
async function rpc(c,name,body={}){await ensureSession();if(!valid(c))throw Error('Sessão alterada');const j=await request('/rest/v1/rpc/'+name,{method:'POST',token:session.access_token,body:{p_empresa_id:c.e,...body}});if(!valid(c))throw Error('Sessão alterada');return j;}
async function abrir(){limpar();const c={seq,e:currentCompany?.id,u:currentUser?.id};ctx=c;if(!valid(c))return;status(c,'Consultando…');try{const r=await rpc(c,'ew_fiscal_cadastros');if(r?.versao!==1||r.emissao_habilitada!==false||!Array.isArray(r.emissores)||!Array.isArray(r.obras))throw Error('Contrato fiscal indisponível.');render(c,r);status(c,'Somente preparação: classificação tributária e emissão oficial ainda não habilitadas.');}catch(e){status(c,'Cadastros fiscais ainda indisponíveis neste ambiente: '+e.message);}}
function render(c,r){
 const root=el('fiscalCadConteudo');
 const opts=rows=>'<option value="">Selecione</option>'+rows.map(x=>'<option value="'+esc(x.id)+'">'+esc((x.codigo?x.codigo+' · ':'')+x.nome+(x.ativo===false?' (inativo)':''))+'</option>').join('');
 root.innerHTML='<p class="hint">A mesma obra pode ter vários emissores. O cadastro fiscal do destinatário não é necessariamente o endereço da obra. Não informe certificado, senha ou token.</p>'+
 ['EMISSOR','OBRA'].map(t=>'<details class="section panel" open><summary>'+ (t==='EMISSOR'?'Empresas emissoras':'Destinatário e entrega da obra')+'</summary><form id="fiscal'+t+'Form"><label>'+ (t==='EMISSOR'?'Emissor':'Obra')+'<select id="fiscal'+t+'Id" required>'+opts(t==='EMISSOR'?r.emissores:r.obras)+'</select></label><div class="finFormRows">'+Object.entries(fields[t]).map(([k,l])=>'<label>'+esc(l)+'<input data-fiscal-campo="'+k+'" maxlength="300" autocomplete="off" '+(!write()?'disabled':'')+'></label>').join('')+'</div>'+(write()?'<button class="btn primary" type="submit" disabled>Salvar rascunho fiscal</button>':'')+'</form>'+(t==='OBRA'?'<button id="fiscalPrevia" class="btn secondary" type="button" disabled>Conferir empresas faturadoras</button><div id="fiscalPreviaResult"></div>':'')+'</details>').join('');
 for(const t of ['EMISSOR','OBRA']){
  const form=el('fiscal'+t+'Form'),sel=el('fiscal'+t+'Id'),rows=t==='EMISSOR'?r.emissores:r.obras,btn=form.querySelector('[type=submit]');
  const fill=()=>{const row=rows.find(x=>x.id===sel.value);for(const input of form.querySelectorAll('[data-fiscal-campo]')){input.value=row?.dados?.[input.dataset.fiscalCampo]||'';input.disabled=!row||row.ativo===false||!write();}if(btn)btn.disabled=!row||row.ativo===false||!write()||busy;if(t==='OBRA'){el('fiscalPrevia').disabled=!row;el('fiscalPreviaResult').replaceChildren();}};
  sel.onchange=fill;fill();
  form.onsubmit=async ev=>{ev.preventDefault();if(!valid(c)||!write()||busy||!sel.value||btn?.disabled)return;const id=sel.value,p_dados=Object.fromEntries([...form.querySelectorAll('[data-fiscal-campo]')].map(x=>[x.dataset.fiscalCampo,x.value.trim()]));const key=JSON.stringify([c.e,c.u,t,id,p_dados]);if(!ops.has(key))ops.set(key,crypto.randomUUID());busy=true;btn.disabled=true;try{const j=await rpc(c,'ew_fiscal_cadastro_salvar',{p_operacao_id:ops.get(key),p_tipo:t,p_id:id,p_dados});ops.delete(key);const row=rows.find(x=>x.id===id);if(row)row.dados=j.dados;status(c,'Rascunho salvo. Validação fiscal ainda pendente.');}catch(e){status(c,e.message);}finally{busy=false;if(valid(c)&&sel.value===id)fill();}};
 }
 el('fiscalPrevia').onclick=async()=>{const id=el('fiscalOBRAId').value;if(!id||!valid(c))return;const btn=el('fiscalPrevia');btn.disabled=true;try{const j=await rpc(c,'ew_fiscal_previa_obra',{p_obra_id:id});if(el('fiscalOBRAId').value!==id)return;if(!Array.isArray(j.grupos)||j.emissao_habilitada!==false)throw Error('Prévia inválida');el('fiscalPreviaResult').innerHTML='<p class="hint">Valores contratuais, não valores de notas. Destinatário '+(j.destinatario_cadastrado?'preenchido':'pendente')+'. Nenhuma emissão autorizada.</p>'+j.grupos.map(g=>'<h3>'+esc(g.emissor)+(g.ativo?'':' (inativo)')+'</h3><p>'+esc(Number(g.valor_contratual).toLocaleString('pt-BR',{style:'currency',currency:'BRL'}))+' · '+(g.cadastro_fiscal?'Dados básicos preenchidos':'Cadastro fiscal pendente')+'</p><ul>'+g.linhas.map(x=>'<li>'+esc(x.nome)+' · '+esc(Number(x.valor).toLocaleString('pt-BR',{style:'currency',currency:'BRL'}))+'</li>').join('')+'</ul>').join('');}catch(e){status(c,e.message);}finally{if(valid(c))btn.disabled=!el('fiscalOBRAId').value;}};
}
el('fiscalCadBack')?.addEventListener('click',()=>setView('cadastros'));
window.ewFiscalCadastros={abrir,limpar};
})();
