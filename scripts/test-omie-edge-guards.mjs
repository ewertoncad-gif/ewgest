import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import {
  assertDbOk,
  calcularTotalCentavosOs,
  ehAusenciaConfirmadaOmie,
  normalizarSecretRef,
  validarSecretRefPorModo,
} from '../supabase/functions/ewgest-omie/guards.mjs';

// 1. Segregação estrita de secret_ref por modo (homologação nunca faz fallback global ou usa PROD)
assert.equal(normalizarSecretRef(' homolog_gvg! '), 'HOMOLOG_GVG');
assert.equal(validarSecretRefPorModo('homologacao', 'supabase_secret', 'homolog_gvg'), 'HOMOLOG_GVG');
assert.equal(validarSecretRefPorModo('homologacao', 'supabase_secret', 'teste_empresa_a'), 'TESTE_EMPRESA_A');
assert.throws(
  () => validarSecretRefPorModo('homologacao', 'supabase_secret', ''),
  /fallback global é proibido/i,
  'Homologação com supabase_secret deve proibir secret_ref vazio'
);
assert.throws(
  () => validarSecretRefPorModo('homologacao', 'supabase_secret', 'GVG_PRINCIPAL'),
  /teste\/homologação/i,
  'Homologação deve exigir marca explícita de teste/homologação no secret_ref'
);
assert.throws(
  () => validarSecretRefPorModo('homologacao', 'supabase_secret', 'TESTE_PROD'),
  /produção/i,
  'Homologação deve bloquear qualquer secret_ref contendo PROD'
);
assert.throws(
  () => validarSecretRefPorModo('producao', 'supabase_secret', ''),
  /explícito por empresa/i
);
assert.equal(validarSecretRefPorModo('producao', 'supabase_secret', 'GVG_PROD'), 'GVG_PROD');
assert.throws(
  () => validarSecretRefPorModo('producao', 'supabase_secret', 'GVG_HOMOLOG'),
  /teste\/homologação não pode ser utilizado em modo produção/i,
  'Produção deve bloquear qualquer secret_ref de teste/homologação'
);

// 2. Soma integral de TODOS os itens de ServicosPrestados na OS (nunca apenas primeiro item)
assert.equal(
  calcularTotalCentavosOs([
    { nQtde: 3, nValUnit: 250.0 },
    { nQtde: 2, nValUnit: 125.5 },
    { nQtde: 1, nValUnit: 99.99 },
  ]),
  110099,
  'Deve somar integralmente todos os itens de ServicosPrestados em centavos'
);
assert.equal(calcularTotalCentavosOs([]), 0);

// 3. Distinção rigorosa entre ausência confirmada vs timeout/erro transitório/auth
assert.equal(
  ehAusenciaConfirmadaOmie({ faultcode: 'SOAP-ENV:Client-5113', faultstring: 'Não existem registros para a página', httpStatus: 500 }),
  true,
  'Client-5113 sem registros deve ser ausência confirmada'
);
assert.equal(
  ehAusenciaConfirmadaOmie({ faultcode: 'SOAP-ENV:Client-105', faultstring: 'Ordem de Serviço não encontrada', httpStatus: 500 }),
  true
);
assert.equal(
  ehAusenciaConfirmadaOmie({ message: 'Tempo limite excedido', isTimeout: true, isTransient: true }),
  false,
  'Timeout JAMAIS pode ser tratado como ausência confirmada'
);
assert.equal(
  ehAusenciaConfirmadaOmie({ message: 'fetch failed', httpStatus: 502, isTransient: true }),
  false,
  'HTTP 502/rede JAMAIS pode ser tratado como ausência confirmada'
);
assert.equal(
  ehAusenciaConfirmadaOmie({ faultcode: 'SOAP-ENV:Client-8020', faultstring: 'Limite de consumo excedido', httpStatus: 429 }),
  false,
  'Rate limit 429 JAMAIS pode ser tratado como ausência confirmada'
);
assert.equal(
  ehAusenciaConfirmadaOmie({ faultcode: 'SOAP-ENV:Client-101', faultstring: 'APP_KEY inválida', httpStatus: 401 }),
  false,
  'Erro de autenticação JAMAIS pode ser tratado como ausência confirmada'
);

// 4. Verificação obrigatória de erros de persistência no banco
assert.deepEqual(assertDbOk({ data: { id: 1 }, error: null }, 'teste'), { id: 1 });
assert.throws(
  () => assertDbOk({ data: null, error: { message: 'permission denied for table ew_omie_vinculos' } }, 'upsert vinculo'),
  /Falha de banco de dados \(upsert vinculo\): permission denied/
);

// 5. Auditoria estática da Edge Function ewgest-omie/index.ts
const edgeSrc = fs.readFileSync(path.join(process.cwd(), 'supabase/functions/ewgest-omie/index.ts'), 'utf8');
assert.ok(!edgeSrc.includes('ew_omie_fornecedores_dados'), 'Edge Function não deve consultar tabela inexistente ew_omie_fornecedores_dados');
assert.ok(!edgeSrc.includes('ew_omie_obras_dados'), 'Edge Function não deve consultar tabela inexistente ew_omie_obras_dados');
assert.ok(edgeSrc.includes('connRow.ativo === false'), 'Edge Function deve respeitar connRow.ativo');
assert.ok(edgeSrc.includes("from('obras')") && edgeSrc.includes(".eq('empresa_id', empresaId)"), 'Edge Function deve validar propriedade de obra_id por empresa');
assert.ok(edgeSrc.includes('calcularTotalCentavosOs(servs)'), 'Edge Function deve somar todos os serviços da OS');
assert.ok(edgeSrc.includes('ehAusenciaConfirmadaOmie('), 'Edge Function deve distinguir ausência confirmada de timeout/erro');
assert.ok(edgeSrc.includes('ew_omie_adquirir_lock_distribuido'), 'Edge Function deve usar RPC atômica de lock');
assert.ok(edgeSrc.includes('BLOCKED_OMIE_METHODS'), 'Trava fiscal BLOCKED_OMIE_METHODS deve permanecer intacta em todos os modos');
assert.ok(edgeSrc.includes("connRow?.permitir_escrita_omie !== true"), 'Ações de escrita devem exigir permitir_escrita_omie=true');

console.log('OK: test-omie-edge-guards — segregação secret_ref, soma integral de OS, ausência vs timeout, assertDbOk e auditoria estática validados!');

// Acesso à obra e fornecedores usa JWT autenticado e RLS; não exige acesso administrativo global.
assert.ok(!/admin\s*\.from\(['"](?:obras|ew_fornecedores)['"]\)/.test(edgeSrc), 'Tabelas de negócio devem usar cliente scoped, sem grants globais ao service_role');
assert.ok(/scoped\s*\.from\('obras'\)/.test(edgeSrc), 'Validação de obra deve respeitar RLS do usuário');
assert.ok(edgeSrc.includes("'ExcluirProdutoFornecedor'"), 'ExcluirProdutoFornecedor deve constar em BLOCKED_OMIE_METHODS');
assert.ok(edgeSrc.includes('vinculos_reconciliados') && edgeSrc.includes('AlterarProdutoFornecedor'), 'Vínculo Produto x Fornecedor deve reconciliar duplicidade em reenvio idempotente');
