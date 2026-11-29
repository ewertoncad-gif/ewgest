// Read-only SEFAZ PE NF-e homologation status. Never submits an invoice.
import https from 'node:https';
import {readFile,lstat} from 'node:fs/promises';
import {resolve,dirname,relative,isAbsolute} from 'node:path';
import {fileURLToPath} from 'node:url';
export const endpoint='https://nfehomolog.sefaz.pe.gov.br/nfe-service/services/NFeStatusServico4';
const action='http://www.portalfiscal.inf.br/nfe/wsdl/NFeStatusServico4/nfeStatusServicoNF';
export const envelope=()=> '<?xml version="1.0" encoding="UTF-8"?><soap12:Envelope xmlns:soap12="http://www.w3.org/2003/05/soap-envelope"><soap12:Body><nfeDadosMsg xmlns="http://www.portalfiscal.inf.br/nfe/wsdl/NFeStatusServico4"><consStatServ xmlns="http://www.portalfiscal.inf.br/nfe" versao="4.00"><tpAmb>2</tpAmb><cUF>26</cUF><xServ>STATUS</xServ></consStatServ></nfeDadosMsg></soap12:Body></soap12:Envelope>';
export function parseStatus(xml){
 if(typeof xml!=='string'||Buffer.byteLength(xml)>256*1024||/<!DOCTYPE|<!ENTITY/i.test(xml))throw Error('Resposta XML inválida.');
 const block=xml.match(/<(?:[\w.-]+:)?retConsStatServ\b[^>]*>([\s\S]*?)<\/(?:[\w.-]+:)?retConsStatServ>/g);
 if(!block||block.length!==1)throw Error('Resposta não é um retorno único de status NF-e.');
 const get=name=>{const m=[...block[0].matchAll(new RegExp('<(?:[\\w.-]+:)?'+name+'\\b[^>]*>\\s*([0-9]+)\\s*</(?:[\\w.-]+:)?'+name+'>','g'))];if(m.length!==1)throw Error('Retorno inválido: '+name);return m[0][1];};
 if(get('tpAmb')!=='2'||get('cUF')!=='26')throw Error('Resposta de ambiente ou UF divergente.');
 const cStat=get('cStat');if(!/^[0-9]{3}$/.test(cStat))throw Error('Código fiscal inválido.');
 return {ambiente:'HOMOLOGACAO',uf:'PE',cStat,servicoOperante:cStat==='107',consultaRespondida:true,notaEmitida:false};
}
export function sendStatus(pfx,passphrase){
 return new Promise((resolvePromise,reject)=>{
  const body=envelope();
  const req=https.request(endpoint,{method:'POST',pfx,passphrase,minVersion:'TLSv1.2',rejectUnauthorized:true,agent:false,headers:{'Content-Type':'application/soap+xml; charset=utf-8; action="'+action+'"','Content-Length':Buffer.byteLength(body),'Accept':'application/soap+xml, text/xml'}},res=>{
   // No redirect: never forward certificates or data to arbitrary endpoints.
   if(res.statusCode!==200){res.resume();reject(Error('SEFAZ respondeu HTTP '+res.statusCode));return;}
   let size=0;const chunks=[];
   res.on('data',b=>{size+=b.length;if(size>256*1024){res.destroy(Error('Resposta excedeu limite'));return;}chunks.push(b);});
   res.on('end',()=>{try{resolvePromise(parseStatus(Buffer.concat(chunks).toString('utf8')));}catch(e){reject(e);}});
   res.on('error',reject);
  });
  const deadline=setTimeout(()=>req.destroy(Error('Tempo limite da consulta fiscal')),20000);
  req.on('close',()=>clearTimeout(deadline));req.on('error',reject);req.end(body);
 });
}
async function main(){
 if(process.env.EWGEST_FISCAL_AMBIENTE!=='HOMOLOGACAO')throw Error('Somente HOMOLOGACAO é permitida.');
 const label=process.env.EWGEST_FISCAL_EMISSOR;
 if(!['GVG','ARTEFAL'].includes(label))throw Error('Selecione o emissor autorizado.');
 const certPath=process.env.EWGEST_FISCAL_PFX;
 const pass=process.env.EWGEST_FISCAL_PFX_PASSWORD;
 if(!certPath||!pass)throw Error('Certificado A1 e senha precisam ser fornecidos por mecanismo seguro.');
 // Never load secrets from within the repository.
 const root=resolve(dirname(fileURLToPath(import.meta.url)),'..'),path=resolve(certPath),rel=relative(root,path);
 if(!rel||(!rel.startsWith('..')&&!isAbsolute(rel)))throw Error('Mantenha certificado fora do repositório.');
 const st=await lstat(path);if(!st.isFile()||st.size<1||st.size>1024*1024)throw Error('Arquivo de certificado inválido.');
 const pfx=await readFile(path);
 try{const result=await sendStatus(pfx,pass);console.log(JSON.stringify({emissor:label,...result,consultadoEm:new Date().toISOString()}));if(!result.servicoOperante)process.exitCode=2;}
 finally{pfx.fill(0);}
}
if(process.argv[1]&&resolve(process.argv[1])===fileURLToPath(import.meta.url))main().catch(e=>{console.error('Consulta fiscal não concluída: '+(e.code||e.message));process.exitCode=1;});
