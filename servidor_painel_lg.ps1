# Servidor Local de Automacao — Painel de Disparos LG Black Friday
# Roda nativo no Windows (PowerShell), zero instalacoes necessarias!
# Suporta QUALQUER planilha futura (W48, W49, 2027+) via API oficial Coveo LG.com!

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
[Net.ServicePointManager]::DefaultConnectionLimit = 32
Add-Type -AssemblyName System.Net.HttpListener -ErrorAction SilentlyContinue
Add-Type -AssemblyName System.Net.Http -ErrorAction SilentlyContinue

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$htmlPath = Join-Path $scriptDir "Disparos_Black_Friday.html"
$port = 8765
$prefix = "http://localhost:$port/"

$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add($prefix)

try {
    $listener.Start()
} catch {
    Write-Host "[AVISO] A porta $port ja esta em uso (o painel ja pode estar aberto!)." -ForegroundColor Yellow
    Start-Process $prefix
    exit 0
}

Write-Host "======================================================================" -ForegroundColor Cyan
Write-Host "   PAINEL DE DISPAROS LG — MODO AUTOMACAO ATIVO ($prefix)" -ForegroundColor Green
Write-Host "======================================================================" -ForegroundColor Cyan
Write-Host " - Atualizacao de Precos 12x, PIX % e Fotos HD em 1s (qualquer SKU LG)" -ForegroundColor White
Write-Host " - Auto-Save direto no arquivo HTML e no Drive S:\ (quando conectado)" -ForegroundColor White
Write-Host " - Suporte automatico a planilhas futuras (W48, W49, 2027+)" -ForegroundColor White
Write-Host ""
Write-Host "Mantenha esta janela aberta enquanto usa o painel. Feche para encerrar." -ForegroundColor Gray
Write-Host ""

Start-Process $prefix

function Send-Response($ctx, $statusCode, $contentType, $bytes) {
    $ctx.Response.StatusCode = $statusCode
    $ctx.Response.ContentType = $contentType
    $ctx.Response.Headers.Add("Access-Control-Allow-Origin", "*")
    $ctx.Response.Headers.Add("Cache-Control", "no-store")
    $ctx.Response.ContentLength64 = $bytes.Length
    $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length)
    $ctx.Response.OutputStream.Close()
}

function Resolve-LgDashboardSigla($raw) {
    $lv1 = ([string]$raw.ec_classification_flag_lv_1).ToUpper().Trim()
    $lv2 = ([string]$raw.ec_classification_flag_lv_2).ToUpper().Trim()
    $lv3 = ([string]$raw.ec_classification_flag_lv_3).ToUpper().Trim()
    $bu2 = ([string]$raw.ec_bu_name_2).ToUpper().Trim()
    $bu3 = ([string]$raw.ec_bu_name_3).ToUpper().Trim()
    $catEn = ([string]$raw.ec_category_eng_name).ToUpper().Trim()
    $primary = "$lv1 | $lv2 | $lv3 | $bu2 | $bu3 | $catEn"

    # 1. Exclui linha B2B (Hotel TV, Digital Signage, Video Conferencing) para nao poluir TVs/Monitores B2C
    if ($bu2 -eq 'ID' -or $bu3 -in @('COMMERCIAL TV', 'DIGITAL SIGNAGE', 'SIGNAGE') -or $catEn -match 'HOTEL TV|DIGITAL SIGNAGE|VIDEO CONFERENCING|DIGITAL BOARD') {
        return 'b2b'
    }

    # 2. Classificacao exata pelo ec_bu_name_3 / ec_classification_flag_lv_3 da Coveo
    if ($bu3 -eq 'TV' -or $lv3 -eq 'TV') { return 'ltv' }
    if ($bu3 -in @('SOUNDBAR', 'BLUETOOTH SPEAKER', 'SOUNDBAR & SPEAKER', 'HI-FI SYSTEM') -or $lv3 -in @('SOUNDBAR', 'BLUETOOTH SPEAKER', 'SOUNDBAR & SPEAKER')) { return 'av' }
    if ($bu3 -eq 'MONITOR' -or $lv3 -eq 'MONITOR') { return 'mnt' }
    if ($bu3 -eq 'PROJECTORS' -or $lv3 -eq 'PROJECTORS' -or $primary -match 'PROJECTOR|PROJETOR|CINEBEAM') { return 'proj' }
    if ($bu3 -eq 'AIR PURIFIER' -or $bu2 -eq 'AIR CARE' -or $primary -match 'AIR PURIFIER|AIR CARE|PURIFICADOR') { return 'aircare' }
    if ($bu3 -eq 'REFRIGERATOR' -or $lv3 -eq 'REFRIGERATOR' -or $primary -match 'REFRIGERATOR|FREEZER|GELADEIRA') { return 'ref' }
    if ($bu3 -in @('WASHER & DRYER', 'STYLER') -or $catEn -match 'WASHING|STYLER|LAVADORA') { return 'wm' }
    if ($bu3 -eq 'COOKING APPLIANCE' -or $catEn -match 'MICROWAVE|COOK|FORNO|MICRO-ONDAS') { return 'cooking' }

    # 3. Ar-Condicionado Residencial (RAC) vs Comercial (SAC)
    if ($bu2 -eq 'RESIDENTIAL AIR CONDITIONER') {
        if ($bu3 -match 'ACCESSORY') { return 'acc' }
        if ($catEn -match 'COMERCIAL LEVE' -and $bu3 -notmatch 'INVERTER|WALL|PORTABLE') { return 'sac' }
        return 'rac'
    }
    if ($bu2 -eq 'COMMERCIAL AIR CONDITIONER' -or $primary -match 'SYSTEM AIR CONDITION|COMMERCIAL AIR|COMERCIAL LEVE|VRF|CHILLER|CASSETE') {
        return 'sac'
    }

    # 4. Fallbacks seguros
    if ($catEn -match 'SOUNDBAR|HOME AUDIO|BLUETOOTH SPEAKER|HI-FI|XBOOM|AUDIO' -and $catEn -notmatch 'TVS') { return 'av' }
    if ($primary -match '\bTV\b|TELEVISION|OLED|QNED|NANOCELL|UHD|TVS\b') { return 'ltv' }
    if ($primary -match 'PORTABLE AIR|RESIDENTIAL AIR CONDITION|AIR CONDITION|ARES-CONDICIONADOS') { return 'rac' }
    if ($primary -match 'ACCESSOR') { return 'acc' }
    return 'other'
}

function Query-LgCoveoSkus($skuList) {
    $headers = @{
        'User-Agent' = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36'
        'X-Lge-LocaleCode' = 'BR'
        'Referer' = 'https://www.lg.com/br/'
    }
    $token = (Invoke-RestMethod -Uri 'https://www.lg.com/ncms/latam/api/v1/coveo/token' -Method Get -Headers $headers -TimeoutSec 12).token
    $coveoUrl = 'https://lgcorporationproduction0fxcu0qx.org.coveo.com/rest/search/v2?organizationId=lgcorporationproduction0fxcu0qx'

    $modelCodes = @($skuList | ForEach-Object { ([string]$_).Split('.')[0].Trim().ToUpper() } | Where-Object { $_ } | Select-Object -Unique)
    $byModel = @{}
    $bySkuPrefix = @{}

    # Consulta em lotes de 30 modelos para suportar planilhas futuras de qualquer tamanho
    for ($i = 0; $i -lt $modelCodes.Count; $i += 30) {
        $end = [Math]::Min($i + 29, $modelCodes.Count - 1)
        $chunk = $modelCodes[$i..$end]
        $inList = ($chunk | ForEach-Object { "`"$_`"" }) -join ','
        $body = @{
            searchHub = 'BR-B2C-Search'
            aq = "@ec_sales_model_code==($inList) NOT @ec_bundle_model_flag==`"Y`""
            numberOfResults = 80
            fieldsToInclude = @(
                'ec_sku', 'ec_sales_model_code', 'ec_price', 'ec_cheaper_price', 'ec_cheaper_percent',
                'ec_original_price', 'ec_stock_status', 'ec_large_image_addr', 'ec_model_url_path', 'ec_intro_text', 'ec_classification_flag_lv_2', 'ec_classification_flag_lv_3', 'ec_bu_name_3', 'ec_category_eng_name'
            )
        } | ConvertTo-Json -Depth 5

        $rawResp = Invoke-WebRequest -Uri $coveoUrl -Method Post -ContentType 'application/json' -Body $body -Headers @{
            'Authorization' = "Bearer $token"
        } -UseBasicParsing -TimeoutSec 15

        $safeJson = $rawResp.Content -creplace '"([A-Z][a-zA-Z0-9]*)"\s*:', '"_U_$1":'
        $parsed = $safeJson | ConvertFrom-Json

        foreach ($r in $parsed.results) {
            $raw = $r.raw
            if (!$raw) { continue }
            $raw | Add-Member -NotePropertyName "_title" -NotePropertyValue $r.title -Force
            $mc = ([string]$raw.ec_sales_model_code).ToUpper()
            $ecSku = ([string]$raw.ec_sku).ToUpper()
            if ($mc -and !$byModel.ContainsKey($mc)) { $byModel[$mc] = $raw }
            if ($ecSku) {
                $parts = $ecSku.Split('.')
                if ($parts.Length -ge 2) {
                    $pref = "$($parts[0]).$($parts[1])"
                    if (!$bySkuPrefix.ContainsKey($pref)) { $bySkuPrefix[$pref] = $raw }
                }
            }
        }
    }

    $resultMap = @{}
    foreach ($sku in $skuList) {
        $skuKey = ([string]$sku).Trim()
        if (!$skuKey) { continue }
        $skuUp = $skuKey.ToUpper()
        $mc = $skuUp.Split('.')[0]
        $raw = if ($bySkuPrefix.ContainsKey($skuUp)) { $bySkuPrefix[$skuUp] } elseif ($byModel.ContainsKey($mc)) { $byModel[$mc] } else { $null }
        if (!$raw) { continue }

        $pixPctNum = 0
        if ($raw.ec_cheaper_percent) {
            [double]::TryParse([string]$raw.ec_cheaper_percent, [System.Globalization.NumberStyles]::Any, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$pixPctNum) | Out-Null
        }
        $pixDec = if ($pixPctNum -gt 0 -and $pixPctNum -lt 50) { [Math]::Round($pixPctNum / 100.0, 4) } else { 0.05 }

        $ecPrice = if ($raw.ec_price -ne $null) { [double]$raw.ec_price } else { 0 }
        $ecCheaper = if ($raw.ec_cheaper_price -ne $null) { [double]$raw.ec_cheaper_price } else { 0 }

        $preco12x = 0
        if ($ecPrice -gt 0 -and ($ecPrice - $ecCheaper) -gt 0.05) {
            $preco12x = [Math]::Round($ecPrice, 2)
        }
        if ($preco12x -le 0) {
            $intro = [string]$raw.ec_intro_text
            if ($intro) {
                $mIntro = [regex]::Match($intro, 'R\$\s*([0-9\.]+,[0-9]{2})')
                if ($mIntro.Success) {
                    $numStr = $mIntro.Groups[1].Value.Replace('.', '').Replace(',', '.')
                    [double]::TryParse($numStr, [System.Globalization.NumberStyles]::Any, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$preco12x) | Out-Null
                }
            }
        }
        if ($preco12x -le 0) {
            if ($ecCheaper -gt 0 -and $pixDec -gt 0) { $preco12x = [Math]::Round($ecCheaper / (1.0 - $pixDec), 2) }
            elseif ($ecPrice -gt 0) { $preco12x = [Math]::Round($ecPrice, 2) }
        }

        $imgUrl = ''
        if ($raw.ec_large_image_addr) {
            $addr = [string]$raw.ec_large_image_addr
            if ($addr.StartsWith('http')) { $imgUrl = $addr }
            elseif ($addr.StartsWith('/content/')) { $imgUrl = "https://www.lg.com$addr" }
            else { $imgUrl = "https://www.lg.com/content/dam/channel/wcms$addr" }
        }

        if ($preco12x -gt 0) {
            $resultMap[$skuKey] = @{
                nome = if ($raw._title) { [string]$raw._title } else { $skuKey }
                precoSite = $preco12x
                pixSite = $pixDec
                precoPixSite = [Math]::Round($ecCheaper, 2)
                stockStatus = if ([string]$raw.ec_stock_status -eq 'IN_STOCK') { 'IN_STOCK' } else { 'OUT_OF_STOCK' }
                imageUrl = $imgUrl
                pageUrl = if ($raw.ec_model_url_path) { "https://www.lg.com$($raw.ec_model_url_path)" } else { "" }
                sigla = (Resolve-LgDashboardSigla $raw)
                fullEcSku = [string]$raw.ec_sku
            }
        }
    }
    return $resultMap
}

$script:FullStoreCatalogCache = @{
    fetchedAt = [DateTime]::MinValue
    items = @()
    allByDashSku = @{}
    allByModelCode = @{}
}
$script:ScopeCartsCache = @{}
$script:MasterCouponsCache = $null

function Get-LgMasterCouponsCatalog() {
    if ($script:MasterCouponsCache -ne $null) { return $script:MasterCouponsCache }
    $jsonFile = Join-Path $scriptDir "catalogo_cupons_novembro_all_bus.json"
    $couponsByCode = @{}
    $skusByDash = @{}
    $skusByModel = @{}
    $rawJsonStr = "{}"
    if (Test-Path $jsonFile) {
        try {
            $rawJsonStr = [System.IO.File]::ReadAllText($jsonFile, [System.Text.Encoding]::UTF8)
            $parsed = $rawJsonStr | ConvertFrom-Json
            if ($parsed.coupons) {
                foreach ($p in $parsed.coupons.PSObject.Properties) {
                    $cObj = $p.Value
                    $codeUp = ([string]$cObj.code).ToUpper().Trim()
                    $couponsByCode[$codeUp] = @{
                        code = $codeUp
                        group = [string]$cObj.group
                        partner = [string]$cObj.partner
                        discountPct = [double]$cObj.discountPct
                        skus = @($cObj.skus | ForEach-Object { ([string]$_).ToUpper().Trim() } | Where-Object { $_ })
                        bus = @($cObj.bus | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })
                    }
                }
            }
            if ($parsed.skus) {
                foreach ($p in $parsed.skus.PSObject.Properties) {
                    $sObj = $p.Value
                    $sKey = ([string]$sObj.sku).ToUpper().Trim()
                    $mKey = $sKey.Split('.')[0]
                    $entry = @{
                        sku = $sKey
                        modelCode = $mKey
                        bu = [string]$sObj.bu
                        pf = [string]$sObj.pf
                        series = [string]$sObj.series
                        status = [string]$sObj.status
                        classification = [string]$sObj.classification
                        discounts = $sObj.discounts
                        coupons = @($sObj.coupons | ForEach-Object { ([string]$_).ToUpper().Trim() } | Where-Object { $_ })
                    }
                    $skusByDash[$sKey] = $entry
                    if (-not $skusByModel.ContainsKey($mKey)) { $skusByModel[$mKey] = $entry }
                }
            }
        } catch {}
    }
    $script:MasterCouponsCache = @{
        rawJson = $rawJsonStr
        couponsByCode = $couponsByCode
        skusByDash = $skusByDash
        skusByModel = $skusByModel
    }
    return $script:MasterCouponsCache
}

$script:LgHttpClient = New-Object System.Net.Http.HttpClient
$script:LgHttpClient.Timeout = [TimeSpan]::FromSeconds(35)
$script:LgHttpClient.DefaultRequestHeaders.Add("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36")
$script:LgHttpClient.DefaultRequestHeaders.Add("Store", "br")
$script:LgHttpClient.DefaultRequestHeaders.Add("X-Lge-LocaleCode", "BR")
$script:LgHttpClient.DefaultRequestHeaders.Add("Origin", "https://www.lg.com")
$script:LgHttpClient.DefaultRequestHeaders.Add("Referer", "https://www.lg.com/br/cart/")

function Start-LgGqlAsync($query, $variables = $null) {
    $payload = @{ query = $query }
    if ($variables -ne $null) { $payload.variables = $variables }
    $json = $payload | ConvertTo-Json -Depth 12 -Compress
    $content = New-Object System.Net.Http.StringContent($json, [System.Text.Encoding]::UTF8, "application/json")
    return $script:LgHttpClient.PostAsync("https://www.lg.com/api/graphql", $content)
}

function Read-LgGqlTaskResult($task) {
    try {
        $respMsg = $task.GetAwaiter().GetResult()
        $str = $respMsg.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        if (!$str) { return $null }
        return ($str | ConvertFrom-Json)
    } catch {
        return $null
    }
}

function Get-LgBuLabelFromCode($buCode, $fallbackSigla = "") {
    switch (([string]$buCode).ToUpper()) {
        'IT'      { return 'IT · Monitores (MNT)' }
        'TV'      { return 'TV · Smart TVs (LTV)' }
        'AV'      { return 'AV · Áudio & Soundbars' }
        'REF'     { return 'REF · Geladeiras' }
        'W/M'     { return 'W/M · Lavadoras & Lava e Seca' }
        'WM'      { return 'W/M · Lavadoras & Lava e Seca' }
        'COOKING' { return 'Cooking · Micro-ondas & Fornos' }
        'RAC'     { return 'RAC · Ar Residencial' }
        'SAC'     { return 'SAC · Ar Comercial' }
    }
    switch ($fallbackSigla) {
        'ltv'     { return 'TV · Smart TVs (LTV)' }
        'rac'     { return 'RAC · Ar Residencial' }
        'sac'     { return 'SAC · Ar Comercial' }
        'mnt'     { return 'IT · Monitores (MNT)' }
        'ref'     { return 'REF · Geladeiras' }
        'wm'      { return 'W/M · Lavadoras & Lava e Seca' }
        'av'      { return 'AV · Áudio & Soundbars' }
        'cooking' { return 'Cooking · Micro-ondas & Cozinha' }
        'aircare' { return 'AirCare · Purificadores' }
        'proj'    { return 'Projetores & Telas' }
        default   { return 'Outros LG' }
    }
}

function Get-LgFullStoreCatalog($forceRefresh = $false, $customSkuQuery = "") {
    $master = Get-LgMasterCouponsCatalog
    $ageMin = ([DateTime]::UtcNow - $script:FullStoreCatalogCache.fetchedAt).TotalMinutes
    if ($forceRefresh -or $ageMin -ge 12 -or $script:FullStoreCatalogCache.items.Count -eq 0) {
        $headers = @{
            'User-Agent' = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
            'X-Lge-LocaleCode' = 'BR'
            'Referer' = 'https://www.lg.com/br/'
        }
        $token = (Invoke-RestMethod -Uri 'https://www.lg.com/ncms/latam/api/v1/coveo/token' -Method Get -Headers $headers -TimeoutSec 12).token
        $coveoUrl = 'https://lgcorporationproduction0fxcu0qx.org.coveo.com/rest/search/v2?organizationId=lgcorporationproduction0fxcu0qx'

        $body = @{
            searchHub = 'BR-B2C-Search'
            aq = '@ec_price>0 NOT @ec_bundle_model_flag=="Y" NOT @ec_category_eng_name="Parts" NOT @ec_category_eng_name="Pecas" NOT @ec_category_eng_name="Accessories"'
            numberOfResults = 600
            fieldsToInclude = @(
                'ec_sku', 'ec_sales_model_code', 'ec_price', 'ec_cheaper_price', 'ec_cheaper_percent',
                'ec_original_price', 'ec_stock_status', 'ec_large_image_addr', 'ec_model_url_path', 'ec_intro_text',
                'ec_classification_flag_lv_1', 'ec_classification_flag_lv_2', 'ec_classification_flag_lv_3',
                'ec_bu_name_2', 'ec_bu_name_3', 'ec_category_eng_name',
                'ec_product_tag1', 'ec_product_tag2', 'ec_product_tag2_end_day', 'ec_promotion_text'
            )
        } | ConvertTo-Json -Depth 5

        $rawResp = Invoke-WebRequest -Uri $coveoUrl -Method Post -ContentType 'application/json' -Body $body -Headers @{
            'Authorization' = "Bearer $token"
        } -UseBasicParsing -TimeoutSec 15

        $safeJson = $rawResp.Content -creplace '"([A-Z][a-zA-Z0-9]*)"\s*:', '"_U_$1":'
        $parsed = $safeJson | ConvertFrom-Json

        $seenCartSkus = @{}
        $catalogItems = @()
        $allByDashSku = @{}
        $allByModelCode = @{}
        $coveoTaggedCoupons = @{}

        foreach ($r in $parsed.results) {
            $raw = $r.raw
            if (!$raw) { continue }
            $fullEcSku = ([string]$raw.ec_sku).Trim().ToUpper()
            if (!$fullEcSku) { continue }
            $cartSku = $fullEcSku -replace '\.C$', ''
            $stockSt = if ([string]$raw.ec_stock_status -eq 'IN_STOCK') { 'IN_STOCK' } else { 'OUT_OF_STOCK' }

            $parts = $fullEcSku.Split('.')
            $dashSku = if ($parts.Length -ge 2) { "$($parts[0]).$($parts[1])" } else { $fullEcSku }
            $modelCode = ([string]$raw.ec_sales_model_code).ToUpper()
            if (!$modelCode) { $modelCode = $parts[0] }

            # Ignora combos casados TV+Soundbar (ex: OLED48C6.S40T, 100QNED85.S70TY) onde o 2o segmento e uma soundbar
            if ($parts.Length -ge 2 -and $parts[1] -match '^(S40T|S70TY|S60TR|S90TY|S95TR|SH5A)$') { continue }

            $pixPctNum = 0
            if ($raw.ec_cheaper_percent) {
                [double]::TryParse([string]$raw.ec_cheaper_percent, [System.Globalization.NumberStyles]::Any, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$pixPctNum) | Out-Null
            }
            $pixDec = if ($pixPctNum -gt 0 -and $pixPctNum -lt 50) { [Math]::Round($pixPctNum / 100.0, 4) } else { 0.05 }
            $ecPrice = if ($raw.ec_price -ne $null) { [double]$raw.ec_price } else { 0 }
            $ecCheaper = if ($raw.ec_cheaper_price -ne $null) { [double]$raw.ec_cheaper_price } else { 0 }
            if ($ecPrice -le 0 -and $ecCheaper -le 0) { continue }
            $preco12x = if ($ecPrice -gt 0 -and ($ecPrice - $ecCheaper) -gt 0.05) { [Math]::Round($ecPrice, 2) } elseif ($ecCheaper -gt 0 -and $pixDec -gt 0) { [Math]::Round($ecCheaper / (1.0 - $pixDec), 2) } else { [Math]::Round($ecPrice, 2) }

            $sigla = (Resolve-LgDashboardSigla $raw)
            if ($sigla -in @('b2b', 'acc')) { continue }
            $sheetMeta = if ($master.skusByDash.ContainsKey($dashSku)) { $master.skusByDash[$dashSku] } elseif ($master.skusByModel.ContainsKey($modelCode)) { $master.skusByModel[$modelCode] } else { $null }
            if ($sheetMeta -and $sheetMeta.bu) {
                $buCode = [string]$sheetMeta.bu
                $sigla = switch ($buCode.ToUpper()) {
                    'IT'      { 'mnt' }
                    'TV'      { 'ltv' }
                    'AV'      { 'av' }
                    'REF'     { 'ref' }
                    'W/M'     { 'wm' }
                    'COOKING' { 'cooking' }
                    'RAC'     { 'rac' }
                    'SAC'     { 'sac' }
                    default   { $sigla }
                }
            } else {
                $buCode = switch ($sigla) {
                    'mnt'     { 'IT' }
                    'ltv'     { 'TV' }
                    'av'      { 'AV' }
                    'ref'     { 'REF' }
                    'wm'      { 'W/M' }
                    'cooking' { 'Cooking' }
                    'rac'     { 'RAC' }
                    'sac'     { 'SAC' }
                    'aircare' { 'AirCare' }
                    'proj'    { 'PROJ' }
                    default   { 'OUTROS' }
                }
            }
            $catLabel = Get-LgBuLabelFromCode $buCode $sigla

            # Captura tag de cupom publicada na vitrine da pagina do produto (ec_product_tag2)
            $rawTag2 = if ($raw.ec_product_tag2) { ([string]$raw.ec_product_tag2).Trim().ToUpper() } else { "" }
            $coveoCouponTag = ""
            if ($rawTag2 -match '^[A-Z0-9_\-]{4,25}$' -and $rawTag2 -notmatch '^(12X|NOVO|EXCLUSIVO|COMBO|PROMO|BLACK|CUPOM)') {
                $coveoCouponTag = $rawTag2
            } elseif ($rawTag2 -match '^CUPOM[A-Z0-9]+$') {
                $coveoCouponTag = $rawTag2
            }

            $itemObj = @{
                fullEcSku = $fullEcSku
                cartSku = $cartSku
                dashSku = $dashSku
                modelCode = $modelCode
                nome = if ($r.title) { [string]$r.title } else { $dashSku }
                sigla = $sigla
                bu = $buCode
                pf = if ($sheetMeta) { [string]$sheetMeta.pf } else { "" }
                series = if ($sheetMeta) { [string]$sheetMeta.series } else { "" }
                inMasterSheet = ($sheetMeta -ne $null)
                mappedCoupons = if ($sheetMeta) { $sheetMeta.coupons } else { @() }
                coveoCouponTag = $coveoCouponTag
                coveoTagEndDay = if ($raw.ec_product_tag2_end_day) { [string]$raw.ec_product_tag2_end_day } else { "" }
                categoria = $catLabel
                stockStatus = $stockSt
                preco12x = $preco12x
                pixDec = $pixDec
                precoPix = [Math]::Round($ecCheaper, 2)
                pageUrl = if ($raw.ec_model_url_path) { "https://www.lg.com$($raw.ec_model_url_path)" } else { "https://www.lg.com/br/" }
            }

            if ($coveoCouponTag) {
                if (-not $coveoTaggedCoupons.ContainsKey($coveoCouponTag)) {
                    $coveoTaggedCoupons[$coveoCouponTag] = @()
                }
                if (($coveoTaggedCoupons[$coveoCouponTag] | Where-Object { $_.dashSku -eq $dashSku }).Count -eq 0) {
                    $coveoTaggedCoupons[$coveoCouponTag] += $itemObj
                }
            }

            if (-not $allByDashSku.ContainsKey($dashSku) -or $stockSt -eq 'IN_STOCK') {
                $allByDashSku[$dashSku] = $itemObj
            }
            if (-not $allByModelCode.ContainsKey($modelCode) -or $stockSt -eq 'IN_STOCK') {
                $allByModelCode[$modelCode] = $itemObj
            }

            if ($stockSt -eq 'IN_STOCK' -and -not $seenCartSkus.ContainsKey($cartSku)) {
                $seenCartSkus[$cartSku] = $true
                $catalogItems += $itemObj
            }
        }
        $script:FullStoreCatalogCache = @{
            fetchedAt = [DateTime]::UtcNow
            items = $catalogItems
            allByDashSku = $allByDashSku
            allByModelCode = $allByModelCode
            coveoTaggedCoupons = $coveoTaggedCoupons
        }
    }
    return $script:FullStoreCatalogCache.items
}

function Test-LgItemMatchesScope($item, $scope) {
    switch ($scope) {
        "IT"      { return ($item.bu -eq 'IT' -or $item.sigla -eq 'mnt') }
        "MNT"     { return ($item.bu -eq 'IT' -or $item.sigla -eq 'mnt') }
        "TV"      { return ($item.bu -eq 'TV' -or $item.sigla -eq 'ltv') }
        "LTV"     { return ($item.bu -eq 'TV' -or $item.sigla -eq 'ltv') }
        "AV"      { return ($item.bu -eq 'AV' -or $item.sigla -eq 'av') }
        "REF"     { return ($item.bu -eq 'REF' -or $item.sigla -eq 'ref') }
        "WM"      { return ($item.bu -eq 'W/M' -or $item.sigla -eq 'wm') }
        "W/M"     { return ($item.bu -eq 'W/M' -or $item.sigla -eq 'wm') }
        "COOKING" { return ($item.bu -eq 'Cooking' -or $item.sigla -eq 'cooking') }
        "RAC"     { return ($item.bu -eq 'RAC' -or $item.sigla -eq 'rac') }
        "SAC"     { return ($item.bu -eq 'SAC' -or $item.sigla -eq 'sac') }
        "AIRCARE" { return ($item.sigla -eq 'aircare') }
        "PROJ"    { return ($item.sigla -eq 'proj') }
        "ALL_PLANILHA" { return ($item.inMasterSheet -eq $true) }
        default   { return $true }
    }
}

function Select-LgCatalogForScope($categoryScope, $customSkusList, $panelSkusList, $forceRefresh = $false, $cleanCoupons = @()) {
    $allItems = Get-LgFullStoreCatalog $forceRefresh
    $scope = if ($categoryScope) { ([string]$categoryScope).Trim().ToUpper() } else { "ALL_FAST" }

    # 1. Se o usuario informou SKU(s) especifico(s), filtra exatamente por eles
    $cleanCustom = @($customSkusList | ForEach-Object { ([string]$_).Trim().ToUpper() -replace '^BR\.','' } | Where-Object { $_ })
    if ($cleanCustom.Count -gt 0 -and $scope -eq "CUSTOM_SKU") {
        $matched = @($allItems | Where-Object {
            $item = $_
            ($cleanCustom | Where-Object { $item.fullEcSku.StartsWith($_) -or $item.dashSku.StartsWith($_) -or $item.modelCode -eq $_.Split('.')[0] -or $item.nome.ToUpper().Contains($_) }).Count -gt 0
        })
        if ($matched.Count -gt 0) { return $matched }
    }

    # 2. Para ser 100% FIEL ao Magento (mesmo para cupons que NAO estao na planilha!),
    # testamos TODOS os produtos em estoque da BU escolhida (ou 100% dos ~190 produtos da loja no modo padrao ALL_FAST / ALL_FULL),
    # organizados em carrinhos puros por BU (mantidos em cache aquecido no servidor)!
    $selected = @()
    switch ($scope) {
        { $_ -in @("IT","MNT","TV","LTV","AV","REF","WM","W/M","COOKING","RAC","SAC","AIRCARE","PROJ") } {
            $selected = @($allItems | Where-Object { Test-LgItemMatchesScope $_ $scope })
        }
        "ALL_PLANILHA" {
            $selected = @($allItems | Where-Object { $_.inMasterSheet -eq $true })
        }
        "PANEL_ONLY" {
            $panelModels = @($panelSkusList | ForEach-Object { ([string]$_).Trim().ToUpper().Split('.')[0] } | Where-Object { $_ })
            $selected = @($allItems | Where-Object { $panelModels -contains $_.modelCode })
        }
        default {
            # ALL_FAST e ALL_FULL agora usam o Pool 100% da Loja no Magento (~190 produtos reais separados por BU),
            # garantindo que NENHUM cupom fora da planilha ou de 1 unico SKU passe despercebido!
            $selected = $allItems
        }
    }

    if ($cleanCustom.Count -gt 0) {
        $extraMatched = @($allItems | Where-Object {
            $item = $_
            ($cleanCustom | Where-Object { $item.fullEcSku.StartsWith($_) -or $item.dashSku.StartsWith($_) -or $item.modelCode -eq $_.Split('.')[0] }).Count -gt 0
        })
        $existingCartSkus = @($selected | ForEach-Object { $_.cartSku })
        foreach ($em in $extraMatched) {
            if ($existingCartSkus -notcontains $em.cartSku) { $selected += $em }
        }
    }

    return $selected
}

function Ensure-LgScopeParallelCarts($scopeKey, $selectedItems, $forceNewCart = $false) {
    if ($script:ScopeCartsCache.ContainsKey($scopeKey) -and !$forceNewCart) {
        $cached = $script:ScopeCartsCache[$scopeKey]
        $ageMin = ([DateTime]::UtcNow - $cached.createdAt).TotalMinutes
        if ($ageMin -lt 20 -and $cached.cartIds.Count -gt 0) {
            return $cached
        }
    }

    # Agrupa os produtos por BU em carrinhos puros de ate 15 itens por BU!
    # Assim nunca mistura BUs incompativeis e ja identifica na Etapa 1 em quais BUs o cupom esta ativo no Magento!
    $chunkSize = 15
    $chunks = @()
    $chunkBus = @()
    foreach ($buGrp in ($selectedItems | Group-Object { $_.bu })) {
        $gList = @($buGrp.Group)
        for ($i = 0; $i -lt $gList.Count; $i += $chunkSize) {
            $end = [Math]::Min($i + $chunkSize - 1, $gList.Count - 1)
            $chunks += , @($gList[$i..$end])
            $chunkBus += [string]$buGrp.Name
        }
    }

    $createTasks = @($chunks | ForEach-Object { Start-LgGqlAsync "mutation { createEmptyCart }" })
    [System.Threading.Tasks.Task]::WaitAll($createTasks)

    $cartIds = @()
    $validChunks = @()
    $validChunkBus = @()
    for ($i = 0; $i -lt $createTasks.Count; $i++) {
        $resObj = Read-LgGqlTaskResult $createTasks[$i]
        $cid = if ($resObj -and $resObj.data) { [string]$resObj.data.createEmptyCart } else { "" }
        if ($cid) {
            $cartIds += $cid
            $validChunks += , $chunks[$i]
            $validChunkBus += $chunkBus[$i]
        }
    }

    $metaByCartSku = @{}
    $orderedCartSkus = @()
    foreach ($it in $selectedItems) {
        $metaByCartSku[$it.cartSku] = $it
        $orderedCartSkus += $it.cartSku
    }

    $actualSalableCartSkus = @{}
    $qAdd = 'mutation ($cartId: String!, $items: [CartItemInput!]!) { addProductsToCart(cartId: $cartId, cartItems: $items) { cart { id items { product { sku name } prices { row_total_including_tax { value } } } } user_errors { code message } } }'
    $addTasks = @()
    for ($i = 0; $i -lt $cartIds.Count; $i++) {
        $itemsInput = @($validChunks[$i] | ForEach-Object { @{ sku = $_.fullEcSku; quantity = 1 } })
        $addTasks += (Start-LgGqlAsync $qAdd @{ cartId = $cartIds[$i]; items = $itemsInput })
    }
    if ($addTasks.Count -gt 0) {
        [System.Threading.Tasks.Task]::WaitAll($addTasks)
        foreach ($at in $addTasks) {
            $addObj = Read-LgGqlTaskResult $at
            if ($addObj -and $addObj.data -and $addObj.data.addProductsToCart -and $addObj.data.addProductsToCart.cart.items) {
                foreach ($ci in $addObj.data.addProductsToCart.cart.items) {
                    $cSku = ([string]$ci.product.sku).ToUpper()
                    $actualSalableCartSkus[$cSku] = $true
                    if ($metaByCartSku.ContainsKey($cSku)) {
                        $metaByCartSku[$cSku].stockStatus = "IN_STOCK"
                        if ($ci.prices.row_total_including_tax.value) {
                            $metaByCartSku[$cSku].preco12x = [Math]::Round([double]$ci.prices.row_total_including_tax.value, 2)
                        }
                    }
                }
            }
        }
    }

    # Marca como OUT_OF_STOCK qualquer SKU que a Coveo dizia IN_STOCK mas o Magento recusou por falta de estoque real!
    foreach ($cSku in $orderedCartSkus) {
        if (-not $actualSalableCartSkus.ContainsKey($cSku)) {
            $metaByCartSku[$cSku].stockStatus = "OUT_OF_STOCK"
        }
    }

    $entry = @{
        createdAt = [DateTime]::UtcNow
        cartIds = $cartIds
        cartBus = $validChunkBus
        metaByCartSku = $metaByCartSku
        orderedCartSkus = @($orderedCartSkus | Where-Object { $actualSalableCartSkus.ContainsKey($_) })
        rejectedOutStockSkus = @($orderedCartSkus | Where-Object { -not $actualSalableCartSkus.ContainsKey($_) })
    }
    $script:ScopeCartsCache[$scopeKey] = $entry
    return $entry
}

function Build-MasterSheetMappedSkusList($cpCode, $effectivePct, $scope) {
    $master = Get-LgMasterCouponsCatalog
    if (-not $master.couponsByCode.ContainsKey($cpCode)) { return @() }
    $cpInfo = $master.couponsByCode[$cpCode]
    $pct = if ($effectivePct -gt 0) { $effectivePct } else { [double]$cpInfo.discountPct }
    $allByDash = $script:FullStoreCatalogCache.allByDashSku
    $allByModel = $script:FullStoreCatalogCache.allByModelCode

    $list = @()
    foreach ($sKey in $cpInfo.skus) {
        $mKey = $sKey.Split('.')[0]
        $sMeta = if ($master.skusByDash.ContainsKey($sKey)) { $master.skusByDash[$sKey] } else { $null }
        $coveoIt = if ($allByDash.ContainsKey($sKey)) { $allByDash[$sKey] } elseif ($allByModel.ContainsKey($mKey)) { $allByModel[$mKey] } else { $null }

        $buCode = if ($sMeta -and $sMeta.bu) { [string]$sMeta.bu } elseif ($coveoIt) { [string]$coveoIt.bu } else { "LG" }
        $coveoSigla = if ($coveoIt) { [string]$coveoIt.sigla } else { "" }
        $catLabel = Get-LgBuLabelFromCode $buCode $coveoSigla

        if ($scope -in @("IT","MNT","TV","LTV","AV","REF","WM","W/M","COOKING","RAC","SAC")) {
            $dummyItem = @{ bu = $buCode; sigla = $coveoSigla }
            if (-not (Test-LgItemMatchesScope $dummyItem $scope)) { continue }
        }

        $p12 = if ($coveoIt) { [double]$coveoIt.preco12x } else { 0 }
        $pixDec = if ($coveoIt) { [double]$coveoIt.pixDec } else { 0.05 }
        $discReais = if ($p12 -gt 0 -and $pct -gt 0) { [Math]::Round($p12 * ($pct / 100.0), 2) } else { 0 }
        $finalPix = if ($p12 -gt 0) { [Math]::Round($p12 * (1.0 - ($pct / 100.0) - $pixDec), 2) } else { 0 }

        $list += @{
            sku = $sKey
            modelCode = $mKey
            nome = if ($coveoIt -and $coveoIt.nome) { $coveoIt.nome } elseif ($sMeta) { "$($sMeta.bu) $($sMeta.pf) $($sMeta.series) ($sKey)".Trim() } else { $sKey }
            bu = $buCode
            pf = if ($sMeta) { [string]$sMeta.pf } else { "" }
            series = if ($sMeta) { [string]$sMeta.series } else { "" }
            categoria = $catLabel
            stockStatus = if ($coveoIt) { [string]$coveoIt.stockStatus } else { "OUT_OF_STOCK" }
            verifiedInCart = $false
            inMasterSheet = $true
            inMasterSheetForCoupon = $true
            discoveredOutsideSheet = $false
            preco12x = $p12
            descontoReais = $discReais
            descontoPct = $pct
            pixPct = [Math]::Round($pixDec * 100, 1)
            precoFinalPix = $finalPix
            pageUrl = if ($coveoIt -and $coveoIt.pageUrl) { $coveoIt.pageUrl } else { "https://www.lg.com/br/search?search=$mKey" }
        }
    }
    return $list
}

function Invoke-LgBatchCheckCouponsOnCarts($cleanCoupons, $cartIds, $cartBus) {
    # Respeita o limite estrito do Magento GraphQL: Max Aliases = 10 (usa lotes de 9 aliases c0..c8!)
    $summaryByCoupon = @{}
    foreach ($cp in $cleanCoupons) {
        $summaryByCoupon[$cp] = @{
            code = $cp
            matchingCartIds = @()
            matchingBus = @()
            msg = "Cupom inválido, expirado ou indisponível nos produtos do site."
            isExpired = $false
            couponId = ""
            ruleId = ""
        }
    }

    for ($bIdx = 0; $bIdx -lt $cleanCoupons.Count; $bIdx += 9) {
        $bEnd = [Math]::Min($bIdx + 8, $cleanCoupons.Count - 1)
        $batchCps = @($cleanCoupons[$bIdx..$bEnd])
        $aliases = for ($i = 0; $i -lt $batchCps.Count; $i++) {
            $cp = $batchCps[$i]
            "c${i}: checkCouponAvailable(coupon_code: `"$cp`", cart_id: `$cartId) { status message data { type status message coupon_code coupon { code coupon_id rule_id combinable_coupons } } }"
        }
        $batchQuery = "query (`$cartId: String!) { " + ($aliases -join " ") + " }"
        $checkTasks = @($cartIds | ForEach-Object { Start-LgGqlAsync $batchQuery @{ cartId = $_ } })
        [System.Threading.Tasks.Task]::WaitAll($checkTasks)
        $checkResultsByCart = @($checkTasks | ForEach-Object { Read-LgGqlTaskResult $_ })

        for ($i = 0; $i -lt $batchCps.Count; $i++) {
            $cp = $batchCps[$i]
            $aliasKey = "c$i"
            $entry = $summaryByCoupon[$cp]

            for ($cIdx = 0; $cIdx -lt $cartIds.Count; $cIdx++) {
                $cRes = $checkResultsByCart[$cIdx]
                $node = if ($cRes -and $cRes.data) { $cRes.data.$aliasKey } else { $null }
                $d0 = if ($node -and $node.data -and $node.data.Count -gt 0) { $node.data[0] } else { $null }
                if ($d0) {
                    if ($d0.message) {
                        $entry.msg = [string]$d0.message
                        if ($entry.msg -match 'não é mais válido|expirad') { $entry.isExpired = $true }
                    }
                    if ($d0.status -eq $true) {
                        $entry.matchingCartIds += $cartIds[$cIdx]
                        if ($cartBus -and $cIdx -lt $cartBus.Count) {
                            $buName = $cartBus[$cIdx]
                            if ($buName -and $entry.matchingBus -notcontains $buName) { $entry.matchingBus += $buName }
                        }
                        if ($d0.coupon -and $d0.coupon.coupon_id) { $entry.couponId = [string]$d0.coupon.coupon_id }
                        if ($d0.coupon -and $d0.coupon.rule_id) { $entry.ruleId = [string]$d0.coupon.rule_id }
                    }
                }
            }
        }
    }
    return $summaryByCoupon
}

function Validate-LgCouponsLive($couponList, $requestedSkus, $forceNewCart = $false, $categoryScope = "ALL_FAST", $customSkus = @()) {
    $totalSw = [System.Diagnostics.Stopwatch]::StartNew()
    $master = Get-LgMasterCouponsCatalog
    $cleanCoupons = @($couponList | ForEach-Object { ([string]$_).Trim().ToUpper() } | Where-Object { $_ -match '^[A-Z0-9_\-]+$' } | Select-Object -Unique)
    if ($cleanCoupons.Count -eq 0) {
        throw "Digite pelo menos 1 código de cupom para validar."
    }

    $scope = if ($categoryScope) { ([string]$categoryScope).Trim().ToUpper() } else { "ALL_FAST" }
    $selectedItems = Select-LgCatalogForScope $scope $customSkus $requestedSkus $forceNewCart $cleanCoupons
    if ($selectedItems.Count -eq 0) {
        throw "Nenhum produto em estoque encontrado na LG.com/br para o filtro selecionado."
    }

    $customSig = (($customSkus | ForEach-Object { ([string]$_).Trim().ToUpper() }) -join ",")
    $poolScopeName = if ($scope -in @("ALL_FAST","ALL_FULL") -and !$customSig) { "FULL_STORE_POOL" } else { "${scope}__${customSig}" }
    $scopeKey = "${poolScopeName}__$($selectedItems.Count)"
    $cartGroup = Ensure-LgScopeParallelCarts $scopeKey $selectedItems $forceNewCart
    $cartIds = $cartGroup.cartIds
    $cartBus = $cartGroup.cartBus
    $metaByCartSku = $cartGroup.metaByCartSku
    $coveoTaggedMap = if ($script:FullStoreCatalogCache.coveoTaggedCoupons) { $script:FullStoreCatalogCache.coveoTaggedCoupons } else { @{} }

    # Inicializa mapa de SKUs realmente disponiveis no carrinho do Magento
    $skuResultsMap = @{}
    foreach ($cSku in $cartGroup.orderedCartSkus) {
        $m = $metaByCartSku[$cSku]
        $skuResultsMap[$cSku] = @{
            sku = $m.dashSku
            fullEcSku = $m.fullEcSku
            cartSku = $m.cartSku
            modelCode = $m.modelCode
            nome = $m.nome
            bu = $m.bu
            pf = $m.pf
            categoria = $m.categoria
            sigla = $m.sigla
            stockStatus = $m.stockStatus
            coveoCouponTag = $m.coveoCouponTag
            inMasterSheet = $m.inMasterSheet
            mappedCoupons = $m.mappedCoupons
            preco12x = $m.preco12x
            pixPct = [Math]::Round($m.pixDec * 100, 1)
            pixDec = $m.pixDec
            precoPixSemCupom = $m.precoPix
            pageUrl = $m.pageUrl
            activeCoupons = @()
        }
    }

    # Etapa 1: Executa checkCouponAvailable em lotes de ate 9 aliases em TODOS os carrinhos do escopo (100% da loja ou BU)!
    $s1Sw = [System.Diagnostics.Stopwatch]::StartNew()
    $checkSummary = Invoke-LgBatchCheckCouponsOnCarts $cleanCoupons $cartIds $cartBus
    $s1Sw.Stop()
    $perCouponStage1Ms = [Math]::Max(80, [int]($s1Sw.ElapsedMilliseconds / [Math]::Max(1, $cleanCoupons.Count)))

    $qOneShotApply = @"
mutation (`$cartId: String!, `$coupon: String!) {
  clear: applyMultiCoupon(input: { cart_id: `$cartId, list_coupon: [], postcode: "" }) { status message }
  apply: applyCouponToCart(input: { cart_id: `$cartId, coupon_code: `$coupon }) {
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
}
"@

    $couponResults = @()
    $cartsTouched = @()

    for ($i = 0; $i -lt $cleanCoupons.Count; $i++) {
        $cp = $cleanCoupons[$i]
        $chkInfo = $checkSummary[$cp]
        $matchingCartIds = $chkInfo.matchingCartIds
        $msg = $chkInfo.msg
        $isExpired = $chkInfo.isExpired
        $couponId = $chkInfo.couponId
        $ruleId = $chkInfo.ruleId
        $masterInfo = if ($master.couponsByCode.ContainsKey($cp)) { $master.couponsByCode[$cp] } else { $null }
        $cpSheetSkusSet = @{}
        if ($masterInfo) {
            foreach ($ms in $masterInfo.skus) {
                $cpSheetSkusSet[$ms] = $true
                $cpSheetSkusSet[$ms.Split('.')[0]] = $true
            }
        }
        $coveoTaggedItems = if ($coveoTaggedMap.ContainsKey($cp)) { @($coveoTaggedMap[$cp]) } else { @() }

        if ($matchingCartIds.Count -eq 0) {
            $sheetList = @(if ($masterInfo) { Build-MasterSheetMappedSkusList $cp $masterInfo.discountPct $scope })
            if ($sheetList.Count -eq 0 -and $coveoTaggedItems.Count -gt 0) {
                $tagPct = if ($cp -match '(\d+)$') { [double]$Matches[1] } else { 0 }
                foreach ($ti in $coveoTaggedItems) {
                    $discR = if ($ti.preco12x -gt 0 -and $tagPct -gt 0) { [Math]::Round($ti.preco12x * ($tagPct / 100.0), 2) } else { 0 }
                    $finP = if ($ti.preco12x -gt 0) { [Math]::Round($ti.preco12x * (1.0 - ($tagPct / 100.0) - $ti.pixDec), 2) } else { 0 }
                    $sheetList += @{
                        sku = $ti.dashSku; modelCode = $ti.modelCode; nome = $ti.nome; bu = $ti.bu; pf = $ti.pf; series = $ti.series
                        categoria = $ti.categoria; stockStatus = $ti.stockStatus; verifiedInCart = $false; inMasterSheet = $false
                        coveoTagged = $true; preco12x = $ti.preco12x; descontoReais = $discR; descontoPct = $tagPct
                        pixPct = [Math]::Round($ti.pixDec * 100, 1); precoFinalPix = $finP; pageUrl = $ti.pageUrl
                    }
                }
            }
            $stLabel = if ($coveoTaggedItems.Count -gt 0) {
                "⚠️ TAG NO SITE, MAS INATIVO NO MAGENTO ❌"
            } elseif ($isExpired) {
                "EXPIRADO NO MAGENTO ⏰"
            } else {
                "INATIVO / INVÁLIDO ❌"
            }
            $couponResults += @{
                code = $cp
                active = $false
                isExpired = $isExpired
                hasCoveoTagDiscrepancy = ($coveoTaggedItems.Count -gt 0)
                coveoTaggedSkusCount = $coveoTaggedItems.Count
                statusLabel = $stLabel
                ruleName = ""
                ruleId = $ruleId
                couponId = $couponId
                message = $msg
                discountPct = 0
                inMasterSheet = ($masterInfo -ne $null)
                channelGroup = if ($masterInfo) { $masterInfo.group } elseif ($coveoTaggedItems.Count -gt 0) { "Tag Vitrine Site (Coveo)" } else { "Avulso / Fora da Planilha" }
                partner = if ($masterInfo) { $masterInfo.partner } else { "" }
                sheetDiscountPct = if ($masterInfo) { $masterInfo.discountPct } elseif ($cp -match '(\d+)$') { [int]$Matches[1] } else { 0 }
                sheetTotalSkus = if ($masterInfo) { $masterInfo.skus.Count } else { 0 }
                sheetBus = if ($masterInfo) { $masterInfo.bus } else { @() }
                sheetMappedSkus = $sheetList
                totalDiscountReais = 0
                eligibleSkusCount = 0
                verifiedInCartCount = 0
                discoveredOutsideSheetCount = 0
                categories = @()
                activeBus = @()
                eligibleSkus = @()
                elapsedMs = $perCouponStage1Ms
            }
            continue
        }

        # Etapa 2: Dispara applyCouponToCart EM PARALELO em TODOS os carrinhos onde o cupom deu match no Magento!
        $s2Sw = [System.Diagnostics.Stopwatch]::StartNew()
        $applyTasks = @($matchingCartIds | ForEach-Object {
            if ($cartsTouched -notcontains $_) { $cartsTouched += $_ }
            Start-LgGqlAsync $qOneShotApply @{ cartId = $_; coupon = $cp }
        })
        [System.Threading.Tasks.Task]::WaitAll($applyTasks)
        $s2Sw.Stop()
        $totCouponMs = $perCouponStage1Ms + [int]$s2Sw.ElapsedMilliseconds

        $eligibleSkus = @()
        $seenEligibleSkus = @{}
        $seenEligibleDashSkus = @{}
        $catsSet = @()
        $activeBusSet = @()
        $maxPct = 0
        $totDiscReais = 0
        $ruleName = ""
        $discoveredOutsideSheetCount = 0

        foreach ($at in $applyTasks) {
            $applyResp = Read-LgGqlTaskResult $at
            $appliedCart = if ($applyResp -and $applyResp.data -and $applyResp.data.apply) { $applyResp.data.apply.cart } else { $null }
            if (!$appliedCart -or !$appliedCart.applied_coupons -or $appliedCart.applied_coupons.Count -eq 0) { continue }

            $acInfo = $appliedCart.applied_coupons[0]
            if (!$ruleName -and $acInfo.rule_name) { $ruleName = [string]$acInfo.rule_name }
            if ($appliedCart.prices.discounts -and $appliedCart.prices.discounts.Count -gt 0) {
                $totDiscReais += [Math]::Round([double]$appliedCart.prices.discounts[0].amount.value, 2)
            }

            foreach ($it in $appliedCart.items) {
                $itDisc = if ($it.prices.total_item_discount -and $it.prices.total_item_discount.value) { [double]$it.prices.total_item_discount.value } else { 0 }
                if ($itDisc -le 0.01) { continue }

                $cSku = ([string]$it.product.sku).ToUpper()
                if ($seenEligibleSkus.ContainsKey($cSku)) { continue }
                $seenEligibleSkus[$cSku] = $true

                $itPrice = [Math]::Round([double]$it.prices.row_total_including_tax.value, 2)
                $itDiscRound = [Math]::Round($itDisc, 2)
                $pct = if ($itPrice -gt 0) { [Math]::Round(($itDisc / $itPrice) * 100, 1) } else { 0 }
                if ($pct -gt $maxPct) { $maxPct = $pct }

                $meta = if ($metaByCartSku.ContainsKey($cSku)) { $metaByCartSku[$cSku] } else {
                    @{ dashSku = $cSku; modelCode = $cSku.Split('.')[0]; nome = [string]$it.product.name; bu = "LG"; pf = ""; series = ""; inMasterSheet = $false; stockStatus = "IN_STOCK"; categoria = "Outros LG"; sigla = ""; pixDec = 0.05; pageUrl = "https://www.lg.com/br/" }
                }
                $seenEligibleDashSkus[$meta.dashSku] = $true
                $seenEligibleDashSkus[$meta.modelCode] = $true

                $wasInSheetForCp = ($cpSheetSkusSet.ContainsKey($meta.dashSku) -or $cpSheetSkusSet.ContainsKey($meta.modelCode))
                $isOutsideSheet = (-not $wasInSheetForCp)
                if ($isOutsideSheet) { $discoveredOutsideSheetCount++ }

                $pixDec = [double]$meta.pixDec
                $precoFinalPix = [Math]::Round($itPrice * (1.0 - ($pct / 100.0) - $pixDec), 2)

                if ($catsSet -notcontains $meta.categoria) { $catsSet += $meta.categoria }
                if ($meta.bu -and $activeBusSet -notcontains $meta.bu) { $activeBusSet += $meta.bu }

                $skuEntry = @{
                    sku = $meta.dashSku
                    modelCode = $meta.modelCode
                    nome = $meta.nome
                    bu = $meta.bu
                    pf = $meta.pf
                    series = $meta.series
                    categoria = $meta.categoria
                    stockStatus = "IN_STOCK"
                    verifiedInCart = $true
                    inMasterSheet = $meta.inMasterSheet
                    inMasterSheetForCoupon = $wasInSheetForCp
                    discoveredOutsideSheet = $isOutsideSheet
                    preco12x = $itPrice
                    descontoReais = $itDiscRound
                    descontoPct = $pct
                    pixPct = [Math]::Round($pixDec * 100, 1)
                    precoFinalPix = $precoFinalPix
                    pageUrl = $meta.pageUrl
                }
                $eligibleSkus += $skuEntry

                if ($skuResultsMap.ContainsKey($cSku)) {
                    $skuResultsMap[$cSku].activeCoupons += @{
                        code = $cp
                        ruleName = if ($ruleName) { $ruleName } else { "CRM - $cp" }
                        descontoPct = $pct
                        descontoReais = $itDiscRound
                        precoFinalPix = $precoFinalPix
                    }
                }
            }
        }

        $verifiedInCartCount = $eligibleSkus.Count

        # Adiciona os SKUs da planilha que estavam SEM ESTOQUE hoje no Magento apenas para transparencia de auditoria (marcados claramente como verifiedInCart = false)
        if ($verifiedInCartCount -gt 0 -and $masterInfo -and $scope -ne "CUSTOM_SKU") {
            $sheetSkus = Build-MasterSheetMappedSkusList $cp $maxPct $scope
            foreach ($ss in $sheetSkus) {
                if (-not $seenEligibleDashSkus.ContainsKey($ss.sku) -and -not $seenEligibleDashSkus.ContainsKey($ss.modelCode)) {
                    $seenEligibleDashSkus[$ss.sku] = $true
                    $eligibleSkus += $ss
                }
            }
        }

        if ($verifiedInCartCount -eq 0) {
            $sheetList = @(if ($masterInfo) { Build-MasterSheetMappedSkusList $cp $masterInfo.discountPct $scope })
            $couponResults += @{
                code = $cp
                active = $false
                isExpired = $isExpired
                hasCoveoTagDiscrepancy = ($coveoTaggedItems.Count -gt 0)
                coveoTaggedSkusCount = $coveoTaggedItems.Count
                statusLabel = "INATIVO / INVÁLIDO ❌"
                ruleName = $ruleName
                ruleId = $ruleId
                couponId = $couponId
                message = "O cupom está registrado no sistema, mas não gerou desconto em nenhum dos $($cartGroup.orderedCartSkus.Count) produtos em estoque testados no Magento."
                discountPct = 0
                inMasterSheet = ($masterInfo -ne $null)
                channelGroup = if ($masterInfo) { $masterInfo.group } else { "Avulso / Fora da Planilha" }
                partner = if ($masterInfo) { $masterInfo.partner } else { "" }
                sheetDiscountPct = if ($masterInfo) { $masterInfo.discountPct } else { 0 }
                sheetTotalSkus = if ($masterInfo) { $masterInfo.skus.Count } else { 0 }
                sheetBus = if ($masterInfo) { $masterInfo.bus } else { @() }
                sheetMappedSkus = $sheetList
                totalDiscountReais = 0
                eligibleSkusCount = 0
                verifiedInCartCount = 0
                discoveredOutsideSheetCount = 0
                categories = @()
                activeBus = @()
                eligibleSkus = @()
                elapsedMs = $totCouponMs
            }
        } else {
            if (!$ruleName) { $ruleName = "CRM - $cp" }
            $inStockEligibleCount = @($eligibleSkus | Where-Object { $_.stockStatus -eq 'IN_STOCK' }).Count
            $couponResults += @{
                code = $cp
                active = $true
                isExpired = $false
                hasCoveoTagDiscrepancy = $false
                coveoTaggedSkusCount = $coveoTaggedItems.Count
                statusLabel = "ATIVO NO MAGENTO ✅"
                ruleName = $ruleName
                ruleId = $ruleId
                couponId = $couponId
                message = "Confirmado diretamente no carrinho Magento em $verifiedInCartCount produto(s) em estoque!"
                discountPct = $maxPct
                inMasterSheet = ($masterInfo -ne $null)
                channelGroup = if ($masterInfo) { $masterInfo.group } else { "🆕 Ativo Fora da Planilha" }
                partner = if ($masterInfo) { $masterInfo.partner } else { "MAGENTO" }
                sheetDiscountPct = if ($masterInfo) { $masterInfo.discountPct } else { $maxPct }
                sheetTotalSkus = if ($masterInfo) { $masterInfo.skus.Count } else { $verifiedInCartCount }
                sheetBus = if ($masterInfo) { $masterInfo.bus } else { $activeBusSet }
                sheetMappedSkus = @()
                totalDiscountReais = [Math]::Round($totDiscReais, 2)
                eligibleSkusCount = $eligibleSkus.Count
                inStockEligibleCount = $inStockEligibleCount
                verifiedInCartCount = $verifiedInCartCount
                discoveredOutsideSheetCount = $discoveredOutsideSheetCount
                categories = $catsSet
                activeBus = $activeBusSet
                eligibleSkus = $eligibleSkus
                elapsedMs = $totCouponMs
            }
        }
    }

    $totalSw.Stop()
    $testedSkusList = @($cartGroup.orderedCartSkus | ForEach-Object { $skuResultsMap[$_] })

    return @{
        ok = $true
        validatedAt = (Get-Date).ToString("yyyy-MM-ddTHH:mm:ssK")
        elapsedMs = [int]$totalSw.ElapsedMilliseconds
        categoryScope = $scope
        testedSkusCount = $testedSkusList.Count
        coupons = $couponResults
        testedSkus = $testedSkusList
    }
}

function Discover-LgActiveCouponsLive($extraCoupons = @(), $forceNewCart = $false) {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $allItems = Get-LgFullStoreCatalog $forceNewCart
    $master = Get-LgMasterCouponsCatalog
    $coveoTaggedMap = if ($script:FullStoreCatalogCache.coveoTaggedCoupons) { $script:FullStoreCatalogCache.coveoTaggedCoupons } else { @{} }

    $scopeKey = "FULL_STORE_POOL__$($allItems.Count)"
    $cartGroup = Ensure-LgScopeParallelCarts $scopeKey $allItems $forceNewCart
    $radarCartIds = $cartGroup.cartIds
    $radarCartBus = $cartGroup.cartBus

    # Reune os candidatos: Tags ao vivo da Coveo + 79 da Planilha + Codigos Extras de CRM/VIP/Live/App/Cyber
    $candidates = New-Object System.Collections.Generic.List[string]
    foreach ($tagCode in $coveoTaggedMap.Keys) {
        $tc = ([string]$tagCode).ToUpper().Trim()
        if ($tc -and -not $candidates.Contains($tc)) { $candidates.Add($tc) }
    }
    foreach ($cpKey in $master.couponsByCode.Keys) {
        $ck = ([string]$cpKey).ToUpper().Trim()
        if ($ck -and -not $candidates.Contains($ck)) { $candidates.Add($ck) }
    }
    $knownExtraCodes = @(
        'VIPLG6','LGVIP12','OFERTASDALIVE','THINQ10','LGTHINQ10','BEMVINDO10','CYBER10','CYBER15','BLACK10'
    )
    foreach ($ec in ($knownExtraCodes + @($extraCoupons))) {
        $cleanEc = ([string]$ec).ToUpper().Trim()
        if ($cleanEc -match '^[A-Z0-9_\-]{3,30}$' -and -not $candidates.Contains($cleanEc)) {
            $candidates.Add($cleanEc)
        }
    }

    $checkSummary = Invoke-LgBatchCheckCouponsOnCarts @($candidates) $radarCartIds $radarCartBus

    $activeList = @()
    $discrepancyList = @()
    $expiredList = @()
    $inactiveSheetList = @()

    foreach ($cp in $candidates) {
        $chk = $checkSummary[$cp]
        $mInfo = if ($master.couponsByCode.ContainsKey($cp)) { $master.couponsByCode[$cp] } else { $null }
        $inSheet = ($mInfo -ne $null -and $mInfo.skus.Count -gt 0)
        $coveoItems = if ($coveoTaggedMap.ContainsKey($cp)) { @($coveoTaggedMap[$cp]) } else { @() }
        $pctGuess = if ($mInfo -and $mInfo.discountPct -gt 0) { $mInfo.discountPct } elseif ($cp -match '(\d+)$') { [int]$Matches[1] } else { 0 }

        $itemReport = @{
            code = $cp
            active = ($chk.matchingCartIds.Count -gt 0)
            isExpired = $chk.isExpired
            hasCoveoTag = ($coveoItems.Count -gt 0)
            coveoTaggedCount = $coveoItems.Count
            coveoTaggedSkus = @($coveoItems | ForEach-Object { $_.dashSku })
            inMasterSheet = $inSheet
            channelGroup = if ($mInfo) { $mInfo.group } elseif ($coveoItems.Count -gt 0) { "Tag Vitrine Site (Coveo)" } else { "🆕 Fora da Planilha" }
            partner = if ($mInfo) { $mInfo.partner } else { ($cp -replace '\d+$','') }
            discountPct = $pctGuess
            ruleId = $chk.ruleId
            couponId = $chk.couponId
            matchingCartsCount = $chk.matchingCartIds.Count
            activeBus = $chk.matchingBus
            sheetTotalSkus = if ($mInfo) { $mInfo.skus.Count } else { 0 }
            sheetBus = if ($mInfo) { $mInfo.bus } else { @() }
            message = $chk.msg
        }

        if ($itemReport.active) {
            $activeList += $itemReport
        } elseif ($itemReport.hasCoveoTag) {
            $discrepancyList += $itemReport
        } elseif ($itemReport.isExpired) {
            $expiredList += $itemReport
        } elseif ($inSheet) {
            $inactiveSheetList += $itemReport
        }
    }

    $sw.Stop()
    return @{
        ok = $true
        scannedAt = (Get-Date).ToString("yyyy-MM-ddTHH:mm:ssK")
        elapsedMs = [int]$sw.ElapsedMilliseconds
        totalCandidatesScanned = $candidates.Count
        totalStoreProductsTested = $cartGroup.orderedCartSkus.Count
        totalCartsInPool = $radarCartIds.Count
        activeCouponsCount = $activeList.Count
        activeCoupons = $activeList
        coveoDiscrepancies = $discrepancyList
        expiredCoupons = $expiredList
        inactiveSheetCoupons = $inactiveSheetList
    }
}

while ($listener.IsListening) {
    try {
        $ctx = $listener.GetContext()
        $req = $ctx.Request
        $path = $req.Url.AbsolutePath

        if ($req.HttpMethod -eq "OPTIONS") {
            $ctx.Response.Headers.Add("Access-Control-Allow-Origin", "*")
            $ctx.Response.Headers.Add("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
            $ctx.Response.Headers.Add("Access-Control-Allow-Headers", "Content-Type")
            $ctx.Response.StatusCode = 204
            $ctx.Response.OutputStream.Close()
            continue
        }

        if ($path -eq "/" -or $path -eq "/Disparos_Black_Friday.html") {
            $bytes = [System.IO.File]::ReadAllBytes($htmlPath)
            Send-Response $ctx 200 "text/html; charset=utf-8" $bytes
        }
        elseif ($path -eq "/api/ping") {
            $json = '{"ok":true,"mode":"local_server","port":8765}'
            Send-Response $ctx 200 "application/json; charset=utf-8" ([System.Text.Encoding]::UTF8.GetBytes($json))
        }
        elseif ($path -eq "/api/master-coupons") {
            $mc = Get-LgMasterCouponsCatalog
            Send-Response $ctx 200 "application/json; charset=utf-8" ([System.Text.Encoding]::UTF8.GetBytes($mc.rawJson))
        }
        elseif ($path -eq "/api/sync-lg" -and $req.HttpMethod -eq "POST") {
            $reader = New-Object System.IO.StreamReader($req.InputStream, [System.Text.Encoding]::UTF8)
            $bodyStr = $reader.ReadToEnd()
            $reader.Close()

            $reqSkus = @()
            if ($bodyStr -and $bodyStr.Trim().StartsWith('{')) {
                try {
                    $reqObj = $bodyStr | ConvertFrom-Json
                    if ($reqObj.skus) { $reqSkus = @($reqObj.skus) }
                } catch {}
            }

            $curHtml = [System.IO.File]::ReadAllText($htmlPath, [System.Text.Encoding]::UTF8)
            $mProfs = [regex]::Match($curHtml, '(?s)const DEFAULT_PROFILES = (\{.*?\n\s*\});\s*\r?\n')
            $allSkus = @($reqSkus)
            if ($mProfs.Success) {
                $defObj = $mProfs.Groups[1].Value | ConvertFrom-Json
                $allSkus += @($defObj.PSObject.Properties | ForEach-Object { $_.Name })
            }
            $allSkus = @($allSkus | Where-Object { $_ } | Select-Object -Unique)

            Write-Host "[$(Get-Date -Format 'HH:mm:ss')] Consultando API LG Coveo para $($allSkus.Count) SKU(s)..." -ForegroundColor Yellow
            $liveProfiles = Query-LgCoveoSkus $allSkus
            Write-Host "[$(Get-Date -Format 'HH:mm:ss')] $($liveProfiles.Count) produto(s) sincronizado(s) com sucesso!" -ForegroundColor Green

            $respJson = (@{ ok = $true; count = $liveProfiles.Count; profiles = $liveProfiles } | ConvertTo-Json -Depth 8)
            Send-Response $ctx 200 "application/json; charset=utf-8" ([System.Text.Encoding]::UTF8.GetBytes($respJson))
        }
        elseif ($path -eq "/api/validate-coupons" -and $req.HttpMethod -eq "POST") {
            $reader = New-Object System.IO.StreamReader($req.InputStream, [System.Text.Encoding]::UTF8)
            $bodyStr = $reader.ReadToEnd()
            $reader.Close()

            $reqCoupons = @()
            $reqSkus = @()
            $customSkus = @()
            $categoryScope = "ALL_FAST"
            $forceNewCart = $false
            if ($bodyStr -and $bodyStr.Trim().StartsWith('{')) {
                try {
                    $reqObj = $bodyStr | ConvertFrom-Json
                    if ($reqObj.coupons) { $reqCoupons = @($reqObj.coupons) }
                    if ($reqObj.skus) { $reqSkus = @($reqObj.skus) }
                    if ($reqObj.customSkus) { $customSkus = @($reqObj.customSkus) }
                    if ($reqObj.categoryScope) { $categoryScope = [string]$reqObj.categoryScope }
                    if ($reqObj.forceNewCart -eq $true) { $forceNewCart = $true }
                } catch {}
            }

            $curHtml = [System.IO.File]::ReadAllText($htmlPath, [System.Text.Encoding]::UTF8)
            $mProfs = [regex]::Match($curHtml, '(?s)const DEFAULT_PROFILES = (\{.*?\n\s*\});\s*\r?\n')
            $allSkus = @($reqSkus)
            if ($mProfs.Success) {
                $defObj = $mProfs.Groups[1].Value | ConvertFrom-Json
                $allSkus += @($defObj.PSObject.Properties | ForEach-Object { $_.Name })
            }
            $allSkus = @($allSkus | Where-Object { $_ } | Select-Object -Unique)

            Write-Host "[$(Get-Date -Format 'HH:mm:ss')] Validando cupom(ns) [$($reqCoupons -join ', ')] no escopo [$categoryScope] na LG.com/br..." -ForegroundColor Cyan
            try {
                $valResult = Validate-LgCouponsLive $reqCoupons $allSkus $forceNewCart $categoryScope $customSkus
                $activeCount = @($valResult.coupons | Where-Object { $_.active -eq $true }).Count
                Write-Host "[$(Get-Date -Format 'HH:mm:ss')] Validacao concluida em $($valResult.elapsedMs)ms: $activeCount / $($valResult.coupons.Count) cupom(ns) ATIVO(S) em $($valResult.testedSkusCount) SKUs reais do Magento testados!" -ForegroundColor Green
                $respJson = ($valResult | ConvertTo-Json -Depth 10)
                Send-Response $ctx 200 "application/json; charset=utf-8" ([System.Text.Encoding]::UTF8.GetBytes($respJson))
            } catch {
                Write-Host "[$(Get-Date -Format 'HH:mm:ss')] Erro ao validar cupons: $_" -ForegroundColor Red
                $errJson = (@{ ok = $false; error = $_.Exception.Message } | ConvertTo-Json -Depth 4)
                Send-Response $ctx 500 "application/json; charset=utf-8" ([System.Text.Encoding]::UTF8.GetBytes($errJson))
            }
        }
        elseif ($path -eq "/api/discover-active-coupons" -and $req.HttpMethod -eq "POST") {
            $reader = New-Object System.IO.StreamReader($req.InputStream, [System.Text.Encoding]::UTF8)
            $bodyStr = $reader.ReadToEnd()
            $reader.Close()

            $extraCoupons = @()
            $forceNewCart = $false
            if ($bodyStr -and $bodyStr.Trim().StartsWith('{')) {
                try {
                    $reqObj = $bodyStr | ConvertFrom-Json
                    if ($reqObj.extraCoupons) { $extraCoupons = @($reqObj.extraCoupons) }
                    if ($reqObj.forceNewCart -eq $true) { $forceNewCart = $true }
                } catch {}
            }

            Write-Host "[$(Get-Date -Format 'HH:mm:ss')] Executando Radar Magento Ao Vivo (Descobrindo todos os cupons ativos na LG.com/br)..." -ForegroundColor Magenta
            try {
                $discRes = Discover-LgActiveCouponsLive $extraCoupons $forceNewCart
                Write-Host "[$(Get-Date -Format 'HH:mm:ss')] Radar concluido em $($discRes.elapsedMs)ms: $($discRes.activeCouponsCount) cupons ATIVOS encontrados em $($discRes.totalStoreProductsTested) produtos!" -ForegroundColor Green
                $respJson = ($discRes | ConvertTo-Json -Depth 10)
                Send-Response $ctx 200 "application/json; charset=utf-8" ([System.Text.Encoding]::UTF8.GetBytes($respJson))
            } catch {
                Write-Host "[$(Get-Date -Format 'HH:mm:ss')] Erro no Radar Magento: $_" -ForegroundColor Red
                $errJson = (@{ ok = $false; error = $_.Exception.Message } | ConvertTo-Json -Depth 4)
                Send-Response $ctx 500 "application/json; charset=utf-8" ([System.Text.Encoding]::UTF8.GetBytes($errJson))
            }
        }
        elseif ($path -eq "/api/save-state" -and $req.HttpMethod -eq "POST") {
            $reader = New-Object System.IO.StreamReader($req.InputStream, [System.Text.Encoding]::UTF8)
            $bodyStr = $reader.ReadToEnd()
            $reader.Close()

            $curHtml = [System.IO.File]::ReadAllText($htmlPath, [System.Text.Encoding]::UTF8)
            $safePayload = $bodyStr -replace '</script>', '<\/script>'
            $pattern = '(?s)<script id="savedStateJson" type="application/json">.*?</script>'
            $replacement = '<script id="savedStateJson" type="application/json">' + $safePayload + '</script>'
            if ([regex]::IsMatch($curHtml, $pattern)) {
                $newHtml = [regex]::Replace($curHtml, $pattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $replacement }, 1)
            } else {
                $newHtml = $curHtml
            }

            $targets = @(
                $htmlPath,
                "S:\Disparos_Black_Friday_Milena\Disparos_Black_Friday.html",
                "S:\MKT PLAN\Disparos_Black_Friday_Milena\Disparos_Black_Friday.html",
                "C:\Users\davi.intern\Downloads\Disparos_Black_Friday_Milena\Disparos_Black_Friday.html"
            ) | Select-Object -Unique

            $savedTargets = 0
            foreach ($t in $targets) {
                if (Test-Path (Split-Path $t)) {
                    try {
                        [System.IO.File]::WriteAllText($t, $newHtml, [System.Text.Encoding]::UTF8)
                        $savedTargets++
                    } catch {}
                }
            }
            Write-Host "[$(Get-Date -Format 'HH:mm:ss')] Estado salvo automaticamente no disco ($savedTargets destino(s))." -ForegroundColor DarkGreen
            $respJson = "{`"ok`":true,`"savedTargets`":$savedTargets}"
            Send-Response $ctx 200 "application/json; charset=utf-8" ([System.Text.Encoding]::UTF8.GetBytes($respJson))
        }
        elseif ($path -eq "/api/open-whatsapp" -and $req.HttpMethod -eq "POST") {
            $reader = New-Object System.IO.StreamReader($req.InputStream, [System.Text.Encoding]::UTF8)
            $bodyStr = $reader.ReadToEnd()
            $reader.Close()
            $wppUri = "whatsapp://"
            try {
                $obj = $bodyStr | ConvertFrom-Json
                if ($obj.text -and $obj.withText -eq $true) {
                    $enc = [Uri]::EscapeDataString([string]$obj.text)
                    $wppUri = "whatsapp://send?text=$enc"
                }
            } catch {}
            try {
                Start-Process $wppUri
                Write-Host "[$(Get-Date -Format 'HH:mm:ss')] Abrindo WhatsApp Desktop diretamente." -ForegroundColor Green
                Send-Response $ctx 200 "application/json; charset=utf-8" ([System.Text.Encoding]::UTF8.GetBytes('{"ok":true}'))
            } catch {
                Send-Response $ctx 500 "application/json; charset=utf-8" ([System.Text.Encoding]::UTF8.GetBytes('{"ok":false}'))
            }
        }
        elseif ($path -eq "/api/proxy-image") {
            $imgUrl = $req.QueryString["url"]
            if ($imgUrl -and $imgUrl.StartsWith("https://www.lg.com/")) {
                try {
                    $wc = New-Object System.Net.WebClient
                    $wc.Headers.Add("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36")
                    $imgBytes = $wc.DownloadData($imgUrl)
                    $ct = if ($imgUrl -match '\.png') { "image/png" } else { "image/jpeg" }
                    Send-Response $ctx 200 $ct $imgBytes
                } catch {
                    Send-Response $ctx 502 "text/plain" ([System.Text.Encoding]::UTF8.GetBytes("Image fetch failed"))
                }
            } else {
                Send-Response $ctx 400 "text/plain" ([System.Text.Encoding]::UTF8.GetBytes("Invalid URL"))
            }
        }
        elseif ($path -eq "/api/sync-awin") {
            try {
                $advId = "33061"
                $token = "a09ff836-d4d5-4e7f-a336-7efd0279e892"
                $endDate = (Get-Date).ToString("yyyy-MM-dd")
                $startDate = (Get-Date).AddDays(-30).ToString("yyyy-MM-dd")
                $awinUrl = "https://api.awin.com/advertisers/$advId/transactions/?startDate=${startDate}T00:00:00&endDate=${endDate}T23:59:59&timezone=America/Sao_Paulo&dateType=transaction"
                $awinData = Invoke-RestMethod -Uri $awinUrl -Headers @{ Authorization = "Bearer $token" } -TimeoutSec 20
                $txList = if ($awinData -is [array]) { $awinData } elseif ($awinData) { @($awinData) } else { @() }
                $respJson = (@{ ok = $true; startDate = $startDate; endDate = $endDate; count = $txList.Count; transactions = $txList } | ConvertTo-Json -Depth 8)
                Send-Response $ctx 200 "application/json; charset=utf-8" ([System.Text.Encoding]::UTF8.GetBytes($respJson))
            } catch {
                $errJson = (@{ ok = $false; error = $_.Exception.Message } | ConvertTo-Json -Depth 4)
                Send-Response $ctx 500 "application/json; charset=utf-8" ([System.Text.Encoding]::UTF8.GetBytes($errJson))
            }
        }
        else {
            Send-Response $ctx 404 "text/plain" ([System.Text.Encoding]::UTF8.GetBytes("Not Found"))
        }
    } catch {}
}
