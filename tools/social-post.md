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
