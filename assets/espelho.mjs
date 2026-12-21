import {zip} from './compras-cotacao-xlsx.mjs?v=20261220a';
const xml=v=>String(v??'').replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f]/g,'').replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;');
const ns='http://schemas.openxmlformats.org/spreadsheetml/2006/main';
const rel='http://schemas.openxmlformats.org/officeDocument/2006/relationships';
const types='application/vnd.openxmlformats-officedocument.spreadsheetml.';
function sheet(rows){
 const cols=rows[0].map((_,i)=>'<col min="'+(i+1)+'" max="'+(i+1)+'" width="'+(i===1?44:25)+'" customWidth="1"/>').join('');
 return '<worksheet xmlns="'+ns+'"><sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" state="frozen"/></sheetView></sheetViews><cols>'+cols+'</cols><sheetData>'+
 rows.map((row,i)=>'<row r="'+(i+1)+'">'+row.map((v,j)=>{
  if(j>=702||String(v??'').length>32767)throw Error('Limite de coluna ou célula excedido.');
  const c='<c r="'+(j>=26?String.fromCharCode(64+Math.floor(j/26)):'')+String.fromCharCode(65+j%26)+(i+1)+'"';
  if(typeof v==='number'&&Number.isFinite(v))return c+'><v>'+v+'</v></c>';
  if(v?.formula)return c+'><f>'+xml(v.formula)+'</f></c>';
  return c+' t="inlineStr"><is><t xml:space="preserve">'+xml(v)+'</t></is></c>';
 }).join('')+'</row>').join('')+'</sheetData></worksheet>';
}
const numeric=/^(Movimento|Saldo após movimento|Quantidade|Valor unitário|Valor item|Valor documento|Área expedida m²|m² expedidos.*|Alumínio destinado.*|kg por m² expedido|Preço unitário|Quantidade cotada|Área total|Liberada|Enviada|A liberar|A enviar)$/;
function numero(x){
 if(x===null||x===undefined||x==='')return '';
 const s=String(x).trim().replace(/^([+-]?)R\$\s*/,'$1');
 return /^[+-]?\d{1,3}(\.\d{3})*(,\d+)?$|^[+-]?\d+(,\d+)?$/.test(s)?Number(s.replaceAll('.','').replace(',','.')):x;
}
export function espelho({meta,headers,rows,summaryHeaders=[],summaryCsv=[],tipo}){
 const data=rows.map(row=>row.map((x,i)=>numeric.test(headers[i])?numero(x):String(x??'')));
 const n=data.length+1;
 const check=[['Conferência','Cálculo no Excel'],['Linhas de detalhe',{formula:'ROWS(Dados!A2:A'+n+')'}]];
 const formula=(label,f)=>check.push([label,{formula:f}]);
 if(tipo==='faturamento'){
  formula('Itens ativos em R$','ROUND(SUMIF(Dados!E2:E'+n+',"<>CANCELADO",Dados!J2:J'+n+'),2)');
  const totalResumo=summaryCsv.at(-1)?.[4];
  check.push(['Documentos ativos em R$',totalResumo!=null?numero(totalResumo):0]);
  formula('Diferença em R$','ROUND(B3-B4,2)');
  check.push(['Atenção','Documento pode repetir por item. Confira diferenças e itens ausentes.']);
 }
 if(tipo==='expedicao')formula('Área ativa informada em m²','SUMIF(Dados!D2:D'+n+',"<>CANCELADO",Dados!L2:L'+n+')');
 if(tipo==='liberacoes')formula('Quantidade ativa por componentes','SUMIF(Dados!I2:I'+n+',"ATIVA",Dados!G2:G'+n+')');
 if(tipo==='estoque'){
  for(const unit of new Set(data.map(r=>r[9]).filter(Boolean))){
   const ref=data.findIndex(r=>r[9]===unit)+2;
   formula('Variação no filtro · '+unit,'SUMIF(Dados!J2:J'+n+',Dados!J'+ref+',Dados!I2:I'+n+')');
  }
  check.push(['Atenção','Variação líquida dos movimentos filtrados. O saldo inclui o histórico anterior.']);
 }
 if(tipo==='obras')for(const [i,c] of [...'CDEFG'].entries())formula(headers[i+2]+' (m² informados)','SUM(Dados!'+c+'2:'+c+n+')');
 const tabs={Consulta:[['EWGEST','Espelho da consulta'],...meta],Dados:[headers,...data],Conferencia:check};
 if(summaryHeaders.length)tabs.Resumo=[summaryHeaders,...summaryCsv];
 const files={},names=Object.keys(tabs);
 const each=fn=>names.map((name,i)=>fn(i+1,name)).join('');
 const links=body=>'<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'+body+'</Relationships>';
 files['_rels/.rels']=links('<Relationship Id="rId1" Type="'+rel+'/officeDocument" Target="xl/workbook.xml"/>');
 files['[Content_Types].xml']='<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Override PartName="/xl/workbook.xml" ContentType="'+types+'sheet.main+xml"/>'+each(i=>'<Override PartName="/xl/worksheets/sheet'+i+'.xml" ContentType="'+types+'worksheet+xml"/>')+'</Types>';
 files['xl/workbook.xml']='<workbook xmlns="'+ns+'" xmlns:r="'+rel+'"><sheets>'+each((i,name)=>'<sheet name="'+name+'" sheetId="'+i+'" r:id="rId'+i+'"/>')+'</sheets><calcPr fullCalcOnLoad="1"/></workbook>';
 files['xl/_rels/workbook.xml.rels']=links(each(i=>'<Relationship Id="rId'+i+'" Type="'+rel+'/worksheet" Target="worksheets/sheet'+i+'.xml"/>'));
 names.forEach((name,i)=>files['xl/worksheets/sheet'+(i+1)+'.xml']=sheet(tabs[name]));
 return zip(files);
}
export function baixar(dados){
 const url=URL.createObjectURL(espelho(dados)),a=document.createElement('a');
 a.href=url;a.download='EWGEST_'+dados.tipo+'_'+new Date().toISOString().replace(/[:.]/g,'-')+'.xlsx';
 document.body.append(a);a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(url),30000);
}
