# Diagnóstico e Proposta Corretiva — Faturamento em Obras Arquivadas e Reimportadas

> **Status:** implementado em PR dedicado (`gemini/fix-integridade-obra-reimportada`) — **aguardando validação**; **nenhuma migração aplicada em produção**.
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
```
