// EWGEST — Núcleo puro da composição individual de esquadrias via CEM,
// identidade interna determinística de variantes, recuperação segura de obras legadas
// e classificação de estoque físico para aviso na liberação técnica.

export const VERSAO_ALGORITMO_VARIANTE = 1;

export function cemNome(v) {
  return String(v || '').trim().toLocaleUpperCase('pt-BR');
}

export function cemVarPerfil(v) {
  const raw = cemNome(v?.CODTRATEXT || v?.CODTRAT) || 'NÃO INFORMADO';
  if (raw === 'NATURAL') return { acabamento: 'NATURAL', cor: 'NATURAL', codigo_cor: '' };
  if (raw.startsWith('ANOD')) return { acabamento: 'ANODIZADO', cor: raw, codigo_cor: raw };
  if (raw.startsWith('PINT') || raw.includes('RAL')) return { acabamento: 'PINTURA', cor: raw, codigo_cor: raw };
  return { acabamento: raw, cor: raw, codigo_cor: '' };
}

export function cemVarAcessorio(v) {
  const raw = cemNome(v?.PRENATA);
  return { acabamento: 'NÃO INFORMADO', cor: raw && raw !== '-' ? raw : 'NÃO INFORMADA', codigo_cor: '' };
}

function roundNum(n, dec) {
  const f = 10 ** dec;
  return Math.round((Number(n) + Number.EPSILON) * f) / f;
}

/**
 * Extrai a composição individual de cada esquadria calculada preservando ITEMOBRA,
 * sem misturar esquadrias de mesma tipologia/dimensão com ITEMOBRA distintos,
 * sem confundir cortes (OBCALCP) com barras comerciais (OBAPROV) e sem inventar
 * dados ausentes (como vidro).
 */
export function extrairComposicaoPorEsquadria(parsedCem, opts = {}) {
  const incluirPerfis = opts.incluirPerfis !== false;
  const incluirAcessorios = opts.incluirAcessorios !== false;
  // O fluxo atual do CEM importa perfis (OBCALCP) e acessórios (OBCALCA), sem confirmar
  // vidros ou outros componentes; portanto só classifica como COMPLETA quando houver
  // confirmação explícita de cobertura integral do produto.
  const composicaoIntegralConfirmada = opts.composicaoIntegralConfirmada === true;

  const valid = Array.isArray(parsedCem?.valid) ? parsedCem.valid : [];
  const profMovs = Array.isArray(parsedCem?.profMovs) ? parsedCem.profMovs : [];
  const aceMovs = Array.isArray(parsedCem?.aceMovs) ? parsedCem.aceMovs : [];
  const perfCatalog = Array.isArray(parsedCem?.perfCatalog) ? parsedCem.perfCatalog : [];
  const acesCatalog = Array.isArray(parsedCem?.acesCatalog) ? parsedCem.acesCatalog : [];

  const perfByCode = new Map();
  for (const p of perfCatalog) {
    const code = cemNome(p.CODPERF);
    if (code && !perfByCode.has(code)) perfByCode.set(code, p);
  }
  const aceByCode = new Map();
  for (const a of acesCatalog) {
    const code = cemNome(a.CODACES);
    if (code && !aceByCode.has(code)) aceByCode.set(code, a);
  }

  const profByItem = new Map();
  for (const m of profMovs) {
    const k = String(m.ITEMOBRA ?? '').trim();
    if (!k) continue;
    if (!profByItem.has(k)) profByItem.set(k, []);
    profByItem.get(k).push(m);
  }

  const aceByItem = new Map();
  for (const m of aceMovs) {
    const k = String(m.ITEMOBRA ?? '').trim();
    if (!k) continue;
    if (!aceByItem.has(k)) aceByItem.set(k, []);
    aceByItem.get(k).push(m);
  }

  return valid.map((row) => {
    const itemobra = String(row.ITEMOBRA ?? '').trim();
    const qtdEsq = Number(row.QTDE);
    const qtdValida = Number.isSafeInteger(qtdEsq) && qtdEsq >= 1;
    const rawPerfis = profByItem.get(itemobra) || [];
    const rawAces = aceByItem.get(itemobra) || [];

    if (!rawPerfis.length && !rawAces.length) {
      return {
        cem_itemobra: itemobra,
        composicao_status: 'NAO_IMPORTADA',
        composicao_integral_confirmada: false,
        composicao: [],
      };
    }

    let parcial = !composicaoIntegralConfirmada;
    if (!incluirPerfis && rawPerfis.length > 0) parcial = true;
    if (!incluirAcessorios && rawAces.length > 0) parcial = true;

    const grouped = new Map();

    if (incluirPerfis) {
      for (const mov of rawPerfis) {
        const codigo = cemNome(mov.CODPERF);
        if (!codigo) {
          parcial = true;
          continue;
        }
        const cat = perfByCode.get(codigo) || null;
        if (!cat) parcial = true;
        const fabricante = cemNome(cat?.REF);
        const descricao = String(cat?.DESCRICAO || '').trim();
        const varInfo = cemVarPerfil(mov);

        const rawQty = mov.QTDE === '' || mov.QTDE === null || mov.QTDE === undefined ? NaN : Number(mov.QTDE);
        const qtyOk = Number.isFinite(rawQty) && rawQty >= 0;
        if (!qtyOk) parcial = true;

        const rawTam = mov.TAM === '' || mov.TAM === null || mov.TAM === undefined ? NaN : Number(mov.TAM);
        const tamOk = Number.isFinite(rawTam) && rawTam >= 0 && rawTam <= 100000;
        if (!tamOk) parcial = true;

        const comprimento = tamOk ? roundNum(rawTam, 3) : null;
        const key = [
          'perfil', codigo, fabricante, varInfo.acabamento, varInfo.cor, varInfo.codigo_cor,
          'CORTE', comprimento === null ? 'NULL' : String(comprimento),
        ].join('|');

        if (!grouped.has(key)) {
          grouped.set(key, {
            tipo: 'perfil',
            codigo_cem: codigo,
            fabricante_cem: fabricante,
            descricao_cem: descricao,
            acabamento: varInfo.acabamento,
            cor: varInfo.cor,
            codigo_cor: varInfo.codigo_cor,
            unidade: 'CORTE',
            comprimento_corte_mm: comprimento,
            quantidade_calculo_total: qtyOk ? 0 : null,
            linhas_calculo: 0,
            _qtyInvalida: !qtyOk,
          });
        }
        const entry = grouped.get(key);
        entry.linhas_calculo += 1;
        if (qtyOk && !entry._qtyInvalida) {
          entry.quantidade_calculo_total = roundNum((entry.quantidade_calculo_total || 0) + rawQty, 4);
        } else {
          entry._qtyInvalida = true;
          entry.quantidade_calculo_total = null;
        }
      }
    }

    if (incluirAcessorios) {
      for (const mov of rawAces) {
        const codigo = cemNome(mov.CODACES);
        if (!codigo) {
          parcial = true;
          continue;
        }
        const cat = aceByCode.get(codigo) || null;
        if (!cat) parcial = true;
        const fabricante = cemNome(cat?.REF);
        const descricao = String(cat?.DESCRICAO || '').trim();
        const varInfo = cemVarAcessorio(mov);
        const unidade = cemNome(mov.UNID || cat?.UNID) || 'PC';

        const rawQty = mov.QTDE === '' || mov.QTDE === null || mov.QTDE === undefined ? NaN : Number(mov.QTDE);
        const qtyOk = Number.isFinite(rawQty) && rawQty >= 0;
        if (!qtyOk) parcial = true;

        const key = [
          'acessorio', codigo, fabricante, varInfo.acabamento, varInfo.cor, varInfo.codigo_cor,
          unidade, 'NULL',
        ].join('|');

        if (!grouped.has(key)) {
          grouped.set(key, {
            tipo: 'acessorio',
            codigo_cem: codigo,
            fabricante_cem: fabricante,
            descricao_cem: descricao,
            acabamento: varInfo.acabamento,
            cor: varInfo.cor,
            codigo_cor: varInfo.codigo_cor,
            unidade,
            comprimento_corte_mm: null,
            quantidade_calculo_total: qtyOk ? 0 : null,
            linhas_calculo: 0,
            _qtyInvalida: !qtyOk,
          });
        }
        const entry = grouped.get(key);
        entry.linhas_calculo += 1;
        if (qtyOk && !entry._qtyInvalida) {
          entry.quantidade_calculo_total = roundNum((entry.quantidade_calculo_total || 0) + rawQty, 4);
        } else {
          entry._qtyInvalida = true;
          entry.quantidade_calculo_total = null;
        }
      }
    }

    const itens = [...grouped.values()]
      .sort((a, b) =>
        a.tipo.localeCompare(b.tipo) ||
        a.codigo_cem.localeCompare(b.codigo_cem, 'pt-BR') ||
        a.cor.localeCompare(b.cor, 'pt-BR') ||
        ((a.comprimento_corte_mm ?? -1) - (b.comprimento_corte_mm ?? -1))
      )
      .map(({ _qtyInvalida, ...item }) => ({
        ...item,
        quantidade_calculo_unitaria:
          qtdValida && item.quantidade_calculo_total !== null
            ? roundNum(item.quantidade_calculo_total / qtdEsq, 6)
            : null,
      }));

    const status = !itens.length
      ? (parcial ? 'PARCIAL' : 'NAO_IMPORTADA')
      : (parcial ? 'PARCIAL' : 'COMPLETA');

    return {
      cem_itemobra: itemobra,
      composicao_status: status,
      composicao_integral_confirmada: status === 'COMPLETA' && composicaoIntegralConfirmada,
      composicao: itens,
    };
  });
}

/**
 * Gera representação canônica determinística da identidade interna da variante.
 * Retorna null se a composição estiver parcial, incompleta, sem confirmação integral
 * (ex.: faltam informações sobre vidros ou outros componentes) ou com itens sem vínculo.
 * Nunca infere igualdade por descrição textual.
 */
export function montarAssinaturaVarianteCanonica(esquadria, itens) {
  if (!esquadria || esquadria.composicao_status !== 'COMPLETA' || esquadria.composicao_integral_confirmada !== true) return null;
  if (!Array.isArray(itens) || itens.length === 0) return null;

  for (const it of itens) {
    if (it.status_vinculo !== 'VINCULADO' || !it.variacao_id) return null;
    if (!(it.perfil_id || it.acessorio_id)) return null;
    if (it.quantidade_calculo_unitaria === null || !Number.isFinite(Number(it.quantidade_calculo_unitaria))) return null;
  }

  const normItens = itens
    .map((ci) => ({
      tipo: String(ci.tipo),
      material_id: String(ci.perfil_id || ci.acessorio_id),
      variacao_id: String(ci.variacao_id),
      acabamento: cemNome(ci.acabamento || 'NÃO INFORMADO'),
      cor: cemNome(ci.cor || 'NÃO INFORMADA'),
      codigo_cor: cemNome(ci.codigo_cor || ''),
      unidade: cemNome(ci.unidade),
      comprimento_corte_mm: ci.comprimento_corte_mm === null || ci.comprimento_corte_mm === undefined
        ? null
        : roundNum(ci.comprimento_corte_mm, 3),
      qtd_unitaria: roundNum(ci.quantidade_calculo_unitaria, 6),
    }))
    .sort((a, b) =>
      a.tipo.localeCompare(b.tipo) ||
      a.material_id.localeCompare(b.material_id) ||
      a.variacao_id.localeCompare(b.variacao_id) ||
      a.unidade.localeCompare(b.unidade) ||
      ((a.comprimento_corte_mm ?? -1) - (b.comprimento_corte_mm ?? -1)) ||
      (a.qtd_unitaria - b.qtd_unitaria)
    );

  return {
    versao: VERSAO_ALGORITMO_VARIANTE,
    escopo_composicao: 'INTEGRAL',
    referencia_tipologia: cemNome(esquadria.referencia_tipologia || esquadria.rotulo_tipologia_relatorio || ''),
    tipologia_id: esquadria.tipologia_id || null,
    largura_mm: roundNum(esquadria.largura_mm, 3),
    altura_mm: roundNum(esquadria.altura_mm, 3),
    quantidade_modulos: esquadria.quantidade_modulos ?? null,
    itens: normItens,
  };
}

/**
 * Vincula esquadrias de uma obra legada às linhas do ZIP original SOMENTE quando a
 * correspondência é 1-para-1 inequívoca. Nunca adivinha nem mistura itens ambíguos.
 */
export function vincularLegadoSemAmbiguidade(obraCodigo, esquadriasObra, parsedCem) {
  if (cemNome(parsedCem?.codigo) !== cemNome(obraCodigo)) {
    throw new Error(
      `O ZIP pertence à obra ${parsedCem?.codigo || '(sem código)'}, diferente da obra atual (${obraCodigo || '—'}).`
    );
  }

  const valid = Array.isArray(parsedCem?.valid) ? parsedCem.valid : [];
  const composicoes = extrairComposicaoPorEsquadria(parsedCem, { incluirPerfis: true, incluirAcessorios: true });
  const zipRows = valid.map((row, idx) => ({
    itemobra: String(row.ITEMOBRA ?? '').trim(),
    codigo: cemNome(row.TIPO || row.CODESQD),
    largura_mm: roundNum(row.L, 3),
    altura_mm: roundNum(row.H, 3),
    quantidade: Number(row.QTDE),
    localizacao: cemNome(row.LOCALIZ || ''),
    comp: composicoes[idx],
  }));

  const dbRows = (Array.isArray(esquadriasObra) ? esquadriasObra : []).map((e) => ({
    id: e.id,
    codigo: cemNome(e.codigo),
    largura_mm: roundNum(e.largura_mm, 3),
    altura_mm: roundNum(e.altura_mm, 3),
    quantidade: Number(e.quantidade),
    localizacao: cemNome(e.localizacao || ''),
    cem_itemobra: String(e.cem_itemobra || '').trim(),
    composicao_status: e.composicao_status || 'NAO_IMPORTADA',
    raw: e,
  }));

  const vinculados = [];
  const jaCompletos = [];
  const ambiguos = [];
  const naoEncontrados = [];

  const usedDb = new Set();
  const usedZip = new Set();

  // Separa esquadrias que já possuem composição completa (não sobrescrever).
  for (const db of dbRows) {
    if (db.composicao_status === 'COMPLETA') {
      jaCompletos.push({ esquadria_id: db.id, codigo: db.raw.codigo });
      usedDb.add(db.id);
      if (db.cem_itemobra) usedZip.add(db.cem_itemobra);
    }
  }

  // Passo 1: correspondência direta por cem_itemobra já salvo (verificando código/medidas/qtd).
  const zipByItem = new Map();
  for (const z of zipRows) {
    if (!z.itemobra || usedZip.has(z.itemobra)) continue;
    if (!zipByItem.has(z.itemobra)) zipByItem.set(z.itemobra, []);
    zipByItem.get(z.itemobra).push(z);
  }
  for (const db of dbRows) {
    if (usedDb.has(db.id) || !db.cem_itemobra) continue;
    const cands = zipByItem.get(db.cem_itemobra) || [];
    if (cands.length === 1) {
      const z = cands[0];
      if (z.codigo === db.codigo && z.largura_mm === db.largura_mm && z.altura_mm === db.altura_mm && z.quantidade === db.quantidade) {
        usedDb.add(db.id);
        usedZip.add(z.itemobra);
        vinculados.push({
          esquadria_id: db.id,
          codigo: db.raw.codigo,
          cem_itemobra: z.itemobra,
          composicao_status: z.comp.composicao_status,
          composicao_integral_confirmada: z.comp.composicao_integral_confirmada === true,
          composicao: z.comp.composicao,
        });
      }
    }
  }

  // Passo 2: chave composta estrita com localização (somente 1-para-1 inequívoco).
  const matchByKey = (keyFn, checkLocConflict) => {
    const dbMap = new Map();
    const zipMap = new Map();
    for (const db of dbRows) {
      if (usedDb.has(db.id)) continue;
      const k = keyFn(db);
      if (!dbMap.has(k)) dbMap.set(k, []);
      dbMap.get(k).push(db);
    }
    for (const z of zipRows) {
      if (usedZip.has(z.itemobra)) continue;
      const k = keyFn(z);
      if (!zipMap.has(k)) zipMap.set(k, []);
      zipMap.get(k).push(z);
    }
    for (const [k, dbs] of dbMap.entries()) {
      const zs = zipMap.get(k) || [];
      if (dbs.length === 1 && zs.length === 1) {
        const db = dbs[0];
        const z = zs[0];
        if (checkLocConflict && db.localizacao && z.localizacao && db.localizacao !== z.localizacao) {
          continue;
        }
        usedDb.add(db.id);
        usedZip.add(z.itemobra);
        vinculados.push({
          esquadria_id: db.id,
          codigo: db.raw.codigo,
          cem_itemobra: z.itemobra,
          composicao_status: z.comp.composicao_status,
          composicao_integral_confirmada: z.comp.composicao_integral_confirmada === true,
          composicao: z.comp.composicao,
        });
      }
    }
  };

  const fullKey = (x) => [x.codigo, x.largura_mm, x.altura_mm, x.quantidade, x.localizacao].join('|');
  const baseKey = (x) => [x.codigo, x.largura_mm, x.altura_mm, x.quantidade].join('|');

  matchByKey(fullKey, false);
  matchByKey(baseKey, true);

  // Classifica restantes entre ambíguos vs não encontrados (sem adivinhar!).
  for (const db of dbRows) {
    if (usedDb.has(db.id)) continue;
    const sameBaseZip = zipRows.filter((z) => !usedZip.has(z.itemobra) && baseKey(z) === baseKey(db));
    const sameBaseDb = dbRows.filter((d) => !usedDb.has(d.id) && baseKey(d) === baseKey(db));
    if (sameBaseZip.length > 0 || sameBaseDb.length > 1) {
      ambiguos.push({
        esquadria_id: db.id,
        codigo: db.raw.codigo,
        largura_mm: db.largura_mm,
        altura_mm: db.altura_mm,
        quantidade: db.quantidade,
        motivo: 'Múltiplas esquadrias com mesmo código/dimensões/quantidade sem ITEMOBRA gravado.',
      });
    } else {
      naoEncontrados.push({
        esquadria_id: db.id,
        codigo: db.raw.codigo,
        largura_mm: db.largura_mm,
        altura_mm: db.altura_mm,
        quantidade: db.quantidade,
      });
    }
  }

  return {
    ok: true,
    vinculados,
    jaCompletos,
    ambiguos,
    naoEncontrados,
  };
}

/**
 * Classifica saldo físico real dos componentes da esquadria no escopo da obra e galpão.
 * Nunca soma estoque de outras obras/empresas, nunca trata estoque previsto como físico
 * e nunca aponta falta confirmada para itens sem quantidade necessária positiva comprovada.
 */
export function classificarEstoqueComposicao({ composicao_status, itens, movimentosFisicos, localSelecionado }) {
  const local = cemNome(localSelecionado) || null;
  const compStatus = composicao_status || 'NAO_IMPORTADA';
  const list = Array.isArray(itens) ? itens : [];
  const movs = Array.isArray(movimentosFisicos) ? movimentosFisicos : [];

  // Agrega saldo físico exclusivamente por (variacao_id, local_estoque, unidade)
  const byVarLocalUnit = new Map();
  for (const m of movs) {
    if (!m.variacao_id) continue;
    const loc = cemNome(m.local_estoque) || 'IMBIRIBEIRA';
    const uni = cemNome(m.unidade) || 'UN';
    const k = [m.variacao_id, loc, uni].join('|');
    byVarLocalUnit.set(k, (byVarLocalUnit.get(k) || 0) + Number(m.quantidade_delta || 0));
  }

  const saldosPorVar = new Map();
  for (const [k, saldo] of byVarLocalUnit.entries()) {
    const [variacao_id, local_estoque, unidade] = k.split('|');
    if (!saldosPorVar.has(variacao_id)) saldosPorVar.set(variacao_id, []);
    if (saldo > 0) saldosPorVar.get(variacao_id).push({ local_estoque, unidade, saldo: roundNum(saldo, 3) });
  }

  // Agrupa linhas da composição da esquadria por variação única
  const agrupados = new Map();
  for (const it of list) {
    const k = it.variacao_id
      ? 'var:' + it.variacao_id
      : 'raw:' + [it.tipo, it.codigo || it.codigo_cem, it.acabamento, it.cor].join('|');
    if (!agrupados.has(k)) {
      agrupados.set(k, {
        tipo: it.tipo,
        variacao_id: it.variacao_id || null,
        status_vinculo: it.status_vinculo || (it.variacao_id ? 'VINCULADO' : 'SEM_VINCULO'),
        codigo: it.codigo_catalogo || it.codigo || it.codigo_cem || '',
        fabricante: it.fabricante || it.fabricante_cem || '',
        descricao: it.descricao || it.descricao_cem || '',
        acabamento: it.acabamento || 'NÃO INFORMADO',
        cor: it.cor || 'NÃO INFORMADA',
        unidade_calculo: it.unidade || it.unidade_calculo || '',
        qtd_calculo_total: null,
        tem_qtd_positiva: false,
        linhas_composicao: 0,
      });
    }
    const g = agrupados.get(k);
    g.linhas_composicao += 1;
    const rawQ = it.quantidade_calculo_total ?? it.qtd_calculo_total;
    const q = (rawQ === null || rawQ === undefined || rawQ === '') ? NaN : Number(rawQ);
    if (Number.isFinite(q) && q >= 0) {
      g.qtd_calculo_total = roundNum((g.qtd_calculo_total ?? 0) + q, 4);
      if (q > 0) g.tem_qtd_positiva = true;
    }
  }

  const resultados = [...agrupados.values()].map((c) => {
    const galpoes = c.variacao_id ? (saldosPorVar.get(c.variacao_id) || []) : [];
    const saldoGeral = roundNum(galpoes.reduce((a, x) => a + x.saldo, 0), 3);
    const saldoLocal = local
      ? roundNum(galpoes.filter((x) => x.local_estoque === local).reduce((a, x) => a + x.saldo, 0), 3)
      : null;
    const outrosGalpoes = local ? galpoes.filter((x) => x.local_estoque !== local && x.saldo > 0) : [];

    let status_estoque;
    if (c.status_vinculo !== 'VINCULADO' || !c.variacao_id) {
      status_estoque = 'SEM_VINCULO';
    } else if (!c.tem_qtd_positiva) {
      // Sem evidência de necessidade efetiva (quantidade necessária zero ou desconhecida):
      // nunca apontar falta confirmada (ZERADO / SOMENTE_OUTRO_GALPAO).
      status_estoque = 'SEM_NECESSIDADE_CONFIRMADA';
    } else if (local) {
      if (saldoLocal > 0) status_estoque = 'SALDO_POSITIVO';
      else if (outrosGalpoes.length > 0) status_estoque = 'SOMENTE_OUTRO_GALPAO';
      else status_estoque = 'ZERADO';
    } else {
      status_estoque = saldoGeral > 0 ? 'SALDO_POSITIVO' : 'ZERADO';
    }

    return {
      ...c,
      saldo_geral_obra: saldoGeral,
      saldo_no_galpao: saldoLocal,
      galpoes_com_saldo: galpoes,
      outros_galpoes_com_saldo: outrosGalpoes,
      suficiencia_confirmada: false,
      status_estoque,
    };
  });

  return {
    composicao_status: compStatus,
    escopo_galpao: local,
    escopo_tipo: local ? 'GALPAO_OBRA' : 'GERAL_OBRA',
    consulta_completa: true,
    itens: resultados,
  };
}
