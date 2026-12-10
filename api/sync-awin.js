const { setCorsHeaders, parseJsonBody } = require('../lib/lg_engine');

module.exports = async function handler(req, res) {
  setCorsHeaders(res);
  if (req.method === 'OPTIONS') return res.status(204).end();

  try {
    const body = parseJsonBody(req);
    const advId = String(process.env.AWIN_ADVERTISER_ID || body.advId || '33061').trim();
    const token = String(process.env.AWIN_API_TOKEN || body.token || '').trim();
    if (!token) {
      return res.status(200).json({
        ok: false,
        error: 'Token AWIN_API_TOKEN não configurado nas variáveis de ambiente da Vercel. Exporte o CSV do Databricks/Awin e arraste direto para o painel.'
      });
    }

    const now = new Date();
    const endDate = body.endDate || now.toISOString().slice(0, 10);
    const thirtyDaysAgo = new Date(now.getTime() - 30 * 24 * 60 * 60 * 1000).toISOString().slice(0, 10);
    const startDate = body.startDate || thirtyDaysAgo;

    const url = `https://api.awin.com/advertisers/${encodeURIComponent(
      advId
    )}/transactions/?startDate=${encodeURIComponent(
      startDate
    )}T00:00:00&endDate=${encodeURIComponent(
      endDate
    )}T23:59:59&timezone=America/Sao_Paulo&dateType=transaction`;

    const upstream = await fetch(url, {
      headers: { Authorization: `Bearer ${token}`, Accept: 'application/json' }
    });

    if (!upstream.ok) {
      const txt = await upstream.text();
      return res.status(upstream.status).json({
        ok: false,
        error: `Awin API retornou HTTP ${upstream.status}: ${txt.slice(0, 200)}`
      });
    }

    const data = await upstream.json();
    return res.status(200).json({
      ok: true,
      startDate,
      endDate,
      count: Array.isArray(data) ? data.length : 0,
      transactions: Array.isArray(data) ? data : []
    });
  } catch (err) {
    return res.status(500).json({ ok: false, error: err.message || 'Erro ao consultar Awin API' });
  }
};
