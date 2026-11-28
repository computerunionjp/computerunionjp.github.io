# get_gmail_attachments.ps1

$ErrorActionPreference = "Stop"

$ToolsDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ProjectDir = Split-Path -Parent $ToolsDir
$DraftsDir = Join-Path $ProjectDir "drafts"

# Gmail API の OAuth クライアント情報（Google Cloud Console で
# 「デスクトップアプリ」として作成した OAuth クライアントの JSON を
# ダウンロードし、このパスに配置してください）。
$CredentialsPath = Join-Path $ToolsDir "gmail_credentials.json"

# 取得したトークン（アクセストークン・リフレッシュトークン）を
# キャッシュしておくファイル。初回認可後は、このファイルが残って
# いる限りブラウザでの認可は不要になります。
$TokenPath = Join-Path $ToolsDir "gmail_token.json"

$Scope = "https://www.googleapis.com/auth/gmail.readonly"
$AuthUri = "https://accounts.google.com/o/oauth2/v2/auth"
$TokenUri = "https://oauth2.googleapis.com/token"
$ApiBase = "https://gmail.googleapis.com/gmail/v1/users/me"

# 件名がこの文字列で始まるメールだけを対象にします。
$SubjectPrefix = "引合案件"

# 添付ファイルのうち、このパターンに一致するものは対象外にします。
$AttachmentIncludePattern = '\.docx$'
$AttachmentExcludePattern = '_SX\.docx$'

function Get_OneWeekAgo {
    # 当日の 1 週間前（7日前）を返します（時刻は 00:00:00）。
    $today = (Get-Date).Date
    return $today.AddDays(-7)
}

function Get-FreeLoopbackPort {
    $listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
    $listener.Start()
    $port = ([System.Net.IPEndPoint]$listener.LocalEndpoint).Port
    $listener.Stop()
    return $port
}

function ConvertFrom-Base64Url {
    param(
        [string]$Base64Url
    )

    $s = $Base64Url.Replace('-', '+').Replace('_', '/')
    switch ($s.Length % 4) {
        2 { $s += '==' }
        3 { $s += '=' }
    }

    return [Convert]::FromBase64String($s)
}

function Get-OAuthClientInfo {
    if (-not (Test-Path $CredentialsPath)) {
        throw "$CredentialsPath が見つかりません。Google Cloud Console で作成した OAuth クライアント（デスクトップアプリ）のJSONを、このパスに配置してください。"
    }

    $json = Get-Content -Path $CredentialsPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $section = $json.installed
    if ($null -eq $section) {
        $section = $json.web
    }
    if ($null -eq $section) {
        throw "$CredentialsPath の形式が不正です（installed / web セクションが見つかりません）。"
    }

    return [pscustomobject]@{
        ClientId     = $section.client_id
        ClientSecret = $section.client_secret
    }
}

function Get-AuthorizationCode {
    param(
        [string]$ClientId,
        [string]$RedirectUri,
        [int]$Port
    )

    $listener = New-Object System.Net.HttpListener
    $listener.Prefixes.Add("http://127.0.0.1:$Port/")
    $listener.Start()

    $query = @{
        client_id              = $ClientId
        redirect_uri            = $RedirectUri
        response_type           = "code"
        scope                   = $Scope
        access_type             = "offline"
        prompt                  = "consent"
        include_granted_scopes  = "true"
    }
    $queryString = ($query.Keys | ForEach-Object {
        "$([uri]::EscapeDataString($_))=$([uri]::EscapeDataString($query[$_]))"
    }) -join "&"
    $authUrl = "${AuthUri}?$queryString"

    Write-Host "ブラウザでGoogleの認可画面を開きます。"
    Write-Host "自動的に開かない場合は、以下のURLをブラウザで開いてください。"
    Write-Host $authUrl

    try {
        Start-Process $authUrl | Out-Null
    }
    catch {
        Write-Host "ブラウザを自動的に開けませんでした。上記のURLを手動で開いてください。"
    }

    $context = $listener.GetContext()
    $request = $context.Request
    $code = $request.QueryString["code"]
    $errorParam = $request.QueryString["error"]

    $responseText = if ($code) {
        "認可が完了しました。このウィンドウは閉じて構いません。"
    }
    else {
        "認可に失敗しました（$errorParam）。このウィンドウは閉じて構いません。"
    }
    $buffer = [System.Text.Encoding]::UTF8.GetBytes($responseText)
    $context.Response.ContentType = "text/plain; charset=utf-8"
    $context.Response.ContentLength64 = $buffer.Length
    $context.Response.OutputStream.Write($buffer, 0, $buffer.Length)
    $context.Response.OutputStream.Close()
    $listener.Stop()

    if (-not $code) {
        throw "Googleの認可に失敗しました（$errorParam）。"
    }

    return $code
}

function Save-TokenCache {
    param(
        [pscustomobject]$Token
    )

    $Token | ConvertTo-Json | Set-Content -Path $TokenPath -Encoding UTF8
}

function Get-TokenCache {
    if (-not (Test-Path $TokenPath)) {
        return $null
    }

    return Get-Content -Path $TokenPath -Raw -Encoding UTF8 | ConvertFrom-Json
}

function Request-NewToken {
    param(
        [pscustomobject]$ClientInfo
    )

    $port = Get-FreeLoopbackPort
    $redirectUri = "http://127.0.0.1:$port/"
    $code = Get-AuthorizationCode -ClientId $ClientInfo.ClientId -RedirectUri $redirectUri -Port $port

    $body = @{
        code          = $code
        client_id     = $ClientInfo.ClientId
        client_secret = $ClientInfo.ClientSecret
        redirect_uri  = $redirectUri
        grant_type    = "authorization_code"
    }

    $result = Invoke-RestMethod -Uri $TokenUri -Method Post -Body $body

    $cache = [pscustomobject]@{
        access_token  = $result.access_token
        refresh_token = $result.refresh_token
        expires_at    = (Get-Date).ToUniversalTime().AddSeconds($result.expires_in).ToString("o")
    }

    Save-TokenCache -Token $cache
    return $cache
}

function Request-RefreshedToken {
    param(
        [pscustomobject]$ClientInfo,
        [pscustomobject]$Cache
    )

    $body = @{
        refresh_token = $Cache.refresh_token
        client_id     = $ClientInfo.ClientId
        client_secret = $ClientInfo.ClientSecret
        grant_type    = "refresh_token"
    }

    $result = Invoke-RestMethod -Uri $TokenUri -Method Post -Body $body

    $cache = [pscustomobject]@{
        access_token  = $result.access_token
        refresh_token = $Cache.refresh_token
        expires_at    = (Get-Date).ToUniversalTime().AddSeconds($result.expires_in).ToString("o")
    }

    Save-TokenCache -Token $cache
    return $cache
}

function Get-AccessToken {
    $clientInfo = Get-OAuthClientInfo
    $cache = Get-TokenCache

    if ($null -ne $cache -and $cache.refresh_token) {
        try {
            $cache = Request-RefreshedToken -ClientInfo $clientInfo -Cache $cache
            return $cache.access_token
        }
        catch {
            Write-Host "保存済みのトークンでの更新に失敗したため、再度ブラウザでの認可を行います。"
        }
    }

    $cache = Request-NewToken -ClientInfo $clientInfo
    return $cache.access_token
}

function Invoke-GmailApiGet {
    param(
        [string]$Uri,
        [string]$AccessToken
    )

    $headers = @{ Authorization = "Bearer $AccessToken" }
    return Invoke-RestMethod -Uri $Uri -Headers $headers -Method Get
}

function Get-MessageIds {
    param(
        [string]$AccessToken,
        [string]$Query
    )

    $ids = @()
    $pageToken = $null

    do {
        $uri = "$ApiBase/messages?q=$([uri]::EscapeDataString($Query))&maxResults=100"
        if ($pageToken) {
            $uri += "&pageToken=$pageToken"
        }

        $result = Invoke-GmailApiGet -Uri $uri -AccessToken $AccessToken

        if ($result.messages) {
            $ids += ($result.messages | ForEach-Object { $_.id })
        }

        $pageToken = $result.nextPageToken
    } while ($pageToken)

    return $ids
}

function Get-HeaderValue {
    param(
        [object[]]$Headers,
        [string]$Name
    )

    $header = $Headers | Where-Object { $_.name -ieq $Name } | Select-Object -First 1
    if ($null -eq $header) {
        return $null
    }
    return $header.value
}

function Get-AttachmentParts {
    param(
        [object]$Part
    )

    $result = @()

    if ($Part.filename -and $Part.filename.Length -gt 0 -and $Part.body -and $Part.body.attachmentId) {
        $result += $Part
    }

    if ($Part.parts) {
        foreach ($child in $Part.parts) {
            $result += Get-AttachmentParts -Part $child
        }
    }

    return $result
}

function Test-AttachmentTarget {
    param(
        [string]$Filename
    )

    if ($Filename -inotmatch $AttachmentIncludePattern) {
        return $false
    }
    if ($Filename -imatch $AttachmentExcludePattern) {
        return $false
    }
    return $true
}

function Save-Attachment {
    param(
        [string]$AccessToken,
        [string]$MessageId,
        [object]$Part
    )

    $destPath = Join-Path $DraftsDir $Part.filename

    $uri = "$ApiBase/messages/$MessageId/attachments/$($Part.body.attachmentId)"
    $result = Invoke-GmailApiGet -Uri $uri -AccessToken $AccessToken
    $bytes = ConvertFrom-Base64Url -Base64Url $result.data

    [System.IO.File]::WriteAllBytes($destPath, $bytes)
    Write-Host "$($Part.filename) を drafts/ に保存しました（上書き）。"
}

function Main {
    if (-not (Test-Path $DraftsDir)) {
        New-Item -ItemType Directory -Path $DraftsDir -Force | Out-Null
    }

    $accessToken = Get-AccessToken

    $oneWeekAgo = Get_OneWeekAgo
    $afterDate = $oneWeekAgo.ToString("yyyy/MM/dd")
    Write-Host "対象期間: $afterDate 以降"

    $query = "subject:`"$SubjectPrefix`" after:$afterDate has:attachment"
    $messageIds = Get-MessageIds -AccessToken $accessToken -Query $query

    if ($messageIds.Count -eq 0) {
        Write-Host "対象のメールが見つかりませんでした。"
        return
    }

    $savedCount = 0

    foreach ($id in $messageIds) {
        $message = Invoke-GmailApiGet -Uri "$ApiBase/messages/$id`?format=full" -AccessToken $accessToken

        $subject = Get-HeaderValue -Headers $message.payload.headers -Name "Subject"
        if (-not $subject -or -not $subject.StartsWith($SubjectPrefix)) {
            continue
        }

        $receivedDateHeader = Get-HeaderValue -Headers $message.payload.headers -Name "Date"
        try {
            $receivedDate = [DateTimeOffset]::Parse($receivedDateHeader).LocalDateTime
            if ($receivedDate -lt $oneWeekAgo) {
                continue
            }
        }
        catch {
            # 日付ヘッダーが解釈できない場合は、検索条件（after）の
            # 結果をそのまま信用して処理を続行します。
        }

        $attachmentParts = Get-AttachmentParts -Part $message.payload |
            Where-Object { Test-AttachmentTarget -Filename $_.filename }

        foreach ($part in $attachmentParts) {
            Save-Attachment -AccessToken $accessToken -MessageId $id -Part $part
            $savedCount++
        }
    }

    Write-Host "保存件数: $savedCount"
}

Main
