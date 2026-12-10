const { LG_USER_AGENT, setCorsHeaders, parseJsonBody } = require('../lib/lg_engine');

function normalizeGoogleSheetsCsvUrl(rawUrl) {
  const clean = String(rawUrl || '').trim();
  if (!clean.startsWith('https://docs.google.com/spreadsheets/')) {
    return '';
  }
  // Link publicado na web (/pub?output=csv ou /pubhtml)
  if (clean.includes('/pub')) {
    if (clean.includes('output=csv')) return clean;
    const sep = clean.includes('?') ? '&' : '?';
    return clean.replace('/pubhtml', '/pub') + `${sep}output=csv`;
  }
  // Link normal (/d/{ID}/edit...) -> /d/{ID}/export?format=csv(&gid=...)
  const mId = clean.match(/\/spreadsheets\/d\/([a-zA-Z0-9_-]+)/);
  if (!mId) return '';
  const mGid = clean.match(/[?#&]gid=(\d+)/);
  const gidPart = mGid ? `&gid=${mGid[1]}` : '';
  return `https://docs.google.com/spreadsheets/d/${mId[1]}/export?format=csv${gidPart}`;
}

module.exports = async function handler(req, res) {
  setCorsHeaders(res);
  if (req.method === 'OPTIONS') return res.status(204).end();
  if (req.method !== 'POST') return res.status(405).json({ ok: false, error: 'Method Not Allowed' });

  try {
    const body = parseJsonBody(req);
    const csvUrl = normalizeGoogleSheetsCsvUrl(body.url);
    if (!csvUrl) {
      return res.status(400).json({
        ok: false,
        error: 'URL inválida. Cole um link do Google Sheets (https://docs.google.com/spreadsheets/d/...).'
      });
    }

    const upstream = await fetch(csvUrl, {
      headers: {
        'User-Agent': LG_USER_AGENT,
        Accept: 'text/csv,text/plain,*/*'
      },
      redirect: 'follow'
    });

    if (!upstream.ok) {
      return res.status(upstream.status).json({
        ok: false,
        error: `Google Sheets retornou HTTP ${upstream.status}. Verifique se o link está compartilhado como "Qualquer pessoa com o link (Leitor)" ou "Publicado na web (CSV)".`
      });
    }

    const ct = String(upstream.headers.get('content-type') || '').toLowerCase();
    const text = await upstream.text();
    if (ct.includes('text/html') || /^\s*<!doctype html|<html/i.test(text)) {
      return res.status(403).json({
        ok: false,
        error: 'O Google Sheets exigiu login (retornou página HTML). Altere o compartilhamento da planilha para "Qualquer pessoa com o link (Leitor)" ou use Arquivo → Compartilhar → Publicar na web (CSV).'
      });
    }

    return res.status(200).json({
      ok: true,
      csvUrl,
      csvText: text
    });
  } catch (err) {
    return res.status(500).json({ ok: false, error: err.message || 'Erro ao buscar CSV do Google Sheets' });
  }
};
