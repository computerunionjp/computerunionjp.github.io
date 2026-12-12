# テンプレート挿入ツールの使い方

> 以下の説明ではディレクトリ（フォルダ）名の区切りに `/` （スラッシュ）を使っています。
> Windows で作業する場合は `\` （バックスラッシュ）または `¥` （半角の￥）に読み替えてください。

新規のページIDを採番して「ブログ」または「しごと情報」の原稿のテンプレートを
`content` の下に作成します。
日付　( 3行目の date: ) は自動で設定します。

## 1. 必要な環境

以下のいずれかの環境で動作します。

- Windows PowerShell 5.1
- PowerShell 7+

## 2. 実行方法

### 2.1 Windows PowerShell 5.1

```powershell
PS> .\tools\create.ps1
```

または

```cmd
C:\...\computerunionjp> powershell.exe -File .\tools\create.ps1
```

または、エクスプローラ上でマウス右クリックして「PowerShell で実行」を選択。

![PowerShellで実行](./RunWithPowerShell.png)

### 2.2 PowerShell 7

```powershell
PS> .\tools\create.ps1
```

または

```cmd
C:\...\computerunionjp> pwsh .\tools\create.ps1
```
