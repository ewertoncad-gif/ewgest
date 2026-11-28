/* Comparação de snapshots já autorizados. Não identifica casos individuais por contagens. */
(()=>{
'use strict';
function indexar(lista){
 if(!Array.isArray(lista))throw Error('Verificações inválidas.');
 const m=new Map();
 for(const x of lista){
  if(typeof x.chave!=='string'||typeof x.descricao!=='string'||typeof x.grupo!=='string'||m.has(x.chave)||!Number.isSafeInteger(x.registros)||!Number.isSafeInteger(x.divergencias)||x.registros<0||x.divergencias<0||x.divergencias>x.registros)throw Error('Verificação inválida.');
  m.set(x.chave,x);
 }
 return m;
}
function comparar(anterior,atual){
 const a=indexar(anterior),b=indexar(atual),linhas=[];
 for(const chave of new Set([...a.keys(),...b.keys()])){
  const x=a.get(chave),y=b.get(chave),ref=y||x;let situacao,delta=null;
  if(!x||!y)situacao='nao_comparavel';
  else if(x.grupo!==y.grupo||x.descricao!==y.descricao)situacao='regra_alterada';
  else if(y.registros===0||x.registros===0)situacao='sem_base';
  else{
   delta=y.divergencias-x.divergencias;
   if(x.divergencias===0&&y.divergencias>0)situacao='nova';
   else if(x.divergencias>0&&y.divergencias===0)situacao='zerada';
   else if(delta>0)situacao='aumentou';
   else if(delta<0)situacao='reduziu';
   else if(y.divergencias>0)situacao='permanece';
   else situacao='estavel';
  }
  linhas.push({chave,grupo:ref.grupo,descricao:ref.descricao,anterior:x||null,atual:y||null,situacao,delta});
 }
 return linhas;
}
function compararReferencias(x,y){
 if(!x||!y||x.chave!==y.chave||x.grupo!==y.grupo||x.descricao!==y.descricao||x.registros<=0||y.registros<=0||x.evidencia_versao!==1||y.evidencia_versao!==1||x.evidencia_completa!==true||y.evidencia_completa!==true)return null;
 const validar=z=>Array.isArray(z.referencias)&&z.referencias.length<=50&&z.referencias.length===z.divergencias&&z.referencias.every(i=>typeof i==='string'&&i.length>0)&&new Set(z.referencias).size===z.referencias.length;
 if(!validar(x)||!validar(y))return null;
 const a=new Set(x.referencias),b=new Set(y.referencias);
 return {novas:[...b].filter(i=>!a.has(i)),persistentes:[...b].filter(i=>a.has(i)),nao_constam:[...a].filter(i=>!b.has(i))};
}
window.ewCompararReferenciasAuditoria=compararReferencias;
window.ewCompararAuditorias=comparar;
})();
