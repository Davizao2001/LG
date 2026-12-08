const { setCorsHeaders, parseJsonBody, buildBestDealsVitrineLive } = require('../lib/lg_engine');

module.exports = async function handler(req, res) {
  setCorsHeaders(res);
  if (req.method === 'OPTIONS') return res.status(204).end();
  if (req.method !== 'POST' && req.method !== 'GET') {
    return res.status(405).json({ ok: false, error: 'Method Not Allowed' });
  }

  try {
    const body = req.method === 'POST' ? parseJsonBody(req) : {};
    const result = await buildBestDealsVitrineLive({
      verifyMagento: body.verifyMagento !== false,
      channelScope: body.channelScope || 'ALL_PUBLIC',
      forceRefresh: body.forceRefresh === true
    });
    return res.status(200).json(result);
  } catch (err) {
    return res.status(500).json({ ok: false, error: err.message || 'Erro ao montar Vitrine de Melhores Ofertas' });
  }
};
