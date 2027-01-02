# Invoke-SocialMediaPost.ps1
#
# `content/<カテゴリー>/**/*` の更新をトリガーに、
# ソーシャルメディアに投稿するツールです。
# （詳細は tools/social-post.md を参照）
#
# 使い方:
#   pwsh ./tools/social-post/Invoke-SocialMediaPost.ps1 -AddedFiles "content/job/7131.md"
#   pwsh ./tools/social-post/Invoke-SocialMediaPost.ps1 -AddedFiles "content/blog/3583/index.md content/blog/3588/index.md"
#
# -AddedFiles には、push で追加されたファイルのパス（空白・改行
# 区切り）を渡します。パスからカテゴリー・ページIDを自動判定して投稿します。
#
#   - content/<path>/<ID>.md    → ページID はファイル名（拡張子なし）
#   - content/<path>/<ID>/...   → ページID は <path> 直下のディレクトリ名
#   - config.json に該当カテゴリーの設定が無ければ無視
#
# 複数ファイルが含まれる場合の挙動（ファイルごとに1件投稿するか、まとめて
# 1件だけ投稿するか）は、そのカテゴリーの postPerFile で決まります。
#
# dayOfWeek / times / テンプレートは、いずれも「ページIDを数値化した
# もの（無い場合は当日の day of year）を件数で割った余り」で選ばれます。
#
# 投稿先チャンネル（X / Threads / Bluesky 等）は `BUFFER_PERSONAL_KEY` を使い、
# buffer.com の GraphQL APIから実行時に自動取得します。各チャンネルの
# `service`（例: `twitter`, `threads`, `bluesky`）を識別し、`twitter`
# には `## x`（短文）を、それ以外には `## other`（長文）を使って
# 投稿します。`bufferChannels`（ホワイトリスト）に含まれない `service` の
# チャンネルはスキップします。
#
# config.json に `fedibird`（FedibirdのインスタンスURL）が設定されていれば、
# buffer.com 経由の投稿に加えて、Fedibird（Mastodon互換 API）にも直接投稿します
# （`## other`を使用、`FEDIBIRD_ACCESS_TOKEN` が必要）。
#
# config.json に `misskey`（MisskeyのインスタンスURL）が設定されていれば、
# 同様に Misskey にも直接投稿します（`## other`を使用、`MISSKEY_ACCESS_TOKEN` が必要）。
# Misskey は投稿の予約機能を持たない場合があるため、スケジュール指定はせず即時投稿します。
#
# 必要な環境変数（GitHub Secrets 等で設定）:
#   BUFFER_PERSONAL_KEY         buffer.com の API Key（Personal Access）（常に必須）
#   FEDIBIRD_ACCESS_TOKEN       Fedibird の Access Token
#                               （config.json に fedibird がある場合は必須）
#   MISSKEY_ACCESS_TOKEN        Misskey の Access Token
#                               （config.json に misskey がある場合は必須）
#
# -ScheduledTrigger には、content の更新とは無関係に、config.json のカテゴリー（`path`）を指定して
# 1 件投稿するためのパラメータです。 GitHub Actions の schedule(cron)
# トリガーから、毎週決まった曜日・時刻に定期投稿する用途を想定しています（例: Web説明会の告知など）。
# この場合、ページIDは指定されず、テンプレート・曜日・時刻の選択は当日の
# day of year（JST）を基に行われます。
#
# カテゴリーに `yearEndNewYearHoliday`（例: ["12/29", "12/30", "1/1", "1/2", "1/3"]。
# `M/d` 形式の日付一覧）が設定されていて、計算済みの投稿日付がその一覧に
# 含まれる場合は、通常のテンプレート・日時の代わりに
# `tools/social-post/<path>/<yearEndNewYearTemplate>` と「1月1日 0:03（JST）」を
# 使用します（年末年始休暇中の通常投稿を避け、元日の挑拶に切り替えるための
# 機能）。`yearEndNewYearHoliday` を指定する場合は `yearEndNewYearTemplate`（テンプレートの
# ファイル名）も必ず指定してください（未指定の場合はエラーで停止します）。
#
#Requires -Version 7.0

[CmdletBinding()]
param(
    [Parameter(Mandatory = $false)]
    [string]$AddedFiles = "",

    [Parameter(Mandatory = $false)]
    [string]$ScheduledTrigger = ""
)

$ErrorActionPreference = "Stop"

$ToolsDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoRoot = Split-Path -Parent (Split-Path -Parent $ToolsDir)

# 設定ファイルを読み込む
$SharedConfigPath = Join-Path $ToolsDir "config.json"
if (-not (Test-Path $SharedConfigPath)) {
    throw "設定ファイルが見つかりません: $SharedConfigPath"
}
$AllConfig = Get-Content -Path $SharedConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json

if (-not $AllConfig.baseUrl) {
    throw "設定ファイルに baseUrl が指定されていません: $SharedConfigPath"
}
$BaseUrl = $AllConfig.baseUrl.TrimEnd('/') + '/'

if (-not $AllConfig.categories) {
    throw "設定ファイルに categories が指定されていません: $SharedConfigPath"
}

# 投稿先として扱う Buffer のチャンネル。これ以外のチャンネルは 投稿対象外とする。
$ShortTextServices = @("twitter")
if (-not $AllConfig.bufferChannels -or @($AllConfig.bufferChannels).Count -eq 0) {
    throw "設定ファイルに bufferChannels が指定されていません: $SharedConfigPath"
}
$RelevantServices = @($AllConfig.bufferChannels)

function Find-CategoryConfig {
    param(
        [string]$Trigger
    )

    return @($AllConfig.categories) | Where-Object { $_.path -eq $Trigger } | Select-Object -First 1
}

#
# 0. 記事ファイル（content/<カテゴリー>/...）から情報を取得する
#

function Get-ArticleUrl {
    param(
        [string]$Trigger,
        [string]$PageId
    )

    return "$BaseUrl$Trigger/$PageId"
}

function Get-CategoryUrl {
    param(
        [string]$Trigger
    )

    return "$BaseUrl$Trigger"
}

function Get-ArticleTitle {
    param(
        [string]$Trigger,
        [string]$PageId
    )

    # content/<Trigger>/<PageId>.md （ファイル直下）、または
    # content/<Trigger>/<PageId>/*.md （ディレクトリ配下）のいずれかを探す
    $DirectFile = Join-Path $RepoRoot "content/$Trigger/$PageId.md"
    $SubDir = Join-Path $RepoRoot "content/$Trigger/$PageId"

    $ContentPath = $null
    if (Test-Path $DirectFile -PathType Leaf) {
        $ContentPath = $DirectFile
    }
    elseif (Test-Path $SubDir -PathType Container) {
        $File = Get-ChildItem -Path $SubDir -Filter "*.md" -ErrorAction SilentlyContinue |
            Select-Object -First 1
        if ($File) { $ContentPath = $File.FullName }
    }

    if (-not $ContentPath) {
        throw "記事ファイルが見つかりません（Trigger: $Trigger, PageId: $PageId）: $DirectFile または $SubDir"
    }

    $Text = Get-Content -Path $ContentPath -Raw -Encoding UTF8
    $FrontMatterMatch = [regex]::Match($Text, "(?ms)^---\s*`$(.*?)^---\s*`$")
    if (-not $FrontMatterMatch.Success) {
        throw "記事ファイルの Front Matter が見つかりません: $ContentPath"
    }

    $TitleMatch = [regex]::Match($FrontMatterMatch.Groups[1].Value, "(?m)^title:\s*(.+)`$")
    if (-not $TitleMatch.Success) {
        throw "記事ファイルの Front Matter に title が見つかりません: $ContentPath"
    }

    $Title = $TitleMatch.Groups[1].Value.Trim()
    # 前後のクォート（' または "）を除去する
    $Title = $Title -replace "^(['""])(.*)\1`$", '$2'
    return $Title
}

#
# 1. トリガー（カテゴリー）ごとの設定を取得する
#

function Test-TriggerConfigExists {
    param(
        [string]$Trigger
    )

    return [bool](Find-CategoryConfig -Trigger $Trigger)
}

function Get-TriggerConfig {
    param(
        [string]$Trigger
    )

    $Config = Find-CategoryConfig -Trigger $Trigger
    if (-not $Config) {
        throw "'$Trigger' 向けの設定が $SharedConfigPath に見つかりません"
    }

    $TriggerDir = Join-Path $ToolsDir $Trigger
    if (-not (Test-Path $TriggerDir)) {
        throw "'$Trigger' 向けのテンプレートディレクトリが見つかりません: $TriggerDir"
    }

    if (-not $Config.dayOfWeek -or @($Config.dayOfWeek).Count -eq 0) {
        throw "'$Trigger' の設定に dayOfWeek が指定されていません: $SharedConfigPath"
    }
    if (-not $Config.times -or @($Config.times).Count -eq 0) {
        throw "'$Trigger' の設定に times が指定されていません: $SharedConfigPath"
    }
    if ($null -eq $Config.postPerFile) {
        throw "'$Trigger' の設定に postPerFile が指定されていません: $SharedConfigPath"
    }

    return $Config
}

#
# 2. パス（`content/<カテゴリー>/...`）からページID を決定する
#

function Get-PageId {
    param(
        [string]$Category,
        [string]$Path
    )

    $Pattern = '^content/' + [regex]::Escape($Category) + '/(.+)$'
    $Match = [regex]::Match($Path, $Pattern)
    if (-not $Match.Success) {
        throw "パスが想定と異なります（カテゴリー: $Category）: $Path"
    }

    $Segments = $Match.Groups[1].Value -split '/'

    if ($Segments.Count -ge 2) {
        # content/<カテゴリー>/<ID>/... : ディレクトリ名をページIDとする
        return $Segments[0]
    }
    else {
        # content/<カテゴリー>/<ID>.md : ファイル名（拡張子なし）をページIDとする
        return [IO.Path]::GetFileNameWithoutExtension($Segments[0])
    }
}

#
# 3. -AddedFiles から、実行する (Trigger, PageId) の一覧を決定する
#

function Get-PostPlans {
    param(
        [string]$AddedFiles
    )

    $Paths = @(
        $AddedFiles -split '\s+' | Where-Object { $_ }
    )

    $Plans = [System.Collections.Generic.List[object]]::new()

    # パスを content/<カテゴリー>/... の形式からカテゴリーごとにまとめる
    $Groups = $Paths |
        Where-Object { $_ -match '^content/([^/]+)/' } |
        Group-Object { [regex]::Match($_, '^content/([^/]+)/').Groups[1].Value }

    foreach ($Group in $Groups) {
        $Category = $Group.Name

        # 対応する設定（tools/social-post/config.json 内の <カテゴリー>）が
        # 存在しないカテゴリーは無視する
        if (-not (Test-TriggerConfigExists -Trigger $Category)) {
            continue
        }

        $Config = Get-TriggerConfig -Trigger $Category
        $CategoryPaths = @($Group.Group)

        if ($Config.postPerFile) {
            foreach ($Path in $CategoryPaths) {
                $PageId = Get-PageId -Category $Category -Path $Path
                $Plans.Add([pscustomobject]@{ Trigger = $Category; PageId = $PageId })
            }
        }
        else {
            $PageId = Get-PageId -Category $Category -Path $CategoryPaths[0]
            $Plans.Add([pscustomobject]@{ Trigger = $Category; PageId = $PageId })
        }
    }

    return $Plans
}

#
# 4. テンプレートから投稿文面（X用の短文 / その他用の長文）を取り出す
#
# テンプレートファイルは以下の形式：
#   ## x
#   （X 用の短い文面）
#
#   ## other
#   （Threads / Bluesky 用の長い文面）
#

function Get-TemplateSection {
    param(
        [string]$Text,
        [string]$SectionName,
        [string]$TemplatePath
    )

    $Pattern = '(?ms)^##\s+' + [regex]::Escape($SectionName) + '\s*$(.*?)(?=^##\s+\S|\z)'
    $Match = [regex]::Match($Text, $Pattern)
    if (-not $Match.Success) {
        throw "テンプレートにセクション '## $SectionName' が見つかりません: $TemplatePath"
    }

    return $Match.Groups[1].Value.Trim()
}

#
# 5. 投稿日時（設定した曜日・時刻のうち、直近の未来の日時）を JST で計算する
#

function Get-NextScheduledDateTime {
    param(
        [System.DayOfWeek]$TargetDayOfWeek,
        [string]$TimeOfDay,
        [DateTimeOffset]$FromJst
    )

    $TimeParts = $TimeOfDay -split ":"
    $Hour = [int]$TimeParts[0]
    $Minute = [int]$TimeParts[1]

    $Candidate = [DateTimeOffset]::new(
        $FromJst.Year, $FromJst.Month, $FromJst.Day,
        $Hour, $Minute, 0, $FromJst.Offset)

    $DaysToAdd = ([int]$TargetDayOfWeek - [int]$Candidate.DayOfWeek + 7) % 7
    $Candidate = $Candidate.AddDays($DaysToAdd)

    if ($Candidate -le $FromJst) {
        $Candidate = $Candidate.AddDays(7)
    }

    return $Candidate
}

#
# 6. buffer.com GraphQL API へ投稿を予約する
#

$Script:BufferChannelsCache = $null

function Get-BufferChannels {
    param(
        [string]$AccessToken
    )

    if ($null -ne $Script:BufferChannelsCache) {
        return $Script:BufferChannelsCache
    }

    $Headers = @{
        "Authorization" = "Bearer $AccessToken"
        "Content-Type"  = "application/json"
    }

    # 1. 組織（organization）ID を取得する
    $OrgQuery = @'
query GetOrganizations {
  account {
    organizations {
      id
      name
    }
  }
}
'@

    $OrgBodyJson = @{ query = $OrgQuery } | ConvertTo-Json -Depth 10

    try {
        $OrgResponse = Invoke-RestMethod -Uri "https://api.buffer.com" -Method Post -Headers $Headers -Body $OrgBodyJson
    }
    catch {
        throw "buffer.com からの organizations 取得に失敗しました: $_"
    }

    if ($OrgResponse.errors) {
        $ErrorMessage = ($OrgResponse.errors | ForEach-Object { $_.message }) -join "; "
        throw "buffer.com からの organizations 取得に失敗しました: $ErrorMessage"
    }

    $Organizations = @($OrgResponse.data.account.organizations)
    if ($Organizations.Count -eq 0) {
        throw "buffer.com に organization が見つかりません。アカウントをご確認ください。"
    }
    $OrganizationId = $Organizations[0].id

    # 2. その組織に接続されているチャンネル一覧を取得する
    $ChannelsQuery = @'
query GetChannels($input: ChannelsInput!) {
  channels(input: $input) {
    id
    name
    service
  }
}
'@

    $ChannelsVariables = @{
        input = @{ organizationId = $OrganizationId }
    }

    $ChannelsBodyJson = @{ query = $ChannelsQuery; variables = $ChannelsVariables } | ConvertTo-Json -Depth 10

    try {
        $ChannelsResponse = Invoke-RestMethod -Uri "https://api.buffer.com" -Method Post -Headers $Headers -Body $ChannelsBodyJson
    }
    catch {
        throw "buffer.com からの channels 取得に失敗しました: $_"
    }

    if ($ChannelsResponse.errors) {
        $ErrorMessage = ($ChannelsResponse.errors | ForEach-Object { $_.message }) -join "; "
        throw "buffer.com からの channels 取得に失敗しました: $ErrorMessage"
    }

    $Channels = @($ChannelsResponse.data.channels)

    foreach ($Channel in $Channels) {
        Write-Host "Channel       : $($Channel.name) (id: $($Channel.id), service: $($Channel.service))"
    }

    $Script:BufferChannelsCache = $Channels
    return $Channels
}

function Invoke-BufferCreatePost {
    param(
        [string]$AccessToken,
        [string]$ChannelId,
        [string]$Text,
        [string]$DueAtIso8601
    )

    if ([string]::IsNullOrEmpty($ChannelId)) {
        Write-Host "対象の Channel ID が設定されていないため、この投稿はスキップします。"
        return
    }

    $Query = @'
mutation CreatePost($input: CreatePostInput!) {
  createPost(input: $input) {
    ... on PostActionSuccess {
      post {
        id
        text
        dueAt
      }
    }
    ... on MutationError {
      message
    }
  }
}
'@

    $Variables = @{
        input = @{
            text           = $Text
            channelId      = $ChannelId
            schedulingType = "automatic"
            mode           = "customScheduled"
            dueAt          = $DueAtIso8601
        }
    }

    $BodyJson = @{ query = $Query; variables = $Variables } | ConvertTo-Json -Depth 10

    $Headers = @{
        "Authorization" = "Bearer $AccessToken"
        "Content-Type"  = "application/json"
    }

    try {
        $Response = Invoke-RestMethod -Uri "https://api.buffer.com" -Method Post -Headers $Headers -Body $BodyJson
    }
    catch {
        throw "buffer.com への投稿に失敗しました（channelId: $ChannelId）: $_"
    }

    if ($Response.errors) {
        $ErrorMessage = ($Response.errors | ForEach-Object { $_.message }) -join "; "
        throw "buffer.com への投稿に失敗しました（channelId: $ChannelId）: $ErrorMessage"
    }

    $Result = $Response.data.createPost
    if ($Result.post) {
        Write-Host "投稿を予約しました（channelId: $ChannelId）: $($Result.post | ConvertTo-Json -Depth 5 -Compress)"
    }
    else {
        throw "buffer.com への投稿に失敗しました（channelId: $ChannelId）: $($Result.message)"
    }
}

#
# 7. Fedibird（Mastodon互換 API）へ直接投稿する
#

function Invoke-FedibirdPost {
    param(
        [string]$InstanceUrl,
        [string]$AccessToken,
        [string]$Text,
        [string]$ScheduledAtIso8601
    )

    $Body = @{
        status        = $Text
        visibility    = "public"
        scheduled_at  = $ScheduledAtIso8601
    }

    $Headers = @{
        "Authorization" = "Bearer $AccessToken"
    }

    $Uri = "$($InstanceUrl.TrimEnd('/'))/api/v1/statuses"

    try {
        $Response = Invoke-RestMethod -Uri $Uri -Method Post -Headers $Headers -Body $Body
    }
    catch {
        $ErrorDetail = $_.ErrorDetails.Message
        throw "Fedibird への投稿に失敗しました: $(if ($ErrorDetail) { $ErrorDetail } else { $_ })"
    }

    Write-Host "Fedibird に投稿を予約しました: $($Response | ConvertTo-Json -Depth 5 -Compress)"
}

#
# 7-2. Misskey へ直接投稿する（スケジュール機能がないサーバーがあるため、即時投稿）
#

function Invoke-MisskeyPost {
    param(
        [string]$InstanceUrl,
        [string]$AccessToken,
        [string]$Text
    )

    $BodyJson = @{
        i    = $AccessToken
        text = $Text
    } | ConvertTo-Json -Depth 5

    $Uri = "$($InstanceUrl.TrimEnd('/'))/api/notes/create"

    try {
        $Response = Invoke-RestMethod -Uri $Uri -Method Post -ContentType "application/json" -Body $BodyJson
    }
    catch {
        $ErrorDetail = $_.ErrorDetails.Message
        throw "Misskey への投稿に失敗しました: $(if ($ErrorDetail) { $ErrorDetail } else { $_ })"
    }

    Write-Host "Misskey に投稿しました: $($Response | ConvertTo-Json -Depth 5 -Compress)"
}

#
# 7-3. テンプレートファイルから <<title>>/<<url>> 置換済みの X用短文 / その他用長文を得る
#

function Resolve-TemplateSections {
    param(
        [string]$TemplatePath,
        [string]$Trigger,
        [string]$PageId,
        [psobject]$Config,
        # [キー, 値] のペア配列で指定する（ハッシュテーブルはキーが大文字・小文字を
        # 区別しないため使用しない）。
        [object[]]$ExtraPlaceholders = $null
    )

    $TemplateText = Get-Content -Path $TemplatePath -Raw -Encoding UTF8

    # 追加のプレースホルダー（例: skipTemplate 用の <<m>>/<<d>>/<<n>>/<<e>>）が
    # 指定されていれば置き換える。
    if ($ExtraPlaceholders) {
        foreach ($Pair in $ExtraPlaceholders) {
            $TemplateText = $TemplateText.Replace([string]$Pair[0], [string]$Pair[1])
        }
    }

    # テンプレートに <<title>> があれば、記事のタイトルに置き換える。
    # <<title>> は postPerFile: true であることを前提とする。
    if ($TemplateText.Contains("<<title>>")) {
        if (-not $Config.postPerFile) {
            throw "テンプレートに <<title>> がある場合、postPerFile は true である必要があります（Trigger: $Trigger）: $TemplatePath"
        }
        $Title = Get-ArticleTitle -Trigger $Trigger -PageId $PageId
        Write-Host "Title         : $Title"
        $TemplateText = $TemplateText.Replace("<<title>>", $Title)
    }

    # テンプレートに <<url>> があれば、URL に置き換える。
    # postPerFile: true の場合は1件の記事に対応するので記事の URL に、
    # postPerFile: false の場合は「まとめ投稿」なのでカテゴリーページ
    # （[baseUrl]/[path]）の URL に置き換える。
    if ($TemplateText.Contains("<<url>>")) {
        if ($Config.postPerFile) {
            $Url = Get-ArticleUrl -Trigger $Trigger -PageId $PageId
        }
        else {
            $Url = Get-CategoryUrl -Trigger $Trigger
        }
        Write-Host "Url           : $Url"
        $TemplateText = $TemplateText.Replace("<<url>>", $Url)
    }

    $ShortText = Get-TemplateSection -Text $TemplateText -SectionName "x" -TemplatePath $TemplatePath
    $LongText = Get-TemplateSection -Text $TemplateText -SectionName "other" -TemplatePath $TemplatePath

    return [pscustomobject]@{ ShortText = $ShortText; LongText = $LongText }
}

#
# 7-4. 指定した日付（JST）が、毎年繰り返す 「M/d」形式の日付一覧（例: ["12/28", "1/1"]）に
# 含まれるかを判定する（nonBusinessDays / yearEndNewYearHoliday の判定に使用）
#

function Test-DateInList {
    param(
        [DateTimeOffset]$Date,
        [string[]]$Dates
    )

    $Current = "$($Date.Month)/$($Date.Day)"
    return (@($Dates) -contains $Current)
}

#
# 8. 1件分の投稿（Trigger・PageId を指定）を実行する
#

function Invoke-SocialMediaPostOnce {
    param(
        [string]$Trigger,
        [string]$PageId
    )

    $TriggerDir = Join-Path $ToolsDir $Trigger
    $TemplatesDir = $TriggerDir

    $PageIdNumber = $null
    if (-not [string]::IsNullOrEmpty($PageId)) {
        if (-not [int]::TryParse($PageId, [ref]$PageIdNumber)) {
            throw "ページID は数値に変換できる文字列である必要があります: $PageId"
        }
    }

    $Config = Get-TriggerConfig -Trigger $Trigger

    # ファイル名は数字の連番ではない特別テンプレートは、ローテーション対象から除外する。
    $TemplateFiles = @(
        Get-ChildItem -Path $TemplatesDir -Filter "*.md" |
            Where-Object { $_.BaseName -match '^\d+$' } |
            Sort-Object { [int]([IO.Path]::GetFileNameWithoutExtension($_.Name)) }
    )

    if ($TemplateFiles.Count -eq 0) {
        throw "テンプレートファイルが見つかりません: $TemplatesDir"
    }

    # JST（Asia/Tokyo）を基準に day of year を求める。
    # （GitHub Actions のランナーは UTC で動作するため、日本時間での
    # 「何日目か」がずれないように明示的に変換する）
    $TimeZone = [System.TimeZoneInfo]::FindSystemTimeZoneById("Asia/Tokyo")
    $NowJst = [System.TimeZoneInfo]::ConvertTime([DateTimeOffset]::UtcNow, $TimeZone)
    $DayOfYear = $NowJst.DayOfYear

    # テンプレート・投稿曜日・投稿時刻は、それぞれ「選択用の数値を種類数で割った余り」で選ぶ。
    # ページID が指定されていればその値を、指定されていなければ day of year（JST）を使用する。
    $SelectorNumber = if ($null -ne $PageIdNumber) { $PageIdNumber } else { $DayOfYear }

    $TemplateIndex = $SelectorNumber % $TemplateFiles.Count
    $TemplateFile = $TemplateFiles[$TemplateIndex]

    # dayOfWeek は 0-7 の数値で指定する（0, 7 はともに Sunday）
    $DayOfWeeks = @($Config.dayOfWeek)
    $DayOfWeekIndex = $SelectorNumber % $DayOfWeeks.Count
    $DayOfWeekValue = [int]$DayOfWeeks[$DayOfWeekIndex]
    if ($DayOfWeekValue -lt 0 -or $DayOfWeekValue -gt 7) {
        throw "dayOfWeek は 0-7 の範囲で指定してください（0, 7 は Sunday）: $DayOfWeekValue"
    }
    $TargetDayOfWeek = [System.DayOfWeek]($DayOfWeekValue % 7)

    $Times = @($Config.times)
    $TimeIndex = $SelectorNumber % $Times.Count
    $TimeOfDay = [string]$Times[$TimeIndex]

    Write-Host "----"
    Write-Host "Trigger       : $Trigger"
    Write-Host "PageId        : $(if ($PageId) { $PageId } else { '(なし)' })"
    Write-Host "DayOfYear(JST): $DayOfYear"
    Write-Host "SelectorNumber: $SelectorNumber"
    Write-Host "Template      : $($TemplateFile.Name) ($TemplateIndex / $($TemplateFiles.Count))"
    Write-Host "DayOfWeek     : $TargetDayOfWeek ($DayOfWeekIndex / $($DayOfWeeks.Count))"
    Write-Host "Time          : $TimeOfDay ($TimeIndex / $($Times.Count))"

    $Sections = Resolve-TemplateSections -TemplatePath $TemplateFile.FullName -Trigger $Trigger -PageId $PageId -Config $Config
    $ShortText = $Sections.ShortText
    $LongText = $Sections.LongText

    $ScheduledJst = Get-NextScheduledDateTime `
        -TargetDayOfWeek $TargetDayOfWeek `
        -TimeOfDay $TimeOfDay `
        -FromJst $NowJst

    # skipTemplate / targetDateOffset / nonBusinessDays がすべて設定されていて、
    # 「投稿予定日時 + targetDateOffset 日」（= 対象日）が nonBusinessDays の
    # 一覧に含まれる場合は、通常のテンプレートの代わりに skipTemplate を使用する
    # （例: 対象日が休業日のため Web 説明会が休みである旨を知らせる案内文）。
    # skipTemplate 内の <<m>>/<<d>> は対象日の月・日、<<n>>/<<e>> は対象日の
    # 1週間後（+7日）の月・日に置き換わる。
    if (($null -ne $Config.targetDateOffset) -and $Config.skipTemplate -and
        $Config.nonBusinessDays -and @($Config.nonBusinessDays).Count -gt 0) {

        $TargetDate = $ScheduledJst.AddDays([int]$Config.targetDateOffset)

        if (Test-DateInList -Date $TargetDate -Dates @($Config.nonBusinessDays)) {
            $SkipTemplatePath = Join-Path $TemplatesDir $Config.skipTemplate
            if (-not (Test-Path $SkipTemplatePath -PathType Leaf)) {
                throw "'$Trigger' の skipTemplate が見つかりません: $SkipTemplatePath"
            }

            $NextWeekDate = $TargetDate.AddDays(7)

            $Sections = Resolve-TemplateSections -TemplatePath $SkipTemplatePath -Trigger $Trigger -PageId $PageId -Config $Config `
                -ExtraPlaceholders @(
                    , @("<<m>>", "$($TargetDate.Month)")
                    , @("<<d>>", "$($TargetDate.Day)")
                    , @("<<n>>", "$($NextWeekDate.Month)")
                    , @("<<e>>", "$($NextWeekDate.Day)")
                )
            $ShortText = $Sections.ShortText
            $LongText = $Sections.LongText

            Write-Host "SkipTemplate: 対象日 $($TargetDate.ToString('yyyy-MM-dd')) が非営業日のため $($Config.skipTemplate) に切り替えます"
        }
    }

    # yearEndNewYearHoliday が設定されていて、計算済みの投稿日時（M/d）がその一覧に
    # 含まれる場合は、通常のテンプレート・日時の代わりに
    # 「<Trigger>/<yearEndNewYearTemplate>」と「1月1日 0:03（JST）」を使用する
    # （年末年始休暇用の特別対応）。yearEndNewYearHoliday を指定する場合は
    # yearEndNewYearTemplate も必ず指定する。
    if ($Config.yearEndNewYearHoliday -and @($Config.yearEndNewYearHoliday).Count -gt 0) {
        if (Test-DateInList -Date $ScheduledJst -Dates @($Config.yearEndNewYearHoliday)) {
            if (-not $Config.yearEndNewYearTemplate) {
                throw "'$Trigger' に yearEndNewYearHoliday が設定されていますが、yearEndNewYearTemplate が指定されていません: $SharedConfigPath"
            }
            $NewYearTemplateName = $Config.yearEndNewYearTemplate
            $NewYearTemplatePath = Join-Path $TemplatesDir $NewYearTemplateName
            if (-not (Test-Path $NewYearTemplatePath -PathType Leaf)) {
                throw "'$Trigger' の年末年始休暇用テンプレートが見つかりません: $NewYearTemplatePath"
            }

            $NewYearYear = if ($ScheduledJst.Month -eq 12) { $ScheduledJst.Year + 1 } else { $ScheduledJst.Year }
            $ScheduledJst = [DateTimeOffset]::new($NewYearYear, 1, 1, 0, 3, 0, $ScheduledJst.Offset)

            $Sections = Resolve-TemplateSections -TemplatePath $NewYearTemplatePath -Trigger $Trigger -PageId $PageId -Config $Config
            $ShortText = $Sections.ShortText
            $LongText = $Sections.LongText

            Write-Host "YearEndNewYearHoliday: 休暇期間内のため $NewYearTemplateName に切り替えます"
        }
    }

    # buffer.com GraphQL API の dueAt は ISO 8601（UTC）の文字列
    $DueAtIso8601 = $ScheduledJst.UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ss.fffZ")

    Write-Host "ScheduledAt(JST): $($ScheduledJst.ToString('yyyy-MM-dd HH:mm:ss zzz'))"
    Write-Host "DueAt(UTC)      : $DueAtIso8601"

    # fedibird が設定されていれば、buffer.com とは別に Fedibird にも直接投稿する
    # （長文「## other」を使用）。buffer.com 経由の X / Threads / Bluesky への
    # 投稿はこの後も引き続き実行する（両方に投稿）。
    if ($AllConfig.fedibird) {
        $FedibirdAccessToken = $env:FEDIBIRD_ACCESS_TOKEN
        if (-not $FedibirdAccessToken) {
            throw "環境変数 FEDIBIRD_ACCESS_TOKEN が設定されていません。"
        }

        Invoke-FedibirdPost -InstanceUrl $AllConfig.fedibird -AccessToken $FedibirdAccessToken `
            -Text $LongText -ScheduledAtIso8601 $DueAtIso8601
    }

    # misskey が設定されていれば、Misskey にも直接投稿する
    # （長文「## other」を使用。スケジュール機能がないサーバーもあるため、即時投稿）
    if ($AllConfig.misskey) {
        $MisskeyAccessToken = $env:MISSKEY_ACCESS_TOKEN
        if (-not $MisskeyAccessToken) {
            throw "環境変数 MISSKEY_ACCESS_TOKEN が設定されていません。"
        }

        Invoke-MisskeyPost -InstanceUrl $AllConfig.misskey -AccessToken $MisskeyAccessToken -Text $LongText
    }

    $AccessToken = $env:BUFFER_PERSONAL_KEY
    if (-not $AccessToken) {
        throw "環境変数 BUFFER_PERSONAL_KEY が設定されていません。"
    }

    $Channels = Get-BufferChannels -AccessToken $AccessToken

    foreach ($Channel in $Channels) {
        if ($Channel.service -notin $RelevantServices) {
            Write-Host "スキップ（未対応の service）: $($Channel.name) (service: $($Channel.service))"
            continue
        }

        $PostText = if ($Channel.service -in $ShortTextServices) { $ShortText } else { $LongText }

        Invoke-BufferCreatePost -AccessToken $AccessToken -ChannelId $Channel.id `
            -Text $PostText -DueAtIso8601 $DueAtIso8601
    }
}

#
# メイン処理
#

if ($ScheduledTrigger) {
    Invoke-SocialMediaPostOnce -Trigger $ScheduledTrigger -PageId ""
}
else {
    $Plans = Get-PostPlans -AddedFiles $AddedFiles

    foreach ($Plan in $Plans) {
        Invoke-SocialMediaPostOnce -Trigger $Plan.Trigger -PageId $Plan.PageId
    }
}
