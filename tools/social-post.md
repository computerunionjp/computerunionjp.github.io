# ソーシャルメディア自動投稿ツールの使い方

`content/<カテゴリー>/**/*` の更新をトリガーに、ソーシャルメディアに投稿するツールです。
GitHub Actions（`.github/workflows/on-push.yaml` の `social-post`
ジョブ）から呼び出されます。

## 1. 設定ファイル（`tools/social-post/config.json`）

```json
{
  "baseUrl": "https://computer-union.jp",
  "bufferChannels": ["twitter", "threads", "bluesky"],
  "fedibird": "https://fedibird.com",
  "misskey": "https://misskey.io",
  "categories": [
    {
      "path": "blog",
      "dayOfWeek": [0, 3],
      "times": ["08:27", "11:57", "17:07"],
      "postPerFile": true
    },
    {
      "path": "job",
      "dayOfWeek": [1, 2],
      "times": ["08:23", "11:53", "17:03"],
      "postPerFile": false
    },
    {
      "path": "webinar",
      "dayOfWeek": [5],
      "times": ["08:49", "11:49", "17:09"],
      "postPerFile": false,
      "skipTemplate": "skip.md",
      "targetDateOffset": 6,
      "nonBusinessDays": ["1/1", "1/2", "1/3", "5/1", "8/13", "8/14", "8/15", "12/29", "12/30", "12/31"],
      "yearEndNewYearHoliday": ["12/28", "12/29", "12/30", "12/31", "1/1", "1/2", "1/3"],
      "yearEndNewYearTemplate": "new_year.md"
    }
  ]
}
```

- `baseUrl`: サイトのベースURL（テンプレートの `<<url>>` 置換に使用）
- `bufferChannels`: 投稿対象とする buffer.com の `service` のホワイトリスト（必須）。含まれない
  `service` のチャンネルはスキップします
- `fedibird`（任意）: Fedibird のインスタンスURL（例: `https://fedibird.com`）。
  設定すると buffer.com 経由の投稿に加えて、Fedibird（Mastodon互換 API）にも
  直接投稿します（`## other`を使用）
- `misskey`（任意）: Misskey のインスタンスURL（例: `https://misskey.io`）。
  設定すると buffer.com 経由の投稿に加えて、Misskey にも直接投稿します
  （`## other`を使用。Misskey はサーバーによっては投稿の予約機能がないため、
  スケジュールを指定せず即時投稿します）
- `categories`: カテゴリー（`path`）ごとの設定
  - `path`: `content/<path>` / `tools/social-post/<path>/` と一致させる
  - `dayOfWeek`: 投稿曜日の候補（0-7、`0`/`7`=Sunday）
  - `times`: 投稿時刻の候補（`HH:mm`、日本時間）
  - `postPerFile`: `true` なら追加ファイルごとに1件投稿、`false` ならまとめて1件だけ投稿
  - `yearEndNewYearHoliday`（任意）: `M/d` 形式の日付一覧（例: `"12/29"`, `"1/1"`）。
    計算済みの投稿日がこの一覧に含まれる場合、通常のテンプレート・日時の代わりに
    `tools/social-post/<path>/<yearEndNewYearTemplate>` と「1月1日 0:03（JST）」を
    使用します（年末年始休暇中に通常の投稿をしてしまうのを避け、元日の挑拶に
    切り替えるための機能です）。`yearEndNewYearHoliday` を指定する場合は
    `yearEndNewYearTemplate` も必ず指定してください（未指定の場合はエラーで停止します）
  - `yearEndNewYearTemplate`: `yearEndNewYearHoliday` オーバーライド時に使用する
    テンプレートのファイル名（`tools/social-post/<path>/` 配下。`yearEndNewYearHoliday`
    を指定する場合は必須）
  - `nonBusinessDays`（任意）: `M/d` 形式の休業日一覧。`skipTemplate` /
    `targetDateOffset` と組み合わせて使用します（下記を参照）
  - `skipTemplate`（任意）: 「投稿予定日時 + `targetDateOffset` 日」（= 対象日）が
    `nonBusinessDays` に含まれる場合に使用するテンプレートのファイル名
    （`tools/social-post/<path>/` 配下）。`skipTemplate` / `targetDateOffset` /
    `nonBusinessDays` の3つがすべて設定されている場合のみ有効です
  - `targetDateOffset`（任意）: 「投稿予定日時」から何日後を「対象日」とするかを指定
    （整数、日単位）。例: 投稿予定日が金曜日で、Web説明会の実施日（木曜日）が
    その6日後なら `6`。「2027-01-08（金）の投稿予定に対して `targetDateOffset: 6`」なら
    対象日は `2027-01-14`（木）になります

`skipTemplate` オーバーライドが発動すると、通常のテンプレートの代わりに `skipTemplate`
で指定したテンプレートを使用します（投稿予定日時自体は変わりません）。テンプレート内では
次の4つのプレースホルダーが使えます（大文字・小文字を区別します）。

| プレースホルダー | 置換内容 |
| --- | --- |
| `<<m>>` | 対象日の月 |
| `<<d>>` | 対象日の日 |
| `<<n>>` | 対象日の1週間後（+7日）の月 |
| `<<e>>` | 対象日の1週間後（+7日）の日 |

例: 対象日が `2027-01-14` の場合、`<<m>>`=`1`, `<<d>>`=`14`, `<<n>>`=`1`, `<<e>>`=`21`
（1週間後の `2027-01-21`）となります。

`dayOfWeek` / `times` / テンプレートは、いずれも「ページIDを数値化したもの（無い場合は当日の
day of year）を件数で割った余り」で選ばれます。

## 2. テンプレート（`tools/social-post/<path>/*.md`）

ファイル名は `1.md`, `2.md`, ... のように連番にします。

```markdown
## x
（X 用の短い文面）

## other
（Threads / Bluesky 等用の長い文面）
```

プレースホルダー:

| プレースホルダー | 置換内容 |
| --- | --- |
| `<<title>>` | 記事の Front Matter の `title`（`postPerFile: true` 必須） |
| `<<url>>` | `postPerFile: true`: 記事のURL（例: `.../job/7131`） / `postPerFile: false`: カテゴリーページのURL（例: `.../job`） |

`yearEndNewYearHoliday` を設定したカテゴリーでは、`yearEndNewYearTemplate` で指定したファイル名
を、`skipTemplate` を設定したカテゴリーでは `skipTemplate` で指定したファイル名をそれぞれ
特別扱いとして予約しています（通常の `1.md`,
`2.md`, ... の連番ローテーションには含まれず、それぞれのオーバーライド時のみ
使用されます）。`## x` / `## other` の形式は通常のテンプレートと同じです。

## 3. 必要な環境変数（GitHub Secrets）

| 環境変数 | 内容 |
| --- | --- |
| `BUFFER_PERSONAL_KEY` | buffer.com の API Key（[Personal Access](https://publish.buffer.com/settings/api) タブの「Create a Personal Key」で生成。常に必須） |
| `FEDIBIRD_ACCESS_TOKEN` | Fedibird の Access Token（`fedibird` 設定時は必須） |
| `MISSKEY_ACCESS_TOKEN` | Misskey の Access Token（`misskey` 設定時は必須） |

投稿先チャンネル（X / Threads / Bluesky）は `BUFFER_PERSONAL_KEY`
を使い、buffer.com の GraphQL API から実行時に自動取得します
（チャンネルIDの手動取得・設定は不要。buffer.com 側で対象アカウントを
接続しておくだけで構いません）。

`config.json` に `fedibird` が設定されている場合は、buffer.com 経由の
X / Threads / Bluesky への投稿に加えて、`FEDIBIRD_ACCESS_TOKEN` を使って
Fedibird の `/api/v1/statuses` にも直接投稿予約（`scheduled_at`）します
（`## other`（長文）を使用）。buffer.com への投稿は従来どおり `bufferChannels`
の設定に従います。

`config.json` に `misskey` が設定されている場合は、同様に `MISSKEY_ACCESS_TOKEN`
を使って Misskey の `/api/notes/create` にも直接投稿します（`## other`（長文）を
使用）。Misskey サーバーは投稿の予約機能を持たない場合があるため、スケジュールを
指定せず即時投稿します。

## 4. 呼び出し方（`-AddedFiles`）

push で追加されたファイルのパス（空白・改行区切り）を渡すと、パスから
カテゴリー・ページIDを自動判定して投稿します。

- `content/<path>/<ID>.md` → ページID はファイル名（拡張子なし）
- `content/<path>/<ID>/...` → ページID は `<path>` 直下のディレクトリ名
- `config.json` に該当カテゴリーの設定が無ければ無視します

```powershell
PS> $env:BUFFER_PERSONAL_KEY = "..."
# （config.json に fedibird がある場合）
PS> $env:FEDIBIRD_ACCESS_TOKEN = "..."
# （config.json に misskey がある場合）
PS> $env:MISSKEY_ACCESS_TOKEN = "..."

# job を実行（複数ファイルでも先頭の1件のみ投稿）
PS> ./tools/social-post/Invoke-SocialMediaPost.ps1 -AddedFiles "content/job/7131.md"

# blog を実行（複数ファイルならそれぞれ投稿）
PS> ./tools/social-post/Invoke-SocialMediaPost.ps1 -AddedFiles "content/blog/3583/index.md content/blog/3588/index.md"
```

## 5. content と無関係な定期投稿（`-ScheduledTrigger`）

「毎週金曜日に Web 説明会の告知を投稿する」のように、記事の追加・更新とは
無関係に定期実行したいカテゴリーは `-ScheduledTrigger <カテゴリーのpath>` で
直接実行します。この場合ページIDは無く、テンプレート・曜日・時刻の選択は
すべて「実行日（JST）の day of year を候補数で割った余り」で決まります。

- メッセージに特定の日時を書き込む必要はありません。`config.json` の
  `dayOfWeek` / `times` が投稿（予約）先の曜日・時刻を決め、テンプレートは
  複数用意したものが自動でローテーションします
- `<<title>>` は使えません（対応する記事が無いため）。`<<url>>` は使う場合
  カテゴリーページのURL（`[baseUrl]/[path]`）になります。通常は使わず、
  テンプレート内にURLを直接書いておけば十分です
- GitHub Actions の `schedule`（cron）トリガーから、投稿したい曜日・時刻
  （JST）に合わせて呼び出します（`.github/workflows/scheduled-post.yaml`
  を参照）。`times` に複数の時刻を設定する場合は、どの時刻が選ばれても
  その場で投稿されるよう、候補の時刻すべてに cron を合わせてください
  （Misskey は即時投稿のため、実行タイミングがそのまま投稿時刻になります）

```powershell
PS> $env:BUFFER_PERSONAL_KEY = "..."
PS> $env:FEDIBIRD_ACCESS_TOKEN = "..."
PS> $env:MISSKEY_ACCESS_TOKEN = "..."

# webinar カテゴリーを1件投稿（ページIDなし、content の更新は不要）
PS> ./tools/social-post/Invoke-SocialMediaPost.ps1 -ScheduledTrigger "webinar"
```
