# Databricks notebook source
# MAGIC %md
# MAGIC # AWIN INTELLIGENCE LG — Consulta Automática de Pedidos LG
# MAGIC
# MAGIC **Objetivo:** Consultar pedidos individuais (`orderRef`) primeiro na base histórica Delta do Databricks e, caso não encontrados, diretamente na **API oficial Awin (`GET /advertisers/{advertiserId}/transactions/`)**, consolidando os resultados na tabela **`AWIN_CONSULTA_PEDIDOS`** e preparando arquivo estruturado para sincronização no **SharePoint** e consulta pelo agente **Legista**.
# MAGIC
# MAGIC ### Regras de Segurança e Integridade
# MAGIC - O token Awin é lido exclusivamente via **Databricks Secrets** (`dbutils.secrets.get`), sem exposição em logs ou código.
# MAGIC - Apenas requisições `GET` de leitura são executadas na Awin (nenhuma transação é alterada).
# MAGIC - Comissão efetiva não é confundida com cashback anunciado.
# MAGIC - Nenhum dado é inventado ou estimado quando ausente na resposta da API.

# COMMAND ----------

# Célula 1: Configuração Segura (Databricks Secrets) e Dependências
import json
import math
from datetime import datetime, timedelta
from typing import Any, Dict, List, Optional, Tuple

import requests
from pyspark.sql import DataFrame, SparkSession
from pyspark.sql import functions as F
from pyspark.sql.types import (
    BooleanType,
    DoubleType,
    IntegerType,
    LongType,
    StringType,
    StructField,
    StructType,
)

spark = SparkSession.builder.getOrCreate()

# Ajuste os nomes de scope/key conforme configurados no seu Workspace Databricks
AWIN_SECRET_SCOPE = "awin_lg"
AWIN_SECRET_TOKEN_KEY = "api_token"
AWIN_ADVERTISER_ID = "33061"  # LG Brasil Advertiser ID
AWIN_TIMEZONE = "America/Sao_Paulo"
AWIN_BASE_URL = "https://api.awin.com"

# Tabelas Delta no Databricks (ajuste schema/catalog se usar Unity Catalog)
TABELA_HISTORICA = "awin_historico_transacoes"
TABELA_CONSULTA_PEDIDOS = "AWIN_CONSULTA_PEDIDOS"

# Caminho de staging/exportação para sincronização com SharePoint (DBFS / Volume UC)
SHAREPOINT_EXPORT_DIR = "/Volumes/lg_obs/sharepoint/awin_consulta_pedidos"

CASHBACK_AVISO_PADRAO = (
    "Cashback anunciado não identificado. "
    "Necessário consultar as condições da campanha."
)


def _obter_token_awin() -> str:
    """Obtém o token OAuth2 da Awin via Databricks Secrets sem expor credenciais."""
    try:
        token = dbutils.secrets.get(scope=AWIN_SECRET_SCOPE, key=AWIN_SECRET_TOKEN_KEY)
    except Exception as exc:
        raise PermissionError(
            f"Erro de autenticação/configuração: não foi possível ler o segredo "
            f"({AWIN_SECRET_SCOPE}/{AWIN_SECRET_TOKEN_KEY}) no Databricks Secrets."
        ) from exc
    if not token or not str(token).strip():
        raise PermissionError("Token Awin vazio no Databricks Secrets.")
    return str(token).strip()


# COMMAND ----------

# Célula 2: Cliente Oficial da API Awin (Leitura Paginada por Janela <= 31 dias)

def _parse_data_br_ou_iso(data_str: str) -> datetime:
    """Aceita 'DD/MM/YYYY' ou 'YYYY-MM-DD'."""
    texto = str(data_str).strip()
    for fmt in ("%d/%m/%Y", "%Y-%m-%d"):
        try:
            return datetime.strptime(texto, fmt)
        except ValueError:
            continue
    raise ValueError(f"Formato de data inválido: '{data_str}'. Use DD/MM/AAAA ou AAAA-MM-DD.")


def _gerar_janelas_31_dias(dt_inicio: datetime, dt_fim: datetime) -> List[Tuple[str, str]]:
    """
    A documentação oficial da Awin limita startDate..endDate a no máximo 31 dias por requisição.
    Divide períodos maiores em blocos seguros de até 30 dias.
    """
    janelas = []
    cursor = dt_inicio
    while cursor <= dt_fim:
        fim_bloco = min(cursor + timedelta(days=30), dt_fim)
        janelas.append(
            (
                cursor.strftime("%Y-%m-%dT00:00:00"),
                fim_bloco.strftime("%Y-%m-%dT23:59:59"),
            )
        )
        cursor = fim_bloco + timedelta(days=1)
    return janelas


def consultar_api_awin_por_periodo(
    data_inicio: str,
    data_fim: str,
    date_type: str = "transaction",
    advertiser_id: str = AWIN_ADVERTISER_ID,
) -> Dict[str, Any]:
    """
    Consulta GET /advertisers/{advertiserId}/transactions/ conforme documentação oficial Awin.
    Retorna diagnóstico explícito em caso de erro de autenticação, período inválido ou sucesso.
    """
    token = _obter_token_awin()
    dt_ini = _parse_data_br_ou_iso(data_inicio)
    dt_fim = _parse_data_br_ou_iso(data_fim)
    if dt_fim < dt_ini:
        raise ValueError("data_fim não pode ser anterior a data_inicio.")

    headers = {
        "Authorization": f"Bearer {token}",
        "Accept": "application/json",
    }

    transacoes: List[Dict[str, Any]] = []
    for s_iso, e_iso in _gerar_janelas_31_dias(dt_ini, dt_fim):
        url = f"{AWIN_BASE_URL}/advertisers/{advertiser_id}/transactions/"
        params = {
            "startDate": s_iso,
            "endDate": e_iso,
            "timezone": AWIN_TIMEZONE,
            "dateType": date_type,
        }
        resp = requests.get(url, headers=headers, params=params, timeout=45)

        if resp.status_code == 401 or resp.status_code == 403:
            return {
                "ok": False,
                "causa": "ERRO_AUTENTICACAO",
                "http_status": resp.status_code,
                "mensagem": "Token Awin inválido, expirado ou sem permissão para o Advertiser.",
                "transacoes": [],
            }
        if resp.status_code == 400:
            return {
                "ok": False,
                "causa": "PERIODO_OU_PARAMETRO_INVALIDO",
                "http_status": resp.status_code,
                "mensagem": f"Parâmetros rejeitados pela API Awin (HTTP 400): {resp.text[:300]}",
                "transacoes": [],
            }
        resp.raise_for_status()
        payload = resp.json()
        if isinstance(payload, list):
            transacoes.extend(payload)

    return {
        "ok": True,
        "causa": "OK" if transacoes else "AUSENCIA_DE_DADOS_NO_PERIODO",
        "http_status": 200,
        "mensagem": f"{len(transacoes)} transação(ões) retornada(s) pela API Awin no período.",
        "transacoes": transacoes,
    }


# COMMAND ----------

# Célula 3: Normalização dos Campos Oficiais, Cálculo Seguro de Comissão e Regra de Cashback

def _extrair_click_refs(tx: Dict[str, Any]) -> Optional[str]:
    click_refs = tx.get("clickRefs")
    if isinstance(click_refs, dict) and click_refs:
        pares = [f"{k}={v}" for k, v in click_refs.items() if v is not None and str(v).strip()]
        return " | ".join(pares) if pares else None
    if tx.get("clickRef"):
        return str(tx.get("clickRef"))
    return None


def _extrair_commission_group(tx: Dict[str, Any]) -> Optional[str]:
    parts = tx.get("transactionParts")
    if isinstance(parts, list) and parts:
        grupos = []
        for p in parts:
            if not isinstance(p, dict):
                continue
            code = p.get("commissionGroupCode") or ""
            name = p.get("commissionGroupName") or ""
            label = f"{code} ({name})".strip() if name else code
            if label and label not in grupos:
                grupos.append(label)
        return " | ".join(grupos) if grupos else None
    return tx.get("commissionGroup")


def _calcular_percentual_efetivo(
    comissao: Optional[float],
    moeda_comissao: Optional[str],
    valor_compra: Optional[float],
    moeda_compra: Optional[str],
) -> Optional[float]:
    """
    Percentual = (Comissão / Valor da Venda) * 100
    Calcula apenas quando os valores existem, estão na mesma moeda e Valor da Venda > 0.
    """
    if comissao is None or valor_compra is None:
        return None
    if not moeda_comissao or not moeda_compra:
        return None
    if str(moeda_comissao).strip().upper() != str(moeda_compra).strip().upper():
        return None
    if valor_compra <= 0:
        return None
    return round((float(comissao) / float(valor_compra)) * 100.0, 4)


def _normalizar_transacao_awin(
    tx: Dict[str, Any],
    origem_dados: str,
    total_transacoes_pedido: int,
) -> Dict[str, Any]:
    sale_obj = tx.get("saleAmount") if isinstance(tx.get("saleAmount"), dict) else {}
    comm_obj = tx.get("commissionAmount") if isinstance(tx.get("commissionAmount"), dict) else {}

    valor_compra = sale_obj.get("amount", tx.get("valor_compra"))
    moeda_compra = sale_obj.get("currency", tx.get("moeda"))
    comissao = comm_obj.get("amount", tx.get("comissao"))
    moeda_comissao = comm_obj.get("currency", moeda_compra)

    valor_compra_f = float(valor_compra) if valor_compra is not None else None
    comissao_f = float(comissao) if comissao is not None else None

    pct_efetivo = _calcular_percentual_efetivo(
        comissao_f, moeda_comissao, valor_compra_f, moeda_compra
    )

    # Cashback anunciado nunca é inferido da comissão
    cashback_anunciado = tx.get("cashbackAnunciado") or tx.get("cashback_anunciado")
    if not cashback_anunciado or not str(cashback_anunciado).strip():
        cashback_info = CASHBACK_AVISO_PADRAO
    else:
        cashback_info = str(cashback_anunciado).strip()

    publisher_nome = (
        tx.get("publisherName")
        or tx.get("siteName")
        or tx.get("publisher")
    )

    return {
        "numero_pedido_lg": str(tx.get("orderRef") or tx.get("numero_pedido_lg") or "").strip(),
        "id_transacao_awin": int(tx["id"]) if tx.get("id") is not None else tx.get("id_transacao_awin"),
        "data_compra": tx.get("transactionDate") or tx.get("data_compra"),
        "publisher": publisher_nome,
        "publisher_id": int(tx["publisherId"]) if tx.get("publisherId") is not None else tx.get("publisher_id"),
        "valor_compra": valor_compra_f,
        "moeda": moeda_compra,
        "comissao": comissao_f,
        "percentual_efetivo_comissao": pct_efetivo,
        "status": tx.get("commissionStatus") or tx.get("status"),
        "data_validacao": tx.get("validationDate") or tx.get("data_validacao"),
        "click_ref": _extrair_click_refs(tx),
        "voucher_code": tx.get("voucherCode") or tx.get("voucher_code"),
        "commission_group": _extrair_commission_group(tx),
        "data_ultima_atualizacao": tx.get("amendmentDate") or tx.get("lastModified") or tx.get("data_ultima_atualizacao"),
        "multiplas_transacoes": total_transacoes_pedido > 1,
        "qtd_transacoes_pedido": total_transacoes_pedido,
        "cashback_anunciado": cashback_info,
        "origem_consulta": origem_dados,
        "consultado_em": datetime.utcnow().strftime("%Y-%m-%dT%H:%M:%SZ"),
    }


# COMMAND ----------

# Célula 4: Garantia das Tabelas Delta (Histórica e AWIN_CONSULTA_PEDIDOS)

SCHEMA_CONSULTA_PEDIDOS = StructType([
    StructField("numero_pedido_lg", StringType(), False),
    StructField("id_transacao_awin", LongType(), True),
    StructField("data_compra", StringType(), True),
    StructField("publisher", StringType(), True),
    StructField("publisher_id", LongType(), True),
    StructField("valor_compra", DoubleType(), True),
    StructField("moeda", StringType(), True),
    StructField("comissao", DoubleType(), True),
    StructField("percentual_efetivo_comissao", DoubleType(), True),
    StructField("status", StringType(), True),
    StructField("data_validacao", StringType(), True),
    StructField("click_ref", StringType(), True),
    StructField("voucher_code", StringType(), True),
    StructField("commission_group", StringType(), True),
    StructField("data_ultima_atualizacao", StringType(), True),
    StructField("multiplas_transacoes", BooleanType(), True),
    StructField("qtd_transacoes_pedido", IntegerType(), True),
    StructField("cashback_anunciado", StringType(), True),
    StructField("origem_consulta", StringType(), True),
    StructField("consultado_em", StringType(), True),
])


def garantir_tabela_delta(nome_tabela: str) -> None:
    if not spark.catalog.tableExists(nome_tabela):
        df_vazio = spark.createDataFrame([], schema=SCHEMA_CONSULTA_PEDIDOS)
        df_vazio.write.format("delta").mode("overwrite").saveAsTable(nome_tabela)


def fazer_upsert_delta(registros: List[Dict[str, Any]], nome_tabela: str) -> None:
    """Atualiza registros existentes ou insere novos sem duplicar id_transacao_awin."""
    if not registros:
        return
    garantir_tabela_delta(nome_tabela)
    df_novos = spark.createDataFrame(registros, schema=SCHEMA_CONSULTA_PEDIDOS)
    df_novos.createOrReplaceTempView("tmp_novas_transacoes_awin")
    spark.sql(f"""
        MERGE INTO {nome_tabela} AS alvo
        USING tmp_novas_transacoes_awin AS src
        ON alvo.numero_pedido_lg = src.numero_pedido_lg
           AND COALESCE(CAST(alvo.id_transacao_awin AS STRING), '') = COALESCE(CAST(src.id_transacao_awin AS STRING), '')
        WHEN MATCHED THEN UPDATE SET *
        WHEN NOT MATCHED THEN INSERT *
    """)


# COMMAND ----------

# Célula 5: Função Principal consultar_pedido(numero_pedido, data_inicio=None, data_fim=None)

def consultar_pedido(
    numero_pedido: str,
    data_inicio: Optional[str] = None,
    data_fim: Optional[str] = None,
    atualizar_base_historica: bool = True,
    salvar_consulta_legista: bool = True,
) -> Dict[str, Any]:
    """
    Consulta um pedido LG (orderRef) seguindo o fluxo oficial:
    1. Consulta primeiro a base histórica Delta no Databricks pelo campo orderRef / numero_pedido_lg.
    2. Caso não encontre, consulta a API Awin restringindo ao período informado (ou últimos 30 dias se omitido).
    3. Identifica múltiplas transações do mesmo pedido, calcula comissão efetiva e preserva regra de cashback.
    4. Atualiza a base histórica e disponibiliza em AWIN_CONSULTA_PEDIDOS para SharePoint / Legista.
    """
    pedido_limpo = str(numero_pedido).strip()
    if not pedido_limpo:
        raise ValueError("Informe um número de pedido válido.")

    # 1 e 2. Consulta primeiro na base histórica do Databricks
    if spark.catalog.tableExists(TABELA_HISTORICA):
        cols_hist = [c.lower() for c in spark.table(TABELA_HISTORICA).columns]
        col_ref = "orderRef" if "orderref" in cols_hist else "numero_pedido_lg"
        df_hist = spark.table(TABELA_HISTORICA).filter(
            F.trim(F.col(col_ref).cast("string")) == pedido_limpo
        )
        rows_hist = [r.asDict() for r in df_hist.collect()]
        if rows_hist:
            registros = [
                _normalizar_transacao_awin(r, "DATABRICKS_HISTORICO", len(rows_hist))
                for r in rows_hist
            ]
            if salvar_consulta_legista:
                fazer_upsert_delta(registros, TABELA_CONSULTA_PEDIDOS)
            return {
                "encontrado": True,
                "causa": "ENCONTRADO_HISTORICO_DATABRICKS",
                "mensagem": f"{len(registros)} transação(ões) encontrada(s) na base histórica.",
                "multiplas_transacoes": len(registros) > 1,
                "registros": registros,
            }

    # 3 e 4. Não encontrou no histórico -> restringe período e consulta API Awin
    if data_inicio and data_fim:
        dt_ini_str, dt_fim_str = data_inicio, data_fim
    elif data_inicio and not data_fim:
        dt_base = _parse_data_br_ou_iso(data_inicio)
        dt_ini_str = (dt_base - timedelta(days=1)).strftime("%Y-%m-%d")
        dt_fim_str = (dt_base + timedelta(days=1)).strftime("%Y-%m-%d")
    else:
        hoje = datetime.utcnow()
        dt_ini_str = (hoje - timedelta(days=30)).strftime("%Y-%m-%d")
        dt_fim_str = hoje.strftime("%Y-%m-%d")

    resp_api = consultar_api_awin_por_periodo(dt_ini_str, dt_fim_str, date_type="transaction")
    if not resp_api["ok"]:
        return {
            "encontrado": False,
            "causa": resp_api["causa"],
            "mensagem": resp_api["mensagem"],
            "multiplas_transacoes": False,
            "registros": [],
        }

    # 5. Filtra todas as transações associadas ao mesmo orderRef
    tx_pedido = [
        tx for tx in resp_api["transacoes"]
        if str(tx.get("orderRef") or "").strip() == pedido_limpo
    ]

    if not tx_pedido:
        return {
            "encontrado": False,
            "causa": "PEDIDO_NAO_LOCALIZADO_NO_PERIODO",
            "mensagem": (
                f"A API Awin respondeu HTTP 200 ({len(resp_api['transacoes'])} transações no período "
                f"{dt_ini_str}..{dt_fim_str}), mas nenhuma possui orderRef='{pedido_limpo}'. "
                f"Verifique se a data informada está correta ou se o pedido não foi trackeado via Awin."
            ),
            "multiplas_transacoes": False,
            "registros": [],
        }

    # 6, 7, 8, 9 e 10. Normalização completa
    registros = [
        _normalizar_transacao_awin(tx, "API_AWIN", len(tx_pedido))
        for tx in tx_pedido
    ]

    # 11 e 12. Atualiza base histórica e disponibiliza em AWIN_CONSULTA_PEDIDOS
    if atualizar_base_historica:
        fazer_upsert_delta(registros, TABELA_HISTORICA)
    if salvar_consulta_legista:
        fazer_upsert_delta(registros, TABELA_CONSULTA_PEDIDOS)

    return {
        "encontrado": True,
        "causa": "ENCONTRADO_API_AWIN",
        "mensagem": f"{len(registros)} transação(ões) obtida(s) na API Awin.",
        "multiplas_transacoes": len(registros) > 1,
        "registros": registros,
    }


# COMMAND ----------

# Célula 6: Exportação da Base AWIN_CONSULTA_PEDIDOS para SharePoint (Consulta pelo Agente Legista)

def exportar_consulta_para_sharepoint(caminho_destino: str = SHAREPOINT_EXPORT_DIR) -> str:
    """
    Prepara a tabela AWIN_CONSULTA_PEDIDOS em CSV/Parquet único pronto para sincronização
    com a biblioteca do SharePoint consumida pelo agente Legista.
    """
    garantir_tabela_delta(TABELA_CONSULTA_PEDIDOS)
    df = spark.table(TABELA_CONSULTA_PEDIDOS).orderBy(F.col("consultado_em").desc())
    df.coalesce(1).write.mode("overwrite").option("header", "true").csv(f"{caminho_destino}/csv")
    return f"{caminho_destino}/csv"


# COMMAND ----------

# Célula 7: TESTE INICIAL REAL — Pedido 67002258322 (Compra: 28/11/2025 | Parceiro esperado: Méliuz)

resultado_teste = consultar_pedido(
    numero_pedido="67002258322",
    data_inicio="27/11/2025",
    data_fim="29/11/2025",
)

print("Status:", resultado_teste["causa"])
print("Detalhes:", resultado_teste["mensagem"])

if resultado_teste["encontrado"]:
    df_resultado = spark.createDataFrame(resultado_teste["registros"], schema=SCHEMA_CONSULTA_PEDIDOS)
    display(df_resultado)
else:
    print("Nenhuma linha retornada. Verifique a causa diagnosticada acima.")
