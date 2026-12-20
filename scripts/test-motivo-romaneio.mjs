import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import vm from 'node:vm';
const html=readFileSync(new URL('../app.html',import.meta.url),'utf8');
assert.match(html,/id="romaneioCancelReason"[^>]+minlength="5" maxlength="400"/);
assert.match(html,/Motivo do cancelamento \(5 a 400 caracteres\)/);
const start=html.indexOf('function onRomaneioCancelInput(){');
const end=html.indexOf('\n}',html.indexOf('async function confirmarCancelamentoRomaneio(',start));
const fields={};
let confirms=0;
const ctx=vm.createContext({
 node:id=>fields[id]??={focus(){}},romaneioCancelSelecionado:{numero:'RM001'},
 canAdministrate:()=>true,temPermissao:()=>true,romaneioItens:[],
 window:{confirm(){confirms++;return false;}}
});
vm.runInContext(html.slice(start,end+2),ctx);
for(const [value,ok] of [[' 1234 ',false],['Teste',true],['Estorno',true],['x'.repeat(400),true],['x'.repeat(401),false]]){
 confirms=0;
 ctx.node('romaneioCancelReason').value=value;
 ctx.onRomaneioCancelInput();
 assert.equal(fields.romaneioCancelCounter.textContent.includes('mínimo 5'),value.trim().length<5);
 await ctx.confirmarCancelamentoRomaneio({preventDefault(){}});
 assert.equal(confirms,Number(ok));
 assert.equal(fields.romaneioCancelError.textContent.includes('5 a 400'),!ok);
}
console.log('OK: limites do motivo de cancelamento de romaneio.');
