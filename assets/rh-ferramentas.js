/* EWGEST: RH e ferramentas operacionais — permissões independentes. */
(()=>{
'use strict';
const el=id=>document.getElementById(id),esc=x=>String(x??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const opt=(v,l)=>'<option value="'+esc(v)+'">'+esc(l)+'</option>',table=(h,rs)=>'<div class="finTableWrap"><table class="finTable"><thead><tr>'+h.map(x=>'<th>'+esc(x)+'</th>').join('')+'</tr></thead><tbody>'+rs.join('')+'</tbody></table></div>',cells=vs=>'<tr>'+vs.map(v=>'<td>'+esc(v)+'</td>').join('')+'</tr>';
const perm=k=>temPermissao(k),today=()=>new Date().toLocaleDateString('sv-SE',{timeZone:'America/Recife'}),val=id=>el(id).value.trim(),brl=n=>(Number(n)/100).toLocaleString('pt-BR',{style:'currency',currency:'BRL'});
const money=id=>{const s=val(id).replace(',','.');if(!/^\d{1,12}(?:\.\d{1,2})?$/.test(s))throw Error('Valor inválido.');const [a,b='']=s.split('.');return Number(a)*100+Number(b.padEnd(2,'0'));};
let seq=0,scope=null,model=null,ops=new Map(),busy=false,focusCadastro=false,modoCadastro=false;
const visible=k=>!el(k).classList.contains('hidden'),valid=c=>c&&c.seq===seq&&currentCompany?.id===c.empresa&&currentUser?.id===c.uid&&session&&visible(c.page)&&(c.page==='rhFuncoesPage'?perm('rh.consultar')&&perm('rh.funcionarios'):perm(c.page==='rhPage'?'rh.consultar':'ferramentas.consultar'));
let cameraToken=0,cameraStream=null,cameraFrame=0,cameraPrefix='tool';
function fecharCamera(){cameraToken++;cancelAnimationFrame(cameraFrame);cameraFrame=0;if(cameraStream){for(const t of cameraStream.getTracks())t.stop();cameraStream=null;}const v=el(cameraPrefix+'CameraVideo');if(v){v.srcObject=null;v.hidden=true;}const stop=el(cameraPrefix+'CameraStop');if(stop)stop.hidden=true;}
function limpar(){fecharCamera();seq++;scope=null;model=null;for(const k of ['rh','rhFuncoes','tool']){el(k+'Conteudo')?.replaceChildren();if(el(k+'Status'))el(k+'Status').textContent='';}}
function status(c,t){if(valid(c))el(c.page==='rhFuncoesPage'?'rhFuncoesStatus':c.page==='rhPage'?'rhStatus':'toolStatus').textContent=t;}
async function rpc(c,name,body){await ensureSession();if(!valid(c))throw Error('Sessão ou setor alterado.');const r=await request('/rest/v1/rpc/'+name,{method:'POST',token:session.access_token,timeoutMs:45000,body:{p_empresa_id:c.empresa,...body}});if(!valid(c))throw Error('Sessão ou setor alterado.');return r;}
async function abrir(page){
 const irCadastro=page==='toolsPage'&&focusCadastro;focusCadastro=false;
 limpar();const c={seq,empresa:currentCompany?.id,uid:currentUser?.id,page};scope=c;if(!valid(c))return;
 status(c,'Consultando…');
 if(page==='rhFuncoesPage'){try{const rows=await rpc(c,'ew_rh_funcoes_listar',{});if(valid(c)){renderFuncoes(rows);status(c,'');}}catch(e){status(c,e.message);}return;}
 try{const r=await rpc(c,page==='rhPage'?'ew_rh_consultar':'ew_ferramentas_consultar',page==='rhPage'?{p_inicio:val('rhInicio'),p_fim:val('rhFim')}:{});if(page==='rhPage'&&perm('rh.funcionarios')){try{r.funcoes=await rpc(c,'ew_rh_funcoes_listar',{});}catch(e){r.funcoes=null;}}if(page==='toolsPage'){const o=await rpc(c,'ew_ferramentas_ocorrencias_consultar',{});if(!o||!o.estados||!Array.isArray(o.historico))throw Error('Ocorrências indisponíveis.');r.estados=o.estados;r.ocorrencias=o.historico;if(modoCadastro&&patrimonioPermitido()){try{r.patrimonio=await rpc(c,'ew_ferramentas_patrimonio_consultar',{});}catch(e){r.patrimonio=null;}}}if(!valid(c))return;model=r;page==='rhPage'?renderRH(r):renderTools(r);if(page==='toolsPage')ajustarModoFerramentas();if(irCadastro&&valid(c)){const alvo=el('toolCad')?.closest('details')||el('toolCadastroLista');if(alvo){if(alvo.tagName==='DETAILS')alvo.open=true;alvo.scrollIntoView({block:'start',behavior:'smooth'});alvo.querySelector('summary')?.focus();}}status(c,'');}catch(e){status(c,e.message);}
}
async function gravar(name,body,btn,operation=true){
 const c=scope;if(!valid(c)||busy||btn.disabled)return;busy=true;btn.disabled=true;
 const key=JSON.stringify([c.empresa,c.uid,name,body]);if(!ops.has(key))ops.set(key,crypto.randomUUID());
 try{await rpc(c,name,operation?{...body,p_operacao_id:ops.get(key)}:body);ops.delete(key);if(valid(c)){await abrir(c.page);status(scope,'Operação registrada.');}}catch(e){status(c,e.message+' Confira o histórico antes de repetir.');}finally{busy=false;if(btn.isConnected)btn.disabled=false;}
}
const label=(id,l,type='text',extra='')=>'<label>'+esc(l)+'<input id="'+id+'" type="'+type+'" '+extra+' required></label>',select=(id,l,opts)=>'<label>'+esc(l)+'<select id="'+id+'" required>'+opt('','Selecione')+opts+'</select></label>',form=(id,title,content,button)=>'<details class="section panel industrialExpandable"><summary>'+esc(title)+'</summary><form id="'+id+'"><div class="finFormRows">'+content+'</div><button type="submit" class="btn primary">'+esc(button)+'</button></form></details>';
function bind(id,name,body,operation=true){const f=el(id);if(f)f.onsubmit=e=>{e.preventDefault();try{const b=body();if(b)void gravar(name,b,f.querySelector('button[type=submit]'),operation);}catch(err){status(scope,err.message);}};}
function renderFuncoes(rows){
 if(!Array.isArray(rows))throw Error('Catálogo indisponível.');
 const root=el('rhFuncoesConteudo');
 root.innerHTML='<form id="rhFuncaoCatalogoForm"><div class="finFormRows">'+label('rhFuncaoNome','Nome da função','text','maxlength="100"')+'<label><input id="rhFuncaoAtiva" type="checkbox" checked> Ativa</label></div><button class="btn primary" type="submit">Salvar função</button> <button type="button" id="rhFuncaoNova" class="btn secondary">Nova função</button></form>'+table(['Função','Situação','Ação'],rows.map(f=>'<tr>'+[f.nome,f.ativo?'Ativa':'Inativa'].map(v=>'<td>'+esc(v)+'</td>').join('')+'<td><button class="btn secondary" type="button" data-funcao="'+esc(f.id)+'">Editar</button></td></tr>'));
 let id=null;
 root.querySelectorAll('[data-funcao]').forEach(b=>b.onclick=()=>{const f=rows.find(x=>x.id===b.dataset.funcao);if(!f)return;id=f.id;el('rhFuncaoNome').value=f.nome;el('rhFuncaoAtiva').checked=f.ativo;el('rhFuncaoNome').focus();});
 el('rhFuncaoNova').onclick=()=>{id=null;el('rhFuncaoCatalogoForm').reset();el('rhFuncaoNome').focus();};
 bind('rhFuncaoCatalogoForm','ew_rh_funcao_salvar',()=>({p_funcao_id:id,p_nome:val('rhFuncaoNome'),p_ativo:el('rhFuncaoAtiva').checked}));
}
function renderRH(r){
 if(!r||!['locais','funcionarios','horas','folhas'].every(k=>Array.isArray(r[k])))throw Error('Dados de RH incompletos.');
 const loc=r.locais.map(x=>opt(x.id,x.nome)).join(''),active=r.funcionarios.filter(x=>!x.desligado_em),func=active.map(x=>opt(x.id,x.matricula+' · '+x.nome)).join(''),mes=today().slice(0,7);
 el('rhConteudo').innerHTML='<p class="hint">RH: cadastro e horas agregadas por fábrica e dia. Folha gerencial não gera pagamentos.</p>'+
 (perm('rh.funcionarios')?(Array.isArray(r.funcoes)?form('rhFunc','Cadastrar funcionário',select('rhFuncLocal','Fábrica',loc)+label('rhMat','Matrícula','text','maxlength="50"')+label('rhNome','Nome','text','maxlength="150"')+select('rhFuncao','Função',r.funcoes.filter(x=>x.ativo).map(x=>opt(x.id,x.nome)).join(''))+'<button id="rhFuncaoAtalho" type="button" class="btn secondary">Cadastrar / editar funções</button>'+label('rhAdmissao','Admissão','date','max="'+esc(today())+'"'),'Cadastrar'):'<p class="hint">Cadastro de funcionários indisponível: catálogo de funções ainda não habilitado neste ambiente.</p>'):'')+
 table(['Matrícula','Nome','Função','Fábrica','Admissão','Situação','Ferramentas pendentes'],r.funcionarios.map(x=>cells([x.matricula,x.nome,x.funcao,x.local,x.admissao,x.desligado_em?'Desligado em '+x.desligado_em:'Ativo',Number(x.ferramentas_pendentes||0)])))+
 (perm('rh.funcionarios')&&active.length?form('rhMov','Transferir ou desligar',select('rhMovFunc','Funcionário',func)+select('rhMovEvento','Evento',opt('TRANSFERENCIA','Transferência')+opt('DESLIGAMENTO','Desligamento'))+label('rhMovData','Data','date','max="'+esc(today())+'"')+select('rhMovDestino','Destino',loc)+label('rhMovMotivo','Justificativa','text','minlength="5" maxlength="300"')+'<p id="rhMovPendencias" role="status"></p>','Registrar'):'')+
 (perm('rh.horas')?form('rhHoras','Apontamento de horas-homem',select('rhHoraLocal','Fábrica',loc)+label('rhHoraData','Dia','date','max="'+esc(today())+'"')+label('rhHoraQtd','Total de horas-homem','number','min="0" max="166666" step="0.01"')+label('rhHoraMotivo','Fonte / justificativa','text','minlength="5" maxlength="300"'),'Registrar horas'):'')+
 table(['Dia','Local','Horas-homem','Fonte','Situação','Ação'],r.horas.map(x=>'<tr>'+[x.data,x.local,(Number(x.minutos)/60).toFixed(2),x.motivo,x.estornado_em?'Estornado':'Ativo'].map(v=>'<td>'+esc(v)+'</td>').join('')+'<td>'+(!x.estornado_em&&perm('rh.estornar_horas')?'<button type="button" class="btn secondary" data-rh-hora="'+esc(x.id)+'">Estornar</button>':'')+'</td></tr>'))+
 (perm('rh.folha')?form('rhFolha','Folha gerencial mensal',select('rhFolhaLocal','Fábrica',loc)+label('rhFolhaMes','Competência','month','max="'+mes+'" value="'+mes+'"')+label('rhSal','Salários (R$)','number','min="0" step="0.01"')+label('rhEnc','Encargos (R$)','number','min="0" step="0.01"')+label('rhBen','Benefícios (R$)','number','min="0" step="0.01"')+label('rhRef','Referência','text','minlength="5" maxlength="300"'),'Registrar folha')+
 table(['Competência','Local','Salários','Encargos','Benefícios','Situação','Ação'],r.folhas.map(x=>'<tr>'+[x.competencia,x.local,brl(x.salarios),brl(x.encargos),brl(x.beneficios),x.estornado_em?'Estornada':'Ativa'].map(v=>'<td>'+esc(v)+'</td>').join('')+'<td>'+(!x.estornado_em&&perm('rh.estornar_folha')?'<button type="button" class="btn secondary" data-rh-folha="'+esc(x.id)+'">Estornar</button>':'')+'</td></tr>')):'');
 bind('rhFunc','ew_rh_funcionario_cadastrar',()=>({p_funcao_id:val('rhFuncao'),p_dados:{galpao_id:val('rhFuncLocal'),codigo:val('rhMat'),nome:val('rhNome'),data:val('rhAdmissao')}}));
 if(el('rhFuncaoAtalho'))el('rhFuncaoAtalho').onclick=()=>setView('rhFuncoesPage');
 if(el('rhMovEvento')){const atualizar=()=>{const desligar=val('rhMovEvento')==='DESLIGAMENTO',f=active.find(x=>x.id===val('rhMovFunc')),n=Number(f?.ferramentas_pendentes||0);el('rhMovDestino').disabled=desligar;el('rhMovPendencias').textContent=desligar&&n?'ATENÇÃO: '+n+' item(ns) pendente(s) com o funcionário. O desligamento não elimina a responsabilidade. Solicite conferência ao almoxarifado.':'';};el('rhMovEvento').onchange=atualizar;el('rhMovFunc').onchange=atualizar;atualizar();}
 bind('rhMov','ew_industrial_movimentar',()=>{const f=active.find(x=>x.id===val('rhMovFunc'));if(val('rhMovEvento')==='DESLIGAMENTO'&&Number(f?.ferramentas_pendentes||0)>0&&!confirm('Registrar desligamento mantendo as pendências de ferramentas em aberto?'))return null;return {p_tipo:'FUNCIONARIO',p_entidade_id:val('rhMovFunc'),p_evento:val('rhMovEvento'),p_data:val('rhMovData'),p_destino_id:val('rhMovEvento')==='DESLIGAMENTO'?null:val('rhMovDestino'),p_motivo:val('rhMovMotivo')};});
 bind('rhHoras','ew_industrial_registrar_horas',()=>({p_galpao_id:val('rhHoraLocal'),p_data:val('rhHoraData'),p_minutos:Math.round(Number(val('rhHoraQtd'))*60),p_motivo:val('rhHoraMotivo')}));
 bind('rhFolha','ew_industrial_cadastrar',()=>({p_tipo:'FOLHA',p_dados:{galpao_id:val('rhFolhaLocal'),data:val('rhFolhaMes')+'-01',salarios:money('rhSal'),encargos:money('rhEnc'),beneficios:money('rhBen'),referencia:val('rhRef')}}));
 for(const b of el('rhConteudo').querySelectorAll('[data-rh-hora],[data-rh-folha]'))b.onclick=()=>{const m=prompt('Justificativa do estorno:')?.trim();if(!m||m.length<5)return;void gravar(b.dataset.rhHora?'ew_industrial_estornar_horas':'ew_industrial_estornar_folha',b.dataset.rhHora?{p_registro_id:b.dataset.rhHora,p_motivo:m}:{p_folha_id:b.dataset.rhFolha,p_motivo:m},b);};
}
function checkList(items,attr){return items.map(x=>'<label style="display:flex;align-items:center;gap:8px"><input type="checkbox" style="width:18px;height:18px" '+attr+'="'+esc(x.id)+'">'+esc(x.codigo+' · '+x.nome+' · '+x.tipo)+'</label>').join('');}
function selected(root,attr){return [...el(root).querySelectorAll('['+attr+']:checked')].map(b=>b.getAttribute(attr));}
function pendenciasPorFuncionario(entregas){
 const grupos=new Map();
 for(const e of entregas){if(!e.pendentes.length)continue;const chave=e.matricula;let g=grupos.get(chave);if(!g){g={matricula:e.matricula,nome:e.funcionario_nome,romaneios:[],itens:[]};grupos.set(chave,g);}g.romaneios.push(e.numero);for(const i of e.itens)if(e.pendentes.includes(i.id))g.itens.push(i.codigo+' · '+i.nome);}
 return [...grupos.values()].sort((a,b)=>a.nome.localeCompare(b.nome,'pt-BR'));
}
const estadosTools={DISPONIVEL:'Disponível',AVARIA:'Avariada',MANUTENCAO_PREVENTIVA:'Manutenção preventiva',MANUTENCAO_CORRETIVA:'Manutenção corretiva',EXTRAVIO:'Extraviada'};
const estadoLabel=k=>estadosTools[k]||'Indisponível';
const estornoBtn=(tipo,x)=>!x.estorno_id&&perm('ferramentas.estornar')?'<button type="button" class="btn secondary" data-tool-estorno="'+tipo+'" data-romaneio="'+esc(x.id)+'">Estornar</button>':'';
/* QR de identificação individual EWGEST. QR Model 2, versão 3-L, byte mode, máscara 0. Sem serviço externo. */
function ferramentaQrMatrix(id){
 if(!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(id))throw Error('Identificador inválido.');
 const payload='EWGEST:'+id.toLowerCase(),bits=[];
 const append=(n,len)=>{for(let i=len-1;i>=0;i--)bits.push((n>>>i)&1);};
 append(4,4);append(payload.length,8);for(const c of payload)append(c.charCodeAt(0),8);
 append(0,Math.min(4,440-bits.length));while(bits.length%8)bits.push(0);
 const data=[];for(let i=0;i<bits.length;i+=8)data.push(bits.slice(i,i+8).reduce((a,b)=>(a<<1)|b,0));
 for(let p=0;data.length<55;p++)data.push(p%2?0x11:0xec);
 const mul=(a,b)=>{let z=0;while(b){if(b&1)z^=a;b>>>=1;a<<=1;if(a&0x100)a^=0x11d;}return z;};
 const div=Array(15).fill(0);div[14]=1;let root=1;
 for(let i=0;i<15;i++){for(let j=0;j<15;j++){div[j]=mul(div[j],root);if(j<14)div[j]^=div[j+1];}root=mul(root,2);}
 const ecc=Array(15).fill(0);for(const b of data){const factor=b^ecc.shift();ecc.push(0);for(let j=0;j<15;j++)ecc[j]^=mul(div[j],factor);}
 const stream=[...data,...ecc].flatMap(b=>Array.from({length:8},(_,i)=>(b>>>(7-i))&1));
 const n=29,m=Array.from({length:n},()=>Array(n).fill(null)),set=(x,y,v)=>{if(x>=0&&x<n&&y>=0&&y<n)m[y][x]=Boolean(v);};
 for(let i=0;i<n;i++){set(6,i,i%2===0);set(i,6,i%2===0);}
 for(const [cx,cy] of [[3,3],[25,3],[3,25]])for(let dy=-4;dy<=4;dy++)for(let dx=-4;dx<=4;dx++){const d=Math.max(Math.abs(dx),Math.abs(dy));set(cx+dx,cy+dy,d!==2&&d!==4);}
 for(let dy=-2;dy<=2;dy++)for(let dx=-2;dx<=2;dx++)set(22+dx,22+dy,Math.max(Math.abs(dx),Math.abs(dy))!==1);
 const format=0x77c4,bit=i=>(format>>>i)&1;
 for(let i=0;i<=5;i++)set(8,i,bit(i));set(8,7,bit(6));set(8,8,bit(7));set(7,8,bit(8));
 for(let i=9;i<15;i++)set(14-i,8,bit(i));for(let i=0;i<8;i++)set(n-1-i,8,bit(i));for(let i=8;i<15;i++)set(8,n-15+i,bit(i));set(8,n-8,true);
 let k=0;for(let right=n-1;right>=1;right-=2){if(right===6)right=5;const up=((right+1)&2)===0;for(let v=0;v<n;v++){const y=up?n-1-v:v;for(let j=0;j<2;j++){const x=right-j;if(m[y][x]===null)set(x,y,Boolean(stream[k++]||0)!==((x+y)%2===0));}}}
 return m;
}
function ferramentaQrSvg(id){
 const matrix=ferramentaQrMatrix(id),path=matrix.map((row,y)=>row.map((dark,x)=>dark?'M'+(x+4)+' '+(y+4)+'h1v1h-1z':'').join('')).join('');
 return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 37 37" role="img" aria-label="QR de identificação da ferramenta" shape-rendering="crispEdges"><rect width="37" height="37" fill="#fff"/><path fill="#000" d="'+path+'"/></svg>';
}
function cameraControls(prefix){return '<button type="button" id="'+prefix+'CameraStart" class="btn secondary">Ler QR pela câmera</button> <button type="button" id="'+prefix+'CameraStop" class="btn secondary" hidden>Fechar câmera</button><video id="'+prefix+'CameraVideo" playsinline muted hidden style="max-width:100%;width:320px"></video><p id="'+prefix+'CameraStatus" role="status"></p>';}
function bindCamera(prefix,onCode){
 el(prefix+'CameraStop').onclick=()=>{fecharCamera();el(prefix+'CameraStatus').textContent='Câmera fechada.';};
 el(prefix+'CameraStart').onclick=async()=>{fecharCamera();cameraPrefix=prefix;const c=scope,token=cameraToken,v=el(prefix+'CameraVideo'),msg=el('toolCameraStatus'),alive=()=>token===cameraToken&&valid(c)&&v.isConnected&&!document.hidden;
 try{if(!globalThis.BarcodeDetector||!navigator.mediaDevices?.getUserMedia)throw Error('Leitura pela câmera não disponível neste navegador. Use a câmera nativa ou leitor externo e digite/cole o código.');
 const formats=await BarcodeDetector.getSupportedFormats();if(!formats.includes('qr_code'))throw Error('Este navegador não oferece leitura de QR Code.');
 if(!alive())return;const detector=new BarcodeDetector({formats:['qr_code']});const stream=await navigator.mediaDevices.getUserMedia({video:{facingMode:{ideal:'environment'}},audio:false});
 if(!alive()){for(const t of stream.getTracks())t.stop();return;}cameraStream=stream;v.srcObject=stream;v.hidden=false;el(prefix+'CameraStop').hidden=false;await v.play();if(!alive()){if(token===cameraToken)fecharCamera();return;}msg.textContent='Aponte para a etiqueta EWGEST.';
 let last=0;const scan=async time=>{if(!alive()){if(token===cameraToken)fecharCamera();return;}try{if(time-last>160&&v.readyState>=2){last=time;const found=await detector.detect(v);if(!alive()){if(token===cameraToken)fecharCamera();return;}const code=found.map(x=>x.rawValue).find(x=>/^EWGEST:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(x));if(code){const feedback=onCode(code);fecharCamera();msg.textContent=feedback;return;}}cameraFrame=requestAnimationFrame(scan);}catch(err){if(token===cameraToken){fecharCamera();msg.textContent=err.message;}}};cameraFrame=requestAnimationFrame(scan);
 }catch(err){if(token===cameraToken){fecharCamera();msg.textContent=err.message||'Não foi possível abrir a câmera.';}}};

}
function localizarCodigo(itens,raw){
 const q=String(raw??'').trim(),qr=/^EWGEST:([0-9a-f-]{36})$/i.exec(q);
 if(!q)return null;
 const hits=itens.filter(x=>qr?String(x.id).toLowerCase()===qr[1].toLowerCase():String(x.codigo).toUpperCase()===q.toUpperCase());
 return hits.length===1?hits[0]:null;
}
function selecionarPorCodigo(itens,root,attr,raw){
 const item=localizarCodigo(itens,raw);if(!item)return 'Código não disponível nesta operação.';
 const box=[...el(root).querySelectorAll('['+attr+']')].find(x=>x.getAttribute(attr)===item.id);
 if(!box)return 'Item não disponível nesta operação.';
 if(box.checked)return item.codigo+' já selecionado.';
 box.checked=true;box.dispatchEvent(new Event('change',{bubbles:true}));return item.codigo+' selecionado. Confira antes de confirmar.';
}
function bindLeituraOperacao(prefix,itens,root,attr){
 const add=code=>selecionarPorCodigo(itens,root,attr,code);
 bindCamera(prefix,add);
 const input=el(prefix+'Codigo'),msg=el(prefix+'CameraStatus');
 const submit=()=>{msg.textContent=add(input.value);input.value='';input.focus();};
 el(prefix+'Adicionar').onclick=submit;input.onkeydown=e=>{if(e.key==='Enter'){e.preventDefault();submit();}};
}
function leituraOperacao(prefix){return '<div class="section"><label>Código individual ou QR<input id="'+prefix+'Codigo" autocomplete="off"></label><button type="button" class="btn secondary" id="'+prefix+'Adicionar">Selecionar item</button> '+cameraControls(prefix)+'</div>';}
function indicadoresManutencao(itens,estados,ocorrencias,inicio,fim){
 const porItem=new Map(),porLocal=new Map(),criar=()=>({total:0,disponiveis:0,custodia:0,avariadas:0,manutencao:0,extraviadas:0,preventivas:0,corretivas:0,avarias:0,extravios:0,encerramentos:0,custo:0,custoVisivel:true});
 const local=k=>{const n=k||'A atribuir';if(!porLocal.has(n))porLocal.set(n,criar());return porLocal.get(n);};
 for(const x of itens){const row={id:x.id,codigo:x.codigo,nome:x.nome,local:x.local,...criar()};porItem.set(x.id,row);const l=local(x.local);for(const a of [row,l]){a.total++;const e=estados[x.id];if(x.entrega_id)a.custodia++;if(e==='DISPONIVEL'&&!x.entrega_id)a.disponiveis++;if(e==='AVARIA')a.avariadas++;if(e==='MANUTENCAO_PREVENTIVA'||e==='MANUTENCAO_CORRETIVA')a.manutencao++;if(e==='EXTRAVIO')a.extraviadas++;}}
 const dia=x=>{const d=new Date(x);return Number.isNaN(d.getTime())?'':d.toLocaleDateString('sv-SE',{timeZone:'America/Recife'});};
 for(const o of ocorrencias){const d=dia(o.criado_em);if(o.estornado||!d||d<inicio||d>fim)continue;const i=porItem.get(o.item_id);if(!i)continue;const l=local(o.local||'A atribuir');for(const a of [i,l]){if(o.estado==='MANUTENCAO_PREVENTIVA')a.preventivas++;if(o.estado==='MANUTENCAO_CORRETIVA')a.corretivas++;if(o.estado==='AVARIA')a.avarias++;if(o.estado==='EXTRAVIO')a.extravios++;if(o.estado==='DISPONIVEL')a.encerramentos++;if(o.custo_centavos==null)a.custoVisivel=false;else{const v=Number(o.custo_centavos);if(!Number.isSafeInteger(v)||v<0)throw Error('Custo de manutenção inválido.');a.custo+=v;}}}
 return {itens:[...porItem.values()].sort((a,b)=>a.codigo.localeCompare(b.codigo,'pt-BR')),locais:[...porLocal.entries()].sort((a,b)=>a[0].localeCompare(b[0],'pt-BR')).map(([nome,v])=>({nome,...v}))};
}
function renderManutencaoIndicadores(r){
 const fim=today(),inicio=fim.slice(0,8)+'01';
 return '<details class="section panel industrialExpandable"><summary>Indicadores de manutenção e disponibilidade</summary><p class="hint">Disponibilidade e custódia são a posição atual. Ocorrências e custos são do período escolhido, por local registrado no evento. Custódia pode coexistir com avaria ou extravio. Custo informado não é uma nova despesa da DRE.</p><form id="toolIndForm"><div class="finFormRows">'+label('toolIndInicio','De','date','value="'+inicio+'" max="'+fim+'"')+label('toolIndFim','Até','date','value="'+fim+'" max="'+fim+'"')+'</div><button type="submit" class="btn secondary">Atualizar indicadores</button></form><div id="toolIndResult" role="status"></div></details>';
}
function bindManutencaoIndicadores(r){
 const form=el('toolIndForm'),out=el('toolIndResult');if(!form)return;
 const render=()=>{try{const a=val('toolIndInicio'),b=val('toolIndFim');if(!a||!b||a>b||b>today())throw Error('Período inválido.');const d=indicadoresManutencao(r.itens,r.estados,r.ocorrencias,a,b);const custo=x=>perm('ferramentas.ocorrencias')&&x.custoVisivel?brl(x.custo):'—';const vals=x=>[x.total,x.disponiveis,x.custodia,x.avariadas,x.manutencao,x.extraviadas,x.preventivas,x.corretivas,x.avarias,x.extravios,x.encerramentos,custo(x)];const headers=['Total cadastrado','Disponíveis','Em custódia','Avariadas','Em manutenção','Extraviadas','Preventivas no período','Corretivas no período','Avarias no período','Extravios no período','Retornos à disponibilidade','Custo informado'];out.innerHTML='<h3>Por local</h3>'+table(['Local',...headers],d.locais.map(x=>cells([x.nome,...vals(x)])))+'<h3>Por ferramenta</h3>'+table(['Código','Item','Local atual',...headers],d.itens.map(x=>cells([x.codigo,x.nome,x.local,...vals(x)])));}catch(e){out.textContent=e.message;}};
 form.onsubmit=e=>{e.preventDefault();render();};render();
}
const patrimonioPermitido=()=>['financeiro.consultar','relatorios.financeiros','estoque.consultar','compras.consultar_valores'].every(perm);
const patrimonioEditar=()=>patrimonioPermitido()&&['ferramentas.cadastrar','financeiro.despesas','financeiro.faturar'].every(perm);
function ajustarModoFerramentas(){
 const root=el('toolConteudo'),ident=el('toolIdentificar')?.closest('.section.panel');
 const cadastro=[el('toolCad')?.closest('details'),el('toolMal')?.closest('details'),el('toolPatrimonio')].filter(Boolean);
 const compartilhados=[root.firstElementChild,ident,el('toolCadastroLista')].filter(Boolean);
 for(const child of root.children)child.classList.toggle('hidden',!compartilhados.includes(child)&&(modoCadastro?!cadastro.includes(child):cadastro.includes(child)));
 if(el('toolTitulo'))el('toolTitulo').textContent=modoCadastro?'Cadastro de máquinas e ferramentas':'Ferramentas e máquinas';
 if(el('toolSubtitulo'))el('toolSubtitulo').textContent=modoCadastro?'Identificação individual, composição de maletas e patrimônio.':'Custódia, manutenção e romaneios de entrega e devolução.';
 if(el('toolModo'))el('toolModo').textContent=modoCadastro?'Voltar às entregas e devoluções':'Abrir cadastro de máquinas e ferramentas';
}
function renderPatrimonio(r){
 const root=el('toolPatrimonio');if(!root||!modoCadastro||!patrimonioPermitido())return;
 if(r.patrimonio?.versao!==1||!Array.isArray(r.patrimonio.ativos)){root.textContent='Patrimônio ainda indisponível neste ambiente.';return;}
 const ativos=r.patrimonio.ativos,livres=r.itens.filter(x=>!ativos.some(a=>a.item_id===x.id));
 root.innerHTML='<h2>Patrimônio e aquisição</h2><p class="hint">Vincule o item ao patrimônio existente ou cadastre um único ativo. A depreciação continua no financeiro, sem criar nova despesa pela entrega da ferramenta.</p>'+
 table(['Item','Aquisição','Valor','Vida útil (meses)','Depreciado'],ativos.filter(x=>x.item_id).map(x=>cells([r.itens.find(i=>i.id===x.item_id)?.codigo||x.codigo,x.aquisicao,brl(x.valor_centavos),x.vida_meses,brl(x.depreciado_centavos)])))+
 (patrimonioEditar()&&livres.length?form('toolPatrimonioForm','Vincular patrimônio',select('toolPatItem','Item',livres.map(x=>opt(x.id,x.codigo+' · '+x.nome)).join(''))+'<label>Ativo existente ou novo<select id="toolPatAtivo">'+opt('','Cadastrar ativo novo')+ativos.filter(x=>!x.item_id).map(x=>opt(x.id,x.codigo+' · '+x.descricao)).join('')+'</select></label>'+label('toolPatAquisicao','Data de aquisição','date','max="'+esc(today())+'"')+'<div id="toolPatNovo" class="finFormRows">'+label('toolPatInicio','Início da depreciação','month','max="'+today().slice(0,7)+'"')+label('toolPatValor','Valor (R$)','number','min="0.01" step="0.01"')+label('toolPatResidual','Residual (R$)','number','min="0" step="0.01" value="0"')+label('toolPatVida','Vida útil (meses)','number','min="1" max="1200" step="1"')+'</div>','Vincular ativo'):'');
 if(el('toolPatAtivo')){const update=()=>{const novo=!val('toolPatAtivo');el('toolPatNovo').hidden=!novo;for(const i of el('toolPatNovo').querySelectorAll('input'))i.disabled=!novo;};el('toolPatAtivo').onchange=update;update();}
 bind('toolPatrimonioForm','ew_ferramenta_patrimonio_vincular',()=>{const ativo=val('toolPatAtivo')||null;return {p_item_id:val('toolPatItem'),p_ativo_id:ativo,p_aquisicao:val('toolPatAquisicao'),p_inicio:ativo?null:val('toolPatInicio')+'-01',p_valor_centavos:ativo?null:money('toolPatValor'),p_residual_centavos:ativo?null:money('toolPatResidual'),p_vida_meses:ativo?null:Number(val('toolPatVida'))};});
}
function renderTools(r){
 if(!r||!['locais','funcionarios','itens','maletas','entregas','devolucoes'].every(k=>Array.isArray(r[k])))throw Error('Consulta de ferramentas incompleta.');
 const loc=r.locais.map(x=>opt(x.id,x.nome)).join(''),func=r.funcionarios.map(x=>opt(x.id,x.matricula+' · '+x.nome)).join(''),mal=r.itens.filter(x=>x.tipo==='MALETA'),livres=r.itens.filter(x=>!x.entrega_id&&r.estados[x.id]==='DISPONIVEL'),mopts=mal.map(x=>opt(x.id,x.codigo+' · '+x.nome)).join('');
 el('toolConteudo').innerHTML='<p class="hint">Cada componente possui código individual. A maleta não implica saída automática de seu conteúdo; selecione exatamente o que está entregando.</p>'+
 (perm('ferramentas.cadastrar')?form('toolCad','Cadastrar máquina, ferramenta ou componente',select('toolLocal','Local de guarda',loc)+label('toolCodigo','Código individual','text','maxlength="50"')+label('toolNome','Descrição','text','maxlength="150"')+select('toolTipo','Tipo',['MAQUINA','FERRAMENTA','BATERIA','CARREGADOR','MALETA','ACESSORIO'].map(x=>opt(x,x)).join('')),'Cadastrar')+
 (mal.length?form('toolMal','Composição padrão da maleta',select('toolMalId','Maleta',mopts)+'<div id="toolMalItens"></div>','Salvar composição'):''):'')+
 '<div class="section panel"><label>Identificar ferramenta por código ou QR<input id="toolIdentificar" placeholder="Código individual ou EWGEST:identificador"></label><button type="button" id="toolCameraStart" class="btn secondary">Ler QR pela câmera</button> <button type="button" id="toolCameraStop" class="btn secondary" hidden>Fechar câmera</button><video id="toolCameraVideo" playsinline muted hidden style="max-width:100%;width:320px"></video><p id="toolCameraStatus" role="status"></p><p id="toolIdentStatus" role="status"></p></div><div id="toolCadastroLista">'+table(['Código','Descrição','Tipo','Local de guarda','Responsável','Estado operacional','Etiqueta'],r.itens.map(x=>'<tr data-tool-item="'+esc(x.id)+'">'+[x.codigo,x.nome,x.tipo,x.local,x.responsavel||'Almoxarifado',estadoLabel(r.estados[x.id])].map(v=>'<td>'+esc(v)+'</td>').join('')+'<td><button type="button" class="btn secondary" data-tool-qr="'+esc(x.id)+'">QR Code</button></td></tr>'))+'</div>'+
 '<div id="toolPatrimonio"></div>'+(perm('ferramentas.ocorrencias')?form('toolOcorr','Registrar avaria, manutenção ou extravio',select('toolOcItem','Item',r.itens.map(x=>opt(x.id,x.codigo+' · '+x.nome+' · '+estadoLabel(r.estados[x.id]))).join(''))+select('toolOcEstado','Novo estado',Object.entries(estadosTools).map(([k,v])=>opt(k,v)).join(''))+label('toolOcMotivo','Justificativa','text','minlength="5" maxlength="300"')+label('toolOcCusto','Custo efetivo da manutenção (R$)','number','min="0" max="1000000000" step="0.01" value="0"')+'<p class="hint">Custo apenas ao encerrar manutenção; registro informativo, não gera contas a pagar nem altera a DRE.</p>','Registrar ocorrência'):'')+
 renderManutencaoIndicadores(r)+ '<h2>Histórico de ocorrências</h2>'+table(['Código','Item','Estado','Justificativa','Data','Custo registrado'],r.ocorrencias.map(x=>cells([x.codigo,x.nome,estadoLabel(x.estado)+(x.estornado?' (estornada)':''),x.motivo,x.criado_em,x.custo_centavos==null?'—':brl(x.custo_centavos)])))+
 (perm('ferramentas.entregar')?form('toolEntrega','Entrega de ferramentas e máquinas',select('toolFunc','Funcionário',func)+label('toolMotivo','Destino / finalidade','text','minlength="5" maxlength="300"')+'<label>Filtrar kit<select id="toolKit">'+opt('','Todos os itens disponíveis')+mopts+'</select></label>'+leituraOperacao('toolEntrega')+'<p class="hint">Itens já marcados permanecem visíveis ao trocar o filtro.</p><p id="toolSelecionados" role="status" aria-live="polite"></p><div id="toolEntregaItens">'+checkList(livres,'data-tool-entrega')+'</div>','Registrar entrega'):'')+
 '<h2>Pendências por funcionário</h2>'+table(['Matrícula','Funcionário','Romaneios','Quantidade','Itens sob responsabilidade'],pendenciasPorFuncionario(r.entregas).map(g=>cells([g.matricula,g.nome,g.romaneios.join(', '),g.itens.length,g.itens.join(' | ')])))+
 '<h2>Romaneios de entrega</h2>'+table(['Número','Funcionário','Data','Itens pendentes','Situação','Ações'],r.entregas.map(x=>'<tr>'+[x.numero,x.funcionario_nome,x.criado_em,x.pendentes.length+' de '+x.itens.length,x.estorno_id?'Estornado':'Ativo'].map(v=>'<td>'+esc(v)+'</td>').join('')+'<td><button class="btn secondary" type="button" data-tool-print="'+esc(x.id)+'">Imprimir entrega</button> '+(!x.estorno_id&&x.pendentes.length&&perm('ferramentas.devolver')?'<button type="button" class="btn secondary" data-tool-return="'+esc(x.id)+'">Devolver itens</button>':'')+' '+estornoBtn('ENTREGA',x)+'</td></tr>'))+'<div id="toolReturnPane"></div><h2>Romaneios de devolução</h2>'+table(['Número','Entrega original','Data','Itens','Situação','Ação'],r.devolucoes.map(x=>'<tr>'+[x.numero,r.entregas.find(e=>e.id===x.entrega_id)?.numero,x.criado_em,x.itens.length,x.estorno_id?'Estornado':'Ativo'].map(v=>'<td>'+esc(v)+'</td>').join('')+'<td><button type="button" class="btn secondary" data-tool-returnprint="'+esc(x.id)+'">Imprimir devolução</button> '+estornoBtn('DEVOLUCAO',x)+'</td></tr>'))+'<h2>Histórico de estornos</h2>'+table(['Tipo','Romaneio','Justificativa','Data'],(r.estornos||[]).map(x=>cells([x.tipo,(x.tipo==='ENTREGA'?r.entregas:r.devolucoes).find(t=>t.id===x.romaneio_id)?.numero,x.motivo,x.criado_em])));
 renderPatrimonio(r);
 bindManutencaoIndicadores(r);
 const filtrarIdentificacao=()=>{const raw=val('toolIdentificar'),query=raw.toUpperCase(),id=raw.replace(/^EWGEST:/i,'').toLowerCase();let n=0;for(const row of el('toolCadastroLista').querySelectorAll('[data-tool-item]')){const item=r.itens.find(x=>x.id===row.dataset.toolItem);const ok=!query||item.codigo.toUpperCase().includes(query)||item.id===id;row.hidden=!ok;if(ok)n++;}el('toolIdentStatus').textContent=n+' ferramenta(s) encontrada(s).';};
 el('toolIdentificar').oninput=filtrarIdentificacao;el('toolIdentificar').onkeydown=e=>{if(e.key==='Enter'){e.preventDefault();filtrarIdentificacao();}};
 bindCamera('tool',code=>{el('toolIdentificar').value=code;filtrarIdentificacao();return 'QR identificado. Confira o cadastro antes de movimentar.';});
 for(const b of el('toolCadastroLista').querySelectorAll('[data-tool-qr]'))b.onclick=()=>{const item=r.itens.find(x=>x.id===b.dataset.toolQr);if(!valid(scope)||!item)return;const w=window.open('','_blank');if(!w){status(scope,'Autorize a abertura de janelas para imprimir.');return;}w.opener=null;w.document.write('<!doctype html><html lang="pt-BR"><head><meta charset="utf-8"><title>Etiqueta de ferramenta</title><style>body{font:12px Arial}.etiqueta{width:52mm;min-height:38mm;text-align:center;border:1px solid #555;padding:2mm;box-sizing:border-box;overflow-wrap:anywhere}.etiqueta svg{width:30mm;height:30mm}button{margin:10px}@media print{button{display:none}}</style></head><body><div class="etiqueta"><strong>'+esc(item.codigo)+'</strong><div>'+ferramentaQrSvg(item.id)+'</div><div>'+esc(item.nome)+'</div></div><button id="print" type="button">Imprimir etiqueta</button></body></html>');w.document.close();w.document.getElementById('print').onclick=()=>w.print();};
 if(el('toolOcEstado')){
 const atualizaCusto=()=>{const pode=val('toolOcEstado')==='DISPONIVEL'&&['MANUTENCAO_PREVENTIVA','MANUTENCAO_CORRETIVA'].includes(r.estados[val('toolOcItem')]);el('toolOcCusto').disabled=!pode;if(!pode)el('toolOcCusto').value='0';};
 el('toolOcEstado').onchange=atualizaCusto;el('toolOcItem').onchange=atualizaCusto;atualizaCusto();
 }
 bind('toolOcorr','ew_ferramenta_ocorrencia',()=>({p_item_id:val('toolOcItem'),p_estado:val('toolOcEstado'),p_motivo:val('toolOcMotivo'),p_custo_centavos:money('toolOcCusto')}));
 bind('toolCad','ew_ferramenta_cadastrar',()=>({p_codigo:val('toolCodigo'),p_nome:val('toolNome'),p_tipo:val('toolTipo'),p_local_id:val('toolLocal')}));
 if(el('toolMalId'))el('toolMalId').onchange=()=>{const id=val('toolMalId');el('toolMalItens').innerHTML=checkList(r.itens.filter(x=>x.tipo!=='MALETA'&&(!r.maletas.some(m=>m.item_id===x.id&&m.maleta_id!==id))),'data-tool-mal');for(const b of el('toolMalItens').querySelectorAll('[data-tool-mal]'))b.checked=r.maletas.some(m=>m.maleta_id===id&&m.item_id===b.dataset.toolMal);};
 bind('toolMal','ew_ferramenta_compor_maleta',()=>{if(!confirm('Salvar a composição padrão da maleta?'))return null;return {p_maleta_id:val('toolMalId'),p_itens:selected('toolMalItens','data-tool-mal')};},false);
 if(el('toolKit')){
  const atualizarSelecao=()=>{const id=val('toolKit');for(const b of el('toolEntregaItens').querySelectorAll('[data-tool-entrega]')){const pertence=!id||b.dataset.toolEntrega===id||r.maletas.some(m=>m.maleta_id===id&&m.item_id===b.dataset.toolEntrega);b.closest('label').style.display=b.checked||pertence?'flex':'none';}el('toolSelecionados').textContent=selected('toolEntregaItens','data-tool-entrega').length+' item(ns) selecionado(s) para entrega.';};
  el('toolKit').onchange=atualizarSelecao;el('toolEntregaItens').onchange=atualizarSelecao;atualizarSelecao();bindLeituraOperacao('toolEntrega',livres,'toolEntregaItens','data-tool-entrega');
 }
 bind('toolEntrega','ew_ferramenta_entregar',()=>{const ids=selected('toolEntregaItens','data-tool-entrega');if(!ids.length)throw Error('Selecione os itens reais.');if(!confirm('Entregar '+ids.length+' itens selecionados?'))return null;return {p_funcionario_id:val('toolFunc'),p_itens:ids,p_motivo:val('toolMotivo')};});
 for(const b of el('toolConteudo').querySelectorAll('[data-tool-estorno]'))b.onclick=()=>{const m=prompt('Justificativa do estorno:')?.trim();if(!m||m.length<5)return;if(!confirm('Estornar este romaneio? O histórico será preservado.'))return;void gravar('ew_ferramenta_estornar',{p_tipo:b.dataset.toolEstorno,p_romaneio_id:b.dataset.romaneio,p_motivo:m},b);};
 for(const b of el('toolConteudo').querySelectorAll('[data-tool-print]'))b.onclick=()=>printDoc(r.entregas.find(x=>x.id===b.dataset.toolPrint),null);
 for(const b of el('toolConteudo').querySelectorAll('[data-tool-returnprint]'))b.onclick=()=>{const d=r.devolucoes.find(x=>x.id===b.dataset.toolReturnprint);printDoc(r.entregas.find(x=>x.id===d.entrega_id),d);};
 for(const b of el('toolConteudo').querySelectorAll('[data-tool-return]'))b.onclick=()=>{const x=r.entregas.find(x=>x.id===b.dataset.toolReturn),p=el('toolReturnPane');fecharCamera();p.innerHTML='<h3>Devolução da entrega #'+esc(x.numero)+'</h3><form id="toolReturnForm">'+leituraOperacao('toolReturn')+x.itens.filter(i=>x.pendentes.includes(i.id)).map(i=>'<div><label><input type="checkbox" style="width:18px" data-return-id="'+esc(i.id)+'"> '+esc(i.codigo+' · '+i.nome)+'</label><label>Condição física<select data-return-state="'+esc(i.id)+'"><option value="">Selecione</option><option value="BOM">Bom estado</option><option value="AVARIA">Avariado</option></select></label><input type="text" maxlength="300" data-condition="'+esc(i.id)+'" placeholder="Observação / descrição da avaria"></div>').join('')+'<button class="btn primary" type="submit">Registrar devolução selecionada</button></form>';bind('toolReturnForm','ew_ferramenta_devolver',()=>{const ids=selected('toolReturnForm','data-return-id'),conds=new Map([...p.querySelectorAll('[data-condition]')].map(i=>[i.dataset.condition,i.value.trim()]));const states=new Map([...p.querySelectorAll('[data-return-state]')].map(i=>[i.dataset.returnState,i.value]));if(!ids.length||ids.some(i=>(conds.get(i)||'').length<2||!['BOM','AVARIA'].includes(states.get(i))))throw Error('Selecione, classifique e descreva a condição de cada item.');return {p_entrega_id:x.id,p_itens:ids.map(id=>({id,condicao:conds.get(id),estado_retorno:states.get(id)}))};});bindLeituraOperacao('toolReturn',x.itens.filter(i=>x.pendentes.includes(i.id)),'toolReturnForm','data-return-id');p.scrollIntoView({block:'nearest'});};
}
function printDoc(e,d){
 if(!valid(scope)||!e)return;
 const w=window.open('','_blank');if(!w){status(scope,'Autorize a abertura de janelas para imprimir.');return;}w.opener=null;
 const items=d?d.itens.map(i=>({...e.itens.find(x=>x.id===i.id),condicao:(i.estado_retorno==='AVARIA'?'AVARIADO — ':i.estado_retorno==='BOM'?'BOM ESTADO — ':'')+i.condicao})):e.itens;
 const title=((d||e).estorno_id?'ESTORNADO — ':'')+(d?'ROMANEIO DE DEVOLUÇÃO Nº '+d.numero:'ROMANEIO DE ENTREGA Nº '+e.numero);
 w.document.write('<!doctype html><html lang="pt-BR"><head><meta charset="utf-8"><title>'+esc(title)+'</title><style>body{font:14px Arial;margin:25mm 15mm}h1{font-size:20px}table{border-collapse:collapse;width:100%}th,td{border:1px solid #333;padding:8px;text-align:left}.sig{margin-top:65px;text-align:center}button{margin:12px}@media print{button{display:none}body{margin:8mm}}</style></head><body><h1>'+esc(title)+'</h1><p>'+esc(currentCompany?.nome||'EWGEST')+' · Entrega original #'+esc(e.numero)+'</p><p>Funcionário: '+esc(e.funcionario_nome)+' · Matrícula: '+esc(e.matricula)+'</p><p>Data de registro: '+esc(d?.criado_em||e.criado_em)+' · Finalidade: '+esc(e.motivo)+'</p>'+table(d?['Código','Descrição','Tipo','Condição']:['Código','Descrição','Tipo'],items.map(i=>cells(d?[i.codigo,i.nome,i.tipo,i.condicao]:[i.codigo,i.nome,i.tipo])))+'<p>'+esc(d?'Declaro ter recebido os itens listados acima nas condições registradas.':'Declaro ter recebido os itens listados acima, ficando responsável por sua guarda e devolução.')+'</p><div class="sig">________________________________________<br>'+esc(d?'Assinatura do almoxarife — recebimento da devolução':'Assinatura do funcionário — recebimento')+'</div><div class="sig">________________________________________<br>'+esc(d?'Assinatura do funcionário — devolução':'Assinatura do almoxarife — entrega')+'</div><button id="print" type="button">Imprimir</button></body></html>');w.document.close();w.document.getElementById('print').onclick=()=>w.print();
}
if(el('rhFuncoesBack'))el('rhFuncoesBack').onclick=()=>setView('rhPage');
el('rhRefresh').onclick=()=>abrir('rhPage');el('toolRefresh').onclick=()=>abrir('toolsPage');el('rhInicio').value=today().slice(0,7)+'-01';el('rhFim').value=today();
document.addEventListener('visibilitychange',()=>{if(document.hidden)fecharCamera();});window.addEventListener('pagehide',fecharCamera);
function abrirCadastroFerramentas(){if(!currentCompany||!perm('cadastros.consultar')||!perm('ferramentas.consultar'))return;modoCadastro=true;focusCadastro=true;setView('toolsPage');}
function abrirOperacaoFerramentas(){if(!currentCompany||!perm('ferramentas.consultar'))return;modoCadastro=false;setView('toolsPage');}
if(el('toolModo'))el('toolModo').onclick=()=>{if(!perm('ferramentas.consultar'))return;modoCadastro=!modoCadastro;focusCadastro=modoCadastro;void abrir('toolsPage');};
window.ewSetoresIndustriais={abrir,limpar,abrirCadastroFerramentas,abrirOperacaoFerramentas};
})();
