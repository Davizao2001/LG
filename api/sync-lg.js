const { setCorsHeaders, parseJsonBody, queryLgCoveoSkus } = require('../lib/lg_engine');

module.exports = async function handler(req, res) {
  setCorsHeaders(res);
  if (req.method === 'OPTIONS') return res.status(204).end();
  if (req.method !== 'POST') return res.status(405).json({ ok: false, error: 'Method Not Allowed' });

  try {
    const body = parseJsonBody(req);
    const skus = Array.isArray(body.skus) ? body.skus : [];
    const profiles = await queryLgCoveoSkus(skus);
    return res.status(200).json({
      ok: true,
      count: Object.keys(profiles).length,
      profiles
    });
  } catch (err) {
    return res.status(500).json({ ok: false, error: err.message || 'Erro ao sincronizar com LG.com' });
  }
};
