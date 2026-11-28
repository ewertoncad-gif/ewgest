// Compara somente snapshots de catálogo, nunca credenciais ou dados operacionais.
import {readFileSync} from 'node:fs';
import {pathToFileURL} from 'node:url';
const canon=v=>Array.isArray(v)?v.map(canon):v&&typeof v==='object'?Object.fromEntries(Object.keys(v).sort().map(k=>[k,canon(v[k])])):v;
export function compararCatalogos(producao,homologacao){
 for(const s of [producao,homologacao]){
  if(!s||typeof s!=='object'||Array.isArray(s)||!Object.keys(s).length)throw new Error('Catálogo vazio ou inválido');
 }
 const iguais=[],ausentes=[],divergentes=[];
 for(const chave of [...new Set([...Object.keys(producao),...Object.keys(homologacao)])].sort()){
  const p=producao[chave],h=homologacao[chave];
  if(p==null||h==null)ausentes.push({chave,producao:p!=null,homologacao:h!=null});
  else if(JSON.stringify(canon(p))!==JSON.stringify(canon(h)))divergentes.push(chave);
  else iguais.push(chave);
 }
 return {aprovado:ausentes.length===0&&divergentes.length===0,iguais,ausentes,divergentes};
}
if(process.argv[1]&&import.meta.url===pathToFileURL(process.argv[1]).href){
 try{
  if(process.argv.length!==4)throw new Error('Uso: node scripts/comparar-catalogos-homologacao.mjs producao.json homologacao.json');
  const resultado=compararCatalogos(...process.argv.slice(2).map(f=>JSON.parse(readFileSync(f,'utf8'))));
  console.log(JSON.stringify(resultado,null,2));process.exitCode=resultado.aprovado?0:1;
 }catch(e){console.error(e.message);process.exitCode=2;}
}
