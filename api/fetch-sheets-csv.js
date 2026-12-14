const { LG_USER_AGENT, setCorsHeaders, parseJsonBody } = require('../lib/lg_engine');

function normalizeRemoteSheetUrl(rawUrl) {
  const clean = String(rawUrl || '').trim();
  if (!clean) return { kind: '', url: '' };

  let parsed;
  try {
    parsed = new URL(clean);
  } catch {
    return { kind: '', url: '' };
  }
  if (parsed.protocol !== 'https:') {
    return { kind: '', url: '' };
  }

  const host = parsed.hostname.toLowerCase();

  // 1) Google Sheets
  if (host === 'docs.google.com' && parsed.pathname.startsWith('/spreadsheets/')) {
    if (clean.includes('/pub')) {
      if (clean.includes('output=csv')) return { kind: 'google_sheets', url: clean };
      const sep = clean.includes('?') ? '&' : '?';
      return { kind: 'google_sheets', url: clean.replace('/pubhtml', '/pub') + `${sep}output=csv` };
    }
    const mId = clean.match(/\/spreadsheets\/d\/([a-zA-Z0-9_-]+)/);
    if (!mId) return { kind: '', url: '' };
    const mGid = clean.match(/[?#&]gid=(\d+)/);
    const gidPart = mGid ? `&gid=${mGid[1]}` : '';
    return {
      kind: 'google_sheets',
      url: `https://docs.google.com/spreadsheets/d/${mId[1]}/export?format=csv${gidPart}`
    };
  }

  // 2) SharePoint / OneDrive for Business (*.sharepoint.com, 1drv.ms, onedrive.live.com)
  if (host.endsWith('.sharepoint.com') || host === '1drv.ms' || host.endsWith('.onedrive.live.com') || host === 'onedrive.live.com') {
    const u = new URL(clean);
    if (host.endsWith('.sharepoint.com')) {
      // Remove parâmetros de visualização web do Office Online (web=1) e força download direto
      u.searchParams.delete('web');
      u.searchParams.set('download', '1');
    } else if (host.includes('onedrive.live.com')) {
      u.searchParams.set('download', '1');
    }
    return { kind: 'sharepoint', url: u.toString() };
  }

  return { kind: '', url: '' };
}

module.exports = async function handler(req, res) {
  setCorsHeaders(res);
  if (req.method === 'OPTIONS') return res.status(204).end();
  if (req.method !== 'POST') return res.status(405).json({ ok: false, error: 'Method Not Allowed' });

  try {
    const body = parseJsonBody(req);
    const normalized = normalizeRemoteSheetUrl(body.url);
    if (!normalized.url) {
      return res.status(400).json({
        ok: false,
        error:
          'URL inválida. Cole um link do Google Sheets (docs.google.com/spreadsheets/...) ou do SharePoint / OneDrive (*.sharepoint.com/...).'
      });
    }

    const upstream = await fetch(normalized.url, {
      headers: {
        'User-Agent': LG_USER_AGENT,
        Accept:
          'text/csv,text/plain,application/vnd.openxmlformats-officedocument.spreadsheetml.sheet,application/vnd.ms-excel,application/octet-stream,*/*'
      },
      redirect: 'follow'
    });

    const finalUrl = String(upstream.url || normalized.url);
    const ct = String(upstream.headers.get('content-type') || '').toLowerCase();
    const isAuthRedirect =
      /login\.microsoftonline\.com|login\.live\.com|accounts\.google\.com|\/_forms\/default\.aspx/i.test(finalUrl);

    if (isAuthRedirect || upstream.status === 401 || upstream.status === 403) {
      const msg =
        normalized.kind === 'sharepoint'
          ? 'Este link do SharePoint exige login corporativo da Microsoft/LG (SSO). Como o servidor da Vercel acessa o link por fora, ele não tem sua sessão logada. Use uma das opções rápidas: (1) Arraste o arquivo .xlsx/.csv da sua pasta sincronizada do OneDrive direto para o painel, ou (2) Copie a tabela no SharePoint e clique em "📋 Colar do GA4".'
          : 'O Google Sheets exigiu login. Altere o compartilhamento da planilha para "Qualquer pessoa com o link (Leitor)" ou use Arquivo → Compartilhar → Publicar na web (CSV).';
      return res.status(403).json({
        ok: false,
        requiresLogin: true,
        sourceKind: normalized.kind,
        error: msg
      });
    }

    if (!upstream.ok) {
      return res.status(upstream.status).json({
        ok: false,
        sourceKind: normalized.kind,
        error: `A origem (${normalized.kind === 'sharepoint' ? 'SharePoint' : 'Google Sheets'}) retornou HTTP ${upstream.status}. Verifique se o link está compartilhado como "Qualquer pessoa com o link (Leitor)".`
      });
    }

    const arrBuf = await upstream.arrayBuffer();
    const buf = Buffer.from(arrBuf);
    if (!buf.length) {
      return res.status(422).json({ ok: false, error: 'O arquivo retornado está vazio.' });
    }

    // Detecta XLSX/ZIP (assinatura PK\x03\x04) ou XLS antigo (D0 CF 11 E0)
    const isZipXlsx = buf.length >= 4 && buf[0] === 0x50 && buf[1] === 0x4b && buf[2] === 0x03 && buf[3] === 0x04;
    const isOleXls = buf.length >= 4 && buf[0] === 0xd0 && buf[1] === 0xcf && buf[2] === 0x11 && buf[3] === 0xe0;
    const isExcelMime = ct.includes('spreadsheetml') || ct.includes('ms-excel');

    if (isZipXlsx || isOleXls || isExcelMime) {
      return res.status(200).json({
        ok: true,
        sourceKind: normalized.kind,
        fileType: 'xlsx',
        downloadUrl: normalized.url,
        fileBase64: buf.toString('base64')
      });
    }

    const text = buf.toString('utf8');
    if (ct.includes('text/html') || /^\s*<!doctype html|<html/i.test(text.slice(0, 600))) {
      const msg =
        normalized.kind === 'sharepoint'
          ? 'O SharePoint retornou uma página HTML (login corporativo LG ou visualizador web) em vez do arquivo. Arraste o .xlsx/.csv da sua pasta sincronizada do OneDrive ou use "📋 Colar do GA4".'
          : 'O Google Sheets exigiu login (retornou página HTML). Altere o compartilhamento para "Qualquer pessoa com o link (Leitor)" ou publique na web como CSV.';
      return res.status(403).json({
        ok: false,
        requiresLogin: true,
        sourceKind: normalized.kind,
        error: msg
      });
    }

    return res.status(200).json({
      ok: true,
      sourceKind: normalized.kind,
      fileType: 'csv',
      csvUrl: normalized.url,
      csvText: text
    });
  } catch (err) {
    return res.status(500).json({ ok: false, error: err.message || 'Erro ao buscar planilha remota' });
  }
};
