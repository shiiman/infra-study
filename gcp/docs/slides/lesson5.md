# 第5回 インフラ勉強会(GCP) — コンテナ

- **開催日**: 2027-01-18(月) 11-13時
- **AWS版対応**: 第6回(AWS コンテナ編)
- **Terraformコード**: `gcp/lesson5/`
- **ゴール**: イメージを Artifact Registry に push し、Cloud Run で公開、ロードバランサのバックエンドを VM から Cloud Run に切り替える

> **この回は「VMからCloud Runへの移行」を軸にしている。**
> 第3回・第4回で VM の上で `docker run` していたものを Cloud Run に移す。
> 同じドメイン・同じ証明書のまま中身だけ入れ替えるので、
> 実際の移行手順としてもそのまま使える。

## 時間配分

| セクション | 時間 | スライド |
|---|---|---|
| 導入 | 6分 | S01〜S04 |
| コンテナの歴史 / GCPのコンテナ | 15分 | S05〜S10 |
| GKE(概説) | 10分 | S11〜S13 |
| 準備 + Artifact Registry(Step1) | 20分 | S14〜S20 |
| 休憩 | 5分 | S21 |
| Cloud Run(Step2) | 25分 | S23〜S31 |
| Direct VPC egress(Step3) | 15分 | S32〜S36 |
| ロードバランサの切り替え(Step4) | 14分 | S37〜S42 |
| まとめ・宿題 | 10分 | S43〜S51 |

> **待ち時間**
> - S14b `0. before` の apply: 約7分(27リソース。実測7分08秒。Memorystore 6分・Cloud SQL 3分半が並行で作られる。証明書の発行は apply 後も続く)
> - S18 イメージのビルドとpush: 約2分(Cloud Shellでビルドする。実測112秒+push 4秒)
> - S41 ロードバランサの伝播: **約7分30秒**(実測)
>
> **S41の伝播待ちが最後に来るのが痛い。**
> Step4のapplyを流したらすぐ S43(まとめ)に進み、
> 講義の最後に各自で確認してもらう構成にすること。
>
> **`0. before` が今までで一番重い。** 第4回までの全リソースが入っている。
> S14b の最初に apply を流してから、GKEの話とコンテナの歴史に入る構成にしてある。
>
> 押した場合の削り所: S05〜S07(コンテナの歴史)は口頭のみで圧縮できる。
> S11〜S13(GKE)も概説なので短縮可。
>
> **削ってはいけないのは S23**(ECSとCloud Runのリソース比較)と
> **S32〜S34**(Direct VPC egress)。この回の核心。

## 事前準備(講師)

1. 受講者が第4回のリソースを destroy 済みであること
2. API の有効化
   ```
   gcloud services enable artifactregistry.googleapis.com run.googleapis.com
   ```
3. 受講者のロールに以下を**追加**すること
   ```
   roles/run.admin        run.services.setIamPolicy
   ```
   Artifact Registry / Cloud Run / サーバレスNEG の**作成権限は
   `roles/editor` に含まれている**ので、`roles/artifactregistry.admin` は不要。
   Editor に無いのは `run.services.setIamPolicy` だけ。

   第1回 付録A に追記済み(計10ロール)。

> **★ この回から、片付けが「受講者1回 + 講師1回」になる ★**
>
> この回の destroy は **Direct VPC egress の予約IPが解放されるまで
> サブネットが消せない**ため、1回では終わらない(1〜2時間かかる)。
> 以前は受講者に「2〜3時間待って打ち直す」をやらせていたが、
> **夕方〜夜に当たるのでやらない人が必ず出る。**
> 残骸があると**次回の `0. before` が同名リソースの衝突で落ちて、
> 冒頭で全員が止まる。**
>
> **受講者は講義中の1回だけ。2回目は翌朝、講師がまとめて流す。**
>
> ```
> # まず dry-run(既定)。何が消えるかを確認する
> gcp/tools/cleanup-lesson.sh 5 --names-file=<受講者名簿> \
>   --project=[プロジェクトID] --var-file=cleanup.tfvars
>
> # 中身を見てから実行
> gcp/tools/cleanup-lesson.sh 5 --names-file=<受講者名簿> \
>   --project=[プロジェクトID] --var-file=cleanup.tfvars --apply
> ```
>
> **受講者の tfstate を使って destroy する**ので実体とズレない。
> tfstate の置き場所は命名規則で決まっている
> (`<プロジェクトID>-tfstate-<受講者名>` / prefix `lesson<N>`)ので、
> **名簿さえあれば講師が全員分に到達できる。**
>
> `--var-file` に渡す共通値は `gcp/tools/cleanup.tfvars.example` を参照。
>
> 流したあとの確認:
>
> ```
> gcp/tools/check-leftover.sh --names-file=<受講者名簿> --project=[プロジェクトID]
> ```

## 原稿の読み方

- **[本文]** — スライドに載せるテキスト
- **[図版]** — 図の作り方。AWS版デッキからの流用指示を含む
- **[話す]** — ナレーション。スライドには載せない
- **[リンク]** — スライドのリンク先の一覧。デッキでは、URL またはリソース名にリンクを貼る
- `terraform plan, terraform apply` — 順番に実行する2コマンドの表記(plan のあとに apply)

---

# 導入

---

### S01 | タイトル

**[図版]** AWS版 第6回 表紙を複製。タイトルのみ差し替え。

**[本文]**

```
第5回 インフラ勉強会(GCP)

〜 コンテナ編 〜

2027年1月18日(月) 11-13時
```

**[話す]** 12/24 の予定から延期した回。次回は2/8(月)。

---

### S02 | インフラ勉強会 スケジュール

**[図版]** 第2回 S02 と同じスライドを複製。今日の行のマーカーは付けない。

---

### S03 | 前回の振り返り

<!-- slide-id: g002slide -->

**[図版]** AWS版 第6回「前回」2枚を流用。中身を差し替え。

**[本文]**

```
◼前回やったこと

- GCPのマネージドDBは接続方式が4種類ある
    Google API経由     Spanner / BigQuery
    PSC(前回使った)     Cloud SQL / Memorystore
    VPCピアリング       Cloud SQL / Memorystore(旧方式)
    Auth Proxy         Cloud SQL(別解)

- Spanner: 主キーの設計が全て。IAMで認証。パスワードが無い
- Cloud SQL: PostgreSQL。PSCで接続、REGIONALで自動フェイルオーバー
- Memorystore for Valkey: PSCで、自分のVPCの中にエンドポイントIPを1つ立てた
```

**[話す]** 前回の話が今日の山場に直結する。覚えておいてほしい。

---

### S03-2 | 前回のゴール

<!-- slide-id: l5p4slide -->

> S番号を振り直さないための仮番号(第2回・第4回と同じ扱い)。時間は導入の6分に含める。

**[図版]** 第4回 S04-2「ゴール」(第4回デッキ g004slide)の図をそのまま再掲。タイトルだけ「前回のゴール」に変える。

**[話す]** 前回はVMの中のアプリから、Memorystore・Cloud SQL・Spanner の3つに接続した。今日はこのアプリをVMから Cloud Run に移す。

---

### S04 | 今日やること

**[図版]** **新規作成**。上にロードバランサを1つ置き、下の左右に移行前後を並べる。その下に運用作業の比較表、最下段に黄色枠。

```
                 [ロードバランサ]
          同じものを使う(ドメイン・証明書もそのまま)
        ╱(灰・点線)                 ╲(青・太線)
   VMは消さずに残す                  向き先を切り替える
 ┌ これまで(第3回・第4回) ┐     ┌ 今日 ──────────────┐
 │ インスタンスグループ → VM │     │ サーバレスNEG → Cloud Run │
 │        docker run で起動 │     │      同じアプリのコンテナ │
 └──────────────┘     └──────────────┘
```

| 運用で必要な作業 | VM(これまで) | Cloud Run(今日) |
| --- | --- | --- |
| OSのパッチ | 自分で当てる | 不要(Google が管理) |
| Docker のインストール | 自分で入れる | 不要 |
| 自動起動の設定 | 自分で設定する | 不要 |
| 台数・冗長化 | 手動で増やす | 自動で増減する |

```
※ 問題があれば、ロードバランサの向き先を VM に戻すだけで元に戻せる
```

**[話す]** VMの上で docker run していたアプリを Cloud Run に移す。ロードバランサは第3回から使っているものをそのまま使うので、ドメインも証明書も変わらない。変えるのはロードバランサの向き先だけ。VMは消さずに残しておく。実際の移行でもこの手順を取り、問題があれば向き先を戻せるようにしておく。

---

# コンテナ

---

### S05 | コンテナの歴史

**[図版]** AWS版 第6回「コンテナ」の年表スライドを流用。
GCPの視点を足すので**一部差し替え**。

**[本文]**

```
◼コンテナの歴史

2013年  Docker が登場
2014年  Googleでは毎週20億のコンテナを起動していた
        (社内では2000年代から Borg で運用)
同年    Google が Kubernetes をOSSとして公開
2016年  Swarm vs Kubernetes
2017年  Kubernetes が事実上の標準に
同年    AWS Fargate 発表
2019年  Cloud Run 発表

★ Kubernetes は Google の社内基盤(Borg)を作り直したもの
★ GCPのコンテナサービスは、この流れの延長にある
```

**[話す]** 「Dockerが2013年に登場して〜」という一般的な流れの後、
「Kubernetesを作ったのはGoogle」という背景に触れると、
GKEとCloud Runの位置づけが分かりやすくなる。

---

### S06 | GCPにおけるコンテナの変遷

**[図版]** AWS版 第6回「AWSにおけるコンテナの歴史」を流用。中身を差し替え。

**[本文]**

```
◼GCPのコンテナサービス

2015/08  Google Container Engine (GKE)
2016     Container Registry (GCR)
2019/04  Cloud Run
2020/05  Artifact Registry(GCRの後継)
2021/02  GKE Autopilot
2024     Container Registry は廃止方向

★ 今日使うのは Artifact Registry と Cloud Run
★ GKE は概説のみ(10分)
```

---

### S07 | GCPのコンテナサービスの選び方

**[図版]** **新規作成**。左から右へ「手間が少ない → 多い」の軸を引き、4つのカードを並べる。上の帯で2系統に分け、Cloud Run に「今日」の印。各カードの下段に AWS の対応サービス。

```
 手間が少ない(Google に任せる)                     手間が多い(細かく制御できる)
 ◀━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━▶
 [    サーバレス(Cloud Run)    ] [ Kubernetes のマネージド(GKE) ]
 ┌Cloud Run functions┐┌Cloud Run  今日┐┌GKE Autopilot ┐┌GKE Standard  ┐
 │関数単位で動かす   ││コンテナを     ││ノード管理は  ││ノード(VM)も  │
 │中身は Cloud Run と││置くだけで動く ││Google に任せる││自分で管理する│
 │同じ基盤           ││               ││              ││              │
 │(旧 Cloud Functions)││               ││              ││              │
 │───────────││───────────││──────────││──────────│
 │AWS の Lambda に相当││AWS の ECS+Fargate││AWS の EKS に相当││AWS の EKS に相当│
 │                   ││に近い / App Runner││              ││              │
 │                   ││の手軽さも     ││              ││              │
 └───────────┘└───────────┘└──────────┘└──────────┘
```

**[本文]**

```
◼GKE (Google Kubernetes Engine)
Kubernetesのマネージドサービス。AWSのEKSに相当
  Standard   ノード(VM)も自分で管理
  Autopilot  ノード管理はGoogleに任せる

◼Cloud Run
コンテナを置くだけで動く。AWSのECS+Fargateに近いが、
App Runner の手軽さも併せ持つ

◼Cloud Run functions
関数単位。AWSのLambdaに相当(旧 Cloud Functions)
中身はCloud Runと同じ基盤

★ 「まずCloud Run。無理なところだけGKE」が今の定石
```

---

### S08 | AWSとの対応

**[図版]** 1枚にまとめる。左に対応表(Cloud Run 系の行の GCP 側を青で強調)、右に AWS と GCP の違いを2つの箱で対比。

**[本文]**

| AWS | GCP |
| --- | --- |
| ECR | Artifact Registry |
| ECS + Fargate | **Cloud Run** |
| EKS | GKE |
| App Runner | **Cloud Run(同じものが担う)** |
| Lambda | **Cloud Run functions** |
| AWS Batch | **Cloud Run Jobs** |

```
[AWS] 用途ごとにサービスが分かれている
[GCP] Cloud Run が広くカバーする(表の青い行)
```

**[話す]** AWS は用途ごとにサービスが分かれているが、GCP は Cloud Run が広くカバーする。表の青い行がそれ。

---

### S09 | Artifact Registry

**[図版]** 上に一言の説明。中央に ECR と Artifact Registry の比較表(Artifact Registry 側を青)。下に共通する機能と、旧 Container Registry の注意を黄色枠で。

**[本文]**

```
◼Artifact Registry
成果物の保管場所。AWSのECRに相当

◼ECRとの違い

  ECR                コンテナイメージ専用
  Artifact Registry  format を指定して使い分ける
                       DOCKER / MAVEN / NPM / PYTHON / GO / APT / YUM

◼リポジトリの単位も違う
  ECR                リポジトリ = イメージ1種類
  Artifact Registry  リポジトリ = 複数のイメージを入れる箱

◼共通するもの
脆弱性スキャン / レプリケーション / IAMでのアクセス制御

※ 旧 Container Registry(gcr.io)は非推奨。今は Artifact Registry を使う
   ネットの古い記事は gcr.io を使っているので注意
```

---

### S10 | Cloud Run とは

<!-- slide-id: g009slide -->

**[図版]** 上に一言の説明。特徴を4枚のカードで横に並べる。下段の左に2つの形態(今日やるサービスを青)、右に制約。

**[本文]**

```
◼Cloud Run
コンテナをデプロイするだけで動くサービス

  HTTPリクエストが来たらインスタンスを起動
  来ない間は0台にできる(課金されない)
  リクエスト数に応じて自動でスケール
  HTTPSのエンドポイントが自動で付く

◼2つの形態
  Cloud Run サービス  HTTPリクエストに応答する(今日やる)
  Cloud Run ジョブ    実行して終わるバッチ処理

◼制約
  1リクエストの処理時間に上限(既定5分・最大60分)
  常駐プロセスは置けない
  コンテナにはふだん入らない  ← あとで詳しくやります
```

---

# GKE(概説)

---

### S11 | GKE

**[図版]** 上に一言の説明。中央に Standard と Autopilot の比較表(Autopilot 側を青)。下に AWS の EKS との比較を灰色の箱で。

**[本文]**

```
◼GKE (Google Kubernetes Engine)
Kubernetesのマネージドサービス

◼2つのモード

  Standard   ノード(VM)を自分で管理する
             ノードプールのサイズ、マシンタイプを決める
             課金はノード(VM)単位

  Autopilot  ノードはGoogleが管理する
             Podを置くだけ。ノードは意識しない
             課金はPodのリソース要求量に対して

◼AWSのEKSとの違い
EKSは「EC2かFargateか」を選ぶ
GKEは「Standardか Autopilotか」を選ぶ
考え方は近いが、Autopilotの方が抽象度が高い
```

---

### S12 | Cloud Run と GKE をどう使い分けるか

**[図版]** 左に「まず Cloud Run を検討する」(青)、右に「GKE を選ぶ理由」(灰)を2枚のカードで並べる。下に注意を黄色枠で。

**[本文]**

```
◼まず Cloud Run を検討する

  HTTPリクエストに応答するだけ           → Cloud Run
  アクセスに波がある                     → Cloud Run
  運用の手間を減らしたい                 → Cloud Run

◼GKE を選ぶ理由

  複数サービスを細かく制御したい
  Kubernetesのエコシステムを使いたい
    (Istio / Argo CD / Prometheus Operator など)
  既にKubernetesの運用ノウハウがある
  常駐プロセスやサイドカーが必要

※ 「Kubernetesを使いたいから」は理由になりにくい
   運用コストに見合う複雑さがあるかで判断する
```

**[話す]** ここは意見が分かれるところ。
「うちはGKEを使っている」という現場もあれば「Cloud Runで十分」もある。
判断軸を持っておいてほしい、という話にとどめる。

---

### S13 | 今日はGKEを作りません

**[図版]** 上に GKE を作らない理由を灰色の箱で。中央に「今日は Cloud Run に集中します」を青枠で大きく。下にクイックスタートの案内を黄色枠で。

**[本文]**

```
◼GKEは概説のみ

  クラスターを1つ作るだけで数十分かかる
  Kubernetesの概念(Pod / Deployment / Service / Ingress)を
  説明するだけで2時間使う

  今日は Cloud Run に集中します

※ 興味がある人は
   GKE のクイックスタートが1時間程度でできます
   https://cloud.google.com/kubernetes-engine/docs/quickstarts/create-cluster
```

---

# 準備と Artifact Registry

---

### S14 | 準備

<!-- slide-id: g013slide -->

**[図版]** 第4回 S11「準備」と同じ形式。第4回のデッキの「準備」を複製し、回の番号だけ差し替える。
デッキの本文には、実際のプロジェクトIDを入れている(デッキは Git に入らないため)。原稿では `[プロジェクトID]` と書く。

**[本文]**

```
◼Cloud Shell を立ち上げる
  プロジェクトが [プロジェクトID] になっていることを確認
  gcloud config get-value project
  (違うなら) gcloud config set project [プロジェクトID]

◼作業ディレクトリを作る
  mkdir -p ~/works/lesson5

◼サンプルコードを更新
  cd ~/infra-study && git pull

※ 第4回のリソースは destroy しておいてください
   同じ名前のVPCを作るので、残っていると衝突します
```

**[話す]** 第4回の片付けが終わっていないと、`0. before` が同名リソースの衝突で落ちる。冒頭で必ず確認する。

---

### S14b | 前回までの構成を作成する

<!-- slide-id: g013b_slide -->

**[図版]** 第4回 S12「前回までの構成を作成する」と同じ形式(cp 行 + 説明 + terraform init / plan, apply)。第4回のデッキの同じページを複製して中身を差し替える。

**[本文]**

```
cd ~/works/lesson5 && cp -rf ~/infra-study/gcp/lesson5/"0. before" ./
cd "0. before"
python3 ~/infra-study/gcp/tools/configure.py

第2〜4回の構成を再作成します。
ネットワーク / VM / DNS / SSL証明書 / Memorystore / Cloud SQL / Spanner
LBのフロント側は今回の後半で作ります。

terraform init -lockfile=readonly
terraform plan, terraform apply

※ Cloud SQL のパスワード(自分の名前)も configure.py が入れます

作成には時間がかかります。待っている間に「コンテナの歴史」へ進みます。
```

**[話す]** 第4回では Cloud SQL のパスワードを `TF_VAR_db_password` で毎回入れていましたが、今日は Step が多いので、`configure.py` が `terraform.tfvars` の `db_password` に第4回と同じ `[自分の名前]` を入れます。この値はこのあと Secret Manager に入れて Cloud Run に渡します。
`0. before` は開始時点の完成コードです。後続ステップはそれぞれのディレクトリに移動し、コピー後に `configure.py` で3項目(project_id・user_name・backendのbucket)と、Cloud SQL のパスワード(user_name と同じ値)を再反映します。各回固有の値(DNSなど)はコピー後に確認・設定します。stateはそのまま使います。

> **注**: 第4回の形式に揃えるため、コピー後の `terraform.tfvars` / `common.tf` の書き換え手順はスライドに載せていない(講師が口頭で説明する)。
> **検証済み(2026-12-15、Cloud Shell)**: Cloud SQL を加えた `0. before`(27リソース)の apply は **7分08秒**。Memorystore が6分5秒、Cloud SQL が3分37秒で、並行して作られる。

---

### S15 | 今日のゴール

**[図版]** 左に LB の経路を縦に並べる(ブラウザ → Cloud DNS → グローバル IP → HTTPS プロキシ + SSL 証明書 → URL マップ)。第3回のまま使う3つを灰色の破線で囲み、URL マップを黄色で強調する(向き先を差し替える)。下段に今日つくるもの(バックエンドサービス → サーバレス NEG → Cloud Run)を並べ、青の破線で囲んで「今日つくる」のラベルを付ける。Cloud Run から右の第4回の DB 3つへつなぐ。Spanner は Google API 経由、Cloud SQL と Memorystore は Direct VPC egress 経由。

```
 [ブラウザ] ── https://<自分の名前>.infra-study-gcp.sumsp.jp
     │
 [Cloud DNS] ── 第3回で作ったAレコード(そのまま)
     │
 [グローバルIP] ── 第3回で作ったもの(そのまま)
     │
 [HTTPSプロキシ + SSL証明書] ── 証明書も第3回のまま
     │
 [URLマップ] ← ここの向き先を差し替える
     │
 [バックエンドサービス] ── [サーバレスNEG] ── [Cloud Run]
                                                  │
                                    Google API経由 │ Direct VPC egress
                                    ┌─────────┼─────────┐
                                    ▼          ▼          ▼
                               [Spanner] [Cloud SQL] [Memorystore]
```

**[本文]**

```
これを理解して作れる！
```

---

### S16 | Artifact Registry を作る

**[本文]**

```
cd ~/works/lesson5 && cp -rf ~/infra-study/gcp/lesson5/"1. artifact_registry" ./
cd "1. artifact_registry"
python3 ~/infra-study/gcp/tools/configure.py

resource "google_artifact_registry_repository" "app" {
  location      = "asia-northeast1"
  repository_id = "${var.user_name}-repo"
  format        = "DOCKER"

  cleanup_policies {
    id     = "keep-recent"
    action = "KEEP"
    most_recent_versions {
      keep_count = 5
    }
  }
}

★ format で何を入れるリポジトリかを決める
   DOCKER 以外に MAVEN / NPM / PYTHON / GO / APT / YUM

★ cleanup_policies で古いイメージを自動削除
   ECRのライフサイクルポリシーに相当
```

---

### S17 | Step1 実行

<!-- slide-id: g016slide -->

**[本文]**

```
  terraform init -lockfile=readonly
  terraform plan, terraform apply

◼確認
  terraform output repository_url
  → asia-northeast1-docker.pkg.dev/[プロジェクトID]/[自分の名前]-repo

  gcloud artifacts repositories list --location=asia-northeast1 \
    --filter="name:[自分の名前]-repo"
```

---

### S18 | イメージをビルドして push する

<!-- slide-id: g017slide -->

**[図版]** 1ページに収めた(2026-12-16 に (1/2)・(2/2) の2ページを統合)。見出しとコマンドの枠だけで構成する。

**[本文]**

```
◼Cloud Shell でビルドします
  cd ~/infra-study/gcp/lesson5/"1. artifact_registry"/web_app

◼Artifact Registry にログイン
  gcloud auth configure-docker asia-northeast1-docker.pkg.dev

◼ビルドして push
  REPO=$(terraform \
    -chdir="$HOME/works/lesson5/1. artifact_registry" output -raw repository_url)
  docker build --pull --no-cache -t $REPO/app .
  docker push $REPO/app

◼確認
  gcloud artifacts docker images list $REPO
```

**[話す]** 第3回・第4回では VM に入ってビルドしていた。
今回は Cloud Shell でビルドして push するだけ。VM に入る必要がない。
これも「VMを使わなくなる」流れの一部。
ビルドと push で2分ほどかかる(Spanner のクライアントライブラリが大きいため)。待っている間に Cloud Run の説明に進む。
実務ではビルドを CI/CD に任せる(第7回で Cloud Build を使う)。

> S19「ビルドには時間がかかります」は 2026-12-16 にデッキから削除した。待ち時間の説明は S18 で口頭で行う。
>
> **検証済み(2026-11-17)**: Cloud Shell でのビルドは **112秒**、push は4秒だった(キャッシュなし)。
> ローカルのdockerでは60秒、第4回の VM(e2-medium)では5分16秒。
> 開催前に Cloud Shell で実測して差し替えること。

---

> S20「Artifact Registry 完了」と S21「休憩」は 2026-12-16 にデッキから削除した。
> 休憩を入れる場合は口頭で案内する。

---

# Cloud Run

---

### S23 | Cloud Run の構成 ★

**[図版]** **新規作成**。この回の最重要図その1。AWSとの左右比較。
2026-12-16 に S22「ECS + Fargate の構成」をデッキから削除し、この1枚にまとめた(AWS は比較として出すだけでよいため)。

```
   AWS (ECS + Fargate)              GCP (Cloud Run)

   ECSクラスター                     ─────  不要
   ECSタスク定義          ┐
   ECSサービス            ┘─────  google_cloud_run_v2_service
   ECSタスクロール         ─────  google_service_account
   ECSタスク実行ロール     ─────  不要
   IAMポリシー × 2         ─────  google_spanner_database_iam_member
   ロールアタッチ × 3      ─────  不要
   Secrets Manager        ─────  google_secret_manager_secret
   シークレット + バージョン        google_secret_manager_secret_version
                                    google_secret_manager_secret_iam_member
                                    google_cloud_run_v2_service_iam_member(公開設定)

   10リソース以上                    7リソース(公開設定の IAM を含む。うち3つは Secret Manager)
```

**[本文]**

```
◼なぜこんなに減るのか

  クラスター       Cloud Runには「どこで動かすか」の概念がない
  タスク定義/サービス  1つのリソースにまとまっている(CPU・メモリ・環境変数・台数)
  タスク実行ロール  イメージの取得とログ出力は Cloud Run 自身が行う
                   ユーザが権限を設定する必要がない

★ 残るのは「アプリが何をしてよいか」を決めるサービスアカウントだけ
   DB のパスワードは Secret Manager に置いて、読む権限をこのアカウントに付ける
```

**[話す]** AWSの場合、IAMロールの設定だけで1枚使うほど要素が多い。
「タスクロールとタスク実行ロールの違い」は毎回説明が必要な概念。
Cloud Run にはその区別がない。

---

### S24 | Terraform コード(Cloud Run)★

**[本文]**

```
cd ~/works/lesson5 && cp -rf ~/infra-study/gcp/lesson5/"2. cloud_run" ./
cd "2. cloud_run"
python3 ~/infra-study/gcp/tools/configure.py

resource "google_service_account" "run" {
  account_id   = "${var.user_name}-run"
  display_name = "${var.user_name} cloud run"
}

resource "google_spanner_database_iam_member" "run" {
  instance = google_spanner_instance.main.name
  database = google_spanner_database.app.name
  role     = "roles/spanner.databaseUser"
  member   = "serviceAccount:${google_service_account.run.email}"
}

★ 第4回でVMのサービスアカウントに付けたのと同じ
   アプリの動く場所が変わっただけで、権限の付け方は変わらない
```

---

### S24b | Terraform コード(パスワードは Secret Manager へ)

<!-- slide-id: l5sm_slide -->

**[図版]** S24 と同じ形式(コード + ★)。新規ページ。

**[本文]**

```
resource "google_secret_manager_secret" "db_pass" {
  secret_id = "${var.user_name}-db-pass"
  replication { ... asia-northeast1 ... }
}

resource "google_secret_manager_secret_version" "db_pass" {
  secret                 = google_secret_manager_secret.db_pass.id
  secret_data_wo         = var.db_password   ← tfstate に残らない
  secret_data_wo_version = 1
}

resource "google_secret_manager_secret_iam_member" "run_db_pass" {
  secret_id = google_secret_manager_secret.db_pass.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.run.email}"
}

★ 第1回の宿題2と同じ形です
★ パスワードを env に直接書くと、tfstate と Cloud Run の設定画面に残ります
   Cloud Run には「どのシークレットを読むか」だけを渡します
```

**[話す]** 第4回では、VM の上の `docker run` にパスワードを手で渡していた。Cloud Run では Terraform で環境変数を設定するので、値をそのまま書くと tfstate に残る。そこで Secret Manager に入れて、Cloud Run のサービスアカウントにだけ読む権限を付ける。
`var.db_password` には `configure.py` が `[自分の名前]` を入れている。Cloud SQL のユーザーも同じ変数から作るので、2つの値は必ず一致する。

---

### S25 | Terraform コード(Cloud Run 続き)

**[本文]**

```
resource "google_cloud_run_v2_service" "app" {
  name     = "${var.user_name}-app"
  location = "asia-northeast1"
  ingress  = "INGRESS_TRAFFIC_ALL"

  template {
    service_account = google_service_account.run.email

    scaling {
      min_instance_count = 0   # 0台まで減らせる = 課金されない
      max_instance_count = 3
    }

    containers {
      image = "...-docker.pkg.dev/[プロジェクト]/[自分の名前]-repo/app"

      ports { container_port = 8080 }

      resources {
        limits = { cpu = "1000m", memory = "512Mi" }
      }
```

---

### S25b | Terraform コード(Cloud Run 続き 2)

<!-- slide-id: g024bslide -->

**[本文]**

```
      env { name = "SPANNER_DATABASE" value = "projects/…/databases/…" }
      env { name = "CACHE_HOST"       value = local.cache_host }
      env { name = "DB_HOST"          value = local.db_host }
      env { name = "DB_USER"          value = google_sql_user.app.name }
      env {
        name = "DB_PASS"
        value_source {
          secret_key_ref {
            secret  = google_secret_manager_secret.db_pass.secret_id
            version = "latest"
          }
        }
      }
    }
  }
  ...
}

★ 第4回でアプリを環境変数化しておいたので、そのまま使えます
★ DB_PASS だけは値ではなく、シークレットの参照を渡します
★ SPANNER_DATABASE は projects/…/databases/… の形のパスです
★ min_instance_count = 0 にできるのが Cloud Run の特徴
   ECSサービスの desired_count は台数の指定(0にすると止まる)
```

---

### S26 | 公開設定

**[本文]**

```
resource "google_cloud_run_v2_service_iam_member" "public" {
  name     = google_cloud_run_v2_service.app.name
  location = google_cloud_run_v2_service.app.location
  role     = "roles/run.invoker"
  member   = "allUsers"
}

◼Cloud Run は既定で「呼び出しにIAM認証が必要」

  Webサイトとして公開するには allUsers に invoker を与える

★ 第1回の IAM で説明した allUsers の公開設定
   ここでは意図的に公開するので正しい使い方

★ 社内向けなら allUsers ではなく
   特定のグループやサービスアカウントに絞る
```

**[話す]** 「Cloud Runを作ったのに403が返る」の原因はほぼこれ。
既定が「非公開」なのは安全側に倒した設計。

---

### S27 | Step2 実行

<!-- slide-id: g026slide -->

**[本文]**

```
  terraform init -lockfile=readonly
  terraform plan, terraform apply

★ Cloud Run の作成は1分程度です

◼確認
  terraform output cloud_run_url
  → https://[自分の名前]-app-xxxxx.asia-northeast1.run.app

  gcloud run services list --region=asia-northeast1 \
    --filter="metadata.name:[自分の名前]-app"
```

---

### S28 | アクセスしてみる → 半分だけ動く

<!-- slide-id: g027slide -->

**[図版]**(2026-12-16 作り直し。S41 と同じ型)ターミナル風の枠
(見出しの帯に curl コマンド、本文にアプリの表示。「失敗」は赤の太字、「成功」は緑の太字)。
右に赤のカード(繋がらない)と緑のカード(繋がる)。下に黄色の ※ 枠。

**[本文]**

```
◼Cloud Run の URL にアクセス

 ┌───────────────────────────────────────────────────────────┐   ┌─────────────────────────┐
 │ curl https://[自分の名前]-app-xxxxx.asia-northeast1.run.app │   │ 繋がらない              │
 ├───────────────────────────────────────────────────────────┤   │ Cloud SQL・Memorystore  │
 │  Hello, Infra Study                                       │   └─────────────────────────┘
 │  hostname: localhost                                      │   ┌─────────────────────────┐
 │  DB接続(PostgreSQL): 失敗                                 │   │ 繋がる                  │
 │  Cache接続: 失敗                                          │   │ Spanner                 │
 │  Spanner接続: 成功                                        │   └─────────────────────────┘
 └───────────────────────────────────────────────────────────┘

※ Spanner には繋がるのに、Cloud SQL と Memorystore には繋がらない
   なぜだと思いますか？
```

> **検証済み(2026-08-28)**: 実環境で上記の出力を確認。
> Cloud Run のデプロイは 35秒。デプロイ直後からアクセスできる。
>
> **PSC 版でも検証済み(2026-11-17、Cloud Shell)**: 同じ出力になった(デプロイ 41秒)。
> ただし、アプリを第4回の最初の版(待ち時間の上限なし)で動かしたときは、`Cache接続: 失敗` が接続のタイムアウトを待つため、**返ってくるまで約30秒**かかった。
> 2026-11-19 にアプリを直し、接続の確認を5秒で打ち切るようにした(第4回と同じコード)。
>
> **Cloud SQL を加えた版で検証済み(2026-12-15、Cloud Shell)**: 上の出力(DB・Cache 失敗、Spanner 成功)を確認。
> Step2 の apply は7リソース(Secret Manager の3つを含む)で約1分。DB と Cache の確認が順に5秒ずつ待つので、**返ってくるまで約11秒**かかる。

**[話す]** ここで受講者に聞く。第4回をやっていれば答えが出るはず。

---

### S29 | なぜ VPC 内の DB に繋がらないのか ★

**[図版]** この回の最重要図その2(2026-12-16 作り直し)。
左に Cloud Run(VPC の外)。上は Google API 経由で Spanner に届く。
下は自分の VPC の中のエンドポイントに点線+✕で届かない。エンドポイントの先は PSC で「Google が管理する VPC」の Cloud SQL / Memorystore。

**[本文]**

```
                          ┌─ Google API ─┐
   [Cloud Run] ──────────▶│  [Spanner]    │  ○ 繋がる
   VPC の外で動いている     └────────────┘
        ┊
        ┊ ✕            ┌─ 自分の VPC ──────┐     ┌─ Google が管理する VPC ─┐
        └┄┄┄┄┄┄┄┄▶│  エンドポイント      │─PSC─▶│ [Cloud SQL]             │
                          │  172.16.10.x      │     │ [Memorystore]           │
                          │ Cloud Run はここにいない │     └──────────────────┘
                          └────────────┘

※ 第4回で「接続方式が4種類ある」と言った理由がこれ
   どこからアクセスするかで、必要な準備が変わる
```

---

### S30 | VMのときはなぜ繋がっていたのか

**[図版]** 2段の比較図(2026-12-16 作り直し)。PSC から先は上下で同じ。

**[本文]**

```
◼第4回: VM は VPC の中にいた

  ┌─ 自分の VPC(private サブネット) ─────┐
  │ [VM] ──▶ [エンドポイント 172.16.10.x] │─PSC─▶ [Cloud SQL / Memorystore]   ○ 繋がる
  └───────────────────────────┘

◼Cloud Run: VPC の外で動いている

                ┌─ 自分の VPC ───────────┐
  [Cloud Run] ┄✕┄▶ [エンドポイント 172.16.10.x] │─PSC─▶ [Cloud SQL / Memorystore]   ✕ 繋がらない
                └─────────────────┘

※ 「VMからは繋がったのに Cloud Run からは繋がらない」
   移行のときによく踏む
```

---

### S31 | Cloud Run 到達点(途中)

**[図版]** 2枚のカード(2026-12-16 作り直し)。上(緑)にできたこと、下(ピンク)にできていないことと、どの Step で解決するか。

**[本文]**

```
┌──────────────────────────────┐
│ ✓ ここまでできたこと                                    │
│ ・イメージを Artifact Registry に push した              │
│ ・Cloud Run でコンテナが動いた                           │
│ ・HTTPS の URL が自動で付いた                            │
│ ・Spanner に繋がった                                     │
└──────────────────────────────┘
┌──────────────────────────────┐
│ ✕ まだできていないこと                                  │
│ ・Cloud SQL と Memorystore に繋がらない  → Step3 で繋ぐ  │
│ ・カスタムドメインで見られない  → Step4 で切り替える     │
└──────────────────────────────┘
```

---

# Direct VPC egress

---

### S32 | Cloud Run を VPC に繋ぐ ★

**[図版]** この回の最重要図その3(2026-12-16 作り直し)。
上は Cloud Run のインスタンスが private サブネットからIPをもらい、PSC 経由で Cloud SQL / Memorystore に届く図。
下は2つのやり方の左右比較。Direct VPC egress 側に「今日はこちら」のバッジ。

**[本文]**

```
  [Cloud Run インスタンス]
       ▼ VPC内のIP(private サブネットから払い出される)
  ┌─ 自分の VPC ──┐ ─PSC─▶ [Cloud SQL]
  │ private subnet │ ─────▶ [Memorystore]
  └──────────┘

┌─ サーバレスVPCアクセスコネクタ (旧来) ─┐  ┌─ Direct VPC egress (新しい方) [今日はこちら] ─┐
│ 専用のVMが立ち、そこを経由する          │  │ Cloud Run のインスタンスが直接VPCにIPを持つ     │
│ コネクタ自体に課金される                │  │ 追加のVMが要らない                              │
│ スループットに上限がある                │  │ 速い・安い                                      │
└────────────────────┘  └────────────────────────┘

※ ネットの記事はコネクタのものが多いので注意
```

---

### S33 | Terraform コード(Direct VPC egress)

**[本文]**

```
cd ~/works/lesson5 && cp -rf ~/infra-study/gcp/lesson5/"3. vpc_egress" ./
cd "3. vpc_egress"
python3 ~/infra-study/gcp/tools/configure.py

resource "google_cloud_run_v2_service" "app" {
  template {
    ...
    vpc_access {
      network_interfaces {
        subnetwork = google_compute_subnetwork.private.id
      }
      egress = "PRIVATE_RANGES_ONLY"
    }
  }
}

◼egress の選択肢

  PRIVATE_RANGES_ONLY  プライベートIP宛だけVPCへ流す
                       インターネット宛はCloud Runから直接出る

  ALL_TRAFFIC          全ての外向き通信をVPCへ流す
                       Cloud NAT を経由するので、
                       送信元IPを固定できる(外部APIのIP制限に使う)

★ 今日は PRIVATE_RANGES_ONLY
★ 外部サービスにIP制限をかけたい場合は ALL_TRAFFIC + Cloud NAT
   第2回で作った Cloud NAT がここで効いてきます
```

**[話す]** `ALL_TRAFFIC` にすると、第2回で作った Cloud NAT を Cloud Run が使う。
「外部のAPIにIP制限をかけたいので送信元を固定したい」という要件でよく使う。

---

### S34 | Step3 実行 → 繋がる

<!-- slide-id: g033slide -->

**[図版]**(2026-12-16 作り直し。S41 と同じ型)コマンド枠の下に、ターミナル風の枠
(見出しの帯に curl コマンド、本文にアプリの表示。「成功」は緑の太字)。
右に緑のカード(繋がった)と青のカード(追加したのは vpc_access ブロックだけ)。
下に黄色の ※ 枠(「private サブネットの CIDR に余裕が必要」は赤)。

**[本文]**

```
  terraform init -lockfile=readonly
  terraform plan, terraform apply

◼もう一度アクセス

 ┌───────────────────────────────────────────────────────────┐   ┌─────────────────────────────┐
 │ curl https://[自分の名前]-app-xxxxx.asia-northeast1.run.app │   │ 繋がった                    │
 ├───────────────────────────────────────────────────────────┤   │ Cloud SQL・Memorystore も成功 │
 │  Hello, Infra Study                                       │   └─────────────────────────────┘
 │  hostname: localhost                                      │   ┌─────────────────────────────┐
 │  DB接続(PostgreSQL): 成功                                 │   │ 追加したのは1か所だけ        │
 │  Cache接続: 成功                                          │   │ vpc_access ブロック          │
 │  Spanner接続: 成功                                        │   └─────────────────────────────┘
 └───────────────────────────────────────────────────────────┘

※ サブネットの IP が1つ消費される
   Cloud Run のインスタンスが増えると、その分使われる
   → private サブネットの CIDR に余裕が必要
```

> **検証済み(2026-08-28)**: `vpc_access` ブロックを足した apply が **16秒**で完了し、
> 直後のアクセスで `Cache接続: 成功` になることを確認。
> 反映を待つ必要はなかった。
>
> **PSC 版でも検証済み(2026-11-17、Cloud Shell)**: apply は **21秒**。
> 10秒後のアクセスで `Cache接続: 成功`、応答は 0.1〜0.3秒。
>
> **Cloud SQL を加えた版で検証済み(2026-12-15、Cloud Shell)**: apply は **43秒**。
> 10秒後のアクセスで3行とも `成功`(Secret Manager 経由のパスワードで Cloud SQL に繋がった)。応答は 0.6〜0.8秒。

---

### S35 | hostname が localhost になっている

<!-- slide-id: g034slide -->

**[図版]** (2026-12-16 作り直し)2行の比較表。左に「第3回・第4回(VM)」(灰色)と「今回(Cloud Run)」(青)のラベル、
中央に hostname の値の枠、右に注記。今回の行は赤枠・赤字で強調する。
下に黄色の ※ 枠(第3回の宿題2との違い)と、青の枠(代わりに instanceId)。

**[本文]**

```
◼気づいた人はいますか

  [第3回・第4回(VM)]  [hostname: 52bb27897698]  ← コンテナID
  [今回(Cloud Run)]   [hostname: localhost]     ← どのインスタンスでも同じ

◼Cloud Run のコンテナは hostname が localhost になる
  「どのインスタンスが応答したか」がアプリからは分からない

┌───────────────────────────────────────────┐
│※ 第3回の宿題2では hostname で振り分けを確認した │
│   Cloud Run では同じことができない              │
└───────────────────────────────────────────┘
┌───────────────────────────────────────────┐
│→ 代わりに Cloud Logging に instanceId が記録される│
└───────────────────────────────────────────┘
```

> **検証済み(2026-08-28)**: 実環境で `hostname: localhost` を確認。

**[話す]** 細かいが、移行したときに気づく違い。
「ログにインスタンスIDを出していたのに出なくなった」というのはよくある。

---

### S36 | コンテナに入らず、外から見る ★

<!-- slide-id: g035slide -->

**[図版]** (2026-12-16 作り直し)上段: AWS の ECS Exec(灰色のカード、コマンド枠付き)と
Cloud Run(青のカード: ふだんは入らない)を左右に並べる。
中段: 「外から観測する」として、ログ(コマンド枠)とメトリクスのカードを左右に並べる。
下に黄色の ※ 枠(ログに出す・ローカルでデバッグ)。

**[本文]**

```
┌ AWS の ECS Exec: コンテナに入れる ─┐ ┌ Cloud Run: ふだんはコンテナに入らない ┐
│ aws ecs execute-command \          │ │ ・SSH 機能(Preview)はあるが、        │
│   --cluster xxx --task xxx \       │ │   IAP と専用ロールの設定が要る       │
│   --container app --interactive \  │ │ ・インスタンスは使い捨て             │
│   --command "/bin/sh"              │ │   いつ消えてもよいものとして扱う     │
│ ps aux / env が打てる              │ │                                      │
└────────────────────────────────────┘ └──────────────────────────────────────┘

◼代わりに「外から観測する」

┌ ログ ──────────────────────────────┐ ┌ メトリクス: コンソール → Cloud Run → 指標 ┐
│ gcloud run services logs read \    │ │ リクエスト数 / レイテンシ / インスタンス数 │
│   [自分の名前]-app \               │ │ CPU / メモリ / コールドスタート            │
│   --region=asia-northeast1         │ │                                            │
└────────────────────────────────────┘ └────────────────────────────────────────────┘

┌──────────────────────────────────────────────────────────────┐
│※ 入れないなら、必要な情報はログに出す(コンテナ運用の基本)     │
│   デバッグはローカルで同じイメージを動かす:                    │
│   docker run -p 8080:8080 -e ... [イメージ]                    │
└──────────────────────────────────────────────────────────────┘
```

> **確認済み(2026-12-16、Cloud Shell)**: gcloud 594.0.1 で `gcloud run services logs read` は GA(beta なし)で使える。

**[話す]** AWSでは ECS Exec でコンテナに入れる。
Cloud Run にも SSH 機能はあるが、Preview の機能で、IAP と専用のロールの設定が要る。
実務では、インスタンスが使い捨てなので、入って直すのではなく、ログとメトリクスで外から見るのが基本。
第8回(監視・運用)でログの読み方を詳しくやる。

> **事実確認(2026-11-19、公式ドキュメント)**: 旧版は「Cloud Run には ECS Exec に相当する機能が無い」と書いていたが、誤りだった。
> Cloud Run の SSH は Preview 機能で、`gcloud beta run services ssh [サービス名] --region=[リージョン]` で入る。
> サービス側で `gcloud beta run services update [サービス名] --ssh --region=[リージョン]` が必要。
> 第2世代の実行環境、IAP と OS Login の API、`roles/run.sshRoot` と `roles/iap.tunnelResourceAccessor` などのロールが要る。
> 出典: https://cloud.google.com/run/docs/troubleshooting/ssh
> **ドキュメントでの確認のみ。実機では試していない。** 事前準備(講師)のロールの一覧にこれらは含めていないので、講義では実演しない。

---

# ロードバランサの切り替え

---

### S37 | カスタムドメインで見えるようにする

<!-- slide-id: g036slide -->

**[図版]** (2026-12-16 作り直し)2つの URL を枠で示す(今の URL は灰色、第3回のドメインは緑)。
その下に流れ図: ブラウザ → ドメイン・証明書(第3回のまま)→ ロードバランサ から2本の矢印。
上は灰色の破線「外す」で VM(第3回)へ、下は青の実線「今日つなぐ」で Cloud Run へ。
下に黄色の ※ 枠。

**[本文]**

```
◼今は Cloud Run の URL でしかアクセスできない
  [https://[自分の名前]-app-xxxxx.asia-northeast1.run.app]

◼第3回で作ったドメインで見えるようにする
  [https://[自分の名前].infra-study-gcp.sumsp.jp]

                                              外す
                                          ┌ - - - - → [VM(第3回)]
[ブラウザ] → [ドメイン・証明書] → [ロード     │
             (第3回のまま)       バランサ]──┤ 今日つなぐ
                                          └─────────→ [Cloud Run]

┌──────────────────────────────────────┐
│※ ドメインも証明書もそのまま            │
│   ロードバランサの向き先だけ Cloud Run にする│
└──────────────────────────────────────┘
```

---

### S38 | サーバレスNEG ★

<!-- slide-id: g037slide -->

**[図版]** **新規作成**。第3回のインスタンスグループとの比較。
2026-12-16: 図を中央に寄せ、右列の「不要」を緑の太字にした。130.211.0.0/22 の行頭の空白を削除。

```
   第3回                              今日

   バックエンドサービス                バックエンドサービス
        │                                  │
   インスタンスグループ                サーバレスNEG
        │                                  │
      [VM] :80                       [Cloud Run]

   + ヘルスチェック                   ヘルスチェック不要
   + Firewall Rule                   Firewall Rule不要
     (130.211.0.0/22)
```

**[本文]**

```
◼サーバレスNEG(ネットワークエンドポイントグループ)
ロードバランサのバックエンドに Cloud Run をぶら下げる部品

◼第3回との違い

  ヘルスチェックが要らない
    Cloud Run 側が面倒を見てくれる

  Firewall Rule が要らない
    第3回でハマった 130.211.0.0/22 の設定が不要
    Cloud Run はVPCの外にいるので、VPCのFirewallの対象外

★ 第3回で一番ハマったところが、まるごと消えます
```

---

### S39 | Terraform コード(切り替え)

**[本文]**

```
cd ~/works/lesson5 && cp -rf ~/infra-study/gcp/lesson5/"4. loadbalancer" ./
cd "4. loadbalancer"
python3 ~/infra-study/gcp/tools/configure.py

resource "google_compute_region_network_endpoint_group" "run" {
  name                  = "${var.user_name}-run-neg"
  region                = "asia-northeast1"
  network_endpoint_type = "SERVERLESS"

  cloud_run {
    service = google_cloud_run_v2_service.app.name
  }
}

resource "google_compute_backend_service" "run" {
  name     = "${var.user_name}-run-bs"
  protocol = "HTTP"

  backend {
    group = google_compute_region_network_endpoint_group.run.id
  }
}
```

---

### S39b | Terraform コード(切り替え 続き)

**[本文]**

```
resource "google_compute_url_map" "main" {
  name            = "${var.user_name}-urlmap"
  default_service = google_compute_backend_service.run.id   ← ここ
}

resource "google_compute_target_https_proxy" "main" {
  name             = "${var.user_name}-https-proxy"
  url_map          = google_compute_url_map.main.id
  ssl_certificates = [google_compute_managed_ssl_certificate.web.id]
}

resource "google_compute_global_forwarding_rule" "https" {
  name       = "${var.user_name}-https-fr"
  target     = google_compute_target_https_proxy.main.id
  ip_address = google_compute_global_address.web.id
  port_range = "443"
}
```

---

### S40 | 部品が分かれている利点 ★

<!-- slide-id: g039slide -->

**[図版]**(2026-12-16 作り直し)左に緑の点線で囲んだ「そのまま使う(第3回のまま)」の4段
(DNSレコード → グローバルIP → 転送ルール → プロキシ + SSL証明書)。
そこから黄色の「URLマップ」(向き先だけ変える)へ矢印。
URLマップの先は2本に分かれる。下の青い行が「今日つなぐ(切り替え先)」
(バックエンドサービス → サーバレスNEG → Cloud Run)、
上のグレーの点線の行が「残す(誰も呼ばない。戻せばロールバック)」
(バックエンドサービス → インスタンスグループ → VM)。下に黄色の ※ 枠。

**[本文]**

```
◼第3回で「なぜ6つに分かれているのか」と言いました
  役割ごとに独立しているので、使い回せる

 ┌ そのまま使う(第3回のまま) ┐
 │ DNSレコード                │        残す(誰も呼ばない。戻せばロールバック)
 │   ↓                        │    ┌╌→ バックエンドサービス → インスタンスグループ → VM
 │ グローバルIP               │    ╎
 │   ↓                        │    ╎
 │ 転送ルール                 │    ╎
 │   ↓                        │    ╎
 │ プロキシ + SSL証明書 ──────┼──→ URLマップ ──→ バックエンドサービス → サーバレスNEG → Cloud Run
 └────────────────────────────┘   向き先だけ変える   今日つなぐ(切り替え先)

※ ドメインも証明書も変えずに、中身だけ入れ替えられる
※ VMのバックエンドサービスは残してあります
   問題があれば default_service を戻すだけでロールバックできる
   実際の移行でもこの手順を取ります
```

**[話す]** ここが今日一番きれいなところ。
第3回で「部品が多い」と文句を言った構造が、移行のときに効いてくる。

---

### S41 | Step4 実行 → 完成

<!-- slide-id: g040slide -->

**[図版]**(2026-12-16 作り直し)コマンド枠の下に、ターミナル風の枠
(見出しの帯に curl コマンドとカスタムドメイン、本文にアプリの表示。「成功」は緑の太字)。
右に緑のカード(証明書はそのまま、再発行は起きない)と青のカード(中身だけ VM → Cloud Run)。
下に黄色の ※ 枠(apply 直後は繋がらない、5〜10分)。
アクセス結果を見せるページ(S28・S34・S41)はこの型に揃えている。確認はどれも curl で行う。

**[本文]**

```
  terraform init -lockfile=readonly
  terraform plan, terraform apply

◼カスタムドメインでアクセス

 ┌────────────────────────────────────────────────┐   ┌──────────────────────┐
 │ curl https://[自分の名前].infra-study-gcp.sumsp.jp │   │ 証明書はそのまま      │
 ├────────────────────────────────────────────────┤   │ 再発行は起きない      │
 │  Hello, Infra Study                            │   └──────────────────────┘
 │  hostname: localhost                           │   ┌──────────────────────┐
 │  DB接続(PostgreSQL): 成功                      │   │ 中身だけ入れ替わった  │
 │  Cache接続: 成功                               │   │ VM → Cloud Run       │
 │  Spanner接続: 成功                             │   └──────────────────────┘
 └────────────────────────────────────────────────┘

※ apply 直後はまだ繋がらない
   ロードバランサの設定が行き渡るまで 5〜10分 かかる
```

> **検証済み(2026-08-28)**: apply完了から **約7分30秒**で HTTP 200。
> 証明書は第3回で発行したものがそのまま使われ、再発行は走らなかった
> (issuer=Google Trust Services / subject=<自分の名前>.<ドメイン>)。

---

### S42 | VMはもう要らない

<!-- slide-id: g041slide -->

**[図版]**(2026-12-16 作り直し)「実際の移行の流れ」を3枚のカードで横に並べる
(① 青 / ② グレー / ③ 緑、間に矢印)。その下に「要らなくなったもの」を
取り消し線付きのグレーのチップで並べる。下に黄色の ※ 枠。

**[本文]**

```
◼第3回・第4回で使っていた VM は、もう使っていない
  ロードバランサは Cloud Run を向いている。VM 側は残っているが、誰も呼ばない

◼実際の移行の流れ
  ① 今日: 切り替える          向き先を VM → Cloud Run に
     ↓
  ② しばらく: VM を残す       問題があれば向き先を戻す
     ↓
  ③ 確認できたら: VM を消す   第6回以降は Cloud Run が本体

◼Cloud Run では要らなくなったもの
  [VM] [インスタンスグループ] [ヘルスチェック] [Firewall Rule] [自動起動・冗長化(宿題)]
  (スライドでは全部に取り消し線)

※ 第3回の宿題でやったこと(自動起動、冗長化)が
   全部要らなくなったことを確認してみてください
```

---

# まとめ

---

### S43 | 本日のまとめ ①

<!-- slide-id: g042slide -->

**[図版]** 第4回 S45 と同じ形式。丸数字(青い円に白抜きの 1〜4)+ 太字の結論1行 + 補足1行 を4段に並べる。ラベルや灰色の枠は使わない。図形は g042_ 始まりの ID。
宿題・片付けは載せない(宿題のページで説明する)。AWS のリソース数の比較も載せない。

**[本文]**

```
1  Cloud Run は、コンテナを置くだけで動く
   クラスターは要らない。アクセスが無い間は 0 台にできる

2  Cloud Run は VPC の外にいる
   VPC 内の Cloud SQL・Memorystore へは Direct VPC egress で繋ぐ

3  ロードバランサは、サーバレスNEGで繋ぐ
   ヘルスチェックも Firewall Rule も要らない。向き先を戻せばロールバックできる

4  コンテナには入らず、外から観測する
   SSH 機能(Preview)はあるが、基本はログとメトリクスで見る
```

**[話す]** 今日の話を4つに絞ると、この4点。
2 は第4回の「4種類の接続方式」がそのまま効いてくる話。
3 は、ドメインも証明書もそのまま、URLマップの向き先だけを差し替えた。

---

### S44 | 本日のまとめ ②

<!-- slide-id: g043slide -->

**[図版]** 第4回 S46 と同じ形式。5行×3列の表(g043_tbl)。見出し行は青、左の列は灰色。下に黄色の ※(g043_y)。

**[本文]**

```
              VM(第3回・第4回)            Cloud Run
動かすもの    VM の上で docker run         コンテナイメージ(Artifact Registry)
台数          常に起動している             アクセスに応じて増減。0台にもできる
LB への繋ぎ方 インスタンスグループ +       サーバレスNEG
              ヘルスチェック + Firewall Rule
VPC との関係  VPC の中にいる               VPC の外。繋ぐなら Direct VPC egress
コンテナに入る VM に SSH で入れる          基本は入らない(SSH は Preview)。
                                          ログとメトリクスで観測

※ 選び方
   HTTP に応えるだけ・アクセスに波がある → Cloud Run
   OS の設定や常駐プロセスが要る → VM。Kubernetes が要る → GKE
```

**[話す]** VM と Cloud Run を並べると、こう変わる。
最後の ※ が、実務でどちらを選ぶかの目安。GKE は今日は作っていないが、Kubernetes が要る場合の選択肢。

> 旧 S43/S44(AWS のリソース数の比較、「コンテナに入れない」「ECS Exec に相当する機能が無い」を含む)は、
> 第4回の形式に作り直した(2026-11-19)。

---

### S45 | 本日はここまで

**[図版]** AWS版の同スライドを流用。

---

### S46 | 宿題1 アンケート

**[図版]** AWS版 第6回「宿題1」を流用。URLを差し替え。

**[本文]**

```
◼アンケートのお願い

1分で終わりますのでぜひフィードバックお願い致します！！
次回開催のモチベになります！！！

https://docs.google.com/forms/d/e/1FAIpQLSeQjLfR6f6H_jDR1ZHRQUmJPkaw3BmBEnGPV-t8fUjjIoF37A/viewform
```

> **★ 全10回で同じフォームです。** 冒頭で「第何回か」を選ぶ形式なので、
> 回答は1つのシートに溜まり、回ごとの推移が見えます。

---

### S47 | 宿題2 実装課題 ①②

<!-- slide-id: g046slide -->

**[図版]** 第3回 S52 と同じ形式(◼見出し + 説明 + ・の補足 + 回答例)。1ページに入りきらないので、①② と ③④ の2ページに分ける。

**[本文]**

```
◼1. 最小インスタンス数を1にして、コールドスタートの差を測ろう
  min_instance_count = 0 のとき、放置後の最初の1回だけ遅い
  min_instance_count = 1 のとき、常に1台起動しているので速い

  ・curl -s -o /dev/null -w "%{time_total}\n" https://... で測る
  ・測り終わったら 0 に戻す(1のままだと課金され続ける)

  回答例: gcp/lesson5/syukudai1/

◼2. 同時リクエスト数を変えてオートスケールを見よう
  max_instance_request_concurrency の既定は80
  10にすると、同じ負荷でもインスタンスが増える

  ・負荷をかけて、インスタンス数の推移を見る

  回答例 (①と同じ): gcp/lesson5/syukudai1/
```

---

### S47b | 宿題2 実装課題 ③④

<!-- slide-id: g046b_slide -->

**[本文]**

```
◼3. ログとメトリクスで、外から観測しよう
  コンテナに入らずに、何が見えるかを確かめる
  ・ログ: gcloud run services logs read
    [自分の名前]-app --region=asia-northeast1
  ・メトリクス: コンソールの Cloud Run → 指標

  回答例: gcp/lesson5/syukudai2/

◼4. VM と Cloud Run のどちらを選ぶか考えよう
  第3回・第4回でやっていたことのうち、
  何が要らなくなったかを整理する

  ・自分が担当しているサービスは、どれに載せるのが妥当か

  回答例 (③と同じ): gcp/lesson5/syukudai2/
```

> ③④は、旧「宿題3 調べ物」の課題1・2を、内容はそのままに「実装課題」のページへ移したもの(2026-11-19)。
> 旧 S48 は、調べ物とドキュメントが1ページに混ざっていたため、ドキュメントだけを S48 に残した。
> 新しい調べ物の課題は足していない。③④を「調べ物」のまま別ページに残すか、削るかは、ユーザー判断。

---

### S48 | 宿題3 ドキュメント

<!-- slide-id: g047slide -->

**[図版]** 第3回 S54 と同じ形式(◼見出し + リンク)。調べ物の課題ではなく、眺めるだけ。

**[本文]**

```
◼Cloud Run のドキュメントを眺めてみよう
  https://cloud.google.com/run/docs

◼Artifact Registry のドキュメントを眺めてみよう
  https://cloud.google.com/artifact-registry/docs

◼Direct VPC egress のドキュメントを眺めてみよう
  https://cloud.google.com/run/docs/configuring/vpc-direct-vpc

◼GKE Autopilot のドキュメントを眺めてみよう
  https://cloud.google.com/kubernetes-engine/docs/concepts/autopilot-overview

◼Terraform google provider の各ドキュメントを眺めてみよう
  google_artifact_registry_repository
  google_cloud_run_v2_service
  google_cloud_run_v2_service_iam_member
  google_compute_region_network_endpoint_group
```

**[リンク]**

- [https://cloud.google.com/run/docs](https://cloud.google.com/run/docs)
- [https://cloud.google.com/artifact-registry/docs](https://cloud.google.com/artifact-registry/docs)
- [https://cloud.google.com/run/docs/configuring/vpc-direct-vpc](https://cloud.google.com/run/docs/configuring/vpc-direct-vpc)
- [https://cloud.google.com/kubernetes-engine/docs/concepts/autopilot-overview](https://cloud.google.com/kubernetes-engine/docs/concepts/autopilot-overview)
- [google_artifact_registry_repository](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/artifact_registry_repository)
- [google_cloud_run_v2_service](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/cloud_run_v2_service)
- [google_cloud_run_v2_service_iam_member](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/cloud_run_v2_service_iam)
- [google_compute_region_network_endpoint_group](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/compute_region_network_endpoint_group)

> 各リンクは 2026-11-19 に取得できること(HTTP 200)を確認した。
> `google_cloud_run_v2_service_iam_member` のドキュメントは、リソース名とは別の `cloud_run_v2_service_iam` のページにまとまっている。

---

### S49 | 参考

**[本文]**

```
Cloud Run ドキュメント
  https://cloud.google.com/run/docs

Artifact Registry ドキュメント
  https://cloud.google.com/artifact-registry/docs

サーバレスNEGでのロードバランシング
  https://cloud.google.com/load-balancing/docs/https/setting-up-https-serverless

Cloud Run のインスタンス自動スケーリング
  https://cloud.google.com/run/docs/about-instance-autoscaling

ホスティングオプションの選び方
  https://cloud.google.com/hosting-options
```

---

### S50 | 注意事項

<!-- slide-id: g049slide -->

**[図版]** 第3回 S56 と同じ形式(cd 行を灰色の枠で囲み、右に「←」の注釈。`terraform destroy` は別の小さな枠。注意は ※ で並べる)。枠の図形は g049_ 始まりの ID。

**[本文]**

```
宿題などで作成したリソースは必ず削除してください！

◼リソースの削除(最後に apply したディレクトリで実行)
  cd ~/works/lesson5/syukudai1           ← 実装課題①②まで
  cd ~/works/lesson5/"4. loadbalancer"   ← 講義 Step4 まで(実装課題③④もここ)

  terraform destroy   → 確認で yes と入力

※ destroy は1回だけで大丈夫です
   サブネットとVPCの削除でエラーになりますが、そのままでOK
   Direct VPC egress のIP解放に1〜2時間かかるため、講師が翌日に削除します

※ この回は課金が大きいです(Spanner / Cloud SQL / Memorystore / VM / LB / 外部IP)

※ 全員で1つのプロジェクトを共有しています
   消し忘れはQuotaを圧迫して、他の人のapplyを止めます

※ min_instance_count = 1 のまま放置しないでください
※ tfstate用のバケットは残しておいてください
```

**[話す]** 片付けを特に強く言う。消し忘れると次回までの3週間分課金される。
destroy は受講者が1回打つだけ。最後にサブネットとVPCの削除でエラーになるが、想定どおり。
Direct VPC egress が確保したIPが解放されるまで、サブネットを消せないため(公式ドキュメントに「1〜2時間待て」と書かれている。手動では削除できない。付録A-2)。
2回目は、翌日に講師が `gcp/tools/cleanup-lesson.sh 5` でまとめて流す(受講者は打たなくてよい)。
第4回のようなピアリングの手作業は要らない(PSC なので、エンドポイントも自動で消える)。
気になる人は `gcp/tools/check-leftover.sh [自分の名前]` で残骸を確認できる。

> **事実確認の状況**: 「1〜2時間」は公式ドキュメントの記述(付録A-2)。実測では 2026-08-28 に32分待っても解放されなかった。
> 「1回目のあとに残るのは VPC とサブネットだけで、課金されるものは消えている」は、同じ 2026-08-28 の確認に基づく。
> **PSC 版の `destroy` は、所要時間・残るリソースとも、まだ実機で確認していない。**
> 旧 S50b(注意事項の続き)は、内容を S50 に統合して欠番にした(2026-11-19)。

---

### S51 | おしまい

<!-- slide-id: g050slide -->

**[図版]** AWS版「おしまい」スライドを流用。

**[本文]**

```
次回 ストレージ + CDN 編 もお楽しみに！
```

**[話す]** 次回は2月8日(月)。Cloud Storage と Cloud CDN で、静的ファイルの配信とキャッシュをやる。

---

# 付録A: ハンズオンのステップ対応表

| Step | ディレクトリ | 作るもの | 確認すること |
|---|---|---|---|
| 0 | `0. before/` | 第2〜4回の全リソース(27個) | 約7分かかる |
| 1 | `1. artifact_registry/` | Artifact Registry リポジトリ | イメージをpushできる |
| 2 | `2. cloud_run/` | Cloud Run + SA + Spanner IAM + Secret Manager | **Spanner OK / DB・Cache失敗** |
| 3 | `3. vpc_egress/` | Direct VPC egress(1ブロック追加) | **DB・Cache成功** |
| 4 | `4. loadbalancer/` | サーバレスNEG + LBフロント | カスタムドメインでアクセス |

AWS版 第6回との対応:

| AWS版 | GCP版 | 備考 |
|---|---|---|
| 0. before | 0. before | **LBのフロント側は含まない**(第5回で作り直すため) |
| 1. ecr | 1. artifact_registry | ログインが1行になる |
| 2. iam | (2. cloud_run に統合) | タスク実行ロールが不要 |
| 3. secret | (2. cloud_run に統合) | Cloud SQL のパスワードだけを Secret Manager に入れる(第1回宿題2と同じ形) |
| 4. ecs | 2. cloud_run | **10リソース以上 → 7リソース**(公開設定の IAM を含む。うち3つは Secret Manager) |
| — | 3. vpc_egress | **新規**。AWSには無い概念 |
| — | 4. loadbalancer | AWS版はECSサービスがターゲットグループに直接登録できた |

## `0. before` に LBのフロント側を含めていない理由

第5回では URLマップの向き先を Cloud Run に差し替える。
今回の段階的な構築手順を示すため、
URLマップ / HTTPSプロキシ / 転送ルール は `0. before` から外し、
第5回で作る構成にしている。

グローバルIP / SSL証明書 / DNSレコード / VMのバックエンドサービスは
`0. before` に残してあるので、ロールバックの説明(S40)が成立する。

---

# 付録A-2: destroy の手順(重要)

**この回の destroy は、1回では終わらない。** 当日の最後に必ず案内すること。

第4回を PSC に切り替えたので、以前あった「限定公開サービスアクセスのピアリングが消せない」
障害は無くなった(Memorystore のエンドポイントとサービス接続ポリシーは、
`terraform destroy` の1回で消える)。残る障害は次の1つ。

## Direct VPC egress が確保したIPアドレス(今回から)

```
Error: The subnetwork resource '<自分の名前>-private-subnet' is already
being used by 'addresses/serverless-ipv4-XXXXXXXXXX', resourceInUseByAnotherResource
```

Direct VPC egress を使うと、Cloud Run のインスタンス用に
`purpose = SERVERLESS` のIPアドレスがサブネットに確保される。

**Cloud Run を削除してもこのアドレスはすぐには解放されない。**
Terraform から見ると Cloud Run は消えているので、
そのままサブネットを消しに行って弾かれる。

```
gcloud compute addresses list --filter="purpose=SERVERLESS"
```

**このアドレスは直接削除できない。**

```
gcloud compute addresses delete serverless-ipv4-XXXXXXXXXX --region=asia-northeast1
```

```
The address resource '...' is already being used by
'//serverless.googleapis.com/.../addressReservations/serverless-ipv4-XXXXXXXXXX'
```

**これは仕様。公式ドキュメントに明記されている。**

> After you delete or move your Cloud Run resources, wait **1-2 hours**
> for Cloud Run to release the IP addresses before you delete the subnet.
>
> **You cannot manually delete a reserved address.**
>
> https://cloud.google.com/run/docs/configuring/vpc-direct-vpc

つまり **1〜2時間待つしかない**。

## 手順

```
# 当日(講義の最後)
terraform destroy
  → Cloud Run / Spanner / Cloud SQL / Memorystore / サービス接続ポリシーなどは消える
  → サブネットとVPCの削除で失敗する

# 翌日(講師。gcp/tools/cleanup-lesson.sh 5 を使う)
gcloud compute addresses list --filter="purpose=SERVERLESS"
  → 消えていることを確認

terraform destroy
  → 残りの VPC とサブネットが消える
```

> **検証時の実測(2026-08-28)**: 32分待っても解放されなかった。
> 公式ドキュメントの「1〜2時間」は現実的な値。

**課金は当日で止まる**

残るのは VPC とサブネットだけで、どちらも課金されない。
Cloud Run / Spanner / Cloud SQL / Memorystore / VM / ロードバランサ / 外部IP は
1回目の destroy で消えている。

**受講者への案内**

「destroyの最後でエラーが出ますが、慌てないでください。
課金されるものは全部消えています。
残りは講師が翌日に消します」

と先に言っておくこと。受講者は1回打つだけで、翌日に打ち直す必要はない。
**当日中に完全に消そうとすると1〜2時間待つことになる。**

---

# 付録B: 制作メモ / 要確認事項

## 実環境での動作確認: **完了(2026-08-28)**

> **★ 2026-12-15 の注記 ★** Cloud SQL(PostgreSQL)と Secret Manager を加えた版を、Cloud Shell で Step0〜3 まで通しで実行した。
> - `0. before`: 27リソース、7分08秒
> - Step1: 25秒。ビルドと push: 76秒
> - Step2: 7リソース、約1分。`DB接続: 失敗 / Cache接続: 失敗 / Spanner接続: 成功`(応答 約11秒)
> - Step3: 43秒。3行とも `成功`(応答 0.6〜0.8秒)
> - Step4: plan のみ(LB の5リソースの追加だけで、Cloud SQL・Secret Manager に差分がないことを確認)。LB の部分は今回の変更で変わっていない
> - Cloud Shell から googleapis への接続が IPv6 で失敗することが2回あった(`connect: cannot assign requested address`)。もう一度 apply すれば通る。講義中に出たら、同じコマンドを再実行させる

> **★ 2026-11-17 の注記 ★** 以下は、第4回が限定公開サービスアクセス + Memorystore for Redis だったころの記録。
> 第4回を PSC + Memorystore for Valkey に変えたあと、この回の `before.tf` と `cloud_run.tf` も差し替えた。
> `terraform validate` は全ディレクトリで成功(terraform 1.17.2)。
> **Cloud Run から Valkey への接続(Step2 の失敗、Step3 の Direct VPC egress での成功)は、PSC 版ではまだ通しで実行していない。**
> Valkey への接続そのものは、第4回側で VM から PONG が返ることを確認した。

受講者相当の権限(第1回 付録Aの10ロール)で Step0〜4 を通しで実行。
`terraform validate` は全6ディレクトリで成功(google provider 8.0.0)。

| 項目 | 結果 |
|---|---|
| `0. before`(24リソース) | **OK**。受講者権限で作成できた |
| Artifact Registry の作成と push | **OK**。`gcloud auth configure-docker` の1行で認証できた |
| イメージのビルド | 60秒(ローカルのdockerで代用。キャッシュなし) |
| Cloud Run のデプロイ | **OK**。35秒 |
| **Step2: Spanner 成功 / Cache 失敗** | **完全再現**。S28の主張どおり |
| `hostname: localhost` | **OK**。S35の主張どおり |
| **Step3: Direct VPC egress で Cache 成功** | **OK**。apply 16秒。反映待ちなし |
| Step4: サーバレスNEG + LB | **OK**。5リソース |
| カスタムドメインでのアクセス | **OK**。ただし伝播に**約7分30秒** |
| 証明書の使い回し | **OK**。第3回の証明書がそのまま使われ、再発行は走らなかった |

### この回の核心は狙いどおり動いた

**S28 → S34 の「繋がらない → 繋がる」サイクル**が実環境で再現した。

- Cloud Run は VPC の外にいるので、Google API 経由の Spanner には繋がる
- VPC 内のエンドポイントIP(PSC)の先にある Memorystore には繋がらない
- `vpc_access` ブロックを1つ足すだけで解決する

第4回の「4種類の接続方式」がそのまま回収できている。

### 判明した時間の問題

**S41のロードバランサ伝播(7分30秒)が講義の最後に来る。**

Step4のapplyを流したらすぐ S43(まとめ)に進み、
最終確認は各自でやってもらう構成にすること。原稿に追記済み。

### まだ検証できていないこと

- **Cloud Shell でのビルド時間**。検証ではローカルのdockerで代用した
- 宿題1(min_instance_count / concurrency)の実測
- destroy の完了(SERVERLESSアドレスの解放に1〜2時間かかるため、翌日に持ち越し)

## 受講者ロールへの追加(確認済み)

`roles/editor` の権限一覧と照合した結果、追加が必要なのは1ロールだけ。

```
roles/run.admin        run.services.setIamPolicy
```

| 権限 | Editor に含まれるか |
|---|---|
| `artifactregistry.repositories.create` / `.uploadArtifacts` | 含む |
| `run.services.create` / `.update` / `.delete` | 含む |
| `compute.regionNetworkEndpointGroups.create` / `.use` | 含む |
| **`run.services.setIamPolicy`** | **含まない** → `roles/run.admin` |

`roles/artifactregistry.admin` は不要。
第1回 付録A の付与コマンドを10ロールに更新済み。

## 新規作図が必要なスライド

| スライド | 内容 | 優先度 |
|---|---|---|
| S23 | ECS 10リソース vs Cloud Run 7リソース | **最高** |
| S29 | Cloud Run がVPCの外にいる図 | **最高** |
| S32 | Direct VPC egress | 高 |
| S38 | インスタンスグループ vs サーバレスNEG | 高 |
| S04 | 移行の前後(VM → Cloud Run) | 高 |
| S15 | ゴール構成図 | 高 |
| S07 | GKE / Cloud Run の位置づけ | 中 |
| S12 | 使い分けの判断フロー | 中 |

## 第1〜4回のレビューを反映した変更(2026-11-19)

第1〜4回のスライドレビューでユーザーから受けた指摘を、この回に先回りで反映した。
コード(`gcp/lesson5/`)は変更していない。

| ページ | 変更 |
|---|---|
| S03 | AWS の ElastiCache のリソース数の比較を削除 |
| S10 | 「コンテナに入れない」を「ふだんは入らない」に修正(SSH 機能があるため) |
| S14 / S14b | 「準備」と「前回までの構成を作成する」の2ページに分割(第4回 S11 / S12 の形)。cp 後の tfvars / common.tf の書き換えは載せない |
| S17 / S27 / S34 / S41 | Step の実行ページを `terraform init` + `terraform plan, terraform apply` に統一 |
| S18 | `cd` 行の引用符の位置を修正。「AWSではこうだった」を「AWS(ECR)の場合」に |
| S25b | `SPANNER_DATABASE` の値を実際のコードどおり `projects/…/databases/…` に修正。DB_HOST を渡さない理由と、パス形式の補足を追加。「Fargate との一番の違い」を事実に合う書き方に修正 |
| S26 | 「第1回 S51」を「第1回の IAM で説明した」に(スライド番号に依存しない) |
| S36 | 「Cloud Run には ECS Exec に相当する機能が無い」は誤りだった(SSH は Preview 機能として存在)。タイトルを「コンテナに入らず、外から見る ★」に変更 |
| S43 / S44 | 第4回 S45 / S46 の形(①ポイント4つ、②比較表)に作り直し。AWS のリソース数の比較と「ECS Exec に相当する機能が無い」を削除 |
| S47 / S47b | 宿題2 を ①② と ③④ の2ページに分割(第3回 S52 の形) |
| S48 | 宿題3 調べ物 を「宿題3 ドキュメント」に(第3回 S54 の形)。リンクはリソース名・URLに貼る |
| S50 / S50b | 注意事項を1ページに統合(第3回 S56 の形)。cd 行・destroy を灰色の枠で囲む。destroy の回数と待ち時間を具体的に書く |
| S51 | デッキの文言(「次回 ストレージ + CDN 編 もお楽しみに！」)に揃えた |

残してあるもの(ユーザー判断が要る):

- S08 の AWS との対応表、S23 の ECS + Fargate との比較(「10リソース以上」と「7リソース」を含む)。S22(ECS + Fargate の構成)は 2026-12-16 にユーザーの指示で削除し、S23 にまとめた
- S20 は本文が無い区切りのページ(「Artifact Registry 完了」。新規スクリーンショットの予定)
- S47b ③④(旧「宿題3 調べ物」の課題)は、新しい調べ物を足さないため内容を変えずに残した

## 設計書からの変更点

- 設計書のアジェンダにある「サービスアカウントと Secret Manager」は、
  Cloud SQL のパスワードを Cloud Run に渡すところで扱う(S24b。2026-12-15 に追加)。
  書き方は第1回の宿題2(`secret_data_wo` + ephemeral な変数)と同じ
- Cloud SQL のパスワードは、第4回のように `TF_VAR_db_password` で毎回入れるのではなく、
  `configure.py` が `terraform.tfvars` の `db_password` に user_name と同じ値を入れる(2026-12-15)。
  第5回は Step が5つあり、毎回 read / export / unset を打つのが手間なため。
  パスワードは受講者の名前で、もともと秘密の値ではない。tfvars は Cloud Shell の作業ディレクトリにだけ置かれ、Git には入らない
  (ephemeral な変数でも tfvars から渡せることは terraform 1.17.2 で確認済み)
- 「LBのバックエンドに繋ぐ」を単なる追加ではなく
  **VMからの移行**として構成した。第3回・第4回の資産が
  そのまま活きる形になり、実務の手順とも一致する
