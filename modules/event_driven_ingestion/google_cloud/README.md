# Event Driven Ingestion - Google Cloud Module

GCSにファイルがアップロードされた際に、自動的にTROCCO転送ジョブを実行するGoogle Cloudモジュールです。

## アーキテクチャ

1. GCSにファイルがアップロードされると、Pub/Subトピックにメッセージが送信
2. Pub/SubイベントをトリガーにCloud Functions（2nd gen）が実行
3. Cloud FunctionsがTROCCO APIを呼び出して転送ジョブを実行
4. エラー発生時はSlackに通知

## 使用方法

```hcl
module "event_driven_ingestion_gcp" {
  source = "./modules/event_driven_ingestion/google_cloud"

  module_config = {
    project = {
      id     = "your-project-id"
      number = "123456789"
    }
    location    = "asia-northeast1"
    bucket_name = "your-data-bucket"
    job_definition_mappings = [
      {
        path_prefix       = "data/sales/"
        job_definition_id = 123
      },
      {
        path_prefix       = "data/marketing/"
        job_definition_id = 456
      }
    ]
  }

  trocco_api_key      = var.trocco_api_key
  slack_webhook_url   = var.slack_webhook_url
}
```

## Variables

| Name                                    | Description                              | Type           | Required |
| --------------------------------------- | ---------------------------------------- | -------------- | -------- |
| `module_config`                         | イベントドリブン取り込みモジュールの設定 | `object`       | Yes      |
| `module_config.project`                 | Google Cloudプロジェクト情報             | `object`       | Yes      |
| `module_config.project.id`              | Google CloudプロジェクトID               | `string`       | Yes      |
| `module_config.project.number`          | Google Cloudプロジェクト番号             | `string`       | Yes      |
| `module_config.location`                | Google Cloudリージョン                   | `string`       | Yes      |
| `module_config.bucket_name`             | 監視対象のGCSバケット名                  | `string`       | Yes      |
| `module_config.job_definition_mappings` | ファイルパスとTROCCO転送設定のマッピング | `list(object)` | Yes      |
| `trocco_api_key`                        | TROCCO API キー                          | `string`       | Yes      |
| `slack_webhook_url`                     | Slack Webhook URL（エラー通知用）        | `string`       | Yes      |

## job_definition_mappings

ファイルパスのプレフィックスとTROCCO転送設定IDのマッピングを設定します。

```hcl
job_definition_mappings = [
  {
    path_prefix       = "data/sales/"     # GCS内のファイルパス
    job_definition_id = 123               # 対応するTROCCO転送設定ID
  }
]
```

## 作成されるリソース

- **Pub/Sub Topic**: GCSイベント受信用
- **Cloud Functions (2nd gen)**: TROCCO API呼び出し処理
- **Service Account**: Cloud Functions実行用のサービスアカウント
- **IAM Bindings**: Cloud Functions実行用の権限
- **Secret Manager**: API Key とWebhook URLの保存
- **Cloud Logging**: Cloud Functions実行ログ
- **GCS Notification**: GCS → Pub/Sub連携設定
- **Required APIs**: 必要なGoogle Cloud APIの有効化

## リソース間の関係

```mermaid
graph TB
    GCS[GCS Bucket<br/>ファイルアップロード] --> GN[GCS Notification]
    GN --> PS[Pub/Sub Topic<br/>イベントメッセージ]
    PS --> L1

    subgraph CloudFunctions["Cloud Functions (2nd gen)"]
        L1[メッセージ処理<br/>・Pub/Sub受信<br/>・GCSイベント解析<br/>・設定確認]
        L2[認証情報取得<br/>・Secret Manager<br/>・TROCCO API Key<br/>・GCSファイル情報]
        L3[API呼び出し<br/>・TROCCO転送ジョブ実行]
        LE[エラー通知<br/>・Slack Webhook URL取得<br/>・エラーメッセージ送信]

        L1 --> L2
        L2 --> L3
        L1 -.->|エラー時| LE
        L2 -.->|エラー時| LE
        L3 -.->|エラー時| LE
    end

    L3 --> TROCCO[TROCCO API<br/>転送ジョブ実行]
    LE -.-> Slack[Slack Webhook<br/>エラー通知]
    CloudFunctions --> CL[Cloud Logging]

    IAM[IAM Roles/Bindings] -.->|権限付与| CloudFunctions
```

## 注意事項

- Cloud Functionsは`python3.11`ランタイムを使用
- ファイルパスが`dist/`で始まる場合はスキップ（デプロイメントファイル除外）
- エラー発生時はSlackに通知後、例外を再発生
- Cloud Functions (2nd gen) を使用（Eventarcトリガー）

## 必要な権限

Cloud Functions実行サービスアカウントには以下の権限が設定されます：

- Cloud Functions実行（`roles/run.invoker`）
- Cloud Loggingへの書き込み（`roles/logging.logWriter`）
- Secret Managerからの値取得（`roles/secretmanager.secretAccessor`）
- GCSオブジェクトの参照（`roles/storage.objectViewer`、`roles/storage.bucketViewer`）

## 有効化される APIs

- Pub/Sub API (`pubsub.googleapis.com`)
- Eventarc API (`eventarc.googleapis.com`)
- Cloud Build API (`cloudbuild.googleapis.com`)
- Cloud Run API (`run.googleapis.com`)
- Cloud Functions API (`cloudfunctions.googleapis.com`)
