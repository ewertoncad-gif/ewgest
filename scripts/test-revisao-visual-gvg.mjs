import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import vm from 'node:vm';
const app=readFileSync('app.html','utf8'),levels=readFileSync('assets/niveis-acesso.js','utf8'),rh=readFileSync('assets/rh-ferramentas.js','utf8'),hub=readFileSync('assets/cadastros-hub.js','utf8');
for(const id of ['createUserLevel','userEditLevel']){
 const options=app.match(new RegExp('<select id="'+id+'"[^>]*>([\\s\\S]*?)</select>'))[1];
 const rows=[...options.matchAll(/<option value="([0-9]+)"[^>]*>([0-9]+) — ([^<]+)<\/option>/g)].map(x=>[Number(x[1]),Number(x[2]),x[3]]);
 assert.deepEqual(rows.map(x=>x[0]),[1,2,3,4,5,8,6,7]);
 assert.deepEqual(rows.map(x=>x[1]),[1,2,3,4,5,6,7,8]);
 assert.equal(rows[5][2],'RH');
}
const fn=app.match(/function numeroNivelExibicao\(value\)\{[^\n]+\}/)[0];
const num=vm.runInNewContext('('+fn+')');
assert.deepEqual([1,2,3,4,5,8,6,7].map(num),[1,2,3,4,5,6,7,8]);
assert.ok(levels.includes('p_nivel:nivel,p_flags:flags'));
assert.ok(levels.includes('String(numeroExibido(l.nivel))'));
assert.ok(app.includes('details.industrialExpandable[open]>summary::after{content:"Recolher'));
assert.ok(rh.includes('class="section panel industrialExpandable"'));
assert.ok(rh.includes("perm('cadastros.consultar')||!perm('ferramentas.consultar')"));
assert.ok(hub.includes("temPermissao('cadastros.consultar')&&temPermissao('ferramentas.consultar')"));
console.log('PASS: visual sequence, stable authorization IDs, expandable labels and permission-gated tool registration shortcut');
