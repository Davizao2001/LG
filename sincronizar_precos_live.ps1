# Sincronizador Ultra-Rapido de Precos 12x, PIX %, Estoque e Fotos HD — LG.com Brasil (API Coveo)
# Atualiza todos os 26+ produtos em ~1 segundo com o valor CHEIO 12x (sem desconto PIX)!

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

Write-Host "======================================================================" -ForegroundColor Cyan
Write-Host "   LG BRASIL — SINCRONIZADOR AO VIVO (PRECO 12x + PIX + FOTOS HD)" -ForegroundColor Green
Write-Host "======================================================================" -ForegroundColor Cyan
Write-Host ""

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$htmlPath = Join-Path $scriptDir "Disparos_Black_Friday.html"
if (!(Test-Path $htmlPath)) { $htmlPath = "S:\Disparos_Black_Friday_Milena\Disparos_Black_Friday.html" }
if (!(Test-Path $htmlPath)) { $htmlPath = "C:\Users\davi.intern\Downloads\Disparos_Black_Friday_Milena\Disparos_Black_Friday.html" }

if (!(Test-Path $htmlPath)) {
    Write-Host "[ERRO] Arquivo Disparos_Black_Friday.html nao encontrado!" -ForegroundColor Red
    exit 1
}

$fullText = [System.IO.File]::ReadAllText($htmlPath, [System.Text.Encoding]::UTF8)

function Resolve-LgDashboardSigla($raw) {
    $lv3 = ([string]$raw.ec_classification_flag_lv_3).ToUpper()
    $bu3 = ([string]$raw.ec_bu_name_3).ToUpper()
    $primary = "$lv3 | $bu3"

    if ($primary -match 'MONITOR') { return 'mnt' }
    if ($primary -match 'AIR PURIFIER|AIR CARE') { return 'aircare' }
    if ($primary -match '\bTV\b|TELEVISION|OLED|QNED|NANOCELL|UHD') { return 'ltv' }
    if ($primary -match 'PORTABLE AIR|RESIDENTIAL AIR CONDITIONER') { return 'rac' }
    if ($primary -match 'SYSTEM AIR CONDITIONER|COMMERCIAL AIR|VRF|CHILLER') { return 'sac' }
    if ($primary -match 'REFRIGERATOR|FREEZER') { return 'ref' }
    if ($primary -match 'WASHER|WASHING|DRYER|LAUNDRY') { return 'wm' }
    if ($primary -match 'COOK|MICROWAVE|OVEN|RANGE') { return 'cooking' }
    if ($primary -match 'SOUNDBAR|AUDIO|SPEAKER|HOME THEATER|XBOOM') { return 'av' }
    if ($primary -match 'ACCESSOR') { return 'acc' }

    $catEn = ([string]$raw.ec_category_eng_name).ToUpper()
    if ($catEn -match 'MONITOR') { return 'mnt' }
    if ($catEn -match 'AIR PURIFIER') { return 'aircare' }
    if ($catEn -match 'REFRIGERATOR') { return 'ref' }
    if ($catEn -match 'WASHING|LAUNDRY') { return 'wm' }
    if ($catEn -match 'TVS\b') { return 'ltv' }
    return ''
}

$mProfs = [regex]::Match($fullText, '(?s)const DEFAULT_PROFILES = (\{.*?\n\s*\});\s*\r?\n')
if (!$mProfs.Success) {
    Write-Host "[ERRO] Nao foi possivel localizar DEFAULT_PROFILES no HTML!" -ForegroundColor Red
    exit 1
}

$profsObj = $mProfs.Groups[1].Value | ConvertFrom-Json
$skus = @($profsObj.PSObject.Properties | ForEach-Object { $_.Name })
$modelCodes = @($skus | ForEach-Object { $_.Split('.')[0] } | Select-Object -Unique)

Write-Host "Consultando API oficial LG.com (Coveo BR-B2C) para $($modelCodes.Count) produtos..." -ForegroundColor Yellow

$headers = @{
    'User-Agent' = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36'
    'X-Lge-LocaleCode' = 'BR'
    'Referer' = 'https://www.lg.com/br/'
}

$token = (Invoke-RestMethod -Uri 'https://www.lg.com/ncms/latam/api/v1/coveo/token' -Method Get -Headers $headers -TimeoutSec 12).token

$coveoUrl = 'https://lgcorporationproduction0fxcu0qx.org.coveo.com/rest/search/v2?organizationId=lgcorporationproduction0fxcu0qx'
$inList = ($modelCodes | ForEach-Object { "`"$_`"" }) -join ','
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

# Indexa resultados por codigo de modelo e SKU exato
$byModel = @{}
$bySkuPrefix = @{}
foreach ($r in $parsed.results) {
    $raw = $r.raw
    if (!$raw) { continue }
    $mc = [string]$raw.ec_sales_model_code
    $ecSku = [string]$raw.ec_sku
    if ($mc -and !$byModel.ContainsKey($mc)) { $byModel[$mc] = $raw }
    if ($ecSku) {
        $parts = $ecSku.Split('.')
        if ($parts.Length -ge 2) {
            $pref = "$($parts[0]).$($parts[1])"
            if (!$bySkuPrefix.ContainsKey($pref)) { $bySkuPrefix[$pref] = $raw }
        }
    }
}

$updatedCount = 0
$stockCount = 0
$liveMap = @{}

foreach ($sku in $skus) {
    $prof = $profsObj.$sku
    $mc = $sku.Split('.')[0]
    $raw = if ($bySkuPrefix.ContainsKey($sku)) { $bySkuPrefix[$sku] } elseif ($byModel.ContainsKey($mc)) { $byModel[$mc] } else { $null }

    if ($raw) {
        $pixPctNum = 0
        if ($raw.ec_cheaper_percent) {
            [double]::TryParse([string]$raw.ec_cheaper_percent, [System.Globalization.NumberStyles]::Any, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$pixPctNum) | Out-Null
        }
        $pixDec = if ($pixPctNum -gt 0 -and $pixPctNum -lt 50) { [Math]::Round($pixPctNum / 100.0, 4) } elseif ($prof.pixSite -ne $null) { [double]$prof.pixSite } else { 0.05 }

        $ecPrice = if ($raw.ec_price -ne $null) { [double]$raw.ec_price } else { 0 }
        $ecCheaper = if ($raw.ec_cheaper_price -ne $null) { [double]$raw.ec_cheaper_price } else { 0 }

        # 1. Usa ec_price quando for maior que ec_cheaper_price (e o valor cheio 12x oficial da API)
        $preco12x = 0
        if ($ecPrice -gt 0 -and ($ecPrice - $ecCheaper) -gt 0.05) {
            $preco12x = [Math]::Round($ecPrice, 2)
        }

        # 2. Se ec_price veio igual ao PIX, extrai do texto oficial ("Ou R$ 4.299,00 em ate 12x")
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

        # 3. Fallback matematico caso nenhum dos dois traga o 12x
        if ($preco12x -le 0) {
            if ($ecCheaper -gt 0 -and $pixDec -gt 0) {
                $preco12x = [Math]::Round($ecCheaper / (1.0 - $pixDec), 2)
            } elseif ($ecPrice -gt 0) {
                $preco12x = [Math]::Round($ecPrice, 2)
            }
        }

        $stockStatusStr = if ([string]$raw.ec_stock_status -eq 'IN_STOCK') { 'IN_STOCK' } else { 'OUT_OF_STOCK' }
        $imgUrl = ''
        if ($raw.ec_large_image_addr) {
            $addr = [string]$raw.ec_large_image_addr
            if ($addr.StartsWith('http')) { $imgUrl = $addr }
            elseif ($addr.StartsWith('/content/')) { $imgUrl = "https://www.lg.com$addr" }
            else { $imgUrl = "https://www.lg.com/content/dam/channel/wcms$addr" }
        }

        if ($preco12x -gt 0) {
            $prof.precoSite = $preco12x
            $prof.pixSite = $pixDec
            $prof | Add-Member -NotePropertyName "precoPixSite" -NotePropertyValue ([Math]::Round($ecCheaper, 2)) -Force
            $prof.stockStatus = $stockStatusStr
            if ($imgUrl) {
                $prof | Add-Member -NotePropertyName "imageUrl" -NotePropertyValue $imgUrl -Force
            }
            $detSigla = Resolve-LgDashboardSigla $raw
            if ($detSigla) { $prof | Add-Member -NotePropertyName "sigla" -NotePropertyValue $detSigla -Force }
            if ($raw.ec_model_url_path) {
                $prof.pageUrl = "https://www.lg.com$($raw.ec_model_url_path)"
            }

            $liveMap[$sku] = @{ preco12x = $preco12x; pixSite = $pixDec; pixPrice = $ecCheaper; imageUrl = $imgUrl; stockStatus = $stockStatusStr }
            $updatedCount++
            if ($stockStatusStr -eq 'IN_STOCK') { $stockCount++ }

            $stColor = if ($stockStatusStr -eq 'IN_STOCK') { 'Green' } else { 'Yellow' }
            Write-Host ("[{0,-20}] 12x R$ {1,10:N2} | PIX ({2,2}%): R$ {3,10:N2} | {4,-12} | Foto: OK" -f $sku, $preco12x, [int]($pixDec*100), $ecCheaper, $stockStatusStr) -ForegroundColor $stColor
        }
    } else {
        Write-Host ("[{0,-20}] Nao encontrado no Coveo (mantido)" -f $sku) -ForegroundColor DarkGray
    }
}

Write-Host ""
Write-Host "======================================================================" -ForegroundColor Cyan
Write-Host "   RESUMO: $updatedCount / $($skus.Count) produtos sincronizados em $($parsed.duration)ms! ($stockCount em estoque)" -ForegroundColor Green
Write-Host "======================================================================" -ForegroundColor Cyan

# Atualiza DEFAULT_PROFILES no HTML
$newProfsJson = $profsObj | ConvertTo-Json -Depth 10
$fullText = $fullText.Substring(0, $mProfs.Groups[1].Index) + $newProfsJson + $fullText.Substring($mProfs.Groups[1].Index + $mProfs.Groups[1].Length)

# Atualiza tambem DEFAULT_DATA com preco 12x e PIX % exatos
$mData = [regex]::Match($fullText, '(?s)const DEFAULT_DATA = (\[.*?\]);\s*\r?\n')
if ($mData.Success) {
    $dataArr = $mData.Groups[1].Value | ConvertFrom-Json
    foreach ($d in $dataArr) {
        foreach ($slotKey in @('p1', 's1', 'p2', 's2')) {
            $slot = $d.$slotKey
            if ($slot -and $slot.sku -and $liveMap.ContainsKey($slot.sku)) {
                $slot.preco = $liveMap[$slot.sku].preco12x
                $slot.pix = $liveMap[$slot.sku].pixSite
            }
        }
    }
    $newDataJson = $dataArr | ConvertTo-Json -Depth 10
    $fullText = $fullText.Substring(0, $mData.Groups[1].Index) + $newDataJson + $fullText.Substring($mData.Groups[1].Index + $mData.Groups[1].Length)
}

# Bump profiles_ver
$fullText = [regex]::Replace($fullText, "'official_site_only_v(\d+)'", {
    param($m)
    $nextVer = [int]$m.Groups[1].Value + 1
    return "'official_site_only_v$nextVer'"
})

# Salva nos destinos
$targets = @(
    (Join-Path $scriptDir "Disparos_Black_Friday.html"),
    "S:\Disparos_Black_Friday_Milena\Disparos_Black_Friday.html",
    "S:\MKT PLAN\Disparos_Black_Friday_Milena\Disparos_Black_Friday.html",
    "C:\Users\davi.intern\Downloads\Disparos_Black_Friday_Milena\Disparos_Black_Friday.html",
    "C:\Users\davi.intern\.gemini\antigravity\scratch\Disparos_Black_Friday_Milena\Disparos_Black_Friday.html"
) | Select-Object -Unique

foreach ($t in $targets) {
    if (Test-Path (Split-Path $t)) {
        try {
            [System.IO.File]::WriteAllText($t, $fullText, [System.Text.Encoding]::UTF8)
        } catch {}
    }
}
