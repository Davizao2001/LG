const { LG_USER_AGENT, setCorsHeaders } = require('../lib/lg_engine');

module.exports = async function handler(req, res) {
  setCorsHeaders(res);
  if (req.method === 'OPTIONS') return res.status(204).end();

  const imgUrl = String(req.query?.url || '').trim();
  if (!imgUrl || !imgUrl.startsWith('https://www.lg.com/')) {
    return res.status(400).send('Invalid URL');
  }

  try {
    const upstream = await fetch(imgUrl, {
      headers: {
        'User-Agent': LG_USER_AGENT,
        Referer: 'https://www.lg.com/br/'
      }
    });
    if (!upstream.ok) {
      return res.status(502).send('Image fetch failed');
    }
    const contentType =
      upstream.headers.get('content-type') || (/\.png/i.test(imgUrl) ? 'image/png' : 'image/jpeg');
    const arrayBuffer = await upstream.arrayBuffer();
    res.setHeader('Content-Type', contentType);
    res.setHeader('Cache-Control', 'public, max-age=86400');
    return res.status(200).send(Buffer.from(arrayBuffer));
  } catch (err) {
    return res.status(502).send('Image fetch failed');
  }
};
