# Diagnóstico e Proposta Corretiva — Faturamento em Obras Arquivadas e Reimportadas

> **Status:** implementado em PR dedicado (`gemini/fix-integridade-obra-reimportada`, PR #240) — **pronto para homologação**; **nenhuma migração aplicada em produção**.
> **Escopo:** distinto da issue #189 (paridade de homologação de romaneios/faturamento fracionado).

## 1. Causa raiz identificada

1. `ew_arquivar_obra_reconciliada` realiza arquivamento lógico (`obras.arquivada_em = now()`), preservando o UUID histórico da obra excluída e seus registros.
2. A reimportação via CEM cria uma nova obra em `public.obras` com **novo UUID**, mantendo o **mesmo `codigo` e `nome`**.
3. Pontos que geram falsa associação ou permitem faturamento residual em obra arquivada:
   - `ew_obra_faturamentos` não possuía FK composta `(empresa_id, obra_id) REFERENCES public.obras(empresa_id, id)` nem trigger bloqueando inserção em obra já arquivada;
   - `ew_inspecionar_reversao_obra` verificava apenas `status <> 'cancelado'`, sem exigir `cancelado_em IS NOT NULL` e sem verificar títulos (`FATURAMENTO_OBRA`), apropriações e reconhecimentos de material ativos;
   - `ew_financeiro_interna.documentos_origem` marcava faturamentos de obras arquivadas como `valido = true` e sem marcador `[Arquivada]`;
   - Indicadores da Central de Auditoria (`faturamento_esquadria`) somavam itens históricos de obras arquivadas/canceladas sem separação dos registros ativos.

## 2. Correção proposta (preservando 100% dos históricos legítimos)

Em `database/proposals/20261221_integridade_faturamento_obras_arquivadas.sql`:

1. **FK composta `(empresa_id, obra_id)`** (`NOT VALID` para não quebrar eventual legado antes de saneamento, já protegendo toda nova escrita) + **trigger `ew_faturamento_bloquear_obra_arquivada`** impedindo novos faturamentos em obra arquivada ou de outra empresa.
2. **Reforço de `ew_inspecionar_reversao_obra`** validando `(status <> 'cancelado' OR cancelado_em IS NULL)` e vínculos financeiros ativos (títulos, apropriações e reconhecimentos).
3. **Atualização condicional de `ew_financeiro_interna.documentos_origem`**: mantém o histórico legítimo visível com marcador `[Arquivada]` e `valido = false` para não gerar novos títulos nem confundir com a obra reimportada.
4. **RPC `ew_auditoria_faturamento_obras_arquivadas(p_empresa_id)`**: isola por empresa e UUID único da obra, separa contagens de obras ativas vs histórico arquivado/cancelado, lista obras reimportadas com mesmo código e sinaliza divergências críticas (`ok_para_sincronizacao_externa`).

## 3. Consultas somente leitura para conferência em produção (antes de aplicar qualquer migração)

```sql
-- 1. Obras ativas x arquivadas com mesmo código
SELECT empresa_id, id AS obra_id, codigo, nome, arquivada_em, criado_em
FROM public.obras
WHERE upper(btrim(codigo)) IN (
  SELECT upper(btrim(codigo)) FROM public.obras GROUP BY empresa_id, upper(btrim(codigo)) HAVING count(*) > 1
)
ORDER BY empresa_id, upper(btrim(codigo)), criado_em;

-- 2. Faturamentos em obra arquivada ou com divergência de (empresa_id, obra_id)
SELECT f.empresa_id, f.obra_id, o.codigo, o.nome, o.arquivada_em,
       f.id AS faturamento_id, f.status, f.cancelado_em, f.valor_total, f.data_faturamento
FROM public.ew_obra_faturamentos f
LEFT JOIN public.obras o ON o.id = f.obra_id
WHERE o.id IS NULL OR o.empresa_id <> f.empresa_id OR o.arquivada_em IS NOT NULL
ORDER BY f.criado_em DESC;

-- 3. Itens faturados órfãos ou de obras arquivadas (causa de contagem na Central de Auditoria)
SELECT fi.empresa_id, f.obra_id, o.codigo, o.arquivada_em, f.status, count(*) AS qtd_itens, sum(fi.valor_total) AS soma_valor
FROM public.ew_obra_faturamentos_itens fi
LEFT JOIN public.ew_obra_faturamentos f ON f.id = fi.faturamento_id AND f.empresa_id = fi.empresa_id
LEFT JOIN public.obras o ON o.id = f.obra_id AND o.empresa_id = fi.empresa_id
WHERE o.id IS NULL OR o.arquivada_em IS NOT NULL OR f.status <> 'emitido' OR f.cancelado_em IS NOT NULL
GROUP BY 1,2,3,4,5;
```

## 4. Auditoria de telas, consultas e relatórios

| Componente | Arquivo | Achado da auditoria | Situação no PR #240 |
|---|---|---|---|
| Financeiro da obra | `app.html` (`loadFinance`) | Filtra `obras` com `arquivada_em=is.null` e consulta `ew_obra_faturamentos` por `(empresa_id, obra_id)` (UUID único). | Validado — sem alteração necessária em `app.html`. |
| Relatórios de Obras | `assets/relatorios-obras.js` (`faturamento`) | Filtra `obras` ativas (`arquivada_em=is.null`) e filtra faturamentos por `ctx.ativas.has(f.obra_id)` (UUID). | Validado; integridade dos itens reforçada no servidor pelo trigger `ew_faturamento_item_validar_obra`. |
| Painel Gerencial | `assets/painel-gerencial.js` (`abrir`/`calc`) | Não selecionava `cancelado_em` nem `arquivada_em`, podendo exibir obra arquivada com o mesmo `nome · codigo` da obra reimportada. | **Corrigido no PR #240**: seleciona `cancelado_em` e `arquivada_em`, ignora `cancelado_em` preenchido e rotula obras arquivadas com `[Arquivada]`. |
| Origens Financeiras | `ew_financeiro_interna.documentos_origem` | Marcava faturamentos de obras arquivadas como `valido = true` e sem marcador `[Arquivada]`. | **Corrigido na proposta SQL do PR #240.** |
| Rentabilidade / Resultados Gerenciais | `ew_rentabilidade_obra_consultar`, `ew_resultados_gerenciais` | Associam por `obra_id` (UUID), mas não acrescentam `[Arquivada]` no rótulo de obras arquivadas; preservados sem alterar contrato para não quebrar conciliações/fechamentos existentes. | Registrado como melhoria controlada para etapa de homologação. |

## 5. Riscos e plano de rollback

- **Risco residual:** em produção, a FK composta `ew_fk_faturamento_obra_empresa` é criada com `NOT VALID` para não falhar caso exista registro legado órfão. Após rodar os `SELECT`s de diagnóstico e eventual saneamento autorizado, executar `ALTER TABLE public.ew_obra_faturamentos VALIDATE CONSTRAINT ew_fk_faturamento_obra_empresa;` em janela controlada.
- **Rollback versionado:** [`database/rollback/20261221_rollback_integridade_faturamento_obras_arquivadas.sql`](../database/rollback/20261221_rollback_integridade_faturamento_obras_arquivadas.sql) — testado automaticamente no CI (PostgreSQL 17), remove apenas os triggers, funções e constraint novos sem apagar dados ou históricos.
