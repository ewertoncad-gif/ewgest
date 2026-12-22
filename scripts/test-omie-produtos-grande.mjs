import assert from 'node:assert/strict';
import fs from 'node:fs';
import zlib from 'node:zlib';
import {
  inspecionarModeloOmie,
  injetarNoModeloOmie,
  zipEntries,
  unzipAll,
} from '../assets/omie-xlsx.mjs';

const NS = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
const REL = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
const PKG = 'http://schemas.openxmlformats.org/package/2006/relationships';

function crc32(bytes) {
  let c = 0xffffffff;
  for (const v of bytes) {
    c ^= v;
    for (let i = 0; i < 8; i++) c = (c >>> 1) ^ ((c & 1) ? 0xedb88320 : 0);
  }
  return (c ^ 0xffffffff) >>> 0;
}

// Monta um XLSX simulando Omie_Produtos_v1_9_9.xlsx com aba oculta Config de ~35 MB descomprimidos
// (comprimida via DEFLATE com conteúdo semi-aleatório realista ~20x de compressão, dentro da razão <= 120x).
function gerarModeloProdutosGrande(tamanhoConfigMB = 35) {
  const headers = [
    'Código de Integração',
    'Código do Produto',
    'Descrição do Produto',
    'Código NCM',
    'Unidade',
    'Local de Estoque',
    'Tipo do Produto (Bloco K)',
    'Origem da Mercadoria',
    'Preço Unitário de Venda',
    'Observações',
  ];
  const cols = ['B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K'];
  const hdrRow = `<row r="5">${headers.map((h, i) => `<c r="${cols[i]}5" t="inlineStr"><is><t>${h}</t></is></c>`).join('')}</row>`;
  const sheet1 = `<worksheet xmlns="${NS}"><dimension ref="A1:K6"/><sheetData>${hdrRow}<row r="6"/></sheetData><sheetProtection sheet="1" password="OMIE"/></worksheet>`;

  // Gera ~35 MB de XML realista de tabela NCM/CEST (razão de compressão ~12x-20x, abaixo do teto anti-zip-bomb 120x)
  const partes = [`<worksheet xmlns="${NS}"><sheetData>`];
  let len = 40;
  const targetBytes = tamanhoConfigMB * 1024 * 1024;
  let r = 1;
  while (len < targetBytes) {
    const ncm = String(10000000 + ((r * 7919) % 89999999));
    const cest = String(1000000 + ((r * 104729) % 8999999));
    const desc = `NCM_${ncm}_CEST_${cest}_ITEM_${r.toString(36).toUpperCase()}_${(r * 31337).toString(16)}`;
    const row = `<row r="${r}"><c r="A${r}" t="inlineStr"><is><t>${desc}</t></is></c></row>`;
    partes.push(row);
    len += row.length;
    r++;
  }
  partes.push('</sheetData></worksheet>');
  const configUnpacked = Buffer.from(partes.join(''), 'utf8');
  const configPacked = zlib.deflateRawSync(configUnpacked, { level: 6 });

  const entries = new Map();
  entries.set('_rels/.rels', `<Relationships xmlns="${PKG}"><Relationship Id="rId1" Type="${REL}/officeDocument" Target="xl/workbook.xml"/></Relationships>`);
  entries.set('[Content_Types].xml', `<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/worksheets/sheet2.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>`);
  entries.set('xl/workbook.xml', `<workbook xmlns="${NS}" xmlns:r="${REL}"><sheets><sheet name="Omie_Produtos" sheetId="1" r:id="rId1"/><sheet name="Config" sheetId="2" state="hidden" r:id="rId2"/></sheets></workbook>`);
  entries.set('xl/_rels/workbook.xml.rels', `<Relationships xmlns="${PKG}"><Relationship Id="rId1" Type="${REL}/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="${REL}/worksheet" Target="worksheets/sheet2.xml"/></Relationships>`);
  entries.set('xl/worksheets/sheet1.xml', sheet1);
  entries.set('xl/worksheets/sheet2.xml', {
    __rawZipEntry: true,
    method: 8,
    crc: crc32(configUnpacked),
    packedBytes: new Uint8Array(configPacked),
    unpackedLength: configUnpacked.length,
  });

  return { blob: zipEntries(entries), configUnpackedBytes: configUnpacked.length, configPackedBytes: configPacked.length };
}

// 1. Testa inspeção e injeção em modelo Omie_Produtos com 35 MB descomprimidos (> antigo limite de 20 MB!)
const { blob: grandeBlob, configUnpackedBytes, configPackedBytes } = gerarModeloProdutosGrande(35);
assert.ok(configUnpackedBytes > 34 * 1024 * 1024, 'Aba Config deve exceder 34 MB descomprimidos');
const grandeBytes = new Uint8Array(await grandeBlob.arrayBuffer());

const t0 = Date.now();
const info = await inspecionarModeloOmie(grandeBytes, 'produtos');
assert.equal(info.aba, 'Omie_Produtos');
assert.equal(info.mapaCampos.codigo_integracao.colLetter, 'B');
assert.equal(info.mapaCampos.codigo.colLetter, 'C');
assert.equal(info.temProtecao, true);
assert.equal(info.temAbasOcultas, true);
assert.equal(info.obrigatoriosFaltandoNoModelo.length, 0);

const { blob: outBlob, report } = await injetarNoModeloOmie(grandeBytes, 'produtos', [
  {
    codigo: 'OB-HOM-EA2',
    descricao: 'Janela Correr 2 Folhas Teste',
    ncm: '76101000',
    unidade: 'UN',
    local_estoque: 'PADRAO',
    tipo_bloco_k: '04 - Produto Acabado',
    origem: '',
    preco_unitario: 1500,
    observacoes: 'Teste homologação',
  },
]);
const elapsedMs = Date.now() - t0;
assert.equal(report.linhasInjetadas, 1);
assert.ok(outBlob.size < configPackedBytes + 200_000, `XLSX final deve manter aba Config comprimida (gerado=${outBlob.size}, packedConfig=${configPackedBytes})`);
assert.ok(elapsedMs < 20000, `Processamento deve concluir dentro do limite (levou ${elapsedMs}ms)`);

// Reabre apenas via inspeção para confirmar que o arquivo gerado permanece válido e protegido
const outBytes = new Uint8Array(await outBlob.arrayBuffer());
const outInfo = await inspecionarModeloOmie(outBytes, 'produtos');
assert.equal(outInfo.temProtecao, true, 'Proteção preservada no XLSX gerado');
assert.equal(outInfo.temAbasOcultas, true, 'Aba oculta Config preservada no XLSX gerado');

// 2. Proteção anti-zip-bomb: entrada de 5 MB só de zeros (razão > 500x) DEVE ser bloqueada!
{
  const zeros = Buffer.alloc(5 * 1024 * 1024, 0x30);
  const packedZeros = zlib.deflateRawSync(zeros, { level: 9 });
  assert.ok(zeros.length / packedZeros.length > 120, 'Fixture zip-bomb deve exceder razão 120x');
  const bombMap = new Map();
  bombMap.set('xl/worksheets/sheet2.xml', {
    __rawZipEntry: true,
    method: 8,
    crc: crc32(zeros),
    packedBytes: new Uint8Array(packedZeros),
    unpackedLength: zeros.length,
  });
  const bombBytes = new Uint8Array(await zipEntries(bombMap).arrayBuffer());
  await assert.rejects(
    () => unzipAll(bombBytes),
    /anti-zip-bomb/i,
    'Proteção anti-zip-bomb deve bloquear razão de compressão patológica'
  );
}

// Um vínculo externo em qualquer arquivo diferente do hash validado deve ser recusado.
const externo = new Uint8Array(await zipEntries(new Map([['xl/externalLinks/externalLink1.xml', '<externalLink/>']])).arrayBuffer());
await assert.rejects(() => unzipAll(externo), /links externos/i);
console.log(`OK: modelo grande e proteção anti-zip-bomb (${elapsedMs}ms)`);


// Opcional: valida o original obtido do OMIE sem versionar o binário de terceiros.
if (process.env.OMIE_PRODUTOS_MODELO) {
  const original = fs.readFileSync(process.env.OMIE_PRODUTOS_MODELO);
  const real = await inspecionarModeloOmie(original, 'produtos');
  assert.equal(real.abasTotais.length, 13);
  assert.equal(real.mapaCampos.codigo.colLetter, 'C');
  assert.equal(real.mapaCampos.codigo_integracao.colLetter, 'B');
  const {blob} = await injetarNoModeloOmie(original, 'produtos', [{codigo:'EW-TESTE-01', descricao:'Esquadria fictícia', ncm:'76101000', unidade:'UN', preco_unitario:1500, local_estoque:'PADRAO', tipo_bloco_k:'04 - Produto Acabado', origem:'0 - Nacional'}]);
  const out = await unzipAll(await blob.arrayBuffer());
  assert.ok(![...out.keys()].some(n => /externalLinks/i.test(n)));
  const xml = new TextDecoder().decode(out.get(real.abaPath));
  assert.match(xml, /<c r="B6"[^>]*>[\s\S]*?EW-TESTE-01/);
  assert.match(xml, /<c r="C6"[^>]*>[\s\S]*?EW-TESTE-01/);
  console.log('OK: original OMIE Produtos v1.9.9 processado e reaberto.');
}
