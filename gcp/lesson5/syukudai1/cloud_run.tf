variable "image_tag" { default = "app" }

/**
 * Cloud Run 用のサービスアカウント
 *
 * ★ AWSのECSでは2種類のロールが必要だった ★
 *   ECSタスクロール       コンテナが他サービスを使うためのロール
 *   ECSタスク実行ロール   ECRからイメージを取る / ログを出すためのロール
 *
 * Cloud Run はサービスアカウント1つで済む。
 * イメージの取得とログ出力は Cloud Run 自身が持つ権限で行われるため、
 * 「実行ロール」に相当するものが要らない。
 */
resource "google_service_account" "run" {
  account_id   = "${var.user_name}-run"
  display_name = "${var.user_name} cloud run"
}

/**
 * Spanner への権限
 *
 * 第4回でVMのサービスアカウントに付けたのと同じもの。
 * アプリの動く場所が VM から Cloud Run に変わっただけで、
 * 権限の付け方は変わらない。
 */
resource "google_spanner_database_iam_member" "run" {
  instance = google_spanner_instance.main.name
  database = google_spanner_database.app.name
  role     = "roles/spanner.databaseUser"
  member   = "serviceAccount:${google_service_account.run.email}"
}

/**
 * Cloud SQL のパスワードを Secret Manager に入れる
 *
 * ★ 環境変数に直接書かない ★
 * Cloud Run の env に value = var.db_password と書くと、
 * パスワードが tfstate と Cloud Run の設定画面に平文で残る。
 *
 * そこで、第1回の宿題2と同じ形でシークレットに入れて、
 * Cloud Run には「どのシークレットを読むか」だけを渡す。
 *   値は secret_data_wo(write-only)に渡すので tfstate に残らない
 *   読めるのは、権限を付けた Cloud Run のサービスアカウントだけ
 *
 * var.db_password は before.tf(第4回の Cloud SQL)で宣言している。
 * 値は configure.py が terraform.tfvars に入れる(user_name と同じ値)。
 *
 * https://cloud.google.com/run/docs/configuring/services/secrets
 */
resource "google_secret_manager_secret" "db_pass" {
  secret_id = "${var.user_name}-db-pass"

  replication {
    user_managed {
      replicas {
        location = "asia-northeast1"
      }
    }
  }
}

resource "google_secret_manager_secret_version" "db_pass" {
  secret                 = google_secret_manager_secret.db_pass.id
  secret_data_wo         = var.db_password
  secret_data_wo_version = 1
}

// このシークレットだけを、Cloud Run のサービスアカウントに読ませる
resource "google_secret_manager_secret_iam_member" "run_db_pass" {
  secret_id = google_secret_manager_secret.db_pass.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.run.email}"
}

/**
 * Cloud Run サービス
 *
 * ★ AWSのECS+Fargateとの比較 ★
 *
 *   AWS                          GCP
 *   ─────────────────────────────────────────
 *   ECSクラスター                 不要
 *   ECSタスク定義                 Cloud Runサービスに内包
 *   ECSサービス                   同上
 *   タスクロール                  サービスアカウント
 *   タスク実行ロール              不要
 *   ターゲットグループへの登録     サーバレスNEG(Step4)
 *   Secrets Manager               Secret Manager(読む権限はシークレット単位)
 *
 *   10リソース以上 → 6リソース(うち3つは Secret Manager)
 *
 * https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/cloud_run_v2_service
 */
resource "google_cloud_run_v2_service" "app" {
  name     = "${var.user_name}-app"
  location = "asia-northeast1"

  // 誰がこのサービスを呼べるか
  //   INGRESS_TRAFFIC_ALL                   インターネットから直接
  //   INGRESS_TRAFFIC_INTERNAL_LOAD_BALANCER LBからのみ
  // Step4でLB経由にするまでは、動作確認のため直接アクセスできるようにする
  ingress = "INGRESS_TRAFFIC_ALL"

  deletion_protection = false

  template {
    service_account = google_service_account.run.email

    /**
     * Direct VPC egress
     *
     * ★ Cloud Run は既定ではVPCの外にいる ★
     *
     * 第4回でやった「4種類の接続方式」を思い出す。
     *   Spanner      Google API 経由   → 追加設定なしで繋がる
     *   Memorystore  PSC               → VPCの中にいないと繋がらない
     *
     * Cloud Run のインスタンスにVPC内のIPを持たせることで、
     * VPC内にある PSC のエンドポイントに届くようになる。
     *
     * ★ 2つのやり方がある
     *   サーバレスVPCアクセスコネクタ(旧)  専用VMが立つ。課金される
     *   Direct VPC egress(新)              追加VM不要。速い。安い ← こちら
     *
     * https://cloud.google.com/run/docs/configuring/vpc-direct-vpc
     */
    vpc_access {
      network_interfaces {
        subnetwork = google_compute_subnetwork.private.id
      }
      // PRIVATE_RANGES_ONLY : プライベートIP宛だけVPCへ流す
      // ALL_TRAFFIC         : 全ての外向き通信をVPCへ流す(Cloud NAT経由になる)
      egress = "PRIVATE_RANGES_ONLY"
    }

    // スケールの範囲
    // AWSのECSサービスの desired_count に相当するが、
    // Cloud Runはリクエストに応じて自動で増減する
    // 宿題: 最小インスタンス数を1にしてコールドスタートをなくす
    scaling {
      min_instance_count = 1 // 常に1台起動しておく(課金され続ける)
      max_instance_count = 5
    }

    // 宿題: 1インスタンスあたりの同時リクエスト数
    // 既定は80。小さくするとインスタンスが増えやすくなる
    max_instance_request_concurrency = 10

    containers {
      // Step1で作ったArtifact Registryのイメージを指定する
      image = "${google_artifact_registry_repository.app.location}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.app.repository_id}/${var.image_tag}"

      ports {
        container_port = 8080
      }

      resources {
        limits = {
          cpu    = "1000m"
          memory = "512Mi"
        }
      }

      // 設定は環境変数で渡す(第4回で環境変数化しておいた)
      env {
        name  = "SPANNER_DATABASE"
        value = "projects/${var.project_id}/instances/${google_spanner_instance.main.name}/databases/${google_spanner_database.app.name}"
      }
      env {
        name  = "CACHE_HOST"
        value = local.cache_host
      }
      env {
        name  = "DB_HOST"
        value = local.db_host
      }
      env {
        name  = "DB_USER"
        value = google_sql_user.app.name
      }
      // パスワードは値ではなく、シークレットの参照を渡す
      // 起動するときに Cloud Run がシークレットを読んで環境変数に入れる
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

  traffic {
    type    = "TRAFFIC_TARGET_ALLOCATION_TYPE_LATEST"
    percent = 100
  }

  // シークレットの値と読む権限ができてから作る(無いと起動に失敗する)
  depends_on = [
    google_secret_manager_secret_version.db_pass,
    google_secret_manager_secret_iam_member.run_db_pass,
  ]
}

/**
 * 認証なしでアクセスできるようにする
 *
 * Cloud Run は既定で「呼び出しにIAM認証が必要」になっている。
 * Webサイトとして公開するには allUsers に invoker を与える。
 *
 * ★ 第1回 S25 で「allUsers は事故の元」と言ったやつ
 *   ここでは意図的に公開するので正しい使い方
 */
resource "google_cloud_run_v2_service_iam_member" "public" {
  name     = google_cloud_run_v2_service.app.name
  location = google_cloud_run_v2_service.app.location
  role     = "roles/run.invoker"
  member   = "allUsers"
}

output "cloud_run_url" {
  value = google_cloud_run_v2_service.app.uri
}
