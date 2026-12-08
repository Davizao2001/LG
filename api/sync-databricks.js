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
    const tableName = /^[a-zA-Z0-9_.-]+$/.test(String(body.tableName || ''))
      ? String(body.tableName)
      : 'digital_marketing.gold.gold_magento_custom_orders';

    const statement = `
SELECT
  COALESCE(NULLIF(UPPER(TRIM(c.coupon_code)), ''), 'SEM_CUPOM_LINK_WPP') AS cupom,
  COUNT(DISTINCT c.order_id) AS total_pedidos,
  ROUND(SUM(CAST(c.base_grand_total AS DOUBLE)), 2) AS receita_total_reais,
  ROUND(AVG(CAST(c.base_grand_total AS DOUBLE)), 2) AS ticket_medio,
  MIN(CAST(c.created_at AS STRING)) AS primeiro_pedido,
  MAX(CAST(c.created_at AS STRING)) AS ultimo_pedido
FROM ${tableName} c
WHERE c.created_at >= '${startDate}'
  AND (
    NULLIF(TRIM(c.coupon_code), '') IS NOT NULL
    OR LOWER(TRIM(c.utm_source)) IN ('wpp', 'whatsapp', 'whatsapp_business')
    OR LOWER(TRIM(c.utm_medium)) = 'sfmc'
    OR LOWER(TRIM(c.utm_campaign)) LIKE '%_wpp_business%'
  )
GROUP BY COALESCE(NULLIF(UPPER(TRIM(c.coupon_code)), ''), 'SEM_CUPOM_LINK_WPP')
ORDER BY receita_total_reais DESC
LIMIT 500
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
      const cupom = String(r[idx('cupom', 0)] || '').trim().toUpperCase();
      const pedidos = Number(r[idx('total_pedidos', 1)] || 0);
      const receita = Number(r[idx('receita_total_reais', 2)] || 0);
      const ticketMedio = Number(r[idx('ticket_medio', 3)] || (pedidos > 0 ? receita / pedidos : 0));
      const primeiroPedido = r[idx('primeiro_pedido', 4)] ? String(r[idx('primeiro_pedido', 4)]) : '';
      const ultimoPedido = r[idx('ultimo_pedido', 5)] ? String(r[idx('ultimo_pedido', 5)]) : '';
      return {
        cupom,
        canal: classifyCouponChannel(cupom),
        pedidos,
        receita: Math.round(receita * 100) / 100,
        ticketMedio: Math.round(ticketMedio * 100) / 100,
        primeiroPedido,
        ultimoPedido
      };
    }).filter((x) => x.cupom);

    return res.status(200).json({
      ok: true,
      syncedAt: new Date().toISOString(),
      startDate,
      count: coupons.length,
      coupons
    });
  } catch (err) {
    return res.status(500).json({ ok: false, error: err.message || 'Erro ao consultar Databricks SQL API' });
  }
};
