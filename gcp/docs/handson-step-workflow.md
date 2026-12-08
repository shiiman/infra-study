# ハンズオンのコピーと個人設定（第3〜8回共通）

教材のコピーは通常の `cp` で行います。`configure.py` はコピー済みファイルの個人設定3項目だけを反映します。Python 3の標準ライブラリのみを使用し、追加パッケージは不要です。

実施前に [セキュリティ更新と既存環境への適用時の注意](security-maintenance.md) を確認してください。

## 第3回の復習と第4回のハンズオン前の確認

HashiCorp の CI に関する調査中は、教材に同梱したロックと、以前から使っている確認済みの Terraform を使用します。第3回と第4回の各ステップでは、Google provider `8.11.0` のバージョンとチェックサムをロックしています。[HashiCorp の告知](https://discuss.hashicorp.com/t/hcsec-2026-64-security-update-regarding-hashicorp-ci-systems/78844)

Cloud Shell（Linux x86_64）で、Terraform を実行する前に次のコマンドを実行してください。講師側で保管していた Terraform `1.17.1` の実行ファイルと照合します。

```bash
printf '%s  %s\n' '1eaecd79a92a0114d70017b5d5e274c12e5b4561d971ff0b5e24073cddd287dc' "$(command -v terraform)" | sha256sum -c -
```

- `OK` と表示されたら、教材をコピーし、各ステップで `terraform init -lockfile=readonly` を実行してください。
- Terraform がない場合や照合に失敗した場合は、新規インストールや更新を保留し、講師へ連絡してください。確認済みの環境が用意できるまでは、コード確認と講師デモまで進めてください。
- ロックの不足やチェックサムの不一致が出た場合は、ロックを削除したり `-upgrade` で再生成したりせず、講師に連絡してください。

## 第3回の初回設定

第1回で作成済みのtfstate用GCSバケットを使用します。第3回の開始用教材をコピーします。第1・2回の講義資料と手順は変更しません。

```bash
mkdir -p ~/works/lesson3
cd ~/works/lesson3 && cp -rf ~/infra-study/gcp/lesson3/"0. before" ./
cd "0. before"
python3 ~/infra-study/gcp/tools/configure.py
```

初回は次の3項目を入力します。

- project ID
- user name（社用メールの `@` より前の `_` を `-` に置換）
- 作成済みのtfstate用GCSバケット名（`gs://` は不要）

設定は `~/.config/infra-study/profile.json` に、本人だけが読み書きできる権限で保存します。リポジトリ外なのでGit管理に含まれません。認証情報やパスワードは保存しません。保存値を変更するときは同じコマンドに `--edit` を付けます。

変更対象は `common.tf` のGCS backendの `bucket` と、`terraform.tfvars` の `project_id`・`user_name` だけです。回ごとのbackendの `prefix`、その他の変数、`.terraform`、stateは変更しません。コピー・バケット作成・認証設定・Terraform実行は行いません。

## 次回以降・次のステップ

各回の作業ディレクトリ配下へ、ステップのディレクトリごと番号順にコピーします。第3回以降は `0. before` から開始します。

```bash
mkdir -p ~/works/lesson3
cd ~/works/lesson3 && cp -rf ~/infra-study/gcp/lesson3/"0. before" ./
cd "0. before"
python3 ~/infra-study/gcp/tools/configure.py
```

次回以降は入力不要で、保存済みの3項目が反映されます。表示された値を確認してください。以下は第3・4回の手順です。

```bash
terraform init -lockfile=readonly
terraform plan
terraform apply
```

次のステップも同じ流れです。

```bash
cd ~/works/lesson3 && cp -rf ~/infra-study/gcp/lesson3/"1. web_instance" ./
cd "1. web_instance"
python3 ~/infra-study/gcp/tools/configure.py
```

**移動とコピーは `cd … && cp …` の1コマンドです。コピー後は `cd "0. before"` などでステップの中へ移動し、設定反映の `python3 …/configure.py` を別コマンドで実行します。** コピーが成功してから設定を反映してください。 `cp` は既存の教材ファイルを上書きします。DNS・サブネット・GitHub連携など3項目以外の値も教材の初期値に戻るので、各回の説明に従って確認・再設定してからplanします。独自に編集したコードも、必要ならコピー前に別途退避してください。

コピー元はGitから取得した未実行の教材を使います。中身を直接展開する `/*` は付けません。コピー後は次の階層になります。

```text
~/works/lesson3/
├── 0. before/
│   ├── common.tf
│   └── terraform.tfvars
├── 1. web_instance/
└── 2. loadbalancer/
```

Terraformは、選択したステップの中で `init → plan → apply` の順に実行します。同じ回の全ステップでGCS backendのbucket・prefixを揃えるため、ディレクトリが変わっても同じstateを引き継ぎます。各ディレクトリの初回は `terraform init` が必要です。ローカルのstateや `.terraform` を手動コピーする必要はありません。

前のステップや別の宿題の内容は、別ディレクトリに残ります。古いステップでapplyやdestroyを実行せず、現在の構成に対応するステップを使用してください。

以前の手順で `~/works/lesson3` 直下に `.tf` をコピー済みでも、削除する必要はありません。新しいステップの中で実行してください。既存環境では以前と同じGCS bucket・prefixを使用し、planで意図しない変更がないことを確認します。

## リソースとstateの引き継ぎ

第3回の `2. loadbalancer` では、接続失敗から原因を学ぶため、LB用Firewallを `firewall_lb.tf.example` として置いています。最初のapplyでは読み込まれません。Firewallを追加するページで、コピー先にて `mv firewall_lb.tf.example firewall_lb.tf` を実行してからapplyします。後続のDNS・SSL・宿題には、有効な `firewall_lb.tf` が含まれます。

旧版をコピー済みの作業場所では、教材を再コピーしても既存の `firewall_lb.tf` は消えません。また、すでに許可ルールをapply済みの環境では、最初の接続失敗は再現できません。教材の更新だけで既存環境のFirewallを削除する操作は行いません。

第3〜8回の `0. before/before.tf` は開始時点のリソースを直接定義します。後続のスナップショットにも同じ定義を含め、途中で `module.before` へ切り替えません。第5・6回のLBフロント側や、第8回のCI/CDの扱いは各回の説明どおりです。第9回は試験対策、第10回は実技課題のため、この共通コピー手順の対象外です。

`before.tf` は前のステップで作ったリソースを維持するための定義です。Terraformは実行するディレクトリの `.tf` を読み込み、同じstateと照合します。`0. before` で作成済みでも、後続ステップにはその定義が必要です。同じ管理名なので二重作成にはなりません。定義を削除すると、参照エラーや既存リソースの削除計画につながります。

旧教材の `module.before` から移行するためだけの `before_moved.tf` は、現在の `0. before` から始める講義では不要なため配置しません。旧教材で作成した未移行のstateを利用する場合に限り、旧版の移行宣言を使って管理名を移行してから進めてください。すでに作業場所へコピーしたファイルは、教材を再コピーしても削除されません。現在の教材から作成した環境では、作業場所に残った `before_moved.tf` も削除できます。

## ローカル検証

```bash
python3 -B gcp/tools/test_configure.py
python3 -B gcp/tools/check-step-workflow.py
git diff --check
```

個人設定の初回入力・再利用・変更、対象3項目以外の保持、不正入力時の非更新、リポジトリ内やシンボリックリンク経由の実行拒否を確認します。クラウドのplan・apply・destroyは実行しません。
