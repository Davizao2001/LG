const { setCorsHeaders, parseJsonBody } = require('../lib/lg_engine');

function classifyCouponChannel(code) {
  const c = String(code || '').toUpperCase().trim();
  if (!c || c === 'SEM_CUPOM_LINK_WPP') return 'Link WhatsApp (UTM)';
  if (/^(VIPLG|LGVIP|LGBF)/.test(c)) return 'CRM / VIP';
  if (/^CUPOMLG/.test(c)) return 'Site TAG';
  if (/^(LGLOVERS|OFERTASDALIVE|LIVE)/.test(c)) return 'Influ & Live';
  if (/^LGBESTDAY/.test(c)) return 'Double Date';
  if (/^(MELIUZ|CUPONOMIA|PELANDO|PROMOBIT|CUPOMVALIDO|LGCUPONATION|LGRADARCUPOM|BEST\d|VRL\d)/.test(c)) {
    return 'Afiliados';
  }
  return 'Outros Cupons';
}

module.exports = async function handler(req, res) {
  setCorsHeaders(res);
  if (req.method === 'OPTIONS') return res.status(204).end();
  if (req.method !== 'POST') return res.status(405).json({ ok: false, error: 'Method Not Allowed' });

  try {
    const body = parseJsonBody(req);
    const host = String(process.env.DATABRICKS_HOST || body.host || '').trim().replace(/^https?:\/\//i, '').replace(/\/+$/, '');
    const token = String(process.env.DATABRICKS_TOKEN || body.token || '').trim();
    const warehouseId = String(process.env.DATABRICKS_WAREHOUSE_ID || body.warehouseId || '').trim();

    if (!host || !token || !warehouseId) {
      return res.status(200).json({
        ok: false,
        needsConfig: true,
        error: 'Configure DATABRICKS_HOST, DATABRICKS_TOKEN e DATABRICKS_WAREHOUSE_ID nas variáveis de ambiente da Vercel (ou informe na conexão rápida) para sincronizar automaticamente via API.'
      });
    }

    const startDate = /^\d{4}-\d{2}-\d{2}$/.test(String(body.startDate || ''))
      ? String(body.startDate)
      : '2026-11-01';
    const endDate = /^\d{4}-\d{2}-\d{2}$/.test(String(body.endDate || ''))
      ? String(body.endDate)
      : '';
    const tableName = /^[a-zA-Z0-9_.-]+$/.test(String(body.tableName || ''))
      ? String(body.tableName)
      : 'digital_marketing.gold.gold_magento_custom_orders';

    const endDateFilter = endDate ? `\n    AND c.purchase_date < '${endDate}'` : '';

    const statement = `
WITH itens_aprovados AS (
  SELECT
    c.id AS order_id,
    DATE_FORMAT(c.purchase_date, 'yyyy-MM') AS ano_mes,
    UPPER(TRIM(c.coupon_code)) AS cupom,
    c.purchase_date,
    CAST(COALESCE(c.sku_purchased_value, 0) AS DOUBLE) AS valor_item_liquido,
    CAST(COALESCE(c.sku_coupon_discount_amount, 0) AS DOUBLE) AS desconto_item,
    CAST(COALESCE(c.total_purchased_value, 0) AS DOUBLE) AS valor_pedido_fallback,
    CAST(COALESCE(c.coupon_discount_amount, 0) AS DOUBLE) AS desconto_pedido_fallback
  FROM ${tableName} c
  WHERE c.purchase_date >= '${startDate}'${endDateFilter}
    AND NULLIF(TRIM(c.coupon_code), '') IS NOT NULL
    AND LOWER(TRIM(COALESCE(c.status, ''))) IN ('completed', 'confirmed', 'processing')
    AND LOWER(TRIM(COALESCE(c.status_detailed, ''))) NOT IN (
      'holded', 'payment_analyzing', 'awaiting_transfer', 'awaiting_refund',
      'canceled', 'cancelled', 'closed', 'transfer_cancelled',
      'customer_canceled', 'payment_denied', 'awaiting_cancel_on_gerp', 'cancel_failed_on_gerp'
    )
    AND COALESCE(CAST(c.qty_canceled AS DOUBLE), 0) = 0
    AND COALESCE(CAST(c.qty_refunded AS DOUBLE), 0) = 0
    AND COALESCE(CAST(c.qty_returned AS DOUBLE), 0) = 0
),
pedidos_limpos AS (
  SELECT
    order_id,
    ano_mes,
    cupom,
    MIN(purchase_date) AS data_compra,
    CASE WHEN SUM(valor_item_liquido) > 0 THEN SUM(valor_item_liquido) ELSE MAX(valor_pedido_fallback) END AS valor_pedido,
    CASE WHEN SUM(desconto_item) > 0 THEN SUM(desconto_item) ELSE MAX(desconto_pedido_fallback) END AS desconto_pedido
  FROM itens_aprovados
  GROUP BY order_id, ano_mes, cupom
)
SELECT
  ano_mes,
  cupom,
  COUNT(DISTINCT order_id) AS total_pedidos,
  ROUND(SUM(valor_pedido), 2) AS receita_total_reais,
  ROUND(AVG(valor_pedido), 2) AS ticket_medio,
  ROUND(SUM(desconto_pedido), 2) AS desconto_concedido_reais,
  MIN(CAST(data_compra AS STRING)) AS primeiro_pedido,
  MAX(CAST(data_compra AS STRING)) AS ultimo_pedido
FROM pedidos_limpos
GROUP BY ano_mes, cupom
ORDER BY ano_mes DESC, receita_total_reais DESC
LIMIT 5000
`.trim();

    const apiUrl = `https://${host}/api/2.0/sql/statements/`;
    const upstream = await fetch(apiUrl, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${token}`,
        'Content-Type': 'application/json',
        Accept: 'application/json'
      },
      body: JSON.stringify({
        warehouse_id: warehouseId,
        statement,
        wait_timeout: '45s',
        on_wait_timeout: 'CANCEL',
        disposition: 'INLINE',
        format: 'JSON_ARRAY'
      })
    });

    const data = await upstream.json().catch(() => ({}));
    if (!upstream.ok) {
      return res.status(upstream.status).json({
        ok: false,
        error: data?.message || data?.error_code || `Databricks SQL API retornou HTTP ${upstream.status}`
      });
    }

    const state = data?.status?.state;
    if (state !== 'SUCCEEDED') {
      return res.status(502).json({
        ok: false,
        state,
        error: data?.status?.error?.message || `Consulta Databricks finalizou com status: ${state}`
      });
    }

    const cols = (data?.manifest?.schema?.columns || []).map((c) => String(c.name || '').toLowerCase());
    const rowsRaw = data?.result?.data_array || [];
    const idx = (name, fallback) => {
      const i = cols.indexOf(name);
      return i >= 0 ? i : fallback;
    };

    const coupons = rowsRaw.map((r) => {
      const anoMes = String(r[idx('ano_mes', 0)] || '').trim();
      const cupom = String(r[idx('cupom', 1)] || '').trim().toUpperCase();
      const pedidos = Number(r[idx('total_pedidos', 2)] || 0);
      const receita = Number(r[idx('receita_total_reais', 3)] || 0);
      const ticketMedio = Number(r[idx('ticket_medio', 4)] || (pedidos > 0 ? receita / pedidos : 0));
      const desconto = Number(r[idx('desconto_concedido_reais', 5)] || 0);
      const primeiroPedido = r[idx('primeiro_pedido', 6)] ? String(r[idx('primeiro_pedido', 6)]) : '';
      const ultimoPedido = r[idx('ultimo_pedido', 7)] ? String(r[idx('ultimo_pedido', 7)]) : '';
      return {
        anoMes,
        cupom,
        canal: classifyCouponChannel(cupom),
        pedidos,
        receita: Math.round(receita * 100) / 100,
        ticketMedio: Math.round(ticketMedio * 100) / 100,
        desconto: Math.round(desconto * 100) / 100,
        primeiroPedido,
        ultimoPedido
      };
    }).filter((x) => x.cupom);

    return res.status(200).json({
      ok: true,
      syncedAt: new Date().toISOString(),
      startDate,
      endDate,
      count: coupons.length,
      coupons
    });
  } catch (err) {
    return res.status(500).json({ ok: false, error: err.message || 'Erro ao consultar Databricks SQL API' });
  }
};
