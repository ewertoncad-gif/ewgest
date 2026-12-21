// PROTÓTIPO OFFLINE, não importar na Edge Function nem implantar.
// autorizado e eventos de confirmação devem vir de adaptador confiável, nunca do cliente.
// O chamador deve persistir com compare-and-swap e evidências antes de qualquer efeito.
function avancar(s, evento, autorizado) {
  if (autorizado !== true) throw Error("AUTORIZACAO_PENDENTE");
  if (!s || !evento || evento.operacao !== s.operacao || evento.empresa !== s.empresa || evento.usuario !== s.usuario) throw Error("ESCOPO_DIVERGENTE");
  if (evento.revisao !== s.revisao) throw Error("REVISAO_DIVERGENTE");
  const bloquear = s.acao === "desativar" || s.acao === "excluir";
  if (!bloquear && s.acao !== "reativar" && s.acao !== "criar") throw Error("ACAO_INVALIDA");
  let proximo;
  if (s.estado === "CONCLUIDO") throw Error("OPERACAO_CONCLUIDA");
  if (s.estado === "RESERVADO" && evento.tipo === "INICIAR") proximo = bloquear ? "BANCO_PENDENTE" : "AUTH_PENDENTE";
  else if (s.estado === "BANCO_PENDENTE" && evento.tipo === "BANCO_CONFIRMADO") proximo = bloquear ? "AUTH_PENDENTE" : "CONCLUIDO";
  else if (s.estado === "AUTH_PENDENTE" && evento.tipo === "AUTH_INICIADO") proximo = "AUTH_INCERTO";
  else if (s.estado === "AUTH_INCERTO" && evento.tipo === "AUTH_CONFIRMADO") proximo = bloquear ? "CONCLUIDO" : "BANCO_PENDENTE";
  else if (s.estado === "AUTH_INCERTO" && evento.tipo === "REVISAR") proximo = "RECONCILIACAO_MANUAL";
  else if (s.estado === "RECONCILIACAO_MANUAL" && evento.tipo === "AUTH_CONFIRMADO") proximo = bloquear ? "CONCLUIDO" : "BANCO_PENDENTE";
  else throw Error("TRANSICAO_INVALIDA");
  return {...s, estado:proximo, revisao:s.revisao+1};
}

function acaoRecuperacao(s) {
  if (s.estado==="RESERVADO") return "REVALIDAR_AUTORIZACAO";
  if (s.estado==="BANCO_PENDENTE") return "CONFERIR_EFEITO_LOCAL_POR_OPERACAO";
  if (s.estado==="AUTH_PENDENTE") return "REGISTRAR_INICIO_ANTES_DA_CHAMADA";
  if (s.estado==="AUTH_INCERTO"||s.estado==="RECONCILIACAO_MANUAL") return "CONFERIR_EVIDENCIA_SEM_REPETIR_CHAMADA";
  if (s.estado==="CONCLUIDO") return "RETORNAR_RESULTADO_HISTORICO";
  throw Error("ESTADO_INVALIDO");
}

function podeIniciar(operacoes, nova) {
  if (operacoes.some(s=>s.empresa===nova.empresa&&s.operacao===nova.operacao)) return false;
  return !operacoes.some(s=>s.usuario===nova.usuario&&s.estado!=="CONCLUIDO");
}

function testes() {
  let n=0;
  const ok=(x,m)=>{if(!x)throw Error(m);n++};
  const negar=(fn,msg)=>{let e;try{fn()}catch(err){e=err}ok(e?.message===msg,msg)};
  const base=acao=>({operacao:"op1",empresa:"empresa1",usuario:"u1",acao,estado:"RESERVADO",revisao:0});
  const ev=(s,t)=>({operacao:s.operacao,empresa:s.empresa,usuario:s.usuario,revisao:s.revisao,tipo:t});
  const step=(s,t)=>avancar(s,ev(s,t),true);
  for(const acao of ["desativar","excluir","criar","reativar"]){
    const b=acao==="desativar"||acao==="excluir";
    let s=base(acao);
    ok(acaoRecuperacao(s)==="REVALIDAR_AUTORIZACAO","reserva");
    negar(()=>avancar(s,ev(s,"INICIAR"),false),"AUTORIZACAO_PENDENTE");
    s=step(s,"INICIAR");
    ok(s.estado===(b?"BANCO_PENDENTE":"AUTH_PENDENTE"),"ordem");
    if(b){negar(()=>step(s,"AUTH_INICIADO"),"TRANSICAO_INVALIDA");s=step(s,"BANCO_CONFIRMADO")}
    else negar(()=>step(s,"BANCO_CONFIRMADO"),"TRANSICAO_INVALIDA");
    ok(acaoRecuperacao(s)==="REGISTRAR_INICIO_ANTES_DA_CHAMADA","registro prévio");
    const antigo=ev(s,"AUTH_INICIADO");
    s=step(s,"AUTH_INICIADO");
    ok(acaoRecuperacao(s)==="CONFERIR_EVIDENCIA_SEM_REPETIR_CHAMADA","incerteza");
    negar(()=>avancar(s,antigo,true),"REVISAO_DIVERGENTE");
    negar(()=>step(s,"AUTH_INICIADO"),"TRANSICAO_INVALIDA");
    negar(()=>avancar(s,{...ev(s,"AUTH_CONFIRMADO"),empresa:"outra"},true),"ESCOPO_DIVERGENTE");
    negar(()=>avancar(s,ev(s,"AUTH_CONFIRMADO"),false),"AUTORIZACAO_PENDENTE");
    ok(!podeIniciar([s],{...base(acao),operacao:"op2"}),"conflito pendente");
    s=step(s,"REVISAR");
    ok(acaoRecuperacao(s)==="CONFERIR_EVIDENCIA_SEM_REPETIR_CHAMADA","revisao manual");
    s=step(s,"AUTH_CONFIRMADO");
    if(!b){ok(s.estado==="BANCO_PENDENTE","reativar só depois do Auth");s=step(s,"BANCO_CONFIRMADO")}
    ok(s.estado==="CONCLUIDO","fim");
    ok(acaoRecuperacao(s)==="RETORNAR_RESULTADO_HISTORICO","repeticao");
    negar(()=>step(s,"INICIAR"),"OPERACAO_CONCLUIDA");
    ok(!podeIniciar([s],base(acao)),"mesmo id");
    ok(podeIniciar([s],{...base(acao),operacao:"op2"}),"novo pedido");
  }
  return n;
}
export {avancar,acaoRecuperacao,podeIniciar,testes};
console.log('PASS: '+testes()+' verificações offline de recuperação');
