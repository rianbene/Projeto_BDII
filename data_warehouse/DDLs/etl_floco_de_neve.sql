-- ============================================================
-- ETL INCREMENTAL — MODELO FLOCO DE NEVE
-- Mesma staging; hierarquias Produto->Categoria->Departamento
-- e Loja->Cidade->Estado normalizadas.
-- Executar: CALL dw_floco_neve.executar_etl();
-- ============================================================
CREATE SCHEMA IF NOT EXISTS staging;

CREATE OR REPLACE PROCEDURE dw_floco_neve.executar_etl()
LANGUAGE plpgsql AS $$
DECLARE
  v_fato_antes  BIGINT;
  v_fato_depois BIGINT;
BEGIN
  SELECT COUNT(*) INTO v_fato_antes FROM dw_floco_neve.fato_venda;

  -- ============ 1. EXTRACT -> STAGING ============
  DROP TABLE IF EXISTS staging.stg_item_venda;
  DROP TABLE IF EXISTS staging.stg_cliente;
  DROP TABLE IF EXISTS staging.stg_produto;
  DROP TABLE IF EXISTS staging.stg_loja;

  CREATE TABLE staging.stg_item_venda AS
  SELECT v.id                              AS venda_id,
         v.id * 10000 + iv.numero_item     AS id_item_origem,
         v.data_hora::date                 AS data_venda,
         v.cliente_id, v.unidade_id, iv.medicamento_id,
         iv.quantidade, iv.preco_unitario,
         COALESCE(iv.desconto, 0)          AS desconto,
         iv.quantidade * iv.preco_unitario AS valor_bruto,
         iv.quantidade * iv.preco_unitario
           - COALESCE(iv.desconto, 0)      AS valor_liquido
  FROM public.item_venda iv
  JOIN public.venda v ON v.id = iv.venda_id
  WHERE v.status = 'CONCLUIDA';

  CREATE TABLE staging.stg_cliente AS
  SELECT p.id AS id_origem, UPPER(TRIM(p.nome)) AS nome,
         UPPER(TRIM(p.cidade)) AS cidade, UPPER(TRIM(p.estado)) AS estado,
         p.data_nascimento, c.data_cadastro,
         CASE
           WHEN AGE(CURRENT_DATE, p.data_nascimento) < INTERVAL '18 years' THEN 'MENOR DE 18'
           WHEN AGE(CURRENT_DATE, p.data_nascimento) < INTERVAL '30 years' THEN '18 A 29 ANOS'
           WHEN AGE(CURRENT_DATE, p.data_nascimento) < INTERVAL '45 years' THEN '30 A 44 ANOS'
           WHEN AGE(CURRENT_DATE, p.data_nascimento) < INTERVAL '60 years' THEN '45 A 59 ANOS'
           ELSE '60 ANOS OU MAIS' END AS faixa_etaria
  FROM public.pessoa p JOIN public.cliente c ON c.id = p.id;

  CREATE TABLE staging.stg_produto AS
  SELECT m.id, UPPER(TRIM(m.nome)) AS nome,
         UPPER(TRIM(m.principio_ativo)) AS principio_ativo,
         UPPER(TRIM(m.laboratorio)) AS fabricante,
         UPPER(TRIM(c.nome)) AS categoria,
         UPPER(TRIM(dp.nome)) AS departamento
  FROM public.medicamento m
  JOIN public.categoria c ON c.id = m.categoria_id
  JOIN public.departamento dp ON dp.id = c.departamento_id;

  CREATE TABLE staging.stg_loja AS
  SELECT u.id, UPPER(TRIM(u.nome)) AS nome_fantasia,
         UPPER(TRIM(u.bairro)) AS bairro, UPPER(TRIM(u.cidade)) AS cidade,
         UPPER(TRIM(u.estado)) AS estado
  FROM public.unidade_farmacia u;

  -- ============ 2. DIM_TEMPO (idêntico ao estrela) ============
  INSERT INTO dw_floco_neve.dim_tempo
  SELECT TO_CHAR(d, 'YYYYMMDD')::INT, d::date,
         EXTRACT(DAY FROM d)::SMALLINT, EXTRACT(MONTH FROM d)::SMALLINT,
         CASE EXTRACT(MONTH FROM d)::INT
           WHEN 1 THEN 'Janeiro' WHEN 2 THEN 'Fevereiro' WHEN 3 THEN 'Março'
           WHEN 4 THEN 'Abril' WHEN 5 THEN 'Maio' WHEN 6 THEN 'Junho'
           WHEN 7 THEN 'Julho' WHEN 8 THEN 'Agosto' WHEN 9 THEN 'Setembro'
           WHEN 10 THEN 'Outubro' WHEN 11 THEN 'Novembro' ELSE 'Dezembro' END,
         ((EXTRACT(MONTH FROM d)::INT - 1) / 3 + 1)::SMALLINT,
         CASE WHEN EXTRACT(MONTH FROM d) <= 6 THEN 1 ELSE 2 END::SMALLINT,
         EXTRACT(YEAR FROM d)::SMALLINT,
         CASE EXTRACT(DOW FROM d)::INT
           WHEN 0 THEN 'Domingo' WHEN 1 THEN 'Segunda-feira' WHEN 2 THEN 'Terça-feira'
           WHEN 3 THEN 'Quarta-feira' WHEN 4 THEN 'Quinta-feira'
           WHEN 5 THEN 'Sexta-feira' ELSE 'Sábado' END
  FROM generate_series(
         (SELECT MIN(data_venda) FROM staging.stg_item_venda),
         GREATEST((SELECT MAX(data_venda) FROM staging.stg_item_venda), CURRENT_DATE),
         INTERVAL '1 day') d
  ON CONFLICT (sk_tempo) DO NOTHING;

  -- ============ 3. HIERARQUIA PRODUTO -> CATEGORIA -> DEPARTAMENTO ============
  INSERT INTO dw_floco_neve.dim_departamento (nome)
  SELECT DISTINCT departamento FROM staging.stg_produto
  ON CONFLICT (nome) DO NOTHING;

  INSERT INTO dw_floco_neve.dim_categoria (nome, sk_departamento)
  SELECT DISTINCT s.categoria, d.sk_departamento
  FROM staging.stg_produto s
  JOIN dw_floco_neve.dim_departamento d ON d.nome = s.departamento
  ON CONFLICT (nome, sk_departamento) DO NOTHING;

  INSERT INTO dw_floco_neve.dim_produto (id_origem, nome, principio_ativo, fabricante, sk_categoria)
  SELECT s.id, s.nome, s.principio_ativo, s.fabricante, cat.sk_categoria
  FROM staging.stg_produto s
  JOIN dw_floco_neve.dim_departamento d ON d.nome = s.departamento
  JOIN dw_floco_neve.dim_categoria cat
    ON cat.nome = s.categoria AND cat.sk_departamento = d.sk_departamento
  ON CONFLICT (id_origem) DO UPDATE SET
    nome = EXCLUDED.nome, principio_ativo = EXCLUDED.principio_ativo,
    fabricante = EXCLUDED.fabricante, sk_categoria = EXCLUDED.sk_categoria;

  -- ============ 4. HIERARQUIA LOJA -> CIDADE -> ESTADO ============
  INSERT INTO dw_floco_neve.dim_estado (nome, sigla)
  SELECT DISTINCT estado, estado FROM staging.stg_loja
  ON CONFLICT (sigla) DO NOTHING;

  INSERT INTO dw_floco_neve.dim_cidade (nome, sk_estado)
  SELECT DISTINCT s.cidade, e.sk_estado
  FROM staging.stg_loja s
  JOIN dw_floco_neve.dim_estado e ON e.sigla = s.estado
  ON CONFLICT (nome, sk_estado) DO NOTHING;

  INSERT INTO dw_floco_neve.dim_loja (id_origem, nome_fantasia, bairro, sk_cidade)
  SELECT s.id, s.nome_fantasia, s.bairro, cid.sk_cidade
  FROM staging.stg_loja s
  JOIN dw_floco_neve.dim_estado e ON e.sigla = s.estado
  JOIN dw_floco_neve.dim_cidade cid ON cid.nome = s.cidade AND cid.sk_estado = e.sk_estado
  ON CONFLICT (id_origem) DO UPDATE SET
    nome_fantasia = EXCLUDED.nome_fantasia, bairro = EXCLUDED.bairro,
    sk_cidade = EXCLUDED.sk_cidade;

  -- ============ 5. DIM_CLIENTE (SCD tipo 2, igual ao estrela) ============
  UPDATE dw_floco_neve.dim_cliente d
  SET data_fim = CURRENT_DATE - 1, atual = FALSE
  FROM staging.stg_cliente s
  WHERE d.id_origem = s.id_origem AND d.atual
    AND (d.nome, d.cidade, d.estado) IS DISTINCT FROM (s.nome, s.cidade, s.estado);

  INSERT INTO dw_floco_neve.dim_cliente
    (id_origem, nome, cidade, estado, data_nascimento, faixa_etaria, data_inicio, data_fim, atual)
  SELECT s.id_origem, s.nome, s.cidade, s.estado, s.data_nascimento, s.faixa_etaria,
         CASE WHEN EXISTS (SELECT 1 FROM dw_floco_neve.dim_cliente h
                           WHERE h.id_origem = s.id_origem)
              THEN CURRENT_DATE ELSE s.data_cadastro::date END,
         NULL, TRUE
  FROM staging.stg_cliente s
  WHERE NOT EXISTS (SELECT 1 FROM dw_floco_neve.dim_cliente d
                    WHERE d.id_origem = s.id_origem AND d.atual);

  -- ============ 6. FATO_VENDA (incremental) ============
  INSERT INTO dw_floco_neve.fato_venda
    (id_venda_origem, id_item_venda_origem, sk_tempo, sk_produto, sk_cliente, sk_loja,
     quantidade, valor_bruto, desconto, valor_liquido)
  SELECT s.venda_id, s.id_item_origem, TO_CHAR(s.data_venda, 'YYYYMMDD')::INT,
         p.sk_produto, c.sk_cliente, l.sk_loja,
         s.quantidade, s.valor_bruto, s.desconto, s.valor_liquido
  FROM staging.stg_item_venda s
  JOIN dw_floco_neve.dim_produto p ON p.id_origem = s.medicamento_id
  JOIN dw_floco_neve.dim_cliente c ON c.id_origem = s.cliente_id AND c.atual
  JOIN dw_floco_neve.dim_loja    l ON l.id_origem = s.unidade_id
  WHERE NOT EXISTS (SELECT 1 FROM dw_floco_neve.fato_venda f
                    WHERE f.id_item_venda_origem = s.id_item_origem);

  -- ============ 7. VALIDAÇÃO ============
  SELECT COUNT(*) INTO v_fato_depois FROM dw_floco_neve.fato_venda;
  RAISE NOTICE 'ETL FLOCO | fato: antes=% depois=% novos=%',
    v_fato_antes, v_fato_depois, v_fato_depois - v_fato_antes;
  RAISE NOTICE 'ETL FLOCO | validacao: oltp=% dw=% (devem ser iguais)',
    (SELECT COALESCE(SUM(valor_liquido), 0) FROM staging.stg_item_venda),
    (SELECT COALESCE(SUM(valor_liquido), 0) FROM dw_floco_neve.fato_venda);
END $$;