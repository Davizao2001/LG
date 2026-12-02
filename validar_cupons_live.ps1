# Validador Sob Demanda de Cupom Especifico no Catalogo Completo LG.com/br (GraphQL + Coveo Paralelo)
# Valida APENAS o(s) cupom(ns) que voce digitar contra a categoria escolhida ou todo o catalogo da loja LG.com/br!

param(
    [string]$Cupom = "",
    [string]$Categoria = "",
    [string]$Sku = ""
)

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
[Net.ServicePointManager]::DefaultConnectionLimit = 32
Add-Type -AssemblyName System.Net.Http -ErrorAction SilentlyContinue
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$masterJsonPath = Join-Path $scriptDir "catalogo_cupons_novembro_all_bus.json"
$masterCoupons = @{}
$masterSkus = @{}
if (Test-Path $masterJsonPath) {
    try {
        $mObj = Get-Content $masterJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($p in $mObj.coupons.PSObject.Properties) {
            $masterCoupons[$p.Name.ToUpper()] = $p.Value
        }
        foreach ($p in $mObj.skus.PSObject.Properties) {
            $masterSkus[$p.Name.ToUpper()] = $p.Value
        }
    } catch {}
}

Write-Host "================================================================================" -ForegroundColor Cyan
Write-Host "   LG BRASIL — VALIDADOR 100% MAGENTO AO VIVO + RADAR DE CUPONS ATIVOS" -ForegroundColor Green
Write-Host "================================================================================" -ForegroundColor Cyan
Write-Host ""

if (!$Cupom) {
    Write-Host "1. Digite o codigo do cupom para validar (mesmo fora da planilha!) ou [R] para RADAR MAGENTO (descobrir todos os cupons ativos agora):" -ForegroundColor White
    $Cupom = (Read-Host ">> Cupom (ou R / ENTER para Radar Completo)").Trim()
    if (!$Cupom) { $Cupom = "RADAR" }
}

$isRadarMode = ($Cupom.ToUpper() -in @("R", "RADAR", "TODOS", "ALL"))
$cleanCoupons = @()

if ($isRadarMode) {
    Write-Host "   [MODO RADAR MAGENTO] Varrendo TODOS os cupons ativos no Magento em 100% dos produtos da loja (Planilha + Tags do Site + Extras)..." -ForegroundColor Magenta
    $Categoria = "ALL_FULL"
} else {
    $cleanCoupons = @($Cupom -split '[\s,;|]+' | ForEach-Object { ([string]$_).Trim().ToUpper() } | Where-Object { $_ -match '^[A-Z0-9_\-]{2,35}$' } | Select-Object -Unique)
    if ($cleanCoupons.Count -eq 0) {
        Write-Host "[AVISO] Nenhum cupom informado. Encerrando." -ForegroundColor Yellow
        exit 0
    }

    foreach ($cp in $cleanCoupons) {
        if ($masterCoupons.ContainsKey($cp) -and $masterCoupons[$cp].skus.Count -gt 0) {
            $mc = $masterCoupons[$cp]
            Write-Host ("   [PLANILHA NOVEMBRO] {0} -> Canal: {1} | Desconto: {2}% | {3} SKUs na planilha [{4}] (Sera validado 100% no Magento!)" -f $cp, $mc.group, $mc.discountPct, $mc.skus.Count, ($mc.bus -join ', ')) -ForegroundColor Cyan
        } else {
            Write-Host ("   [FORA DA PLANILHA / AVULSO] {0} -> Sera testado diretamente contra 100% dos produtos no carrinho Magento!" -f $cp) -ForegroundColor Yellow
        }
    }
}

if (!$Categoria -and !$Sku) {
    Write-Host ""
    Write-Host "2. Em qual BU / Categoria deseja testar [$($cleanCoupons -join ', ')] no Magento?" -ForegroundColor White
    Write-Host "   [ENTER] 100% de Todas as BUs da Loja (~190 produtos reais no carrinho Magento)" -ForegroundColor Yellow
    Write-Host "   [1] BU: TV / Smart TVs (100% das TVs em estoque no Magento)" -ForegroundColor Gray
    Write-Host "   [2] BU: RAC / Ar-Condicionado Residencial (100% dos Splits/Portateis no Magento)" -ForegroundColor Gray
    Write-Host "   [3] BU: SAC / Ar-Condicionado Comercial (100% Cassete, Multi Split, Teto)" -ForegroundColor Gray
    Write-Host "   [4] BU: IT / Monitores (100% dos Monitores em estoque no Magento)" -ForegroundColor Gray
    Write-Host "   [5] BU: REF / Geladeiras (100% das Geladeiras em estoque no Magento)" -ForegroundColor Gray
    Write-Host "   [6] BU: W/M / Lavadoras, Lava e Seca & Styler (100% no Magento)" -ForegroundColor Gray
    Write-Host "   [7] BU: AV / Audio, Soundbars & XBOOM (100% no Magento)" -ForegroundColor Gray
    Write-Host "   [8] BU: Cooking / Micro-ondas & Fornos (100% no Magento)" -ForegroundColor Gray
    Write-Host "   [9] AirCare / Purificadores de Ar PuriCare" -ForegroundColor Gray
    Write-Host "   [10] Projetores CineBeam & Telas" -ForegroundColor Gray
    Write-Host "   (Ou digite diretamente o codigo de um SKU/Modelo especifico, ex: OLED48C6PSA)" -ForegroundColor DarkGray
    $catIn = (Read-Host ">> Opcao / BU / SKU").Trim().ToUpper()

    switch ($catIn) {
        ""   { $Categoria = "ALL_FULL" }
        "1"  { $Categoria = "TV" }
        "2"  { $Categoria = "RAC" }
        "3"  { $Categoria = "SAC" }
        "4"  { $Categoria = "IT" }
        "5"  { $Categoria = "REF" }
        "6"  { $Categoria = "WM" }
        "7"  { $Categoria = "AV" }
        "8"  { $Categoria = "COOKING" }
        "9"  { $Categoria = "AIRCARE" }
        "10" { $Categoria = "PROJ" }
        "T"  { $Categoria = "ALL_FULL" }
        "IT" { $Categoria = "IT" }
        "TV" { $Categoria = "TV" }
        "LTV" { $Categoria = "TV" }
        "RAC" { $Categoria = "RAC" }
        "SAC" { $Categoria = "SAC" }
        "MNT" { $Categoria = "IT" }
        "REF" { $Categoria = "REF" }
        "WM"  { $Categoria = "WM" }
        "AV"  { $Categoria = "AV" }
        default {
            $Categoria = "CUSTOM_SKU"
            $Sku = $catIn
        }
    }
}
if (!$Categoria) { $Categoria = if ($Sku) { "CUSTOM_SKU" } else { "ALL_FULL" } }

function Resolve-LgDashboardSigla($raw) {
    $lv1 = ([string]$raw.ec_classification_flag_lv_1).ToUpper().Trim()
    $lv2 = ([string]$raw.ec_classification_flag_lv_2).ToUpper().Trim()
    $lv3 = ([string]$raw.ec_classification_flag_lv_3).ToUpper().Trim()
    $bu2 = ([string]$raw.ec_bu_name_2).ToUpper().Trim()
    $bu3 = ([string]$raw.ec_bu_name_3).ToUpper().Trim()
    $catEn = ([string]$raw.ec_category_eng_name).ToUpper().Trim()
    $primary = "$lv1 | $lv2 | $lv3 | $bu2 | $bu3 | $catEn"

    if ($bu2 -eq 'ID' -or $bu3 -in @('COMMERCIAL TV', 'DIGITAL SIGNAGE', 'SIGNAGE') -or $catEn -match 'HOTEL TV|DIGITAL SIGNAGE|VIDEO CONFERENCING|DIGITAL BOARD') {
        return 'b2b'
    }
    if ($bu3 -eq 'TV' -or $lv3 -eq 'TV') { return 'ltv' }
    if ($bu3 -in @('SOUNDBAR', 'BLUETOOTH SPEAKER', 'SOUNDBAR & SPEAKER', 'HI-FI SYSTEM') -or $lv3 -in @('SOUNDBAR', 'BLUETOOTH SPEAKER', 'SOUNDBAR & SPEAKER')) { return 'av' }
    if ($bu3 -eq 'MONITOR' -or $lv3 -eq 'MONITOR') { return 'mnt' }
    if ($bu3 -eq 'PROJECTORS' -or $lv3 -eq 'PROJECTORS' -or $primary -match 'PROJECTOR|PROJETOR|CINEBEAM') { return 'proj' }
    if ($bu3 -eq 'AIR PURIFIER' -or $bu2 -eq 'AIR CARE' -or $primary -match 'AIR PURIFIER|AIR CARE|PURIFICADOR') { return 'aircare' }
    if ($bu3 -eq 'REFRIGERATOR' -or $lv3 -eq 'REFRIGERATOR' -or $primary -match 'REFRIGERATOR|FREEZER|GELADEIRA') { return 'ref' }
    if ($bu3 -in @('WASHER & DRYER', 'STYLER') -or $catEn -match 'WASHING|STYLER|LAVADORA') { return 'wm' }
    if ($bu3 -eq 'COOKING APPLIANCE' -or $catEn -match 'MICROWAVE|COOK|FORNO|MICRO-ONDAS') { return 'cooking' }

    if ($bu2 -eq 'RESIDENTIAL AIR CONDITIONER') {
        if ($bu3 -match 'ACCESSORY') { return 'acc' }
        if ($catEn -match 'COMERCIAL LEVE' -and $bu3 -notmatch 'INVERTER|WALL|PORTABLE') { return 'sac' }
        return 'rac'
    }
    if ($bu2 -eq 'COMMERCIAL AIR CONDITIONER' -or $primary -match 'SYSTEM AIR CONDITION|COMMERCIAL AIR|COMERCIAL LEVE|VRF|CHILLER|CASSETE') {
        return 'sac'
    }
    if ($catEn -match 'SOUNDBAR|HOME AUDIO|BLUETOOTH SPEAKER|HI-FI|XBOOM|AUDIO' -and $catEn -notmatch 'TVS') { return 'av' }
    if ($primary -match '\bTV\b|TELEVISION|OLED|QNED|NANOCELL|UHD|TVS\b') { return 'ltv' }
    if ($primary -match 'PORTABLE AIR|RESIDENTIAL AIR CONDITION|AIR CONDITION|ARES-CONDICIONADOS') { return 'rac' }
    if ($primary -match 'ACCESSOR') { return 'acc' }
    return 'other'
}

Write-Host ""
Write-Host "[1/3] Buscando catalogo completo em estoque da LG.com/br via Coveo..." -ForegroundColor Yellow

$coveoHeaders = @{
    'User-Agent' = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36'
    'X-Lge-LocaleCode' = 'BR'
    'Referer' = 'https://www.lg.com/br/'
}
$token = (Invoke-RestMethod -Uri 'https://www.lg.com/ncms/latam/api/v1/coveo/token' -Method Get -Headers $coveoHeaders -TimeoutSec 12).token
$coveoUrl = 'https://lgcorporationproduction0fxcu0qx.org.coveo.com/rest/search/v2?organizationId=lgcorporationproduction0fxcu0qx'

$body = @{
    searchHub = 'BR-B2C-Search'
    aq = '@ec_stock_status=="IN_STOCK" @ec_price>0 NOT @ec_bundle_model_flag=="Y" NOT @ec_category_eng_name="Parts" NOT @ec_category_eng_name="Pecas" NOT @ec_category_eng_name="Accessories"'
    numberOfResults = 300
    fieldsToInclude = @(
        'ec_sku', 'ec_sales_model_code', 'ec_price', 'ec_cheaper_price', 'ec_cheaper_percent',
        'ec_stock_status', 'ec_model_url_path', 'ec_classification_flag_lv_1', 'ec_classification_flag_lv_2',
        'ec_classification_flag_lv_3', 'ec_bu_name_2', 'ec_bu_name_3', 'ec_category_eng_name'
    )
} | ConvertTo-Json -Depth 5

$rawResp = Invoke-WebRequest -Uri $coveoUrl -Method Post -ContentType 'application/json' -Body $body -Headers @{ 'Authorization' = "Bearer $token" } -UseBasicParsing -TimeoutSec 15
$safeJson = $rawResp.Content -creplace '"([A-Z][a-zA-Z0-9]*)"\s*:', '"_U_$1":'
$parsed = $safeJson | ConvertFrom-Json

$seenCartSkus = @{}
$allItems = @()
foreach ($r in $parsed.results) {
    $raw = $r.raw
    if (!$raw -or [string]$raw.ec_stock_status -ne 'IN_STOCK') { continue }
    $fullEcSku = ([string]$raw.ec_sku).Trim().ToUpper()
    if (!$fullEcSku) { continue }
    $cartSku = $fullEcSku -replace '\.C$', ''
    if ($seenCartSkus.ContainsKey($cartSku)) { continue }
    $seenCartSkus[$cartSku] = $true

    $parts = $fullEcSku.Split('.')
    $dashSku = if ($parts.Length -ge 2) { "$($parts[0]).$($parts[1])" } else { $fullEcSku }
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
    if ($masterSkus.ContainsKey($dashSku) -and $masterSkus[$dashSku].bu) {
        $sigla = switch (([string]$masterSkus[$dashSku].bu).ToUpper()) {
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
    }
    $catLabel = switch ($sigla) {
        'ltv'     { 'TVs (LTV)' }
        'rac'     { 'Ar Residencial (RAC)' }
        'sac'     { 'Ar Comercial (SAC)' }
        'mnt'     { 'Monitores (MNT)' }
        'ref'     { 'Geladeiras (REF)' }
        'wm'      { 'Lavadoras & Lava e Seca (WM)' }
        'av'      { 'Audio & Soundbars (AV)' }
        'cooking' { 'Micro-ondas & Cozinha' }
        'aircare' { 'Purificadores (AirCare)' }
        'proj'    { 'Projetores & Telas' }
        default   { 'Outros LG' }
    }

    $allItems += @{
        fullEcSku = $fullEcSku
        cartSku = $cartSku
        dashSku = $dashSku
        modelCode = ([string]$raw.ec_sales_model_code).ToUpper()
        nome = if ($r.title) { [string]$r.title } else { $dashSku }
        sigla = $sigla
        categoria = $catLabel
        preco12x = $preco12x
        pixDec = $pixDec
        precoPix = [Math]::Round($ecCheaper, 2)
        pageUrl = if ($raw.ec_model_url_path) { "https://www.lg.com$($raw.ec_model_url_path)" } else { "https://www.lg.com/br/" }
    }
}

$selectedItems = @()
if ($Categoria -eq "CUSTOM_SKU" -and $Sku) {
    $qSku = $Sku.Trim().ToUpper() -replace '^BR\.',''
    $selectedItems = @($allItems | Where-Object { $_.fullEcSku.StartsWith($qSku) -or $_.dashSku.StartsWith($qSku) -or $_.modelCode -eq $qSku.Split('.')[0] -or $_.nome.ToUpper().Contains($qSku) })
} elseif ($Categoria -in @("IT","MNT","TV","LTV","RAC","SAC","REF","WM","AV","COOKING","AIRCARE","PROJ")) {
    $targetSigla = switch ($Categoria) {
        "IT"  { "mnt" }
        "MNT" { "mnt" }
        "TV"  { "ltv" }
        "LTV" { "ltv" }
        default { $Categoria.ToLower() }
    }
    # Testa 100% dos produtos em estoque da BU no Magento (sem amostragem cega!)
    $selectedItems = @($allItems | Where-Object { $_.sigla -eq $targetSigla })
} else {
    # Testa 100% de todos os ~190 produtos B2C da loja no Magento!
    $selectedItems = $allItems
}

if ($selectedItems.Count -eq 0) {
    Write-Host "[ERRO] Nenhum produto em estoque encontrado na LG.com/br para o filtro informado ($Categoria / $Sku)." -ForegroundColor Red
    exit 1
}

$client = New-Object System.Net.Http.HttpClient
$client.Timeout = [TimeSpan]::FromSeconds(45)
$client.DefaultRequestHeaders.Add("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36")
$client.DefaultRequestHeaders.Add("Store", "br")
$client.DefaultRequestHeaders.Add("X-Lge-LocaleCode", "BR")
$client.DefaultRequestHeaders.Add("Origin", "https://www.lg.com")
$client.DefaultRequestHeaders.Add("Referer", "https://www.lg.com/br/cart/")

function Start-LgGqlAsync($query, $variables = $null) {
    $payload = @{ query = $query }
    if ($variables -ne $null) { $payload.variables = $variables }
    $json = $payload | ConvertTo-Json -Depth 12 -Compress
    $content = New-Object System.Net.Http.StringContent($json, [System.Text.Encoding]::UTF8, "application/json")
    return $client.PostAsync("https://www.lg.com/api/graphql", $content)
}
function Read-LgGqlTaskResult($task) {
    try {
        $respMsg = $task.GetAwaiter().GetResult()
        $str = $respMsg.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        if (!$str) { return $null }
        return ($str | ConvertFrom-Json)
    } catch { return $null }
}

# Agrupa por BU em carrinhos puros de ate 15 itens
$chunkSize = 15
$chunks = @()
$chunkBus = @()
foreach ($buGrp in ($selectedItems | Group-Object { $_.categoria })) {
    $gList = @($buGrp.Group)
    for ($i = 0; $i -lt $gList.Count; $i += $chunkSize) {
        $end = [Math]::Min($i + $chunkSize - 1, $gList.Count - 1)
        $chunks += , @($gList[$i..$end])
        $chunkBus += [string]$buGrp.Name
    }
}

Write-Host "[2/3] Preparando $($chunks.Count) carrinho(s) puro(s) por BU no Magento com $($selectedItems.Count) produtos do site..." -ForegroundColor Yellow
$totalSw = [System.Diagnostics.Stopwatch]::StartNew()

$createTasks = @($chunks | ForEach-Object { Start-LgGqlAsync "mutation { createEmptyCart }" })
[System.Threading.Tasks.Task]::WaitAll($createTasks)
$cartIds = @()
$validChunks = @()
$validChunkBus = @()
for ($i = 0; $i -lt $createTasks.Count; $i++) {
    $cid = [string](Read-LgGqlTaskResult $createTasks[$i]).data.createEmptyCart
    if ($cid) {
        $cartIds += $cid
        $validChunks += , $chunks[$i]
        $validChunkBus += $chunkBus[$i]
    }
}

$metaByCartSku = @{}
foreach ($it in $selectedItems) { $metaByCartSku[$it.cartSku] = $it }

$qAdd = 'mutation ($cartId: String!, $items: [CartItemInput!]!) { addProductsToCart(cartId: $cartId, cartItems: $items) { cart { id items { product { sku } prices { row_total_including_tax { value } } } } } }'
$addTasks = for ($i = 0; $i -lt $cartIds.Count; $i++) {
    $itemsInput = @($validChunks[$i] | ForEach-Object { @{ sku = $_.fullEcSku; quantity = 1 } })
    Start-LgGqlAsync $qAdd @{ cartId = $cartIds[$i]; items = $itemsInput }
}
[System.Threading.Tasks.Task]::WaitAll($addTasks)
$salableInMagentoCount = 0
foreach ($at in $addTasks) {
    $ao = Read-LgGqlTaskResult $at
    if ($ao.data.addProductsToCart.cart.items) { $salableInMagentoCount += $ao.data.addProductsToCart.cart.items.Count }
}

if ($isRadarMode) {
    $radarList = New-Object System.Collections.Generic.List[string]
    foreach ($k in $masterCoupons.Keys) { if (-not $radarList.Contains($k)) { $radarList.Add($k) } }
    foreach ($ec in @('VIPLG6','VIPLG7','VIPLG18','VIPLG25','LGVIP10','LGVIP12','OFERTASDALIVE','THINQ10','LGTHINQ10','BEMVINDO10','CYBER10','CYBER15','BLACK10')) {
        if (-not $radarList.Contains($ec)) { $radarList.Add($ec) }
    }
    $cleanCoupons = @($radarList)
    Write-Host "[3/3] Varrendo $($cleanCoupons.Count) cupons em lotes de 9 aliases contra $salableInMagentoCount produtos reais do Magento..." -ForegroundColor Magenta
} else {
    Write-Host "[3/3] Testando cupom [$($cleanCoupons -join ', ')] em $salableInMagentoCount produtos reais do carrinho Magento..." -ForegroundColor Yellow
}
Write-Host ""

# Executa checkCouponAvailable respeitando o limite Max Aliases = 10 do Magento (lotes de 9 aliases c0..c8!)
$summaryByCoupon = @{}
foreach ($cp in $cleanCoupons) {
    $summaryByCoupon[$cp] = @{ matchingCartIds = @(); matchingBus = @(); msg = "Cupom invalido ou indisponivel."; isExpired = $false; ruleId = ""; couponId = "" }
}
for ($bIdx = 0; $bIdx -lt $cleanCoupons.Count; $bIdx += 9) {
    $bEnd = [Math]::Min($bIdx + 8, $cleanCoupons.Count - 1)
    $batchCps = @($cleanCoupons[$bIdx..$bEnd])
    $aliases = for ($i = 0; $i -lt $batchCps.Count; $i++) {
        $cp = $batchCps[$i]
        "c${i}: checkCouponAvailable(coupon_code: `"$cp`", cart_id: `$cartId) { status message data { type status message coupon_code coupon { code coupon_id rule_id } } }"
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
                    $bName = $validChunkBus[$cIdx]
                    if ($bName -and $entry.matchingBus -notcontains $bName) { $entry.matchingBus += $bName }
                    if ($d0.coupon -and $d0.coupon.rule_id) { $entry.ruleId = [string]$d0.coupon.rule_id }
                    if ($d0.coupon -and $d0.coupon.coupon_id) { $entry.couponId = [string]$d0.coupon.coupon_id }
                }
            }
        }
    }
}

if ($isRadarMode) {
    Write-Host "================================================================================" -ForegroundColor Green
    Write-Host "   CUPONS ATIVOS AGORA NO MAGENTO DA LG.COM/BR" -ForegroundColor Green
    Write-Host "================================================================================" -ForegroundColor Green
    $actCount = 0
    foreach ($cp in $cleanCoupons) {
        $e = $summaryByCoupon[$cp]
        if ($e.matchingCartIds.Count -gt 0) {
            $actCount++
            $orig = if ($masterCoupons.ContainsKey($cp) -and $masterCoupons[$cp].skus.Count -gt 0) { $masterCoupons[$cp].group } else { "FORA DA PLANILHA" }
            Write-Host ("  ATIVO OK: {0,-16} | Regra ID: {1,-8} | Canal: {2,-25} | Categorias: {3}" -f $cp, $e.ruleId, $orig, ($e.matchingBus -join ', ')) -ForegroundColor Green
        }
    }
    Write-Host "--------------------------------------------------------------------------------" -ForegroundColor DarkGray
    Write-Host "Total de cupons ATIVOS confirmados no Magento agora: $actCount de $($cleanCoupons.Count) testados!" -ForegroundColor Cyan
} else {
    $qOneShotApply = @"
mutation (`$cartId: String!, `$coupon: String!) {
  clear: applyMultiCoupon(input: { cart_id: `$cartId, list_coupon: [], postcode: "" }) { status }
  apply: applyCouponToCart(input: { cart_id: `$cartId, coupon_code: `$coupon }) {
    cart {
      applied_coupons { code rule_name }
      items {
        product { sku name }
        prices { row_total_including_tax { value } total_item_discount { value } }
      }
    }
  }
}
"@

    for ($i = 0; $i -lt $cleanCoupons.Count; $i++) {
        $cp = $cleanCoupons[$i]
        $entry = $summaryByCoupon[$cp]
        $matchingCartIds = $entry.matchingCartIds
        $msg = $entry.msg
        $ruleId = $entry.ruleId
        $sheetSet = @{}
        if ($masterCoupons.ContainsKey($cp)) {
            foreach ($s in $masterCoupons[$cp].skus) { $sheetSet[$s.ToUpper()] = $true }
        }

        if ($matchingCartIds.Count -eq 0) {
            $stTitle = if ($entry.isExpired) { "EXPIRADO NO MAGENTO (JA VENCEU)" } else { "INATIVO / INVALIDO NO MAGENTO X" }
            Write-Host "================================================================================" -ForegroundColor Red
            Write-Host ("CUPOM: {0}  =>  {1}" -f $cp, $stTitle) -ForegroundColor Red
            Write-Host ("Motivo retornado pelo Magento LG.com/br: {0}" -f $msg) -ForegroundColor Yellow
            Write-Host "================================================================================" -ForegroundColor Red
            continue
        }

        $applyTasks = @($matchingCartIds | ForEach-Object { Start-LgGqlAsync $qOneShotApply @{ cartId = $_; coupon = $cp } })
        [System.Threading.Tasks.Task]::WaitAll($applyTasks)

        $eligibleSkus = @()
        $seenSkus = @{}
        $catsSet = @()
        $maxPct = 0
        $ruleName = ""
        $outsideSheetCount = 0

        foreach ($at in $applyTasks) {
            $applyResp = Read-LgGqlTaskResult $at
            $appliedCart = if ($applyResp -and $applyResp.data -and $applyResp.data.apply) { $applyResp.data.apply.cart } else { $null }
            if (!$appliedCart -or !$appliedCart.applied_coupons) { continue }
            if (!$ruleName -and $appliedCart.applied_coupons[0].rule_name) { $ruleName = [string]$appliedCart.applied_coupons[0].rule_name }

            foreach ($it in $appliedCart.items) {
                $itDisc = if ($it.prices.total_item_discount -and $it.prices.total_item_discount.value) { [double]$it.prices.total_item_discount.value } else { 0 }
                if ($itDisc -le 0.01) { continue }
                $cSku = ([string]$it.product.sku).ToUpper()
                if ($seenSkus.ContainsKey($cSku)) { continue }
                $seenSkus[$cSku] = $true

                $itPrice = [Math]::Round([double]$it.prices.row_total_including_tax.value, 2)
                $itDiscRound = [Math]::Round($itDisc, 2)
                $pct = if ($itPrice -gt 0) { [Math]::Round(($itDisc / $itPrice) * 100, 1) } else { 0 }
                if ($pct -gt $maxPct) { $maxPct = $pct }

                $meta = $metaByCartSku[$cSku]
                $pixDec = [double]$meta.pixDec
                $precoFinalPix = [Math]::Round($itPrice * (1.0 - ($pct / 100.0) - $pixDec), 2)
                if ($catsSet -notcontains $meta.categoria) { $catsSet += $meta.categoria }
                $inSheetForCp = $sheetSet.ContainsKey($meta.dashSku)
                if (-not $inSheetForCp) { $outsideSheetCount++ }

                $eligibleSkus += @{
                    sku = $meta.dashSku
                    nome = $meta.nome
                    categoria = $meta.categoria
                    inSheet = $inSheetForCp
                    preco12x = $itPrice
                    descontoReais = $itDiscRound
                    descontoPct = $pct
                    precoFinalPix = $precoFinalPix
                }
            }
        }

        Write-Host "================================================================================" -ForegroundColor Green
        Write-Host ("CUPOM: {0}  =>  ATIVO NO MAGENTO OK! ({1}% OFF | Regra: {2} | ID: {3})" -f $cp, $maxPct, $ruleName, $ruleId) -ForegroundColor Green
        Write-Host ("Categorias onde funciona: {0}" -f ($catsSet -join ", ")) -ForegroundColor Cyan
        Write-Host ("Produtos confirmados no carrinho Magento ({0} de {1} testados | {2} fora da planilha):" -f $eligibleSkus.Count, $salableInMagentoCount, $outsideSheetCount) -ForegroundColor White
        Write-Host "--------------------------------------------------------------------------------" -ForegroundColor DarkGray
        foreach ($es in $eligibleSkus) {
            $tagOrig = if ($es.inSheet) { "PLANILHA+SITE" } else { "NOVO/FORA PLAN." }
            Write-Host (" [{0,-22} | {1,-15}] {2,-20} | 12x: R$ {3,9:N2} | Desc: -R$ {4,8:N2} ({5}%) | PIX: R$ {6,9:N2}" -f $es.categoria, $tagOrig, $es.sku, $es.preco12x, $es.descontoReais, $es.descontoPct, $es.precoFinalPix) -ForegroundColor White
        }
        Write-Host "================================================================================" -ForegroundColor Green
    }
}

$clearTasks = @($cartIds | ForEach-Object { Start-LgGqlAsync 'mutation ($cartId: String!) { clearCustomerCart(cartUid: $cartId) { status } }' @{ cartId = $_ } })
[System.Threading.Tasks.Task]::WaitAll($clearTasks)
$totalSw.Stop()
Write-Host ""
Write-Host "Verificacao concluida em $([Math]::Round($totalSw.ElapsedMilliseconds / 1000.0, 1))s (carrinhos temporarios descartados)." -ForegroundColor Gray
