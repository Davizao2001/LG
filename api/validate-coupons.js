const { setCorsHeaders, parseJsonBody, validateLgCouponsLive } = require('../lib/lg_engine');

module.exports = async function handler(req, res) {
  setCorsHeaders(res);
  if (req.method === 'OPTIONS') return res.status(204).end();
  if (req.method !== 'POST') return res.status(405).json({ ok: false, error: 'Method Not Allowed' });

  try {
    const body = parseJsonBody(req);
    const result = await validateLgCouponsLive({
      coupons: Array.isArray(body.coupons) ? body.coupons : [],
      skus: Array.isArray(body.skus) ? body.skus : [],
      customSkus: Array.isArray(body.customSkus) ? body.customSkus : [],
      categoryScope: body.categoryScope || 'ALL_FAST',
      forceNewCart: body.forceNewCart === true
    });
    return res.status(200).json(result);
  } catch (err) {
    return res.status(500).json({ ok: false, error: err.message || 'Erro ao validar cupons no Magento' });
  }
};
