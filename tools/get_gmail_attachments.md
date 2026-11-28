# メール添付ファイル取得ツールの使い方

> 以下の説明ではディレクトリ（フォルダ）名の区切りに `/` （スラッシュ）を使っています。
> Windows で作業する場合は `\` （バックスラッシュ）または `¥` （半角の￥）に読み替えてください。

Gmail に届いた「引き合い一覧」のメールから、添付されている `*.docx`
ファイルを取得し、`drafts/` にコピーします。
[しごと情報抽出ツール](pick_job_sample.md) の入力ファイル（`引き合い_*.docx`
など）を、手作業でダウンロードせずに準備するためのツールです。

認証には Gmail の OAuth 2.0（デスクトップアプリ向けの認可コードフロー）
を使用します。

## 1. 必要な環境

- Windows PowerShell 5.1 または PowerShell 7+
- Gmail を利用できる Googleアカウント
- ブラウザ（認可画面を開くために使用します）

## 2. 事前準備（初回のみ）

### 2.1 Google Cloud での OAuth クライアントの作成

1. [Google Cloud Console](https://console.cloud.google.com/) でプロジェクト
   を作成（または既存のものを使用）します。
2. 「APIとサービス」→「ライブラリ」から **Gmail API** を有効化します。
3. 「APIとサービス」→「OAuth同意画面」を設定します（テスト目的であれば
   「テストユーザー」に取得対象のGmailアカウントを追加してください）。
4. 「APIとサービス」→「認証情報」→「認証情報を作成」→
   「OAuthクライアントID」を選択し、アプリケーションの種類は
   **デスクトップアプリ** を選択して作成します。
5. 作成したクライアントのJSONファイルをダウンロードします。

### 2.2 クライアント情報の配置

ダウンロードしたJSONファイルを、次のパスに配置してください
（ファイル名は必ず `gmail_credentials.json` にしてください）。

```
tools/gmail_credentials.json
```

このファイルには秘密情報（クライアントシークレット）が含まれるため、
`.gitignore` によりGitの管理対象外になっています。

## 3. 実行方法

プロジェクトのルートディレクトリで実行してください。

```powershell
PS> .\tools\get_gmail_attachments.ps1
```

または

```cmd
C:\...\computerunionjp> powershell.exe -File .\tools\get_gmail_attachments.ps1
```

```cmd
C:\...\computerunionjp> pwsh .\tools\get_gmail_attachments.ps1
```

または、エクスプローラ上でマウス右クリックして「PowerShell で実行」を選択。

![PowerShellで実行](./RunWithPowerShell.png)

### 3.1 初回実行時（ブラウザでの認可）

初回実行時、またはキャッシュされたトークンが無効になった場合は、
ブラウザが自動的に開き、Googleアカウントでのログインと権限の許可を
求められます。許可すると、取得したトークンが次のファイルに保存され、
次回以降はブラウザでの操作が不要になります。

```
tools/gmail_token.json
```

このファイルにもアクセストークン・リフレッシュトークンが含まれるため、
`.gitignore` によりGitの管理対象外になっています。

### 3.2 実行結果

```powershell
PS> .\tools\get_gmail_attachments.ps1
対象期間: 2026/11/23 以降
引き合い_20261125.docx を drafts/ に保存しました。
引き合い_20261126.docx を drafts/ に保存しました。
保存件数: 2
```

既に `drafts/` に同名のファイルが存在する場合は、上書きされます。

## 4. 取得対象の条件

- 件名が `引合案件` で始まるメール（`Re:` などが前につく返信メールは
  対象外です）。
- メールの日付が「直近の日曜日（当日が日曜日の場合は当日を含む）」
  以降であること。
- メールに添付された `*.docx` ファイルのうち、ファイル名が `_SX.docx`
  で終わらないもの（`*_SX.docx` は対象外）。

これらの条件は、`tools/get_gmail_attachments.ps1` 内の次の変数を編集する
ことで変更できます。

- `$SubjectPrefix`：対象とする件名の先頭文字列
- `$AttachmentIncludePattern` / `$AttachmentExcludePattern`：添付ファイル
  名の抽出・除外条件（正規表現）

## 5. 注意事項

- `drafts/.gitignore` により、`drafts/` の中身（`.gitignore` 自体を除く）
  は Git の管理対象外です。
- `tools/gmail_credentials.json` と `tools/gmail_token.json` には認証情報
  が含まれるため、他人と共有したり、Gitにコミットしたりしないよう注意
  してください。
- 権限を取り消したい場合は、[Googleアカウントの「サードパーティの
  アクセス権」設定](https://myaccount.google.com/permissions) から該当
  アプリのアクセスを削除し、`tools/gmail_token.json` を削除してください。
- 取得した `*.docx` は、[しごと情報抽出ツール](pick_job_sample.md) の
  入力として使用できます。
