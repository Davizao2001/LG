const masterCatalogJson = require('../catalogo_cupons_novembro_all_bus.json');

const LG_USER_AGENT =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
const COVEO_TOKEN_URL = 'https://www.lg.com/ncms/latam/api/v1/coveo/token';
const COVEO_SEARCH_URL =
  'https://lgcorporationproduction0fxcu0qx.org.coveo.com/rest/search/v2?organizationId=lgcorporationproduction0fxcu0qx';
const LG_GRAPHQL_URL = 'https://www.lg.com/api/graphql';

let _masterCouponsCache = null;
let _coveoTokenCache = { token: '', fetchedAt: 0 };
let _fullStoreCatalogCache = {
  fetchedAt: 0,
  items: [],
  allByDashSku: {},
  allByModelCode: {},
  coveoTaggedCoupons: {}
};
const _scopeCartsCache = new Map();

function setCorsHeaders(res) {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type, Authorization');
  res.setHeader('Cache-Control', 'no-store');
}

function parseJsonBody(req) {
  if (!req.body) return {};
  if (typeof req.body === 'object') return req.body;
  try {
    return JSON.parse(String(req.body));
  } catch (e) {
    return {};
  }
}

function getMasterCouponsCatalog() {
  if (_masterCouponsCache) return _masterCouponsCache;

  const couponsByCode = {};
  const skusByDash = {};
  const skusByModel = {};
  const parsed = masterCatalogJson || {};

  if (parsed && parsed.coupons) {
    for (const [key, cObj] of Object.entries(parsed.coupons)) {
      const codeUp = String(cObj.code || key).trim().toUpperCase();
      if (!codeUp) continue;
      couponsByCode[codeUp] = {
        code: codeUp,
        group: String(cObj.group || ''),
        partner: String(cObj.partner || ''),
        discountPct: Number(cObj.discountPct || 0),
        skus: Array.isArray(cObj.skus)
          ? cObj.skus.map((s) => String(s).trim().toUpperCase()).filter(Boolean)
          : [],
        bus: Array.isArray(cObj.bus)
          ? cObj.bus.map((b) => String(b).trim()).filter(Boolean)
          : []
      };
    }
  }

  if (parsed && parsed.skus) {
    for (const [key, sObj] of Object.entries(parsed.skus)) {
      const sKey = String(sObj.sku || key).trim().toUpperCase();
      if (!sKey) continue;
      const mKey = sKey.split('.')[0];
      const entry = {
        sku: sKey,
        modelCode: mKey,
        bu: String(sObj.bu || ''),
        pf: String(sObj.pf || ''),
        series: String(sObj.series || ''),
        status: String(sObj.status || ''),
        classification: String(sObj.classification || ''),
        discounts: sObj.discounts || {},
        coupons: Array.isArray(sObj.coupons)
          ? sObj.coupons.map((c) => String(c).trim().toUpperCase()).filter(Boolean)
          : []
      };
      skusByDash[sKey] = entry;
      if (!skusByModel[mKey]) skusByModel[mKey] = entry;
    }
  }

  _masterCouponsCache = {
    rawObj: parsed,
    couponsByCode,
    skusByDash,
    skusByModel
  };
  return _masterCouponsCache;
}

function resolveLgDashboardSigla(raw) {
  const lv1 = String(raw.ec_classification_flag_lv_1 || '').toUpperCase().trim();
  const lv2 = String(raw.ec_classification_flag_lv_2 || '').toUpperCase().trim();
  const lv3 = String(raw.ec_classification_flag_lv_3 || '').toUpperCase().trim();
  const bu2 = String(raw.ec_bu_name_2 || '').toUpperCase().trim();
  const bu3 = String(raw.ec_bu_name_3 || '').toUpperCase().trim();
  const catEn = String(raw.ec_category_eng_name || '').toUpperCase().trim();
  const primary = `${lv1} | ${lv2} | ${lv3} | ${bu2} | ${bu3} | ${catEn}`;

  if (
    bu2 === 'ID' ||
    ['COMMERCIAL TV', 'DIGITAL SIGNAGE', 'SIGNAGE'].includes(bu3) ||
    /HOTEL TV|DIGITAL SIGNAGE|VIDEO CONFERENCING|DIGITAL BOARD/.test(catEn)
  ) {
    return 'b2b';
  }

  if (bu3 === 'TV' || lv3 === 'TV') return 'ltv';
  if (
    ['SOUNDBAR', 'BLUETOOTH SPEAKER', 'SOUNDBAR & SPEAKER', 'HI-FI SYSTEM'].includes(bu3) ||
    ['SOUNDBAR', 'BLUETOOTH SPEAKER', 'SOUNDBAR & SPEAKER'].includes(lv3)
  ) {
    return 'av';
  }
  if (bu3 === 'MONITOR' || lv3 === 'MONITOR') return 'mnt';
  if (bu3 === 'PROJECTORS' || lv3 === 'PROJECTORS' || /PROJECTOR|PROJETOR|CINEBEAM/.test(primary)) {
    return 'proj';
  }
  if (bu3 === 'AIR PURIFIER' || bu2 === 'AIR CARE' || /AIR PURIFIER|AIR CARE|PURIFICADOR/.test(primary)) {
    return 'aircare';
  }
  if (bu3 === 'REFRIGERATOR' || lv3 === 'REFRIGERATOR' || /REFRIGERATOR|FREEZER|GELADEIRA/.test(primary)) {
    return 'ref';
  }
  if (['WASHER & DRYER', 'STYLER'].includes(bu3) || /WASHING|STYLER|LAVADORA/.test(catEn)) {
    return 'wm';
  }
  if (bu3 === 'COOKING APPLIANCE' || /MICROWAVE|COOK|FORNO|MICRO-ONDAS/.test(catEn)) {
    return 'cooking';
  }

  if (bu2 === 'RESIDENTIAL AIR CONDITIONER') {
    if (/ACCESSORY/.test(bu3)) return 'acc';
    if (/COMERCIAL LEVE/.test(catEn) && !/INVERTER|WALL|PORTABLE/.test(bu3)) return 'sac';
    return 'rac';
  }
  if (
    bu2 === 'COMMERCIAL AIR CONDITIONER' ||
    /SYSTEM AIR CONDITION|COMMERCIAL AIR|COMERCIAL LEVE|VRF|CHILLER|CASSETE/.test(primary)
  ) {
    return 'sac';
  }

  if (/SOUNDBAR|HOME AUDIO|BLUETOOTH SPEAKER|HI-FI|XBOOM|AUDIO/.test(catEn) && !/TVS/.test(catEn)) {
    return 'av';
  }
  if (/\bTV\b|TELEVISION|OLED|QNED|NANOCELL|UHD|TVS\b/.test(primary)) return 'ltv';
  if (/PORTABLE AIR|RESIDENTIAL AIR CONDITION|AIR CONDITION|ARES-CONDICIONADOS/.test(primary)) return 'rac';
  if (/ACCESSOR/.test(primary)) return 'acc';
  return 'other';
}

function getLgBuLabelFromCode(buCode, fallbackSigla = '') {
  switch (String(buCode || '').toUpperCase()) {
    case 'IT':
      return 'IT · Monitores (MNT)';
    case 'TV':
      return 'TV · Smart TVs (LTV)';
    case 'AV':
      return 'AV · Áudio & Soundbars';
    case 'REF':
      return 'REF · Geladeiras';
    case 'W/M':
    case 'WM':
      return 'W/M · Lavadoras & Lava e Seca';
    case 'COOKING':
      return 'Cooking · Micro-ondas & Fornos';
    case 'RAC':
      return 'RAC · Ar Residencial';
    case 'SAC':
      return 'SAC · Ar Comercial';
  }
  switch (fallbackSigla) {
    case 'ltv':
      return 'TV · Smart TVs (LTV)';
    case 'rac':
      return 'RAC · Ar Residencial';
    case 'sac':
      return 'SAC · Ar Comercial';
    case 'mnt':
      return 'IT · Monitores (MNT)';
    case 'ref':
      return 'REF · Geladeiras';
    case 'wm':
      return 'W/M · Lavadoras & Lava e Seca';
    case 'av':
      return 'AV · Áudio & Soundbars';
    case 'cooking':
      return 'Cooking · Micro-ondas & Cozinha';
    case 'aircare':
      return 'AirCare · Purificadores';
    case 'proj':
      return 'Projetores & Telas';
    default:
      return 'Outros LG';
  }
}

async function getCoveoToken(forceRefresh = false) {
  const now = Date.now();
  if (!forceRefresh && _coveoTokenCache.token && now - _coveoTokenCache.fetchedAt < 10 * 60 * 1000) {
    return _coveoTokenCache.token;
  }
  const resp = await fetch(COVEO_TOKEN_URL, {
    method: 'GET',
    headers: {
      'User-Agent': LG_USER_AGENT,
      Accept: 'application/json, text/plain, */*',
      'Accept-Language': 'pt-BR,pt;q=0.9,en-US;q=0.8',
      'X-Lge-LocaleCode': 'BR',
      Referer: 'https://www.lg.com/br/'
    }
  });
  const text = await resp.text();
  let data;
  try {
    data = JSON.parse(text);
  } catch (e) {
    throw new Error(`Falha ao obter token Coveo da LG.com/br (HTTP ${resp.status})`);
  }
  if (!data || !data.token) {
    throw new Error('Token Coveo vazio retornado pela LG.com/br');
  }
  _coveoTokenCache = { token: data.token, fetchedAt: now };
  return data.token;
}

async function lgGraphqlRequest(query, variables = null) {
  const payload = { query };
  if (variables !== null) payload.variables = variables;

  try {
    const resp = await fetch(LG_GRAPHQL_URL, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Accept: 'application/json',
        'Accept-Language': 'pt-BR,pt;q=0.9,en-US;q=0.8',
        'User-Agent': LG_USER_AGENT,
        Store: 'br',
        'X-Lge-LocaleCode': 'BR',
        Origin: 'https://www.lg.com',
        Referer: 'https://www.lg.com/br/cart/'
      },
      body: JSON.stringify(payload)
    });
    const text = await resp.text();
    if (!text) return null;
    return JSON.parse(text);
  } catch (e) {
    return null;
  }
}

function round2(n) {
  return Math.round((Number(n) + Number.EPSILON) * 100) / 100;
}

async function queryLgCoveoSkus(skuList) {
  const token = await getCoveoToken();
  const cleanSkus = Array.from(
    new Set((skuList || []).map((s) => String(s || '').trim()).filter(Boolean))
  );
  const modelCodes = Array.from(
    new Set(cleanSkus.map((s) => s.split('.')[0].trim().toUpperCase()).filter(Boolean))
  );

  const chunks = [];
  for (let i = 0; i < modelCodes.length; i += 30) {
    chunks.push(modelCodes.slice(i, i + 30));
  }

  const byModel = {};
  const bySkuPrefix = {};

  const chunkResponses = await Promise.all(
    chunks.map(async (chunk) => {
      const inList = chunk.map((m) => `"${m}"`).join(',');
      const body = {
        searchHub: 'BR-B2C-Search',
        aq: `@ec_sales_model_code==(${inList}) NOT @ec_bundle_model_flag=="Y"`,
        numberOfResults: 80,
        fieldsToInclude: [
          'ec_sku',
          'ec_sales_model_code',
          'ec_price',
          'ec_cheaper_price',
          'ec_cheaper_percent',
          'ec_original_price',
          'ec_stock_status',
          'ec_large_image_addr',
          'ec_model_url_path',
          'ec_intro_text',
          'ec_classification_flag_lv_1',
          'ec_classification_flag_lv_2',
          'ec_classification_flag_lv_3',
          'ec_bu_name_2',
          'ec_bu_name_3',
          'ec_category_eng_name'
        ]
      };
      const r = await fetch(COVEO_SEARCH_URL, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${token}`
        },
        body: JSON.stringify(body)
      });
      return r.json();
    })
  );

  for (const parsed of chunkResponses) {
    for (const r of parsed?.results || []) {
      const raw = r.raw;
      if (!raw) continue;
      raw._title = r.title;
      const mc = String(raw.ec_sales_model_code || '').toUpperCase();
      const ecSku = String(raw.ec_sku || '').toUpperCase();
      if (mc && (!byModel[mc] || raw.ec_stock_status === 'IN_STOCK')) byModel[mc] = raw;
      if (ecSku) {
        const parts = ecSku.split('.');
        if (parts.length >= 2) {
          const pref = `${parts[0]}.${parts[1]}`;
          if (!bySkuPrefix[pref] || raw.ec_stock_status === 'IN_STOCK') bySkuPrefix[pref] = raw;
        }
      }
    }
  }

  const resultMap = {};
  for (const skuKey of cleanSkus) {
    const skuUp = skuKey.toUpperCase();
    const mc = skuUp.split('.')[0];
    const raw = bySkuPrefix[skuUp] || byModel[mc] || null;
    if (!raw) continue;

    const pixPctNum = parseFloat(String(raw.ec_cheaper_percent || '0').replace(',', '.')) || 0;
    const pixDec = pixPctNum > 0 && pixPctNum < 50 ? Math.round((pixPctNum / 100) * 10000) / 10000 : 0.05;
    const ecPrice = Number(raw.ec_price || 0);
    const ecCheaper = Number(raw.ec_cheaper_price || 0);

    let preco12x = 0;
    if (ecPrice > 0 && ecPrice - ecCheaper > 0.05) {
      preco12x = round2(ecPrice);
    }
    if (preco12x <= 0 && raw.ec_intro_text) {
      const mIntro = String(raw.ec_intro_text).match(/R\$\s*([0-9.]+,[0-9]{2})/);
      if (mIntro) {
        preco12x = parseFloat(mIntro[1].replace(/\./g, '').replace(',', '.')) || 0;
      }
    }
    if (preco12x <= 0) {
      if (ecCheaper > 0 && pixDec > 0) preco12x = round2(ecCheaper / (1 - pixDec));
      else if (ecPrice > 0) preco12x = round2(ecPrice);
    }

    let imgUrl = '';
    if (raw.ec_large_image_addr) {
      const addr = String(raw.ec_large_image_addr);
      if (addr.startsWith('http')) imgUrl = addr;
      else if (addr.startsWith('/content/')) imgUrl = `https://www.lg.com${addr}`;
      else imgUrl = `https://www.lg.com/content/dam/channel/wcms${addr}`;
    }

    if (preco12x > 0) {
      resultMap[skuKey] = {
        nome: raw._title ? String(raw._title) : skuKey,
        precoSite: preco12x,
        pixSite: pixDec,
        precoPixSite: round2(ecCheaper),
        stockStatus: String(raw.ec_stock_status) === 'IN_STOCK' ? 'IN_STOCK' : 'OUT_OF_STOCK',
        imageUrl: imgUrl,
        pageUrl: raw.ec_model_url_path ? `https://www.lg.com${raw.ec_model_url_path}` : '',
        sigla: resolveLgDashboardSigla(raw),
        fullEcSku: String(raw.ec_sku || '')
      };
    }
  }

  return resultMap;
}

async function getLgFullStoreCatalog(forceRefresh = false) {
  const master = getMasterCouponsCatalog();
  const now = Date.now();
  const ageMin = (now - _fullStoreCatalogCache.fetchedAt) / 60000;

  if (forceRefresh || ageMin >= 12 || _fullStoreCatalogCache.items.length === 0) {
    const token = await getCoveoToken(forceRefresh);
    const body = {
      searchHub: 'BR-B2C-Search',
      aq: '@ec_price>0 NOT @ec_bundle_model_flag=="Y" NOT @ec_category_eng_name="Parts" NOT @ec_category_eng_name="Pecas" NOT @ec_category_eng_name="Accessories"',
      numberOfResults: 600,
      fieldsToInclude: [
        'ec_sku',
        'ec_sales_model_code',
        'ec_price',
        'ec_cheaper_price',
        'ec_cheaper_percent',
        'ec_original_price',
        'ec_stock_status',
        'ec_large_image_addr',
        'ec_model_url_path',
        'ec_intro_text',
        'ec_classification_flag_lv_1',
        'ec_classification_flag_lv_2',
        'ec_classification_flag_lv_3',
        'ec_bu_name_2',
        'ec_bu_name_3',
        'ec_category_eng_name',
        'ec_product_tag1',
        'ec_product_tag2',
        'ec_product_tag2_end_day',
        'ec_promotion_text'
      ]
    };

    const resp = await fetch(COVEO_SEARCH_URL, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${token}`
      },
      body: JSON.stringify(body)
    });
    const parsed = await resp.json();

    const seenCartSkus = new Set();
    const catalogItems = [];
    const allByDashSku = {};
    const allByModelCode = {};
    const coveoTaggedCoupons = {};

    for (const r of parsed?.results || []) {
      const raw = r.raw;
      if (!raw) continue;
      const fullEcSku = String(raw.ec_sku || '').trim().toUpperCase();
      if (!fullEcSku) continue;
      const cartSku = fullEcSku.replace(/\.C$/, '');
      const stockSt = String(raw.ec_stock_status) === 'IN_STOCK' ? 'IN_STOCK' : 'OUT_OF_STOCK';

      const parts = fullEcSku.split('.');
      const dashSku = parts.length >= 2 ? `${parts[0]}.${parts[1]}` : fullEcSku;
      const modelCode = String(raw.ec_sales_model_code || parts[0]).toUpperCase();

      if (parts.length >= 2 && /^(S40T|S70TY|S60TR|S90TY|S95TR|SH5A)$/.test(parts[1])) continue;

      const pixPctNum = parseFloat(String(raw.ec_cheaper_percent || '0').replace(',', '.')) || 0;
      const pixDec = pixPctNum > 0 && pixPctNum < 50 ? Math.round((pixPctNum / 100) * 10000) / 10000 : 0.05;
      const ecPrice = Number(raw.ec_price || 0);
      const ecCheaper = Number(raw.ec_cheaper_price || 0);
      if (ecPrice <= 0 && ecCheaper <= 0) continue;

      const preco12x =
        ecPrice > 0 && ecPrice - ecCheaper > 0.05
          ? round2(ecPrice)
          : ecCheaper > 0 && pixDec > 0
          ? round2(ecCheaper / (1 - pixDec))
          : round2(ecPrice);

      let sigla = resolveLgDashboardSigla(raw);
      if (sigla === 'b2b' || sigla === 'acc') continue;

      const sheetMeta = master.skusByDash[dashSku] || master.skusByModel[modelCode] || null;
      let buCode = 'OUTROS';
      if (sheetMeta && sheetMeta.bu) {
        buCode = String(sheetMeta.bu);
        const buUp = buCode.toUpperCase();
        if (buUp === 'IT') sigla = 'mnt';
        else if (buUp === 'TV') sigla = 'ltv';
        else if (buUp === 'AV') sigla = 'av';
        else if (buUp === 'REF') sigla = 'ref';
        else if (buUp === 'W/M') sigla = 'wm';
        else if (buUp === 'COOKING') sigla = 'cooking';
        else if (buUp === 'RAC') sigla = 'rac';
        else if (buUp === 'SAC') sigla = 'sac';
      } else {
        const mapSigla = {
          mnt: 'IT',
          ltv: 'TV',
          av: 'AV',
          ref: 'REF',
          wm: 'W/M',
          cooking: 'Cooking',
          rac: 'RAC',
          sac: 'SAC',
          aircare: 'AirCare',
          proj: 'PROJ'
        };
        buCode = mapSigla[sigla] || 'OUTROS';
      }

      const catLabel = getLgBuLabelFromCode(buCode, sigla);
      const rawTag2 = raw.ec_product_tag2 ? String(raw.ec_product_tag2).trim().toUpperCase() : '';
      let coveoCouponTag = '';
      if (/^[A-Z0-9_-]{4,25}$/.test(rawTag2) && !/^(12X|NOVO|EXCLUSIVO|COMBO|PROMO|BLACK|CUPOM)/.test(rawTag2)) {
        coveoCouponTag = rawTag2;
      } else if (/^CUPOM[A-Z0-9]+$/.test(rawTag2)) {
        coveoCouponTag = rawTag2;
      }

      let imgUrl = '';
      if (raw.ec_large_image_addr) {
        const addr = String(raw.ec_large_image_addr);
        if (addr.startsWith('http')) imgUrl = addr;
        else if (addr.startsWith('/content/')) imgUrl = `https://www.lg.com${addr}`;
        else imgUrl = `https://www.lg.com/content/dam/channel/wcms${addr}`;
      }
      const ecOrig = Number(raw.ec_original_price || 0);
      const precoOriginal = ecOrig > preco12x ? round2(ecOrig) : preco12x;

      const itemObj = {
        fullEcSku,
        cartSku,
        dashSku,
        modelCode,
        nome: r.title ? String(r.title) : dashSku,
        sigla,
        bu: buCode,
        pf: sheetMeta ? String(sheetMeta.pf || '') : '',
        series: sheetMeta ? String(sheetMeta.series || '') : '',
        inMasterSheet: Boolean(sheetMeta),
        mappedCoupons: sheetMeta ? sheetMeta.coupons : [],
        coveoCouponTag,
        coveoTagEndDay: raw.ec_product_tag2_end_day ? String(raw.ec_product_tag2_end_day) : '',
        categoria: catLabel,
        stockStatus: stockSt,
        precoOriginal,
        preco12x,
        pixDec,
        precoPix: round2(ecCheaper),
        imageUrl: imgUrl,
        pageUrl: raw.ec_model_url_path ? `https://www.lg.com${raw.ec_model_url_path}` : 'https://www.lg.com/br/'
      };

      if (coveoCouponTag) {
        if (!coveoTaggedCoupons[coveoCouponTag]) coveoTaggedCoupons[coveoCouponTag] = [];
        if (!coveoTaggedCoupons[coveoCouponTag].some((x) => x.dashSku === dashSku)) {
          coveoTaggedCoupons[coveoCouponTag].push(itemObj);
        }
      }

      if (!allByDashSku[dashSku] || stockSt === 'IN_STOCK') allByDashSku[dashSku] = itemObj;
      if (!allByModelCode[modelCode] || stockSt === 'IN_STOCK') allByModelCode[modelCode] = itemObj;

      if (stockSt === 'IN_STOCK' && !seenCartSkus.has(cartSku)) {
        seenCartSkus.add(cartSku);
        catalogItems.push(itemObj);
      }
    }

    _fullStoreCatalogCache = {
      fetchedAt: now,
      items: catalogItems,
      allByDashSku,
      allByModelCode,
      coveoTaggedCoupons
    };
  }

  return _fullStoreCatalogCache.items;
}

function itemMatchesScope(item, scope) {
  switch (scope) {
    case 'IT':
    case 'MNT':
      return item.bu === 'IT' || item.sigla === 'mnt';
    case 'TV':
    case 'LTV':
      return item.bu === 'TV' || item.sigla === 'ltv';
    case 'AV':
      return item.bu === 'AV' || item.sigla === 'av';
    case 'REF':
      return item.bu === 'REF' || item.sigla === 'ref';
    case 'WM':
    case 'W/M':
      return item.bu === 'W/M' || item.sigla === 'wm';
    case 'COOKING':
      return item.bu === 'Cooking' || item.sigla === 'cooking';
    case 'RAC':
      return item.bu === 'RAC' || item.sigla === 'rac';
    case 'SAC':
      return item.bu === 'SAC' || item.sigla === 'sac';
    case 'AIRCARE':
      return item.sigla === 'aircare';
    case 'PROJ':
      return item.sigla === 'proj';
    case 'ALL_PLANILHA':
      return item.inMasterSheet === true;
    default:
      return true;
  }
}

async function selectLgCatalogForScope(categoryScope, customSkusList, panelSkusList, forceRefresh = false) {
  const allItems = await getLgFullStoreCatalog(forceRefresh);
  const scope = categoryScope ? String(categoryScope).trim().toUpperCase() : 'ALL_FAST';

  const cleanCustom = (customSkusList || [])
    .map((s) => String(s || '').trim().toUpperCase().replace(/^BR\./, ''))
    .filter(Boolean);

  if (cleanCustom.length > 0 && scope === 'CUSTOM_SKU') {
    const matched = allItems.filter((item) =>
      cleanCustom.some(
        (q) =>
          item.fullEcSku.startsWith(q) ||
          item.dashSku.startsWith(q) ||
          item.modelCode === q.split('.')[0] ||
          item.nome.toUpperCase().includes(q)
      )
    );
    if (matched.length > 0) return matched;

    // Fallback direto no Magento para SKU recém-lançado ou ainda não indexado no Coveo
    return cleanCustom.map((q) => {
      const cleanDash = q.replace(/\.ESSP\.BR(\.C)?$/i, '');
      const fullEcSku = /\.ESSP\.BR\.C$/i.test(q) ? q : `${cleanDash}.ESSP.BR.C`;
      const cartSku = fullEcSku.replace(/\.C$/i, '');
      return {
        dashSku: cleanDash,
        fullEcSku,
        cartSku,
        modelCode: cleanDash.split('.')[0],
        nome: cleanDash,
        bu: 'LG',
        pf: '',
        series: '',
        categoria: 'SKU Personalizado',
        sigla: '',
        stockStatus: 'IN_STOCK',
        coveoCouponTag: '',
        inMasterSheet: false,
        mappedCoupons: [],
        preco12x: 0,
        pixDec: 0.05,
        precoPix: 0,
        pageUrl: `https://www.lg.com/br/search?search=${encodeURIComponent(cleanDash.split('.')[0])}`
      };
    });
  }

  let selected = [];
  if (
    ['IT', 'MNT', 'TV', 'LTV', 'AV', 'REF', 'WM', 'W/M', 'COOKING', 'RAC', 'SAC', 'AIRCARE', 'PROJ'].includes(scope)
  ) {
    selected = allItems.filter((it) => itemMatchesScope(it, scope));
  } else if (scope === 'ALL_PLANILHA') {
    selected = allItems.filter((it) => it.inMasterSheet === true);
  } else if (scope === 'PANEL_ONLY') {
    const panelModels = new Set(
      (panelSkusList || []).map((s) => String(s || '').trim().toUpperCase().split('.')[0]).filter(Boolean)
    );
    selected = allItems.filter((it) => panelModels.has(it.modelCode));
  } else {
    selected = [...allItems];
  }

  if (cleanCustom.length > 0) {
    const existing = new Set(selected.map((x) => x.cartSku));
    for (const item of allItems) {
      if (
        !existing.has(item.cartSku) &&
        cleanCustom.some(
          (q) =>
            item.fullEcSku.startsWith(q) ||
            item.dashSku.startsWith(q) ||
            item.modelCode === q.split('.')[0]
        )
      ) {
        existing.add(item.cartSku);
        selected.push(item);
      }
    }
  }

  return selected;
}

async function ensureLgScopeParallelCarts(scopeKey, selectedItems, forceNewCart = false) {
  if (_scopeCartsCache.has(scopeKey) && !forceNewCart) {
    const cached = _scopeCartsCache.get(scopeKey);
    const ageMin = (Date.now() - cached.createdAt) / 60000;
    if (ageMin < 5 && cached.cartIds.length > 0) {
      return cached;
    }
  }

  const byBu = new Map();
  for (const it of selectedItems) {
    const key = it.bu || 'OUTROS';
    if (!byBu.has(key)) byBu.set(key, []);
    byBu.get(key).push(it);
  }

  const chunkSize = 15;
  const chunks = [];
  const chunkBus = [];
  for (const [buName, gList] of byBu.entries()) {
    for (let i = 0; i < gList.length; i += chunkSize) {
      chunks.push(gList.slice(i, i + chunkSize));
      chunkBus.push(buName);
    }
  }

  const createResults = await Promise.all(chunks.map(() => lgGraphqlRequest('mutation { createEmptyCart }')));

  const cartIds = [];
  const validChunks = [];
  const validChunkBus = [];
  for (let i = 0; i < createResults.length; i++) {
    const cid = createResults[i]?.data?.createEmptyCart ? String(createResults[i].data.createEmptyCart) : '';
    if (cid) {
      cartIds.push(cid);
      validChunks.push(chunks[i]);
      validChunkBus.push(chunkBus[i]);
    }
  }

  const metaByCartSku = {};
  const orderedCartSkus = [];
  for (const it of selectedItems) {
    metaByCartSku[it.cartSku] = { ...it };
    orderedCartSkus.push(it.cartSku);
  }

  const qAdd =
    'mutation ($cartId: String!, $items: [CartItemInput!]!) { addProductsToCart(cartId: $cartId, cartItems: $items) { cart { id items { product { sku name } prices { row_total_including_tax { value } } } } user_errors { code message } } }';

  const addResults = await Promise.all(
    cartIds.map((cartId, idx) => {
      const itemsInput = validChunks[idx].map((x) => ({ sku: x.fullEcSku, quantity: 1 }));
      return lgGraphqlRequest(qAdd, { cartId, items: itemsInput });
    })
  );

  const actualSalableCartSkus = new Set();
  for (const addObj of addResults) {
    const cartItems = addObj?.data?.addProductsToCart?.cart?.items || [];
    for (const ci of cartItems) {
      const cSku = String(ci?.product?.sku || '').toUpperCase();
      if (!cSku) continue;
      actualSalableCartSkus.add(cSku);
      if (metaByCartSku[cSku]) {
        metaByCartSku[cSku].stockStatus = 'IN_STOCK';
        const val = ci?.prices?.row_total_including_tax?.value;
        if (val) metaByCartSku[cSku].preco12x = round2(val);
      }
    }
  }

  for (const cSku of orderedCartSkus) {
    if (!actualSalableCartSkus.has(cSku) && metaByCartSku[cSku]) {
      metaByCartSku[cSku].stockStatus = 'OUT_OF_STOCK';
    }
  }

  const entry = {
    createdAt: Date.now(),
    cartIds,
    cartBus: validChunkBus,
    metaByCartSku,
    orderedCartSkus: orderedCartSkus.filter((s) => actualSalableCartSkus.has(s)),
    rejectedOutStockSkus: orderedCartSkus.filter((s) => !actualSalableCartSkus.has(s))
  };

  _scopeCartsCache.set(scopeKey, entry);
  return entry;
}

function buildMasterSheetMappedSkusList(cpCode, effectivePct, scope) {
  const master = getMasterCouponsCatalog();
  const cpInfo = master.couponsByCode[cpCode];
  if (!cpInfo) return [];

  const pct = effectivePct > 0 ? effectivePct : Number(cpInfo.discountPct || 0);
  const allByDash = _fullStoreCatalogCache.allByDashSku || {};
  const allByModel = _fullStoreCatalogCache.allByModelCode || {};
  const list = [];

  for (const sKey of cpInfo.skus) {
    const mKey = sKey.split('.')[0];
    const sMeta = master.skusByDash[sKey] || null;
    const coveoIt = allByDash[sKey] || allByModel[mKey] || null;

    const buCode = (sMeta && sMeta.bu) || (coveoIt && coveoIt.bu) || 'LG';
    const coveoSigla = coveoIt ? coveoIt.sigla : '';
    const catLabel = getLgBuLabelFromCode(buCode, coveoSigla);

    if (['IT', 'MNT', 'TV', 'LTV', 'AV', 'REF', 'WM', 'W/M', 'COOKING', 'RAC', 'SAC'].includes(scope)) {
      if (!itemMatchesScope({ bu: buCode, sigla: coveoSigla }, scope)) continue;
    }

    const p12 = coveoIt ? Number(coveoIt.preco12x || 0) : 0;
    const pixDec = coveoIt ? Number(coveoIt.pixDec || 0.05) : 0.05;
    const discReais = p12 > 0 && pct > 0 ? round2(p12 * (pct / 100)) : 0;
    const finalPix = p12 > 0 ? round2(p12 * (1 - pct / 100 - pixDec)) : 0;

    list.push({
      sku: sKey,
      modelCode: mKey,
      nome:
        (coveoIt && coveoIt.nome) ||
        (sMeta ? `${sMeta.bu} ${sMeta.pf} ${sMeta.series} (${sKey})`.trim() : sKey),
      bu: buCode,
      pf: sMeta ? sMeta.pf : '',
      series: sMeta ? sMeta.series : '',
      categoria: catLabel,
      stockStatus: coveoIt ? coveoIt.stockStatus : 'OUT_OF_STOCK',
      verifiedInCart: false,
      inMasterSheet: true,
      inMasterSheetForCoupon: true,
      discoveredOutsideSheet: false,
      preco12x: p12,
      descontoReais: discReais,
      descontoPct: pct,
      pixPct: Math.round(pixDec * 1000) / 10,
      precoFinalPix: finalPix,
      pageUrl: (coveoIt && coveoIt.pageUrl) || `https://www.lg.com/br/search?search=${mKey}`
    });
  }

  return list;
}

async function batchCheckCouponsOnCarts(cleanCoupons, cartIds, cartBus) {
  const summaryByCoupon = {};
  for (const cp of cleanCoupons) {
    summaryByCoupon[cp] = {
      code: cp,
      matchingCartIds: [],
      matchingBus: [],
      msg: 'Cupom inválido, expirado ou indisponível nos produtos do site.',
      isExpired: false,
      couponId: '',
      ruleId: ''
    };
  }

  const batches = [];
  for (let bIdx = 0; bIdx < cleanCoupons.length; bIdx += 9) {
    batches.push(cleanCoupons.slice(bIdx, bIdx + 9));
  }

  await Promise.all(
    batches.map(async (batchCps) => {
      const aliases = batchCps.map(
        (cp, i) =>
          `c${i}: checkCouponAvailable(coupon_code: "${cp}", cart_id: $cartId) { status message data { type status message coupon_code coupon { code coupon_id rule_id combinable_coupons } } }`
      );
      const batchQuery = `query ($cartId: String!) { ${aliases.join(' ')} }`;
      const checkResultsByCart = await Promise.all(
        cartIds.map((cartId) => lgGraphqlRequest(batchQuery, { cartId }))
      );

      for (let i = 0; i < batchCps.length; i++) {
        const cp = batchCps[i];
        const aliasKey = `c${i}`;
        const entry = summaryByCoupon[cp];

        for (let cIdx = 0; cIdx < cartIds.length; cIdx++) {
          const d0 = checkResultsByCart[cIdx]?.data?.[aliasKey]?.data?.[0];
          if (!d0) continue;
          if (d0.message) {
            entry.msg = String(d0.message);
            if (/não é mais válido|expirad/i.test(entry.msg)) entry.isExpired = true;
          }
          if (d0.status === true) {
            entry.matchingCartIds.push(cartIds[cIdx]);
            const buName = cartBus && cartBus[cIdx] ? cartBus[cIdx] : '';
            if (buName && !entry.matchingBus.includes(buName)) entry.matchingBus.push(buName);
            if (d0.coupon?.coupon_id) entry.couponId = String(d0.coupon.coupon_id);
            if (d0.coupon?.rule_id) entry.ruleId = String(d0.coupon.rule_id);
          }
        }
      }
    })
  );

  return summaryByCoupon;
}

async function validateLgCouponsLive({
  coupons = [],
  skus = [],
  forceNewCart = false,
  categoryScope = 'ALL_FAST',
  customSkus = []
}) {
  const t0 = Date.now();
  const master = getMasterCouponsCatalog();
  const cleanCoupons = Array.from(
    new Set(
      (coupons || [])
        .map((c) => String(c || '').trim().toUpperCase())
        .filter((c) => /^[A-Z0-9_-]+$/.test(c))
    )
  );
  if (cleanCoupons.length === 0) {
    throw new Error('Digite pelo menos 1 código de cupom para validar.');
  }

  const scope = categoryScope ? String(categoryScope).trim().toUpperCase() : 'ALL_FAST';
  const selectedItems = await selectLgCatalogForScope(scope, customSkus, skus, forceNewCart);
  if (selectedItems.length === 0) {
    throw new Error('Nenhum produto em estoque encontrado na LG.com/br para o filtro selecionado.');
  }

  const customSig = (customSkus || []).map((s) => String(s || '').trim().toUpperCase()).join(',');
  const poolScopeName = ['ALL_FAST', 'ALL_FULL'].includes(scope) && !customSig ? 'FULL_STORE_POOL' : `${scope}__${customSig}`;
  const scopeKey = `${poolScopeName}__${selectedItems.length}`;

  let cartGroup = await ensureLgScopeParallelCarts(scopeKey, selectedItems, forceNewCart);
  let { cartIds, cartBus, metaByCartSku } = cartGroup;

  const s1Start = Date.now();
  let checkSummary = await batchCheckCouponsOnCarts(cleanCoupons, cartIds, cartBus);

  const anyResponse = Object.values(checkSummary).some(
    (x) => x.matchingCartIds.length > 0 || x.msg !== 'Cupom inválido, expirado ou indisponível nos produtos do site.'
  );
  if (!anyResponse && !forceNewCart) {
    cartGroup = await ensureLgScopeParallelCarts(scopeKey, selectedItems, true);
    cartIds = cartGroup.cartIds;
    cartBus = cartGroup.cartBus;
    metaByCartSku = cartGroup.metaByCartSku;
    checkSummary = await batchCheckCouponsOnCarts(cleanCoupons, cartIds, cartBus);
  }
  const perCouponStage1Ms = Math.max(80, Math.round((Date.now() - s1Start) / Math.max(1, cleanCoupons.length)));

  const coveoTaggedMap = _fullStoreCatalogCache.coveoTaggedCoupons || {};
  const skuResultsMap = {};
  for (const cSku of cartGroup.orderedCartSkus) {
    const m = metaByCartSku[cSku];
    skuResultsMap[cSku] = {
      sku: m.dashSku,
      fullEcSku: m.fullEcSku,
      cartSku: m.cartSku,
      modelCode: m.modelCode,
      nome: m.nome,
      bu: m.bu,
      pf: m.pf,
      categoria: m.categoria,
      sigla: m.sigla,
      stockStatus: m.stockStatus,
      coveoCouponTag: m.coveoCouponTag,
      inMasterSheet: m.inMasterSheet,
      mappedCoupons: m.mappedCoupons,
      preco12x: m.preco12x,
      pixPct: Math.round(m.pixDec * 1000) / 10,
      pixDec: m.pixDec,
      precoPixSemCupom: m.precoPix,
      pageUrl: m.pageUrl,
      activeCoupons: []
    };
  }

  const qOneShotApply = `
mutation ($cartId: String!, $coupon: String!) {
  clear: applyMultiCoupon(input: { cart_id: $cartId, list_coupon: [], postcode: "" }) { status message }
  apply: applyCouponToCart(input: { cart_id: $cartId, coupon_code: $coupon }) {
    cart {
      applied_coupons { code coupon_code rule_name }
      items {
        product { sku name }
        prices {
          row_total_including_tax { value }
          total_item_discount { value }
        }
      }
      prices {
        grand_total { value }
        subtotal_including_tax { value }
        discounts { amount { value } label }
      }
    }
  }
}`;

  const couponResults = [];
  const cartsTouched = new Set();

  for (const cp of cleanCoupons) {
    const chkInfo = checkSummary[cp];
    const matchingCartIds = chkInfo.matchingCartIds;
    const masterInfo = master.couponsByCode[cp] || null;
    const cpSheetSkusSet = new Set();
    if (masterInfo) {
      for (const ms of masterInfo.skus) {
        cpSheetSkusSet.add(ms);
        cpSheetSkusSet.add(ms.split('.')[0]);
      }
    }
    const coveoTaggedItems = coveoTaggedMap[cp] || [];

    if (matchingCartIds.length === 0 && scope === 'CUSTOM_SKU' && cartIds.length > 0 && cartIds.length <= 4) {
      // Fallback direto com applyCouponToCart para cupons novos em SKU específico
      matchingCartIds.push(...cartIds);
    }

    if (matchingCartIds.length === 0) {
      const sheetList = masterInfo ? buildMasterSheetMappedSkusList(cp, masterInfo.discountPct, scope) : [];
      if (sheetList.length === 0 && coveoTaggedItems.length > 0) {
        const mPct = cp.match(/(\d+)$/);
        const tagPct = mPct ? Number(mPct[1]) : 0;
        for (const ti of coveoTaggedItems) {
          const discR = ti.preco12x > 0 && tagPct > 0 ? round2(ti.preco12x * (tagPct / 100)) : 0;
          const finP = ti.preco12x > 0 ? round2(ti.preco12x * (1 - tagPct / 100 - ti.pixDec)) : 0;
          sheetList.push({
            sku: ti.dashSku,
            modelCode: ti.modelCode,
            nome: ti.nome,
            bu: ti.bu,
            pf: ti.pf,
            series: ti.series,
            categoria: ti.categoria,
            stockStatus: ti.stockStatus,
            verifiedInCart: false,
            inMasterSheet: false,
            coveoTagged: true,
            preco12x: ti.preco12x,
            descontoReais: discR,
            descontoPct: tagPct,
            pixPct: Math.round(ti.pixDec * 1000) / 10,
            precoFinalPix: finP,
            pageUrl: ti.pageUrl
          });
        }
      }

      const stLabel =
        coveoTaggedItems.length > 0
          ? '⚠️ TAG NO SITE, MAS INATIVO NO MAGENTO ❌'
          : chkInfo.isExpired
          ? 'EXPIRADO NO MAGENTO ⏰'
          : 'INATIVO / INVÁLIDO ❌';

      const mFallbackPct = cp.match(/(\d+)$/);
      couponResults.push({
        code: cp,
        active: false,
        isExpired: chkInfo.isExpired,
        hasCoveoTagDiscrepancy: coveoTaggedItems.length > 0,
        coveoTaggedSkusCount: coveoTaggedItems.length,
        statusLabel: stLabel,
        ruleName: '',
        ruleId: chkInfo.ruleId,
        couponId: chkInfo.couponId,
        message: chkInfo.msg,
        discountPct: 0,
        inMasterSheet: Boolean(masterInfo),
        channelGroup: masterInfo
          ? masterInfo.group
          : coveoTaggedItems.length > 0
          ? 'Tag Vitrine Site (Coveo)'
          : 'Avulso / Fora da Planilha',
        partner: masterInfo ? masterInfo.partner : '',
        sheetDiscountPct: masterInfo ? masterInfo.discountPct : mFallbackPct ? Number(mFallbackPct[1]) : 0,
        sheetTotalSkus: masterInfo ? masterInfo.skus.length : 0,
        sheetBus: masterInfo ? masterInfo.bus : [],
        sheetMappedSkus: sheetList,
        totalDiscountReais: 0,
        eligibleSkusCount: 0,
        verifiedInCartCount: 0,
        discoveredOutsideSheetCount: 0,
        categories: [],
        activeBus: [],
        eligibleSkus: [],
        elapsedMs: perCouponStage1Ms
      });
      continue;
    }

    const s2Start = Date.now();
    matchingCartIds.forEach((id) => cartsTouched.add(id));
    const applyResponses = await Promise.all(
      matchingCartIds.map((cartId) => lgGraphqlRequest(qOneShotApply, { cartId, coupon: cp }))
    );
    const totCouponMs = perCouponStage1Ms + (Date.now() - s2Start);

    const eligibleSkus = [];
    const seenEligibleSkus = new Set();
    const seenEligibleDashSkus = new Set();
    const catsSet = [];
    const activeBusSet = [];
    let maxPct = 0;
    let totDiscReais = 0;
    let ruleName = '';
    let discoveredOutsideSheetCount = 0;

    for (const applyResp of applyResponses) {
      const appliedCart = applyResp?.data?.apply?.cart;
      if (!appliedCart?.applied_coupons?.length) continue;

      const acInfo = appliedCart.applied_coupons[0];
      if (!ruleName && acInfo.rule_name) ruleName = String(acInfo.rule_name);
      if (appliedCart.prices?.discounts?.length) {
        totDiscReais += round2(appliedCart.prices.discounts[0]?.amount?.value || 0);
      }

      for (const it of appliedCart.items || []) {
        const itDisc = Number(it?.prices?.total_item_discount?.value || 0);
        if (itDisc <= 0.01) continue;

        const cSku = String(it?.product?.sku || '').toUpperCase();
        if (!cSku || seenEligibleSkus.has(cSku)) continue;
        seenEligibleSkus.add(cSku);

        const itPrice = round2(it?.prices?.row_total_including_tax?.value || 0);
        const itDiscRound = round2(itDisc);
        const pct = itPrice > 0 ? Math.round((itDisc / itPrice) * 1000) / 10 : 0;
        if (pct > maxPct) maxPct = pct;

        const meta = metaByCartSku[cSku] || {
          dashSku: cSku,
          modelCode: cSku.split('.')[0],
          nome: String(it?.product?.name || cSku),
          bu: 'LG',
          pf: '',
          series: '',
          inMasterSheet: false,
          stockStatus: 'IN_STOCK',
          categoria: 'Outros LG',
          sigla: '',
          pixDec: 0.05,
          pageUrl: 'https://www.lg.com/br/'
        };

        seenEligibleDashSkus.add(meta.dashSku);
        seenEligibleDashSkus.add(meta.modelCode);

        const wasInSheetForCp = cpSheetSkusSet.has(meta.dashSku) || cpSheetSkusSet.has(meta.modelCode);
        const isOutsideSheet = !wasInSheetForCp;
        if (isOutsideSheet) discoveredOutsideSheetCount++;

        const pixDec = Number(meta.pixDec || 0.05);
        const precoFinalPix = round2(itPrice * (1 - pct / 100 - pixDec));

        if (!catsSet.includes(meta.categoria)) catsSet.push(meta.categoria);
        if (meta.bu && !activeBusSet.includes(meta.bu)) activeBusSet.push(meta.bu);

        eligibleSkus.push({
          sku: meta.dashSku,
          modelCode: meta.modelCode,
          nome: meta.nome,
          bu: meta.bu,
          pf: meta.pf,
          series: meta.series,
          categoria: meta.categoria,
          stockStatus: 'IN_STOCK',
          verifiedInCart: true,
          inMasterSheet: meta.inMasterSheet,
          inMasterSheetForCoupon: wasInSheetForCp,
          discoveredOutsideSheet: isOutsideSheet,
          preco12x: itPrice,
          descontoReais: itDiscRound,
          descontoPct: pct,
          pixPct: Math.round(pixDec * 1000) / 10,
          precoFinalPix,
          pageUrl: meta.pageUrl
        });

        if (skuResultsMap[cSku]) {
          skuResultsMap[cSku].activeCoupons.push({
            code: cp,
            ruleName: ruleName || `CRM - ${cp}`,
            descontoPct: pct,
            descontoReais: itDiscRound,
            precoFinalPix
          });
        }
      }
    }

    const verifiedInCartCount = eligibleSkus.length;

    if (verifiedInCartCount > 0 && masterInfo && scope !== 'CUSTOM_SKU') {
      const sheetSkus = buildMasterSheetMappedSkusList(cp, maxPct, scope);
      for (const ss of sheetSkus) {
        if (!seenEligibleDashSkus.has(ss.sku) && !seenEligibleDashSkus.has(ss.modelCode)) {
          seenEligibleDashSkus.add(ss.sku);
          eligibleSkus.push(ss);
        }
      }
    }

    if (verifiedInCartCount === 0) {
      const sheetList = masterInfo ? buildMasterSheetMappedSkusList(cp, masterInfo.discountPct, scope) : [];
      couponResults.push({
        code: cp,
        active: false,
        isExpired: chkInfo.isExpired,
        hasCoveoTagDiscrepancy: coveoTaggedItems.length > 0,
        coveoTaggedSkusCount: coveoTaggedItems.length,
        statusLabel: 'INATIVO / INVÁLIDO ❌',
        ruleName,
        ruleId: chkInfo.ruleId,
        couponId: chkInfo.couponId,
        message: `O cupom está registrado no sistema, mas não gerou desconto em nenhum dos ${cartGroup.orderedCartSkus.length} produtos em estoque testados no Magento.`,
        discountPct: 0,
        inMasterSheet: Boolean(masterInfo),
        channelGroup: masterInfo ? masterInfo.group : 'Avulso / Fora da Planilha',
        partner: masterInfo ? masterInfo.partner : '',
        sheetDiscountPct: masterInfo ? masterInfo.discountPct : 0,
        sheetTotalSkus: masterInfo ? masterInfo.skus.length : 0,
        sheetBus: masterInfo ? masterInfo.bus : [],
        sheetMappedSkus: sheetList,
        totalDiscountReais: 0,
        eligibleSkusCount: 0,
        verifiedInCartCount: 0,
        discoveredOutsideSheetCount: 0,
        categories: [],
        activeBus: [],
        eligibleSkus: [],
        elapsedMs: totCouponMs
      });
    } else {
      const finalRuleName = ruleName || `CRM - ${cp}`;
      const inStockEligibleCount = eligibleSkus.filter((x) => x.stockStatus === 'IN_STOCK').length;
      couponResults.push({
        code: cp,
        active: true,
        isExpired: false,
        hasCoveoTagDiscrepancy: false,
        coveoTaggedSkusCount: coveoTaggedItems.length,
        statusLabel: 'ATIVO NO MAGENTO ✅',
        ruleName: finalRuleName,
        ruleId: chkInfo.ruleId,
        couponId: chkInfo.couponId,
        message: `Confirmado diretamente no carrinho Magento em ${verifiedInCartCount} produto(s) em estoque!`,
        discountPct: maxPct,
        inMasterSheet: Boolean(masterInfo),
        channelGroup: masterInfo ? masterInfo.group : '🆕 Ativo Fora da Planilha',
        partner: masterInfo ? masterInfo.partner : 'MAGENTO',
        sheetDiscountPct: masterInfo ? masterInfo.discountPct : maxPct,
        sheetTotalSkus: masterInfo ? masterInfo.skus.length : verifiedInCartCount,
        sheetBus: masterInfo ? masterInfo.bus : activeBusSet,
        sheetMappedSkus: [],
        totalDiscountReais: round2(totDiscReais),
        eligibleSkusCount: eligibleSkus.length,
        inStockEligibleCount,
        verifiedInCartCount,
        discoveredOutsideSheetCount,
        categories: catsSet,
        activeBus: activeBusSet,
        eligibleSkus,
        elapsedMs: totCouponMs
      });
    }
  }

  if (cartsTouched.size > 0) {
    await Promise.all(
      Array.from(cartsTouched).map((cartId) =>
        lgGraphqlRequest(
          'mutation ($cartId: String!) { applyMultiCoupon(input: { cart_id: $cartId, list_coupon: [], postcode: "" }) { status } }',
          { cartId }
        )
      )
    ).catch(() => {});
  }

  const testedSkusList = cartGroup.orderedCartSkus.map((s) => skuResultsMap[s]);
  return {
    ok: true,
    validatedAt: new Date().toISOString(),
    elapsedMs: Date.now() - t0,
    categoryScope: scope,
    testedSkusCount: testedSkusList.length,
    coupons: couponResults,
    testedSkus: testedSkusList
  };
}

async function discoverLgActiveCouponsLive({ extraCoupons = [], forceNewCart = false }) {
  const t0 = Date.now();
  const allItems = await getLgFullStoreCatalog(forceNewCart);
  const master = getMasterCouponsCatalog();
  const coveoTaggedMap = _fullStoreCatalogCache.coveoTaggedCoupons || {};

  const scopeKey = `FULL_STORE_POOL__${allItems.length}`;
  const cartGroup = await ensureLgScopeParallelCarts(scopeKey, allItems, forceNewCart);

  const candidatesSet = new Set();
  Object.keys(coveoTaggedMap).forEach((k) => {
    const clean = String(k).trim().toUpperCase();
    if (clean) candidatesSet.add(clean);
  });
  Object.keys(master.couponsByCode).forEach((k) => {
    const clean = String(k).trim().toUpperCase();
    if (clean) candidatesSet.add(clean);
  });
  const knownExtraCodes = [
    'VIPLG6',
    'LGVIP12',
    'OFERTASDALIVE',
    'THINQ10',
    'LGTHINQ10',
    'BEMVINDO10',
    'CYBER10',
    'CYBER15',
    'BLACK10'
  ];
  for (const ec of [...knownExtraCodes, ...(extraCoupons || [])]) {
    const cleanEc = String(ec || '').trim().toUpperCase();
    if (/^[A-Z0-9_-]{3,30}$/.test(cleanEc)) candidatesSet.add(cleanEc);
  }

  const candidates = Array.from(candidatesSet);
  const checkSummary = await batchCheckCouponsOnCarts(candidates, cartGroup.cartIds, cartGroup.cartBus);

  const activeCoupons = [];
  const coveoDiscrepancies = [];
  const expiredCoupons = [];
  const inactiveSheetCoupons = [];

  for (const cp of candidates) {
    const chk = checkSummary[cp];
    const mInfo = master.couponsByCode[cp] || null;
    const inSheet = Boolean(mInfo && mInfo.skus.length > 0);
    const coveoItems = coveoTaggedMap[cp] || [];
    const mNum = cp.match(/(\d+)$/);
    const pctGuess = mInfo && mInfo.discountPct > 0 ? mInfo.discountPct : mNum ? Number(mNum[1]) : 0;

    const itemReport = {
      code: cp,
      active: chk.matchingCartIds.length > 0,
      isExpired: chk.isExpired,
      hasCoveoTag: coveoItems.length > 0,
      coveoTaggedCount: coveoItems.length,
      coveoTaggedSkus: coveoItems.map((x) => x.dashSku),
      inMasterSheet: inSheet,
      channelGroup: mInfo
        ? mInfo.group
        : coveoItems.length > 0
        ? 'Tag Vitrine Site (Coveo)'
        : '🆕 Fora da Planilha',
      partner: mInfo ? mInfo.partner : cp.replace(/\d+$/, ''),
      discountPct: pctGuess,
      ruleId: chk.ruleId,
      couponId: chk.couponId,
      matchingCartsCount: chk.matchingCartIds.length,
      activeBus: chk.matchingBus,
      sheetTotalSkus: mInfo ? mInfo.skus.length : 0,
      sheetBus: mInfo ? mInfo.bus : [],
      message: chk.msg
    };

    if (itemReport.active) activeCoupons.push(itemReport);
    else if (itemReport.hasCoveoTag) coveoDiscrepancies.push(itemReport);
    else if (itemReport.isExpired) expiredCoupons.push(itemReport);
    else if (inSheet) inactiveSheetCoupons.push(itemReport);
  }

  return {
    ok: true,
    scannedAt: new Date().toISOString(),
    elapsedMs: Date.now() - t0,
    totalCandidatesScanned: candidates.length,
    totalStoreProductsTested: cartGroup.orderedCartSkus.length,
    totalCartsInPool: cartGroup.cartIds.length,
    activeCouponsCount: activeCoupons.length,
    activeCoupons,
    coveoDiscrepancies,
    expiredCoupons,
    inactiveSheetCoupons
  };
}

async function buildBestDealsVitrineLive({
  verifyMagento = true,
  channelScope = 'ALL_PUBLIC',
  forceRefresh = false
} = {}) {
  const t0 = Date.now();
  const allItems = await getLgFullStoreCatalog(forceRefresh);
  const master = getMasterCouponsCatalog();
  const coveoTaggedMap = _fullStoreCatalogCache.coveoTaggedCoupons || {};

  // 1. Seleciona cupons candidatos conforme escopo de canal
  const isAffiliateGroup = (grp) => /AFIL/i.test(String(grp || ''));
  const isCrmGroup = (grp, code) => /CRM|VIP/i.test(String(grp || '')) || /^VIPLG|^OFERTASDALIVE/i.test(String(code || ''));

  const candidateMeta = {};
  const addCandidate = (code, metaObj) => {
    const clean = String(code || '').trim().toUpperCase();
    if (!/^[A-Z0-9_-]{3,30}$/.test(clean)) return;
    if (!candidateMeta[clean]) candidateMeta[clean] = metaObj;
  };

  Object.entries(master.couponsByCode).forEach(([code, info]) => {
    if (channelScope === 'CRM_ONLY' && !isCrmGroup(info.group, code)) return;
    if (channelScope === 'ALL_PUBLIC' && isAffiliateGroup(info.group)) return;
    addCandidate(code, {
      code,
      group: info.group || 'Planilha All BUs',
      partner: info.partner || '',
      discountPct: Number(info.discountPct || 0),
      skusSet: new Set(info.skus || []),
      modelsSet: new Set((info.skus || []).map((s) => String(s).split('.')[0])),
      bus: info.bus || []
    });
  });

  if (channelScope !== 'CRM_ONLY') {
    Object.keys(coveoTaggedMap).forEach((tag) => {
      const mNum = tag.match(/(\d+)$/);
      addCandidate(tag, {
        code: tag,
        group: 'Site TAG (Coveo)',
        partner: 'LG.COM',
        discountPct: mNum ? Number(mNum[1]) : 0,
        skusSet: new Set((coveoTaggedMap[tag] || []).map((x) => x.dashSku)),
        modelsSet: new Set((coveoTaggedMap[tag] || []).map((x) => x.modelCode)),
        bus: []
      });
    });
  }

  ['VIPLG5', 'VIPLG8', 'VIPLG10', 'VIPLG12', 'VIPLG15', 'OFERTASDALIVE', 'CUPOMLG5', 'CUPOMLG8', 'CUPOMLG10', 'CUPOMLG12', 'LGLOVERS8', 'LGLOVERS10', 'LGLOVERS12', 'LGLOVERS15'].forEach((extraCode) => {
    if (channelScope === 'CRM_ONLY' && !isCrmGroup('', extraCode)) return;
    const mNum = extraCode.match(/(\d+)$/);
    addCandidate(extraCode, {
      code: extraCode,
      group: /^VIPLG/i.test(extraCode) ? 'CRM / VIP' : /^CUPOMLG/i.test(extraCode) ? 'Site TAG' : 'Influ & Live',
      partner: extraCode.replace(/\d+$/, ''),
      discountPct: mNum ? Number(mNum[1]) : 0,
      skusSet: new Set(),
      modelsSet: new Set(),
      bus: []
    });
  });

  const candidates = Object.keys(candidateMeta);
  const cartVerifiedByCartSku = {}; // cartSku -> [ { code, discountPct, discountReais, ruleName, channel, partner, verifiedMethod } ]
  let activeCouponsSummary = [];
  let totalCartProducts = allItems.length;
  let magentoExecuted = false;

  if (verifyMagento && allItems.length > 0 && candidates.length > 0) {
    const scopeKey = `FULL_STORE_POOL__${allItems.length}`;
    const cartGroup = await ensureLgScopeParallelCarts(scopeKey, allItems, forceRefresh);
    totalCartProducts = cartGroup.orderedCartSkus.length;

    const checkSummary = await batchCheckCouponsOnCarts(candidates, cartGroup.cartIds, cartGroup.cartBus);
    magentoExecuted = true;

    const activeCandidates = candidates
      .filter((cp) => (checkSummary[cp]?.matchingCartIds || []).length > 0)
      .map((cp) => ({
        code: cp,
        meta: candidateMeta[cp],
        chk: checkSummary[cp],
        pctGuess: candidateMeta[cp]?.discountPct || 0
      }))
      .sort((a, b) => b.pctGuess - a.pctGuess || b.chk.matchingCartIds.length - a.chk.matchingCartIds.length);

    activeCouponsSummary = activeCandidates.map((x) => ({
      code: x.code,
      discountPct: x.pctGuess,
      channel: x.meta.group,
      activeBus: x.chk.matchingBus,
      matchingCarts: x.chk.matchingCartIds.length
    }));

    // Aplica os top 3 cupons ativos de maior desconto diretamente nos carrinhos onde foram aceitos
    // (com guarda de tempo < 36s para nunca estourar o limite de 60s da Vercel)
    const topToApply = activeCandidates.slice(0, 3);
    const qApply = `
mutation ($cartId: String!, $coupon: String!) {
  clear: applyMultiCoupon(input: { cart_id: $cartId, list_coupon: [], postcode: "" }) { status }
  apply: applyCouponToCart(input: { cart_id: $cartId, coupon_code: $coupon }) {
    cart {
      applied_coupons { code coupon_code rule_name }
      items {
        product { sku }
        prices {
          row_total_including_tax { value }
          total_item_discount { value }
        }
      }
    }
  }
}`;
    const touchedCarts = new Set();
    const appliedCodesSet = new Set();

    for (const ac of topToApply) {
      if (Date.now() - t0 > 36000) break;
      const mCarts = ac.chk.matchingCartIds.slice(0, 6);
      mCarts.forEach((id) => touchedCarts.add(id));
      appliedCodesSet.add(ac.code);
      const responses = await Promise.all(
        mCarts.map((cartId) => lgGraphqlRequest(qApply, { cartId, coupon: ac.code }))
      );
      for (const resp of responses) {
        const appliedCart = resp?.data?.apply?.cart;
        if (!appliedCart?.applied_coupons?.length) continue;
        const ruleName = String(appliedCart.applied_coupons[0]?.rule_name || ac.code);
        for (const it of appliedCart.items || []) {
          const itDisc = Number(it?.prices?.total_item_discount?.value || 0);
          if (itDisc <= 0.01) continue;
          const cSku = String(it?.product?.sku || '').toUpperCase();
          const itPrice = round2(it?.prices?.row_total_including_tax?.value || 0);
          const pct = itPrice > 0 ? Math.round((itDisc / itPrice) * 1000) / 10 : ac.pctGuess;
          if (!cartVerifiedByCartSku[cSku]) cartVerifiedByCartSku[cSku] = [];
          if (!cartVerifiedByCartSku[cSku].some((x) => x.code === ac.code)) {
            cartVerifiedByCartSku[cSku].push({
              code: ac.code,
              discountPct: pct,
              discountReais: round2(itDisc),
              ruleName,
              channel: ac.meta.group,
              partner: ac.meta.partner,
              magentoVerified: true,
              verifiedMethod: 'MAGENTO_CART'
            });
          }
        }
      }
    }

    // Limpa cupons dos carrinhos tocados apenas se ainda houver folga de tempo
    if (touchedCarts.size > 0 && Date.now() - t0 < 45000) {
      await Promise.all(
        Array.from(touchedCarts).map((cartId) =>
          lgGraphqlRequest(
            'mutation ($cartId: String!) { applyMultiCoupon(input: { cart_id: $cartId, list_coupon: [], postcode: "" }) { status } }',
            { cartId }
          )
        )
      ).catch(() => {});
    }

    // Para todos os demais cupons confirmados ativos no Magento (checkCouponAvailable),
    // cruza BU ativa no Magento + SKUs da Planilha All BUs / Tag Coveo
    for (const ac of activeCandidates) {
      if (appliedCodesSet.has(ac.code) && ac.chk.matchingCartIds.length <= 6) continue;
      for (const it of allItems) {
        const matchesBu = ac.chk.matchingBus.length === 0 || ac.chk.matchingBus.includes(it.bu);
        const matchesSku = ac.meta.skusSet.has(it.dashSku) || ac.meta.modelsSet.has(it.modelCode) || it.coveoCouponTag === ac.code;
        if (matchesBu && matchesSku && ac.pctGuess > 0) {
          if (!cartVerifiedByCartSku[it.cartSku]) cartVerifiedByCartSku[it.cartSku] = [];
          if (!cartVerifiedByCartSku[it.cartSku].some((x) => x.code === ac.code)) {
            cartVerifiedByCartSku[it.cartSku].push({
              code: ac.code,
              discountPct: ac.pctGuess,
              discountReais: round2(it.preco12x * (ac.pctGuess / 100)),
              ruleName: ac.code,
              channel: ac.meta.group,
              partner: ac.meta.partner,
              magentoVerified: true,
              verifiedMethod: 'MAGENTO_CHECK'
            });
          }
        }
      }
    }
  }

  // 2. Monta a vitrine consolidada com o MELHOR cupom para cada produto em estoque
  const deals = allItems.map((it) => {
    const p12 = Number(it.preco12x || 0);
    const pOrig = Math.max(Number(it.precoOriginal || p12), p12);
    const pixDec = Number(it.pixDec || 0.05);
    const pixPct = Math.round(pixDec * 1000) / 10;

    let options = [...(cartVerifiedByCartSku[it.cartSku] || [])];

    // Se Magento não foi rodado (modo rápido), usa mapeamento Coveo + Planilha All BUs
    if (!magentoExecuted && options.length === 0) {
      const fallbackCodes = new Set([...(it.mappedCoupons || []), ...(it.coveoCouponTag ? [it.coveoCouponTag] : [])]);
      fallbackCodes.forEach((code) => {
        const meta = candidateMeta[code];
        if (!meta || meta.discountPct <= 0) return;
        options.push({
          code,
          discountPct: meta.discountPct,
          discountReais: round2(p12 * (meta.discountPct / 100)),
          ruleName: code,
          channel: meta.group,
          partner: meta.partner,
          magentoVerified: false,
          verifiedMethod: 'CATALOGO_SITE'
        });
      });
    }

    // Ordena cupons: maior desconto % primeiro, depois MAGENTO_CART, depois CRM/VIP
    options.sort((a, b) => {
      if (b.discountPct !== a.discountPct) return b.discountPct - a.discountPct;
      if (a.verifiedMethod !== b.verifiedMethod) return a.verifiedMethod === 'MAGENTO_CART' ? -1 : 1;
      const aCrm = /^VIPLG/i.test(a.code) ? 1 : 0;
      const bCrm = /^VIPLG/i.test(b.code) ? 1 : 0;
      return bCrm - aCrm;
    });

    const bestCoupon = options[0] || null;
    const bestPct = bestCoupon ? Number(bestCoupon.discountPct || 0) : 0;
    const precoComCupom12x = round2(p12 * (1 - bestPct / 100));
    const precoFinalPix = round2(p12 * Math.max(0, 1 - bestPct / 100 - pixDec));
    const economiaVs12x = round2(Math.max(0, p12 - precoFinalPix));
    const economiaTotal = round2(Math.max(0, pOrig - precoFinalPix));
    const descontoSobre12xPct = p12 > 0 ? Math.round(((p12 - precoFinalPix) / p12) * 1000) / 10 : 0;
    const descontoTotalPct = pOrig > 0 ? Math.round(((pOrig - precoFinalPix) / pOrig) * 1000) / 10 : descontoSobre12xPct;

    let dealTier = 'REGULAR';
    if (descontoTotalPct >= 20) dealTier = 'IMPERDIVEL';
    else if (descontoTotalPct >= 14) dealTier = 'OTIMA';
    else if (descontoTotalPct >= 9) dealTier = 'BOA';

    return {
      sku: it.dashSku,
      cartSku: it.cartSku,
      modelCode: it.modelCode,
      nome: it.nome,
      bu: it.bu,
      sigla: it.sigla,
      categoria: it.categoria,
      pf: it.pf,
      series: it.series,
      stockStatus: it.stockStatus,
      inMasterSheet: it.inMasterSheet,
      coveoCouponTag: it.coveoCouponTag,
      imageUrl: it.imageUrl,
      pageUrl: it.pageUrl,
      precoOriginal: pOrig,
      preco12x: p12,
      precoComCupom12x,
      pixPct,
      pixDec,
      precoPixSemCupom: it.precoPix,
      precoFinalPix,
      economiaVs12x,
      economiaTotal,
      descontoSobre12xPct,
      descontoTotalPct,
      dealTier,
      bestCoupon,
      allActiveCoupons: options.slice(0, 6)
    };
  });

  // Ordena pelos produtos que MAIS compensam a compra
  deals.sort((a, b) => {
    const aHasBest = a.bestCoupon ? 1 : 0;
    const bHasBest = b.bestCoupon ? 1 : 0;
    if (bHasBest !== aHasBest) return bHasBest - aHasBest;
    if (b.descontoTotalPct !== a.descontoTotalPct) return b.descontoTotalPct - a.descontoTotalPct;
    return b.economiaTotal - a.economiaTotal;
  });

  const withActiveCouponCount = deals.filter((d) => d.bestCoupon).length;
  const maxDiscountPct = deals.length ? deals[0].descontoTotalPct : 0;

  return {
    ok: true,
    generatedAt: new Date().toISOString(),
    elapsedMs: Date.now() - t0,
    magentoVerified: magentoExecuted,
    channelScope,
    totalProductsInStock: deals.length,
    totalCartProducts,
    withActiveCouponCount,
    maxDiscountPct,
    activeCouponsSummary,
    deals
  };
}

module.exports = {
  LG_USER_AGENT,
  setCorsHeaders,
  parseJsonBody,
  getMasterCouponsCatalog,
  queryLgCoveoSkus,
  validateLgCouponsLive,
  discoverLgActiveCouponsLive,
  buildBestDealsVitrineLive
};
