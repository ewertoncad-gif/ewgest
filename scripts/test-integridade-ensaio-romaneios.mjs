// Validação estática: não conecta a nenhum banco e não executa SQL.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const base=new URL('../database/test_support/',import.meta.url);
const migration=readFileSync(new URL('20261128_homologacao_numeracao_romaneios.sql',base),'utf8');
const fixture=readFileSync(new URL('20261128_teste_homologacao_numeracao_romaneios.sql',base),'utf8');
const tags=s=>[...new Set(s.match(/\$[A-Za-z_0-9]*\$/g)||[])];
const count=(s,t)=>s.split(t).length-1;
assert.equal(count(fixture,'\nBEGIN;\n'),1);
assert.equal(count(fixture,'\nROLLBACK;'),1);
assert.equal(/^\s*(BEGIN;|COMMIT;|ROLLBACK;)\s*$/mi.test(migration),false,'A migração não deve encerrar a transação do ensaio');
const offset=fixture.indexOf('\nBEGIN;\n')+'\nBEGIN;\n'.length;
const assembled=fixture.slice(0,offset)+migration+'\n'+fixture.slice(offset);
assert.equal(assembled.slice(offset,offset+migration.length),migration);
for(const tag of tags(assembled)){
 assert.equal(count(assembled,tag)%2,0,'Delimitador desbalanceado: '+tag);
 assert.equal(count(assembled,tag),count(migration,tag)+count(fixture,tag),'Delimitador alterado: '+tag);
}
// Prova que o mecanismo antigo de substituição realmente corromperia o arquivo.
assert.notEqual(fixture.replace('BEGIN;','BEGIN;\n'+migration),assembled);
assert.equal(assembled.trimEnd().endsWith('ROLLBACK;'),true);
console.log('PASS: montagem literal, limites de transação e delimitadores preservados. SQL não executado.');
