-- ============================================================
-- ETL INCREMENTAL — MODELO ESTRELA
-- Origem: public (OLTP) | Área de staging | Destino: dw_estrela
-- Executar: CALL dw_estrela.executar_etl();
-- Convenção: id_item_origem = venda_id * 10000 + numero_item
--   (item_venda tem PK composta no OLTP; a chave sintética dá
--    unicidade e rastreabilidade para a carga incremental)
-- ============================================================
CREATE SCHEMA IF NOT EXISTS staging;

CREATE OR REPLACE PROCEDURE dw_estrela.executar_etl()
LANGUAGE plpgsql AS $$
DECLARE
  v_fato_antes  BIGINT;
  v_fato_depois BIGINT;
  v_total_oltp  NUMERIC(14,2);
  v_total_dw    NUMERIC(14,2);
BEGIN
  SELECT COUNT(*) INTO v_fato_antes FROM dw_estrela.fato_venda;

  -- ============ 1. EXTRACT -> STAGING (transformações) ============
  -- Padronização de textos (UPPER/TRIM), tratamento de nulos (COALESCE),
  -- medidas derivadas (valor_bruto, valor_liquido), filtro CONCLUIDA.
  DROP TABLE IF EXISTS staging.stg_item_venda;
  DROP TABLE IF EXISTS staging.stg_cliente;
  DROP TABLE IF EXISTS staging.stg_produto;
  DROP TABLE IF EXISTS staging.stg_loja;

  CREATE TABLE staging.stg_item_venda AS
  SELECT v.id                              AS venda_id,
         v.id * 10000 + iv.numero_item     AS id_item_origem,
         v.data_hora::date                 AS data_venda,
         v.cliente_id,
         v.unidade_id,
         iv.medicamento_id,
         iv.quantidade,
         iv.preco_unitario,
         COALESCE(iv.desconto, 0)          AS desconto,
         iv.quantidade * iv.preco_unitario AS valor_bruto,
         iv.quantidade * iv.preco_unitario
           - COALESCE(iv.desconto, 0)      AS valor_liquido
  FROM public.item_venda iv
  JOIN public.venda v ON v.id = iv.venda_id
  WHERE v.status = 'CONCLUIDA';

  CREATE TABLE staging.stg_cliente AS
  SELECT p.id                 AS id_origem,
         UPPER(TRIM(p.nome))   AS nome,
         UPPER(TRIM(p.cidade)) AS cidade,
         UPPER(TRIM(p.estado)) AS estado,
         p.data_nascimento,
         c.data_cadastro,
         CASE
           WHEN AGE(CURRENT_DATE, p.data_nascimento) < INTERVAL '18 years' THEN 'MENOR DE 18'
           WHEN AGE(CURRENT_DATE, p.data_nascimento) < INTERVAL '30 years' THEN '18 A 29 ANOS'
           WHEN AGE(CURRENT_DATE, p.data_nascimento) < INTERVAL '45 years' THEN '30 A 44 ANOS'
           WHEN AGE(CURRENT_DATE, p.data_nascimento) < INTERVAL '60 years' THEN '45 A 59 ANOS'
           ELSE '60 ANOS OU MAIS'
         END AS faixa_etaria
  FROM public.pessoa p
  JOIN public.cliente c ON c.id = p.id;

  CREATE TABLE staging.stg_produto AS
  SELECT m.id,
         UPPER(TRIM(m.nome))            AS nome,
         UPPER(TRIM(m.principio_ativo)) AS principio_ativo,
         UPPER(TRIM(c.nome))            AS categoria,
         UPPER(TRIM(m.laboratorio))     AS fabricante
  FROM public.medicamento m
  JOIN public.categoria c ON c.id = m.categoria_id;

  CREATE TABLE staging.stg_loja AS
  SELECT u.id,
         UPPER(TRIM(u.nome))   AS nome_fantasia,
         UPPER(TRIM(u.bairro)) AS bairro,
         UPPER(TRIM(u.cidade)) AS cidade,
         UPPER(TRIM(u.estado)) AS estado
  FROM public.unidade_farmacia u;

  -- ============ 2. DIM_TEMPO (geração + extensão incremental) ============
  INSERT INTO dw_estrela.dim_tempo
  SELECT TO_CHAR(d, 'YYYYMMDD')::INT                            AS sk_tempo,
         d::date                                                AS data,
         EXTRACT(DAY FROM d)::SMALLINT                          AS dia,
         EXTRACT(MONTH FROM d)::SMALLINT                        AS mes,
         CASE EXTRACT(MONTH FROM d)::INT
           WHEN 1 THEN 'Janeiro'  WHEN 2 THEN 'Fevereiro' WHEN 3 THEN 'Março'
           WHEN 4 THEN 'Abril'    WHEN 5 THEN 'Maio'      WHEN 6 THEN 'Junho'
           WHEN 7 THEN 'Julho'    WHEN 8 THEN 'Agosto'    WHEN 9 THEN 'Setembro'
           WHEN 10 THEN 'Outubro' WHEN 11 THEN 'Novembro' ELSE 'Dezembro' END AS nome_mes,
         ((EXTRACT(MONTH FROM d)::INT - 1) / 3 + 1)::SMALLINT   AS trimestre,
         CASE WHEN EXTRACT(MONTH FROM d) <= 6 THEN 1 ELSE 2 END::SMALLINT AS semestre,
         EXTRACT(YEAR FROM d)::SMALLINT                         AS ano,
         CASE EXTRACT(DOW FROM d)::INT
           WHEN 0 THEN 'Domingo'     WHEN 1 THEN 'Segunda-feira' WHEN 2 THEN 'Terça-feira'
           WHEN 3 THEN 'Quarta-feira' WHEN 4 THEN 'Quinta-feira'
           WHEN 5 THEN 'Sexta-feira' ELSE 'Sábado' END          AS dia_semana
  FROM generate_series(
         (SELECT MIN(data_venda) FROM staging.stg_item_venda),
         GREATEST((SELECT MAX(data_venda) FROM staging.stg_item_venda), CURRENT_DATE),
         INTERVAL '1 day') d
  ON CONFLICT (sk_tempo) DO NOTHING;

  -- ============ 3. DIM_PRODUTO e DIM_LOJA (SCD tipo 1: sobrescreve) ============
  INSERT INTO dw_estrela.dim_produto (id_origem, nome, principio_ativo, categoria, fabricante)
  SELECT id, nome, principio_ativo, categoria, fabricante FROM staging.stg_produto
  ON CONFLICT (id_origem) DO UPDATE SET
    nome = EXCLUDED.nome, principio_ativo = EXCLUDED.principio_ativo,
    categoria = EXCLUDED.categoria, fabricante = EXCLUDED.fabricante;

  INSERT INTO dw_estrela.dim_loja (id_origem, nome_fantasia, bairro, cidade, estado)
  SELECT id, nome_fantasia, bairro, cidade, estado FROM staging.stg_loja
  ON CONFLICT (id_origem) DO UPDATE SET
    nome_fantasia = EXCLUDED.nome_fantasia, bairro = EXCLUDED.bairro,
    cidade = EXCLUDED.cidade, estado = EXCLUDED.estado;

  -- ============ 4. DIM_CLIENTE (SCD tipo 2: histórico de mudanças) ============
  -- 4a. Encerra versões cujo atributo rastreado mudou (nome/cidade/estado)
  UPDATE dw_estrela.dim_cliente d
  SET data_fim = CURRENT_DATE - 1, atual = FALSE
  FROM staging.stg_cliente s
  WHERE d.id_origem = s.id_origem AND d.atual
    AND (d.nome, d.cidade, d.estado) IS DISTINCT FROM (s.nome, s.cidade, s.estado);

  -- 4b. Insere nova versão (mudou) ou cliente novo
  INSERT INTO dw_estrela.dim_cliente
    (id_origem, nome, cidade, estado, data_nascimento, faixa_etaria, data_inicio, data_fim, atual)
  SELECT s.id_origem, s.nome, s.cidade, s.estado, s.data_nascimento, s.faixa_etaria,
         CASE WHEN EXISTS (SELECT 1 FROM dw_estrela.dim_cliente h
                           WHERE h.id_origem = s.id_origem)
              THEN CURRENT_DATE ELSE s.data_cadastro::date END,
         NULL, TRUE
  FROM staging.stg_cliente s
  WHERE NOT EXISTS (SELECT 1 FROM dw_estrela.dim_cliente d
                    WHERE d.id_origem = s.id_origem AND d.atual);

  -- ============ 5. FATO_VENDA (carga incremental por anti-join) ============
  INSERT INTO dw_estrela.fato_venda
    (id_venda_origem, id_item_venda_origem, sk_tempo, sk_produto, sk_cliente, sk_loja,
     quantidade, valor_bruto, desconto, valor_liquido)
  SELECT s.venda_id, s.id_item_origem,
         TO_CHAR(s.data_venda, 'YYYYMMDD')::INT,
         p.sk_produto, c.sk_cliente, l.sk_loja,
         s.quantidade, s.valor_bruto, s.desconto, s.valor_liquido
  FROM staging.stg_item_venda s
  JOIN dw_estrela.dim_produto p ON p.id_origem = s.medicamento_id
  JOIN dw_estrela.dim_cliente c ON c.id_origem = s.cliente_id AND c.atual
  JOIN dw_estrela.dim_loja    l ON l.id_origem = s.unidade_id
  WHERE NOT EXISTS (SELECT 1 FROM dw_estrela.fato_venda f
                    WHERE f.id_item_venda_origem = s.id_item_origem);

  -- ============ 6. VALIDAÇÃO (contagens antes/depois) ============
  SELECT COUNT(*) INTO v_fato_depois FROM dw_estrela.fato_venda;
  SELECT COALESCE(SUM(valor_liquido), 0) INTO v_total_oltp FROM staging.stg_item_venda;
  SELECT COALESCE(SUM(valor_liquido), 0) INTO v_total_dw FROM dw_estrela.fato_venda;

  RAISE NOTICE 'ETL ESTRELA | fato: antes=% depois=% novos=%',
    v_fato_antes, v_fato_depois, v_fato_depois - v_fato_antes;
  RAISE NOTICE 'ETL ESTRELA | dims: tempo=% produto=% cliente=% loja=%',
    (SELECT COUNT(*) FROM dw_estrela.dim_tempo), (SELECT COUNT(*) FROM dw_estrela.dim_produto),
    (SELECT COUNT(*) FROM dw_estrela.dim_cliente), (SELECT COUNT(*) FROM dw_estrela.dim_loja);
  RAISE NOTICE 'ETL ESTRELA | validacao: total_oltp=% total_dw=% (devem ser iguais)',
    v_total_oltp, v_total_dw;
END $$;